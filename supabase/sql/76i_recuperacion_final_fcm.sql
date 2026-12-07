-- =====================================================
-- PATITAS ESPOCH
-- 76i_recuperacion_final_fcm.sql
--
-- Recuperacion automatica de reclamaciones FCM.
-- Retiro de mecanismos antiguos.
-- Compatible con Edge Function FCM version 26.
-- No habilita la eliminacion de fichas.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';


-- =====================================================
-- 1. VALIDAR TRANSICION DE VERSION
-- =====================================================

DO $validacion$
BEGIN

    -- Version 26 desplegada el 7 de diciembre de 2026
    -- a las 16:18:05 UTC.
    --
    -- Margen de diez minutos para finalizar
    -- trabajadores de la version anterior.

    IF clock_timestamp() <
        '2026-12-07 16:18:05+00'::timestamptz
        + interval '10 minutes'
    THEN
        RAISE EXCEPTION
            'Todavia no finaliza el margen de transicion.';
    END IF;

    IF NOT has_function_privilege(
        'service_role',
        'public.reclamar_notificaciones_fcm_v2(uuid)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION
            'La nueva RPC de reclamaciones no esta disponible.';
    END IF;

    IF NOT has_function_privilege(
        'service_role',
        'public.finalizar_notificacion_fcm(uuid,uuid,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION
            'La nueva RPC de finalizacion no esta disponible.';
    END IF;

    -- No retirar accidentalmente permisos
    -- sobre otras columnas de notificaciones.

    IF has_table_privilege(
        'service_role',
        'public.notificaciones',
        'UPDATE'
    ) THEN
        RAISE EXCEPTION
            'Existe un permiso UPDATE de tabla completa. Revisar antes de continuar.';
    END IF;

END;
$validacion$;


-- =====================================================
-- 2. RECUPERACION AUTOMATICA DE FCM
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.recuperar_reclamaciones_fcm()

RETURNS integer

LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''

AS $function$

DECLARE

    v_notificacion public.notificaciones%ROWTYPE;

    v_intentos bigint;

    v_ultimo_reclamo timestamptz;

    v_estado_final text;

    v_recuperados integer := 0;

BEGIN

    -- Seleccionar exclusivamente notificaciones
    -- relacionadas con incidencias disponibles.

    FOR v_notificacion IN

        SELECT n.*

        FROM public.notificaciones n

        CROSS JOIN LATERAL (

            SELECT
                count(*) AS intentos,
                max(s.fecha_envio) AS ultimo_reclamo

            FROM public.sincronizaciones_incidencias s

            WHERE s.id_incidencia = n.id_incidencia
              AND s.servicio = 'fcm'
              AND s.estado = 'reclamado'
              AND s.datos_enviados->>'id_notificacion'
                  = n.id_notificacion::text

        ) r

        WHERE n.id_incidencia IS NOT NULL

          AND privado.notificacion_referencia_vigente(
              n.id_incidencia,
              n.id_avistamiento
          )

          AND (

              (
                  n.estado_envio = 'procesando'

                  AND (
                      r.ultimo_reclamo IS NULL

                      OR r.ultimo_reclamo <=
                          statement_timestamp()
                          - interval '10 minutes'
                  )
              )

              OR

              (
                  n.estado_envio IN ('error', 'pendiente')
                  AND r.intentos >= 3
              )

          )

        ORDER BY n.id_notificacion

        LIMIT 100

        FOR UPDATE OF n SKIP LOCKED

    LOOP

        -- Volver a consultar el historial despues
        -- de adquirir el bloqueo de la notificacion.

        SELECT
            count(*),
            max(s.fecha_envio)

        INTO
            v_intentos,
            v_ultimo_reclamo

        FROM public.sincronizaciones_incidencias s

        WHERE s.id_incidencia =
              v_notificacion.id_incidencia

          AND s.servicio = 'fcm'

          AND s.estado = 'reclamado'

          AND s.datos_enviados->>'id_notificacion'
              = v_notificacion.id_notificacion::text;


        v_estado_final := NULL;


        IF v_notificacion.estado_envio = 'procesando' THEN

            -- No existe una reclamacion verificable.
            -- Evitar reenvios de resultado desconocido.

            IF v_ultimo_reclamo IS NULL THEN

                v_estado_final := 'error_final';


            -- Conservar las reclamaciones vigentes.

            ELSIF v_ultimo_reclamo >
                clock_timestamp() - interval '10 minutes'
            THEN

                CONTINUE;


            -- El limite de intentos fue alcanzado.

            ELSIF v_intentos >= 3 THEN

                v_estado_final := 'error_final';


            -- Permitir que el despacho normal reclame
            -- nuevamente esta notificacion.

            ELSE

                v_estado_final := 'error';

            END IF;


        ELSIF v_notificacion.estado_envio
            IN ('error', 'pendiente')

            AND v_intentos >= 3

        THEN

            v_estado_final := 'error_final';

        END IF;


        IF v_estado_final IS NULL THEN

            CONTINUE;

        END IF;


        -- Conservar todos los registros historicos
        -- de reclamaciones y la fecha original.

        UPDATE public.notificaciones

        SET estado_envio = v_estado_final

        WHERE id_notificacion =
              v_notificacion.id_notificacion

          AND estado_envio =
              v_notificacion.estado_envio;


        IF FOUND THEN

            v_recuperados := v_recuperados + 1;

        END IF;

    END LOOP;


    RETURN v_recuperados;

END;
$function$;


ALTER FUNCTION
    privado.recuperar_reclamaciones_fcm()
OWNER TO postgres;


REVOKE ALL
ON FUNCTION
    privado.recuperar_reclamaciones_fcm()
FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 3. LISTADO DE INCIDENCIAS ELEGIBLES
--
-- Separar el listado de la recuperacion.
-- Esta funcion ya no modifica notificaciones.
-- =====================================================

CREATE OR REPLACE FUNCTION
    public.listar_incidencias_fcm_elegibles(

        p_limite integer DEFAULT 3,

        p_max_reintentos integer DEFAULT 3,

        p_segundos_expiracion_procesando integer
            DEFAULT 600

    )

RETURNS TABLE(id_incidencia uuid)

LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''

AS $function$

DECLARE

    v_limite integer :=
        least(
            greatest(coalesce(p_limite, 3), 1),
            10
        );

BEGIN

    -- Mantener los parametros sincronizados
    -- con las funciones del SQL 76h.

    IF coalesce(p_max_reintentos, 3) <> 3

       OR coalesce(
           p_segundos_expiracion_procesando,
           600
       ) <> 600

    THEN

        RAISE EXCEPTION
            'Configuracion de reclamaciones FCM invalida.'
            USING ERRCODE = '22023';

    END IF;


    RETURN QUERY

    SELECT n.id_incidencia

    FROM public.notificaciones n

    CROSS JOIN LATERAL (

        SELECT
            count(*) AS intentos,
            max(s.fecha_envio) AS ultimo_reclamo

        FROM public.sincronizaciones_incidencias s

        WHERE s.id_incidencia = n.id_incidencia
          AND s.servicio = 'fcm'
          AND s.estado = 'reclamado'
          AND s.datos_enviados->>'id_notificacion'
              = n.id_notificacion::text

    ) r

    WHERE n.id_incidencia IS NOT NULL

      AND privado.notificacion_referencia_vigente(
          n.id_incidencia,
          n.id_avistamiento
      )

      AND r.intentos < 3

      AND (

          n.estado_envio IN ('pendiente', 'error')

          OR (

              n.estado_envio = 'procesando'

              AND r.ultimo_reclamo <
                  statement_timestamp()
                  - interval '10 minutes'

          )

      )

    GROUP BY n.id_incidencia

    ORDER BY
        min(n.fecha_envio) ASC NULLS LAST,
        n.id_incidencia

    LIMIT v_limite;

END;
$function$;


ALTER FUNCTION
    public.listar_incidencias_fcm_elegibles(
        integer,
        integer,
        integer
    )
OWNER TO postgres;


REVOKE ALL
ON FUNCTION
    public.listar_incidencias_fcm_elegibles(
        integer,
        integer,
        integer
    )
FROM PUBLIC, anon, authenticated, service_role;


GRANT EXECUTE
ON FUNCTION
    public.listar_incidencias_fcm_elegibles(
        integer,
        integer,
        integer
    )
TO service_role;


-- =====================================================
-- 4. RETIRAR MECANISMOS ANTIGUOS
-- =====================================================

REVOKE ALL
ON FUNCTION
    public.reclamar_notificaciones_fcm_pendientes(
        uuid,
        integer,
        integer
    )
FROM PUBLIC, anon, authenticated, service_role;


REVOKE ALL
ON FUNCTION
    privado.reclamar_notificaciones_fcm_pendientes(
        uuid,
        integer,
        integer
    )
FROM PUBLIC, anon, authenticated, service_role;


REVOKE UPDATE (estado_envio)
ON TABLE public.notificaciones
FROM PUBLIC, anon, authenticated, service_role;


-- Verificar que no existan permisos efectivos
-- heredados de otros roles.

DO $permisos$
BEGIN

    IF has_column_privilege(
        'service_role',
        'public.notificaciones',
        'estado_envio',
        'UPDATE'
    ) THEN

        RAISE EXCEPTION
            'No se pudo retirar la actualizacion directa FCM.';

    END IF;


    IF has_function_privilege(
        'service_role',
        'public.reclamar_notificaciones_fcm_pendientes(uuid,integer,integer)',
        'EXECUTE'
    ) OR has_function_privilege(
        'service_role',
        'privado.reclamar_notificaciones_fcm_pendientes(uuid,integer,integer)',
        'EXECUTE'
    ) THEN

        RAISE EXCEPTION
            'La reclamacion antigua sigue disponible.';

    END IF;

END;
$permisos$;


-- =====================================================
-- 5. PRUEBAS INTERNAS REVERSIBLES
-- =====================================================

DO $pruebas$

DECLARE

    v_original public.notificaciones%ROWTYPE;

    v_reclamos jsonb;

    v_reclamo uuid;

    v_reclamos_prueba uuid[] := ARRAY[]::uuid[];

    v_historial_original jsonb;

    v_historial_actual jsonb;

    v_completada boolean := false;

    v_intento integer;

    v_estado_esperado text;

BEGIN

    SELECT n.*

    INTO v_original

    FROM public.notificaciones n

    WHERE n.id_incidencia IS NOT NULL

      AND n.estado_envio IN (
          'enviado',
          'sin_dispositivo'
      )

      AND privado.notificacion_referencia_vigente(
          n.id_incidencia,
          n.id_avistamiento
      )

    ORDER BY n.id_notificacion

    LIMIT 1

    FOR UPDATE OF n;


    IF v_original.id_notificacion IS NULL THEN

        RAISE EXCEPTION
            'No existe una notificacion compatible.';

    END IF;


    -- Guardar el historial original completo.

    SELECT coalesce(
        jsonb_agg(
            to_jsonb(s)
            ORDER BY s.id_sincronizacion
        ),
        '[]'::jsonb
    )

    INTO v_historial_original

    FROM public.sincronizaciones_incidencias s

    WHERE s.id_incidencia =
          v_original.id_incidencia

      AND s.servicio = 'fcm'

      AND s.estado = 'reclamado'

      AND s.datos_enviados->>'id_notificacion'
          = v_original.id_notificacion::text;


    BEGIN

        -- Aislar temporalmente el historial original.
        -- Se restaura al finalizar la subtransaccion.

        UPDATE public.sincronizaciones_incidencias

        SET datos_enviados = jsonb_set(

            datos_enviados,

            '{id_notificacion}',

            to_jsonb(gen_random_uuid()::text)

        )

        WHERE id_incidencia =
              v_original.id_incidencia

          AND servicio = 'fcm'

          AND estado = 'reclamado'

          AND datos_enviados->>'id_notificacion'
              = v_original.id_notificacion::text;


        -- =============================================
        -- PRUEBA 1: RECLAMACION HUERFANA
        -- =============================================

        UPDATE public.notificaciones

        SET estado_envio = 'procesando'

        WHERE id_notificacion =
              v_original.id_notificacion;


        PERFORM
            privado.recuperar_reclamaciones_fcm();


        IF NOT EXISTS (

            SELECT 1

            FROM public.notificaciones

            WHERE id_notificacion =
                  v_original.id_notificacion

              AND estado_envio = 'error_final'

        ) THEN

            RAISE EXCEPTION
                'FALLO: reclamacion huerfana no recuperada.';

        END IF;


        -- Preparar tres intentos simulados.

        UPDATE public.notificaciones

        SET estado_envio = 'pendiente'

        WHERE id_notificacion =
              v_original.id_notificacion;


        FOR v_intento IN 1..3 LOOP

            EXECUTE 'SET LOCAL ROLE service_role';


            v_reclamos :=
                public.reclamar_notificaciones_fcm_v2(
                    v_original.id_incidencia
                );


            SELECT (x->>'id_reclamo')::uuid

            INTO v_reclamo

            FROM jsonb_array_elements(v_reclamos) x

            WHERE x->>'id_notificacion'
                = v_original.id_notificacion::text;


            IF v_reclamo IS NULL THEN

                RAISE EXCEPTION
                    'FALLO: no se creo el intento %.',
                    v_intento;

            END IF;


            EXECUTE 'RESET ROLE';


            v_reclamos_prueba :=
                array_append(
                    v_reclamos_prueba,
                    v_reclamo
                );


            -- =========================================
            -- PRUEBA 2: CONSERVAR RECLAMACION VIGENTE
            -- =========================================

            PERFORM
                privado.recuperar_reclamaciones_fcm();


            IF NOT public.reclamo_fcm_vigente(

                v_original.id_incidencia,

                v_original.id_notificacion,

                v_reclamo

            ) THEN

                RAISE EXCEPTION
                    'FALLO: reclamacion vigente recuperada.';

            END IF;


            -- Simular vencimiento de diez minutos.

            UPDATE public.sincronizaciones_incidencias

            SET fecha_envio =
                clock_timestamp() - interval '11 minutes'

            WHERE id_sincronizacion = v_reclamo;


            PERFORM
                privado.recuperar_reclamaciones_fcm();


            -- =========================================
            -- PRUEBA 3: RECUPERAR Y PERMITIR REINTENTO
            --
            -- PRUEBA 4: CERRAR AL TERCER INTENTO
            -- =========================================

            v_estado_esperado :=

                CASE

                    WHEN v_intento = 3
                        THEN 'error_final'

                    ELSE 'error'

                END;


            IF NOT EXISTS (

                SELECT 1

                FROM public.notificaciones

                WHERE id_notificacion =
                      v_original.id_notificacion

                  AND estado_envio =
                      v_estado_esperado

            ) THEN

                RAISE EXCEPTION
                    'FALLO: estado incorrecto en intento %.',
                    v_intento;

            END IF;


            -- =========================================
            -- PRUEBA 5: RECHAZAR FINALIZACION TARDIA
            -- =========================================

            EXECUTE 'SET LOCAL ROLE service_role';


            IF public.finalizar_notificacion_fcm(

                v_original.id_notificacion,

                v_reclamo,

                'enviado'

            ) IS DISTINCT FROM false THEN

                RAISE EXCEPTION
                    'FALLO: finalizacion tardia aceptada.';

            END IF;


            EXECUTE 'RESET ROLE';

        END LOOP;


        -- =============================================
        -- PRUEBA 6: NO PERMITIR CUARTO INTENTO
        -- =============================================

        EXECUTE 'SET LOCAL ROLE service_role';


        v_reclamos :=
            public.reclamar_notificaciones_fcm_v2(
                v_original.id_incidencia
            );


        IF EXISTS (

            SELECT 1

            FROM jsonb_array_elements(v_reclamos) x

            WHERE x->>'id_notificacion'
                = v_original.id_notificacion::text

        ) THEN

            RAISE EXCEPTION
                'FALLO: se permitio un cuarto intento.';

        END IF;


        EXECUTE 'RESET ROLE';


        PERFORM
            privado.recuperar_reclamaciones_fcm();


        IF NOT EXISTS (

            SELECT 1

            FROM public.notificaciones

            WHERE id_notificacion =
                  v_original.id_notificacion

              AND estado_envio = 'error_final'

        ) THEN

            RAISE EXCEPTION
                'FALLO: estado terminal modificado.';

        END IF;


        v_completada := true;


        RAISE SQLSTATE 'P76I1'
            USING MESSAGE = 'Rollback intencional.';


    EXCEPTION

        WHEN SQLSTATE 'P76I1' THEN

            IF NOT v_completada THEN

                RAISE EXCEPTION
                    'Las pruebas no finalizaron.';

            END IF;

    END;


    -- =============================================
    -- PRUEBA 7: CONSERVACION DE NOTIFICACION
    -- =============================================

    IF NOT EXISTS (

        SELECT 1

        FROM public.notificaciones n

        WHERE n.id_notificacion =
              v_original.id_notificacion

          AND to_jsonb(n) = to_jsonb(v_original)

    ) THEN

        RAISE EXCEPTION
            'FALLO: notificacion original alterada.';

    END IF;


    -- =============================================
    -- PRUEBA 8: CONSERVACION DEL HISTORIAL
    -- =============================================

    SELECT coalesce(

        jsonb_agg(
            to_jsonb(s)
            ORDER BY s.id_sincronizacion
        ),

        '[]'::jsonb

    )

    INTO v_historial_actual

    FROM public.sincronizaciones_incidencias s

    WHERE s.id_incidencia =
          v_original.id_incidencia

      AND s.servicio = 'fcm'

      AND s.estado = 'reclamado'

      AND s.datos_enviados->>'id_notificacion'
          = v_original.id_notificacion::text;


    IF v_historial_actual
        IS DISTINCT FROM v_historial_original

        OR EXISTS (

            SELECT 1

            FROM public.sincronizaciones_incidencias

            WHERE id_sincronizacion =
                  ANY(v_reclamos_prueba)

        )

    THEN

        RAISE EXCEPTION
            'FALLO: historial original alterado.';

    END IF;


    PERFORM set_config(

        'patitas.resultado_76i',

        '8/8 APROBADAS',

        true

    );

END;
$pruebas$;


-- =====================================================
-- 6. PROGRAMAR RECUPERACION AUTOMATICA
-- =====================================================

SELECT cron.schedule(

    'patitas-fcm-recuperar-abandonados',

    '*/5 * * * *',

    'SELECT privado.recuperar_reclamaciones_fcm();'

);


-- =====================================================
-- 7. MANTENER ELIMINACION DESHABILITADA
-- =====================================================

REVOKE ALL

ON FUNCTION
    public.eliminar_ficha_animal(uuid,text,text)

FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 8. RESULTADOS
-- =====================================================

SELECT

    current_setting('patitas.resultado_76i')
        AS pruebas,

    'INSTALACION COMPLETADA'
        AS resultado,

    has_column_privilege(
        'service_role',
        'public.notificaciones',
        'estado_envio',
        'UPDATE'
    ) AS escritura_directa,

    has_function_privilege(
        'authenticated',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    ) AS eliminacion_habilitada;


COMMIT;