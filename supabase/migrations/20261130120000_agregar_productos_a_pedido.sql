-- Agregar productos nuevos a un pedido ya creado (Caja / mesero), al editarlo.
-- Función NUEVA: no modifica editar_items_pedido ni crear_orden_completa (camino del dinero intacto).
-- Hace en UNA sola transacción: (1) aplica los cambios a las líneas existentes con editar_items_pedido,
-- (2) agrega las líneas nuevas con el mismo cálculo de precio de crear_orden_completa (_precio_plato:
--     horario de menús, tamaños, toppings, opciones), reserva inventario y escribe detalles_pedidos
--     (el trigger descontar_ingredientes descuenta el stock igual que en un pedido normal).
-- Reglas: solo admin/cashier/waiter del mismo restaurante; pedido en pending/ready y SIN pagar
-- (si ya está pagado el total no puede cambiar: se cancela y se crea otro). Si estaba "ready" vuelve a "pending"
-- para que cocina vea lo nuevo.
-- Reversa: supabase/rollback/20261130120000_agregar_productos_a_pedido_down.sql

CREATE OR REPLACE FUNCTION public.editar_y_agregar_items_pedido(p_order_id uuid, p_items jsonb, p_nuevos jsonb)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_role      TEXT := public.get_user_role();
  v_rid       UUID := public.current_restaurant_id();
  v_order     public.orders%ROWTYPE;
  v_base      JSONB := '[]'::jsonb;
  v_total     NUMERIC := 0;
  v_new       JSONB := '[]'::jsonb;
  v_item      JSONB;
  v_qty       INTEGER;
  v_dish      public.dishes%ROWTYPE;
  v_pp        JSONB;
  v_unit      NUMERIC;
  v_reservas  JSONB := '{}'::jsonb;
  v_comensal  TEXT;
BEGIN
  IF v_role IS NULL OR v_role NOT IN ('admin','cashier','waiter') THEN
    RAISE EXCEPTION 'No autorizado para editar pedidos';
  END IF;
  IF v_rid IS NULL THEN RAISE EXCEPTION 'No se pudo determinar el restaurante'; END IF;

  IF p_nuevos IS NULL OR jsonb_typeof(p_nuevos) <> 'array' OR jsonb_array_length(p_nuevos) = 0 THEN
    RAISE EXCEPTION 'No hay productos nuevos para agregar';
  END IF;
  IF jsonb_array_length(p_nuevos) > 50 THEN RAISE EXCEPTION 'Demasiados productos nuevos a la vez'; END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' THEN p_items := '[]'::jsonb; END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id AND restaurant_id = v_rid FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Pedido no encontrado'; END IF;
  IF v_order.status NOT IN ('pending','ready') THEN
    RAISE EXCEPTION 'Este pedido ya no se puede editar (estado: %)', v_order.status;
  END IF;
  IF v_order.paid_at IS NOT NULL THEN
    RAISE EXCEPTION 'Este pedido ya fue pagado: no se pueden agregar productos. Crea un pedido nuevo para lo que falta.';
  END IF;

  -- (1) Cambios a las líneas que ya existían (misma validación y precios que siempre)
  IF jsonb_array_length(p_items) > 0 THEN
    PERFORM public.editar_items_pedido(p_order_id, p_items);
    SELECT * INTO v_order FROM public.orders WHERE id = p_order_id;
    v_base  := CASE WHEN jsonb_typeof(v_order.items) = 'array' THEN v_order.items ELSE '[]'::jsonb END;
    v_total := v_order.total;
  END IF;
  -- (si p_items viene vacío: el usuario quitó todas las líneas viejas y solo quedan las nuevas)

  -- (2) Líneas nuevas: mismo cálculo que crear_orden_completa
  FOR v_item IN SELECT * FROM jsonb_array_elements(p_nuevos) LOOP
    v_qty := coalesce((v_item->>'quantity')::INTEGER, 1);
    IF v_qty < 1 OR v_qty > 50 THEN RAISE EXCEPTION 'cantidad inválida'; END IF;

    SELECT * INTO v_dish FROM public.dishes
      WHERE id = (v_item->>'id')::uuid AND restaurant_id = v_rid
        AND available = true AND availability_status <> 'discontinued';
    IF NOT FOUND THEN RAISE EXCEPTION 'plato no disponible: %', v_item->>'id'; END IF;

    v_pp := public._precio_plato(v_dish, v_item->>'size', v_item->'toppings', v_item->'sel');
    IF COALESCE((v_pp->>'tamano_invalido')::boolean, false) THEN
      RAISE EXCEPTION 'tamaño inválido para %: %', v_dish.name, NULLIF(v_item->>'size', '');
    END IF;
    v_unit := (v_pp->>'unit')::numeric;

    v_reservas := public.reservar_stock_receta(v_dish.id, v_qty, v_reservas, v_pp->>'size');

    v_total    := v_total + v_unit * v_qty;
    v_comensal := NULLIF(left(btrim(coalesce(v_item->>'comensal', '')), 60), '');
    v_new := v_new || (jsonb_build_object(
      'id', v_dish.id, 'name', v_dish.name, 'price', v_unit,
      'quantity', v_qty, 'notes', NULLIF(left(trim(coalesce(v_item->>'notes', '')), 400), ''),
      'size', v_pp->>'size', 'toppings', v_pp->'toppings',
      'sel', CASE WHEN jsonb_typeof(v_item->'sel') = 'object' AND length((v_item->'sel')::text) <= 4000 THEN v_item->'sel' END
    ) || CASE WHEN v_comensal IS NOT NULL THEN jsonb_build_object('comensal', v_comensal) ELSE '{}'::jsonb END
      || CASE WHEN v_pp->>'menu_nombre' IS NOT NULL THEN jsonb_build_object('menu', v_pp->>'menu_nombre', 'menu_id', v_pp->>'menu_id') ELSE '{}'::jsonb END);
  END LOOP;

  FOR v_item IN SELECT * FROM jsonb_array_elements(v_new) LOOP
    INSERT INTO public.detalles_pedidos (order_id, dish_id, cantidad, precio_unit, notes, restaurant_id, opciones_consumo, tamano)
    VALUES (p_order_id, (v_item->>'id')::UUID, (v_item->>'quantity')::INTEGER, (v_item->>'price')::NUMERIC, v_item->>'notes', v_rid,
      public._consumo_opciones((v_item->>'id')::UUID, v_rid, v_item->'sel'), NULLIF(v_item->>'size', ''));
  END LOOP;

  UPDATE public.orders
     SET items = v_base || v_new, total = v_total,
         status = CASE WHEN status = 'ready' THEN 'pending' ELSE status END,
         updated_at = now()
   WHERE id = p_order_id;

  RETURN json_build_object('order_id', p_order_id, 'total', v_total, 'items', v_base || v_new);
END;
$function$;

REVOKE ALL ON FUNCTION public.editar_y_agregar_items_pedido(uuid, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.editar_y_agregar_items_pedido(uuid, jsonb, jsonb) TO authenticated;
