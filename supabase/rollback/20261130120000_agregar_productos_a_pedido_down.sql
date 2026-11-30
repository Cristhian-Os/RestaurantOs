-- Reversa de 20261130120000_agregar_productos_a_pedido: borra solo la función nueva. No toca pedidos ni otras funciones.
DROP FUNCTION IF EXISTS public.editar_y_agregar_items_pedido(uuid, jsonb, jsonb);
