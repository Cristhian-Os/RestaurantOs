-- Mesa con QR SIN aprobación del mesero: el comensal escanea, pide, y el pedido queda creado de inmediato
-- esperando el pago en Caja (orders.espera_pago_qr = true); NO pasa a cocina hasta que Caja lo cobre.
--  * Mantiene lo que ya protegía la mesa: el código de 4 dígitos en mesas abiertas (_mesa_acceso) y el nombre obligatorio.
--  * Reutiliza create_public_order_idem (precios del servidor, stock, horario, idempotencia, retención hasta el pago).
--  * Tope anti-abuso: máximo 5 pedidos de esa mesa esperando pago en 30 minutos.
--  * Función NUEVA con nombre único: no toca ninguna firma existente (cero sobrecargas).
-- mesa_pedir_publico_idem / mesa_pedido_aceptar siguen existiendo (por si hay solicitudes viejas o páginas viejas en celulares).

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

  -- Un reintento con el mismo código de envío devuelve el mismo pedido (no cuenta para el tope).
  IF p_idempotency_key IS NULL OR NOT EXISTS (SELECT 1 FROM public.orders WHERE restaurant_id = p_restaurant AND idempotency_key = p_idempotency_key) THEN
    IF (SELECT count(*) FROM public.orders WHERE restaurant_id = p_restaurant AND mesa_id = m.id AND espera_pago_qr AND created_at > now() - interval '30 minutes') >= 5 THEN
      RAISE EXCEPTION 'Esta mesa ya tiene varios pedidos esperando pago. Págalos en caja o llama a un mesero.';
    END IF;
  END IF;

  v_id := public.create_public_order_idem(p_restaurant, m.numero, v_nombre, 'Pedido por QR · Mesa ' || m.numero, p_items, p_idempotency_key);
  UPDATE public.orders SET mesa_id = m.id WHERE id = v_id AND restaurant_id = p_restaurant AND mesa_id IS NULL;
  RETURN jsonb_build_object('ok', true, 'order_id', v_id);
END $$;

REVOKE ALL ON FUNCTION public.mesa_pedir_directo(uuid, integer, uuid, text, jsonb, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mesa_pedir_directo(uuid, integer, uuid, text, jsonb, text, uuid) TO anon, authenticated, service_role;
NOTIFY pgrst, 'reload schema';
