-- =====================================================
-- PATITAS ESPOCH
-- 76g_recuperar_avisos_telegram_abandonados.sql
--
-- Recuperacion de reclamaciones abandonadas.
-- No reenvia mensajes.
-- Conserva los registros de auditoria.
-- No habilita la eliminacion de fichas.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';


-- =====================================================
-- 1. FUNCION DE RECUPERACION
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.recuperar_avisos_telegram_abandonados()

RETURNS integer

LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''

AS $function$

DECLARE

    v_recuperados integer;

BEGIN

    WITH abandonados AS (

        SELECT s.id_sincronizacion

        FROM public.sincronizaciones_incidencias s

        WHERE s.servicio = 'telegram'

          AND s.estado = 'reclamado'

          AND s.datos_enviados->>'operacion'
              = 'aviso_prueba_i04'

          AND s.fecha_envio <=
              statement_timestamp() - interval '15 minutes'

        ORDER BY
            s.fecha_envio,
            s.id_sincronizacion

        LIMIT 100

        FOR UPDATE SKIP LOCKED

    )

    UPDATE public.sincronizaciones_incidencias s

    SET estado = 'error',

        respuesta = 'telegram_resultado_desconocido',

        fecha_envio = clock_timestamp()

    FROM abandonados a

    WHERE s.id_sincronizacion = a.id_sincronizacion

      AND s.estado = 'reclamado';


    GET DIAGNOSTICS
        v_recuperados = ROW_COUNT;

    RETURN v_recuperados;

END;

$function$;


ALTER FUNCTION
    privado.recuperar_avisos_telegram_abandonados()
OWNER TO postgres;


REVOKE ALL
ON FUNCTION
    privado.recuperar_avisos_telegram_abandonados()
FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 2. PRUEBAS INTERNAS REVERSIBLES
-- =====================================================

DO $pruebas$

DECLARE

    v_registro public.sincronizaciones_incidencias%ROWTYPE;

    v_recuperados integer;

    v_finalizacion boolean;

    v_completada boolean := false;

BEGIN

    -- Seleccionar un aviso historico compatible.

    SELECT s.*

    INTO v_registro

    FROM public.sincronizaciones_incidencias s

    JOIN public.incidencias i
        ON i.id_incidencia = s.id_incidencia

    WHERE s.servicio = 'telegram'

      AND s.datos_enviados->>'operacion'
          = 'aviso_prueba_i04'

      AND s.estado IN ('enviado', 'error')

      AND privado.notificacion_referencia_vigente(
          i.id_incidencia,
          i.id_avistamiento
      )

    ORDER BY s.fecha_envio, s.id_sincronizacion

    LIMIT 1

    FOR UPDATE OF s;


    IF v_registro.id_sincronizacion IS NULL THEN

        RAISE EXCEPTION
            'No existe un aviso Telegram compatible.';

    END IF;


    BEGIN

        -- =============================================
        -- PRUEBA 1: CONSERVAR AVISO RECIENTE
        -- =============================================

        UPDATE public.sincronizaciones_incidencias

        SET estado = 'reclamado',

            respuesta = NULL,

            fecha_envio = clock_timestamp()

        WHERE id_sincronizacion =
              v_registro.id_sincronizacion;


        PERFORM
            privado.recuperar_avisos_telegram_abandonados();


        IF NOT EXISTS (

            SELECT 1

            FROM public.sincronizaciones_incidencias

            WHERE id_sincronizacion =
                  v_registro.id_sincronizacion

              AND estado = 'reclamado'

        ) THEN

            RAISE EXCEPTION
                'FALLO: se recupero un aviso reciente.';

        END IF;


        -- =============================================
        -- PRUEBA 2: RECUPERAR AVISO ABANDONADO
        -- =============================================

        UPDATE public.sincronizaciones_incidencias

        SET fecha_envio =
            clock_timestamp() - interval '16 minutes'

        WHERE id_sincronizacion =
              v_registro.id_sincronizacion;


        v_recuperados :=
            privado.recuperar_avisos_telegram_abandonados();


        IF v_recuperados < 1 THEN

            RAISE EXCEPTION
                'FALLO: no se recupero el aviso abandonado.';

        END IF;


        IF NOT EXISTS (

            SELECT 1

            FROM public.sincronizaciones_incidencias

            WHERE id_sincronizacion =
                  v_registro.id_sincronizacion

              AND estado = 'error'

              AND respuesta =
                  'telegram_resultado_desconocido'

        ) THEN

            RAISE EXCEPTION
                'FALLO: auditoria incorrecta.';

        END IF;


        -- =============================================
        -- PRUEBA 3: RECHAZAR FINALIZACION TARDIA
        -- =============================================

        EXECUTE 'SET LOCAL ROLE service_role';


        v_finalizacion :=
            public.finalizar_aviso_telegram_piloto(

                v_registro.id_sincronizacion,

                999999999::bigint,

                NULL::text

            );


        EXECUTE 'RESET ROLE';


        IF v_finalizacion IS DISTINCT FROM false THEN

            RAISE EXCEPTION
                'FALLO: se acepto una finalizacion tardia.';

        END IF;


        -- =============================================
        -- PRUEBA 4: RECHAZAR DISPONIBILIDAD DEL AVISO
        -- =============================================

        IF public.aviso_telegram_disponible(

            v_registro.id_sincronizacion,

            v_registro.id_incidencia

        ) IS DISTINCT FROM false THEN

            RAISE EXCEPTION
                'FALLO: el aviso recuperado sigue disponible.';

        END IF;


        -- =============================================
        -- PRUEBA 5: CONSERVAR ESTADO TERMINAL
        -- =============================================

        PERFORM
            privado.recuperar_avisos_telegram_abandonados();


        IF NOT EXISTS (

            SELECT 1

            FROM public.sincronizaciones_incidencias

            WHERE id_sincronizacion =
                  v_registro.id_sincronizacion

              AND estado = 'error'

              AND respuesta =
                  'telegram_resultado_desconocido'

        ) THEN

            RAISE EXCEPTION
                'FALLO: se altero el estado terminal.';

        END IF;


        v_completada := true;


        -- Revertir las modificaciones de prueba.

        RAISE SQLSTATE 'P76G1'
            USING MESSAGE = 'Rollback intencional.';


    EXCEPTION

        WHEN SQLSTATE 'P76G1' THEN

            IF NOT v_completada THEN

                RAISE EXCEPTION
                    'Las pruebas no finalizaron.';

            END IF;

    END;


    -- =============================================
    -- PRUEBA 6: CONSERVAR REGISTRO ORIGINAL
    -- =============================================

    IF NOT EXISTS (

        SELECT 1

        FROM public.sincronizaciones_incidencias s

        WHERE s.id_sincronizacion =
              v_registro.id_sincronizacion

          AND to_jsonb(s) = to_jsonb(v_registro)

    ) THEN

        RAISE EXCEPTION
            'FALLO: no se restauro el registro original.';

    END IF;


    RAISE NOTICE
        'SQL 76g: seis comprobaciones aprobadas.';

END;

$pruebas$;


-- =====================================================
-- 3. PROGRAMAR RECUPERACION AUTOMATICA
-- =====================================================

SELECT cron.schedule(

    'patitas-telegram-recuperar-abandonados',

    '*/5 * * * *',

    'SELECT privado.recuperar_avisos_telegram_abandonados();'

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