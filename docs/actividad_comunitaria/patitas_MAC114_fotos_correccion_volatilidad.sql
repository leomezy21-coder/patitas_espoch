-- MAC-11.4.5: permitir el bloqueo SELECT FOR SHARE de exigir_rol_animal.
-- No modifica datos, permisos ni politicas RLS.
BEGIN;
ALTER FUNCTION public.patitas_fotos_mis_avistamientos(uuid[]) VOLATILE;
NOTIFY pgrst, 'reload schema';
COMMIT;
