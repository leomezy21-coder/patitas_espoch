-- PATITAS ESPOCH
-- 121: Restaurar permiso requerido por la RPC de zona habitual.

BEGIN;

GRANT EXECUTE ON FUNCTION
    privado.asignar_zona_habitual_rf11(uuid, uuid, uuid)
TO authenticated;

DO $$
BEGIN
    IF NOT has_function_privilege(
        'authenticated',
        'privado.asignar_zona_habitual_rf11(uuid,uuid,uuid)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'Falta permiso para authenticated';
    END IF;

    IF has_function_privilege(
        'anon',
        'privado.asignar_zona_habitual_rf11(uuid,uuid,uuid)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION 'Permiso anonimo inesperado';
    END IF;
END;
$$;

COMMIT;