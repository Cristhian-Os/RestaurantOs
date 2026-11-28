-- Mesa con QR: al PAGAR el pedido, la mesa pasa a "ocupada" (si estaba libre) y el celular que pidió queda autorizado.
-- Antes lo hacía la aceptación del mesero; ahora el pago en Caja es el momento en que el comensal "se sienta".
--  * Solo pedidos de QR de mesa (los que tienen mesa_id y venían en espera de pago). Los pedidos del mesero/cajero no se tocan.
--  * Una mesa reservada, en cuenta u ocupada no cambia de estado (a las abiertas solo se les suma el celular autorizado).
--  * Al pasar a "ocupada" la mesa recibe su código de 4 dígitos solo (disparador existente mesas_codigo).
-- Cambios: orders.dispositivo_qr (columna nueva, opcional), mesa_pedir_directo (misma firma, guarda el celular) y un disparador.
-- No toca cobros, cortes ni cocina.

ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS dispositivo_qr uuid;

CREATE OR REPLACE FUNCTION public.mesa_pedir_directo(p_restaurant uuid, p_mesa integer, p_dispositivo uuid, p_nombre text, p_items jsonb, p_codigo text DEFAULT NULL, p_idempotency_key uuid DEFAULT NULL)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE m public.mesas%ROWTYPE; v_acc text; v_id uuid; v_nombre text := left(btrim(coalesce(p_nombre, '')), 60);
BEGIN
  IF p_restaurant IS NULL OR p_mesa IS NULL OR p_dispositivo IS NULL THEN RAISE EXCEPTION 'datos incompletos'; END IF;
  IF v_nombre = '' THEN RAISE EXCEPTION 'Escribe tu nombre para enviar el pedido'; END IF;
  SELECT * INTO m FROM public.mesas WHERE restaurant_id = p_restaurant AND numero = p_mesa AND activa = true;
  IF NOT FOUND THEN RAISE EXCEPTION 'mesa no disponible'; END IF;

  v_acc := public._mesa_acceso(m.id, p_dispositivo, p_codigo);
  IF v_acc <> 'ok' THEN RETURN jsonb_build_object('ok', false, 'error', v_acc); END IF;

  IF p_idempotency_key IS NULL OR NOT EXISTS (SELECT 1 FROM public.orders WHERE restaurant_id = p_restaurant AND idempotency_key = p_idempotency_key) THEN
    IF (SELECT count(*) FROM public.orders WHERE restaurant_id = p_restaurant AND mesa_id = m.id AND espera_pago_qr AND created_at > now() - interval '30 minutes') >= 5 THEN
      RAISE EXCEPTION 'Esta mesa ya tiene varios pedidos esperando pago. Págalos en caja o llama a un mesero.';
    END IF;
  END IF;

  v_id := public.create_public_order_idem(p_restaurant, m.numero, v_nombre, 'Pedido por QR · Mesa ' || m.numero, p_items, p_idempotency_key);
  UPDATE public.orders SET mesa_id = m.id, dispositivo_qr = p_dispositivo
   WHERE id = v_id AND restaurant_id = p_restaurant AND mesa_id IS NULL;
  RETURN jsonb_build_object('ok', true, 'order_id', v_id);
END $$;

CREATE OR REPLACE FUNCTION public._qr_pago_ocupa_mesa()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  UPDATE public.mesas SET
    estado = CASE WHEN estado = 'libre' THEN 'ocupada' ELSE estado END,
    dispositivos_autorizados = CASE
      WHEN NEW.dispositivo_qr IS NOT NULL AND NOT (NEW.dispositivo_qr = ANY (dispositivos_autorizados))
        THEN (array_append(dispositivos_autorizados, NEW.dispositivo_qr))[greatest(1, cardinality(dispositivos_autorizados) - 18):]
      ELSE dispositivos_autorizados END
   WHERE id = NEW.mesa_id AND restaurant_id = NEW.restaurant_id AND estado IN ('libre', 'ocupada', 'cuenta');
  RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION public._qr_pago_ocupa_mesa() FROM PUBLIC, anon, authenticated;

-- OLD.espera_pago_qr sigue en true aquí: el disparador que libera la espera solo cambia NEW (antes de guardar).
DROP TRIGGER IF EXISTS orders_qr_pago_ocupa_mesa ON public.orders;
CREATE TRIGGER orders_qr_pago_ocupa_mesa
  AFTER UPDATE OF paid_at ON public.orders
  FOR EACH ROW WHEN (OLD.espera_pago_qr AND OLD.paid_at IS NULL AND NEW.paid_at IS NOT NULL AND NEW.mesa_id IS NOT NULL)
  EXECUTE FUNCTION public._qr_pago_ocupa_mesa();

NOTIFY pgrst, 'reload schema';
