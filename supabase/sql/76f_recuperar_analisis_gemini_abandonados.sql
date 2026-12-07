-- =====================================================
-- PATITAS ESPOCH
-- 76f_recuperar_analisis_gemini_abandonados.sql
--
-- Recuperacion automatica de analisis interrumpidos.
-- Conserva los registros y las cuotas de Gemini.
-- No habilita la eliminacion de fichas.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';


-- =====================================================
-- 1. FUNCION DE RECUPERACION
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.recuperar_analisis_gemini_abandonados()

RETURNS integer

LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''

AS $function$

DECLARE

    v_recuperados integer;

BEGIN

    WITH abandonados AS (

        SELECT r.id_registro

        FROM public.registros_interoperabilidad r

        WHERE r.servicio = 'Gemini'

          AND r.operacion = 'identificar_fotografia'

          AND r.resultado = 'en_curso'

          AND r.fecha_registro <=
              statement_timestamp() - interval '10 minutes'

        ORDER BY r.fecha_registro, r.id_registro

        LIMIT 100

        FOR UPDATE SKIP LOCKED

    )

    UPDATE public.registros_interoperabilidad r

    SET resultado = 'error',

        detalle_error = 'tiempo_agotado'

    FROM abandonados a

    WHERE r.id_registro = a.id_registro

      AND r.resultado = 'en_curso';


    GET DIAGNOSTICS
        v_recuperados = ROW_COUNT;

    RETURN v_recuperados;

END;

$function$;


ALTER FUNCTION
    privado.recuperar_analisis_gemini_abandonados()
OWNER TO postgres;


REVOKE ALL
ON FUNCTION
    privado.recuperar_analisis_gemini_abandonados()
FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 2. PRUEBAS CON ROLLBACK INTERNO
-- =====================================================

DO $pruebas$

DECLARE

    v_log public.registros_interoperabilidad%ROWTYPE;

    v_recuperados integer;

    v_finalizacion boolean;

    v_completada boolean := false;

BEGIN

    -- Seleccionar un analisis historico compatible.

    SELECT r.*

    INTO v_log

    FROM public.registros_interoperabilidad r

    JOIN public.avistamientos v
        ON v.id_avistamiento = r.id_entidad

    WHERE r.servicio = 'Gemini'

      AND r.operacion = 'identificar_fotografia'

      AND r.entidad_afectada = 'avistamientos'

      AND r.usuario_relacionado = v.id_usuario

      AND r.resultado IN ('exito', 'error')

    ORDER BY r.fecha_registro

    LIMIT 1;


    IF v_log.id_registro IS NULL THEN

        RAISE EXCEPTION
            'No existe un analisis compatible para las pruebas.';

    END IF;


    BEGIN

        -- =============================================
        -- PRUEBA 1: NO CERRAR ANALISIS RECIENTES
        -- =============================================

        UPDATE public.registros_interoperabilidad

        SET resultado = 'en_curso',

            detalle_error = NULL,

            fecha_registro = clock_timestamp()

        WHERE id_registro = v_log.id_registro;


        PERFORM
            privado.recuperar_analisis_gemini_abandonados();


        IF NOT EXISTS (

            SELECT 1

            FROM public.registros_interoperabilidad

            WHERE id_registro = v_log.id_registro

              AND resultado = 'en_curso'

        ) THEN

            RAISE EXCEPTION
                'FALLO: se cerro un analisis reciente.';

        END IF;


        -- =============================================
        -- PRUEBA 2: RECUPERAR ANALISIS ABANDONADO
        -- =============================================

        UPDATE public.registros_interoperabilidad

        SET fecha_registro =
            clock_timestamp() - interval '11 minutes'

        WHERE id_registro = v_log.id_registro;


        v_recuperados :=
            privado.recuperar_analisis_gemini_abandonados();


        IF v_recuperados < 1 THEN

            RAISE EXCEPTION
                'FALLO: no se recupero el analisis abandonado.';

        END IF;


        IF NOT EXISTS (

            SELECT 1

            FROM public.registros_interoperabilidad

            WHERE id_registro = v_log.id_registro

              AND resultado = 'error'

              AND detalle_error = 'tiempo_agotado'

        ) THEN

            RAISE EXCEPTION
                'FALLO: auditoria de recuperacion incorrecta.';

        END IF;


        -- =============================================
        -- PRUEBA 3: RECHAZAR RESPUESTA TARDIA
        -- =============================================

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_log.usuario_relacionado::text,
            true
        );

        PERFORM set_config(
            'request.jwt.claim.role',
            'service_role',
            true
        );

        PERFORM set_config(
            'request.jwt.claims',
            jsonb_build_object(
                'sub', v_log.usuario_relacionado,
                'role', 'service_role'
            )::text,
            true
        );


        EXECUTE 'SET LOCAL ROLE service_role';


        v_finalizacion :=
            public.finalizar_identificacion_fotografica(

                v_log.id_registro,

                v_log.usuario_relacionado,

                '[]'::jsonb,

                NULL::text

            );


        EXECUTE 'RESET ROLE';


        IF v_finalizacion IS DISTINCT FROM false THEN

            RAISE EXCEPTION
                'FALLO: se acepto una respuesta tardia.';

        END IF;


        -- =============================================
        -- PRUEBA 4: CONSERVAR EL ESTADO TERMINAL
        -- =============================================

        IF NOT EXISTS (

            SELECT 1

            FROM public.registros_interoperabilidad

            WHERE id_registro = v_log.id_registro

              AND resultado = 'error'

              AND detalle_error = 'tiempo_agotado'

        ) THEN

            RAISE EXCEPTION
                'FALLO: se modifico el estado terminal.';

        END IF;


        v_completada := true;


        -- Revertir todas las modificaciones de prueba.

        RAISE SQLSTATE 'P76F1'
            USING MESSAGE = 'Rollback intencional.';


    EXCEPTION

        WHEN SQLSTATE 'P76F1' THEN

            IF NOT v_completada THEN

                RAISE EXCEPTION
                    'Las pruebas no finalizaron.';

            END IF;

    END;


    -- =============================================
    -- PRUEBA 5: VERIFICAR ROLLBACK
    -- =============================================

    IF NOT EXISTS (

        SELECT 1

        FROM public.registros_interoperabilidad r

        WHERE r.id_registro = v_log.id_registro

          AND to_jsonb(r) = to_jsonb(v_log)

    ) THEN

        RAISE EXCEPTION
            'FALLO: el registro original no fue restaurado.';

    END IF;


    RAISE NOTICE
        'SQL 76f: cinco comprobaciones aprobadas.';

END;

$pruebas$;


-- =====================================================
-- 3. PROGRAMAR RECUPERACION AUTOMATICA
--
-- Ejecutar cada cinco minutos.
-- =====================================================

SELECT cron.schedule(

    'patitas-gemini-recuperar-abandonados',

    '*/5 * * * *',

    'SELECT privado.recuperar_analisis_gemini_abandonados();'

);


-- =====================================================
-- 4. MANTENER ELIMINACION DESHABILITADA
-- =====================================================

REVOKE ALL
ON FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)
FROM PUBLIC, anon, authenticated, service_role;


COMMIT;
