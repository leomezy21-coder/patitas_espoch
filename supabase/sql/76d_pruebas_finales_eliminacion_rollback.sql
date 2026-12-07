-- =====================================================
-- PATITAS ESPOCH
-- 76d_pruebas_finales_eliminacion_rollback.sql
-- Pruebas finales de consultas y candidatos Gemini.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $prueba$

DECLARE

    v_animal uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

    v_admin uuid;
    v_incidencia uuid;
    v_avistamiento uuid;
    v_propietario uuid;

    v_resultado jsonb;
    v_candidatos text := 'OMITIDO';

    v_completada boolean := false;

BEGIN

    -- 1. Obtener administrador activo.

    SELECT id_usuario INTO v_admin
    FROM public.perfiles_usuario
    WHERE id_rol = 3
      AND activo IS TRUE
    LIMIT 1;

    IF v_admin IS NULL THEN
        RAISE EXCEPTION
            'No existe un administrador activo.';
    END IF;


    -- 2. Obtener incidencia resuelta de Copito.

    SELECT id_incidencia INTO v_incidencia
    FROM public.incidencias
    WHERE id_animal = v_animal
      AND estado = 'resuelta'
    LIMIT 1;

    IF v_incidencia IS NULL THEN
        RAISE EXCEPTION
            'No existe una incidencia compatible.';
    END IF;


    -- 3. Simular identidad del administrador.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claim.role',
        'authenticated',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        true
    );


    -- 4. Verificar consulta antes de eliminar.

    EXECUTE 'SET LOCAL ROLE authenticated';

    v_resultado :=
        public.obtener_detalle_incidencia(v_incidencia);

    IF v_resultado->>'id_incidencia'
        IS DISTINCT FROM v_incidencia::text THEN

        RAISE EXCEPTION
            'No se pudo consultar la incidencia original.';

    END IF;

    EXECUTE 'RESET ROLE';


    -- 5. Buscar un analisis vigente de otro animal
    -- donde Copito aparezca como candidato.

    SELECT
        v.id_avistamiento,
        v.id_usuario

    INTO
        v_avistamiento,
        v_propietario

    FROM public.coincidencias_fotograficas c

    JOIN public.avistamientos v
        ON v.id_avistamiento = c.id_avistamiento

    JOIN public.perfiles_usuario p
        ON p.id_usuario = v.id_usuario

    JOIN LATERAL (

        SELECT r.fecha_registro

        FROM public.registros_interoperabilidad r

        WHERE r.servicio = 'Gemini'
          AND r.operacion = 'identificar_fotografia'
          AND r.id_entidad = v.id_avistamiento

        ORDER BY r.fecha_registro DESC, r.id_registro

        LIMIT 1

    ) ultimo ON ultimo.fecha_registro = c.fecha_analisis

    WHERE c.id_animal_candidato = v_animal
      AND v.id_animal <> v_animal
      AND p.activo IS TRUE
      AND p.id_rol IN (1, 2, 3)

    LIMIT 1;


    -- 6. Verificar que Copito aparece como candidato
    -- antes de su eliminacion.

    IF v_avistamiento IS NOT NULL THEN

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_propietario::text,
            true
        );

        PERFORM set_config(
            'request.jwt.claims',
            jsonb_build_object(
                'sub', v_propietario,
                'role', 'authenticated'
            )::text,
            true
        );

        EXECUTE 'SET LOCAL ROLE authenticated';

        v_resultado :=
            public.consultar_identificacion_fotografica(
                v_avistamiento
            );

        IF NOT EXISTS (
            SELECT 1
            FROM jsonb_array_elements(
                v_resultado->'candidatos'
            ) x
            WHERE x->>'id_animal' = v_animal::text
        ) THEN

            RAISE EXCEPTION
                'Copito no aparece en el analisis original.';

        END IF;

        EXECUTE 'RESET ROLE';

    END IF;


    -- 7. Recuperar identidad del administrador.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        true
    );


    -- 8. Subtransaccion reversible.

    BEGIN

        v_resultado := public.eliminar_ficha_animal(
            v_animal,
            'Prueba final SQL 76d - rollback',
            'ELIMINAR'
        );

        IF v_resultado->>'eliminado'
            IS DISTINCT FROM 'true' THEN

            RAISE EXCEPTION
                'No se completo la eliminacion temporal.';

        END IF;


        -- 9. Comprobar bloqueo del detalle de incidencia.

        EXECUTE 'SET LOCAL ROLE authenticated';

        BEGIN

            PERFORM public.obtener_detalle_incidencia(
                v_incidencia
            );

            RAISE EXCEPTION
                'FALLO: se pudo consultar la incidencia eliminada.';

        EXCEPTION

            WHEN insufficient_privilege THEN

                IF strpos(
                    SQLERRM,
                    'no esta disponible'
                ) = 0 THEN

                    RAISE;

                END IF;

        END;

        EXECUTE 'RESET ROLE';


        -- 10. Verificar que Copito desaparece
        -- de los candidatos de otros avistamientos.

        IF v_avistamiento IS NOT NULL THEN

            PERFORM set_config(
                'request.jwt.claim.sub',
                v_propietario::text,
                true
            );

            PERFORM set_config(
                'request.jwt.claims',
                jsonb_build_object(
                    'sub', v_propietario,
                    'role', 'authenticated'
                )::text,
                true
            );

            EXECUTE 'SET LOCAL ROLE authenticated';

            v_resultado :=
                public.consultar_identificacion_fotografica(
                    v_avistamiento
                );

            IF EXISTS (
                SELECT 1
                FROM jsonb_array_elements(
                    v_resultado->'candidatos'
                ) x
                WHERE x->>'id_animal' = v_animal::text
            ) THEN

                RAISE EXCEPTION
                    'FALLO: Gemini sigue mostrando al animal eliminado.';

            END IF;

            EXECUTE 'RESET ROLE';

            v_candidatos := 'APROBADO';

        END IF;


        v_completada := true;

        RAISE SQLSTATE 'P76D1'
            USING MESSAGE = 'Rollback intencional.';

    EXCEPTION

        WHEN SQLSTATE 'P76D1' THEN

            IF NOT v_completada THEN
                RAISE EXCEPTION
                    'Las pruebas no finalizaron.';
            END IF;

    END;


    -- 11. Verificar conservacion de Copito.

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND activo IS FALSE
          AND eliminado IS FALSE
          AND eliminado_por IS NULL
          AND fecha_eliminacion IS NULL
          AND motivo_eliminacion IS NULL
    ) THEN

        RAISE EXCEPTION
            'FALLO: Copito no recupero su estado original.';

    END IF;


    PERFORM set_config(
        'patitas.resultado_detalle',
        'APROBADO',
        true
    );

    PERFORM set_config(
        'patitas.resultado_candidatos',
        v_candidatos,
        true
    );

END;

$prueba$;


SELECT
    current_setting(
        'patitas.resultado_detalle'
    ) AS detalle_incidencia,

    current_setting(
        'patitas.resultado_candidatos'
    ) AS candidatos_gemini,

    'APROBADO' AS rollback;


ROLLBACK;