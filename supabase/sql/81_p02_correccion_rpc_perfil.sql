BEGIN;

ALTER FUNCTION public.obtener_estadisticas_perfil_seguras()
VOLATILE;

ALTER FUNCTION public.listar_mis_incidencias_seguras(integer,integer)
VOLATILE;

NOTIFY pgrst, 'reload schema';

COMMIT;
