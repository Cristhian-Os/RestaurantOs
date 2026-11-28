-- VOLVER ATRÁS de 20261128150000_mesa_qr_pedido_directo.sql
-- La migración solo agrega una función nueva; no cambia ni borra nada existente. NO es una migración.
-- Si hay que deshacer: publicar de nuevo la página anterior y luego ejecutar:
DROP FUNCTION IF EXISTS public.mesa_pedir_directo(uuid, integer, uuid, text, jsonb, text, uuid);
NOTIFY pgrst, 'reload schema';
