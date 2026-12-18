BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

REVOKE EXECUTE ON FUNCTION
    public.actualizar_estado_incidencia(uuid, text, text)
FROM PUBLIC, anon;

REVOKE EXECUTE ON FUNCTION
    public.listar_incidencias(text, uuid, integer)
FROM PUBLIC, anon;

REVOKE EXECUTE ON FUNCTION
    public.obtener_detalle_incidencia(uuid)
FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION
    public.actualizar_estado_incidencia(uuid, text, text)
TO authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    public.listar_incidencias(text, uuid, integer)
TO authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    public.obtener_detalle_incidencia(uuid)
TO authenticated, service_role;

DO $$
DECLARE
    v_funcion regprocedure;
BEGIN
    FOREACH v_funcion IN ARRAY ARRAY[
        'public.actualizar_estado_incidencia(uuid,text,text)'::regprocedure,
        'public.listar_incidencias(text,uuid,integer)'::regprocedure,
        'public.obtener_detalle_incidencia(uuid)'::regprocedure
    ]
    LOOP
        IF has_function_privilege(
            'anon', v_funcion::oid, 'EXECUTE'
        ) THEN
            RAISE EXCEPTION
                'Permiso anonimo no retirado: %', v_funcion;
        END IF;

        IF NOT has_function_privilege(
            'authenticated', v_funcion::oid, 'EXECUTE'
        ) THEN
            RAISE EXCEPTION
                'Permiso autenticado perdido: %', v_funcion;
        END IF;

        IF NOT has_function_privilege(
            'service_role', v_funcion::oid, 'EXECUTE'
        ) THEN
            RAISE EXCEPTION
                'Permiso de servicio perdido: %', v_funcion;
        END IF;
    END LOOP;
END;
$$;

NOTIFY pgrst, 'reload schema';

COMMIT;