-- VOLVER ATRÁS de 20261128160000_mesa_qr_ocupa_al_pagar.sql. NO es una migración.
-- 1) Quitar el disparador y su función.
DROP TRIGGER IF EXISTS orders_qr_pago_ocupa_mesa ON public.orders;
DROP FUNCTION IF EXISTS public._qr_pago_ocupa_mesa();
-- 2) mesa_pedir_directo como la dejó 20261128150000 (sin guardar el celular): volver a ejecutar esa migración.
--    (Si se quiere deshacer también ese paso: ver ROLLBACK_MESA_QR_PEDIDO_DIRECTO.sql)
-- 3) Por último la columna (ya nada la usa):
ALTER TABLE public.orders DROP COLUMN IF EXISTS dispositivo_qr;
NOTIFY pgrst, 'reload schema';
