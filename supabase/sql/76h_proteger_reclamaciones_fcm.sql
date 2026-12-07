-- =====================================================
-- PATITAS ESPOCH
-- 76h_proteger_reclamaciones_fcm.sql
--
-- Control individual de reclamaciones FCM.
-- Compatible temporalmente con la version anterior.
-- No habilita la eliminacion de fichas.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';


-- =====================================================
-- 1. RECLAMAR NOTIFICACIONES CON IDENTIFICADOR
-- =====================================================

CREATE OR REPLACE FUNCTION
    public.reclamar_notificaciones_fcm_v2(
        p_id_incidencia uuid
    )

RETURNS jsonb

LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''

AS $function$

DECLARE

    v_notificacion public.notificaciones%ROWTYPE;

    v_intentos integer;

    v_ultimo_reclamo timestamptz;

    v_ahora timestamptz;

    v_id_reclamo uuid;

    v_resultado jsonb := '[]'::jsonb;

BEGIN

    IF p_id_incidencia IS NULL THEN

        RETURN '[]'::jsonb;

    END IF;


    -- Bloquear cada notificacion antes de calcular
    -- su cantidad de intentos y su vigencia.

    FOR v_notificacion IN

        SELECT n.*

        FROM public.notificaciones n

        WHERE n.id_incidencia = p_id_incidencia

          AND n.estado_envio IN (
              'pendiente',
              'error',
              'procesando'
          )

          AND privado.notificacion_referencia_vigente(
              n.id_incidencia,
              n.id_avistamiento
          )

        ORDER BY n.id_notificacion

        FOR UPDATE OF n SKIP LOCKED

    LOOP

        -- Consultar los intentos despues de adquirir
        -- el bloqueo de la notificacion.

        SELECT

            count(*)::integer,

            max(s.fecha_envio)

        INTO

            v_intentos,

            v_ultimo_reclamo

        FROM public.sincronizaciones_incidencias s

        WHERE s.id_incidencia = p_id_incidencia

          AND s.servicio = 'fcm'

          AND s.estado = 'reclamado'

          AND s.datos_enviados->>'id_notificacion'
              = v_notificacion.id_notificacion::text;


        v_ahora := clock_timestamp();


        -- No superar tres intentos.

        IF v_intentos >= 3 THEN

            CONTINUE;

        END IF;


        -- No recuperar reclamaciones vigentes.

        IF v_notificacion.estado_envio = 'procesando'

           AND (

               v_ultimo_reclamo IS NULL

               OR v_ultimo_reclamo >=
                   v_ahora - interval '10 minutes'

           )

        THEN

            CONTINUE;

        END IF;


        -- Los triggers existentes verifican
        -- que la ficha no haya sido eliminada.

        UPDATE public.notificaciones

        SET estado_envio = 'procesando'

        WHERE id_notificacion =
              v_notificacion.id_notificacion;


        -- Registrar la reclamacion en la misma
        -- transaccion que cambia el estado.

        INSERT INTO public.sincronizaciones_incidencias (

            id_incidencia,

            servicio,

            estado,

            datos_enviados,

            fecha_envio,

            reintentos

        )

        VALUES (

            p_id_incidencia,

            'fcm',

            'reclamado',

            jsonb_build_object(
                'id_notificacion',
                v_notificacion.id_notificacion::text
            ),

            v_ahora,

            v_intentos + 1

        )

        RETURNING id_sincronizacion
        INTO v_id_reclamo;


        -- Devolver tambien el identificador
        -- individual de la reclamacion.

        v_resultado := v_resultado ||

            jsonb_build_array(

                jsonb_build_object(

                    'id_notificacion',
                    v_notificacion.id_notificacion,

                    'id_usuario',
                    v_notificacion.id_usuario,

                    'titulo',
                    v_notificacion.titulo,

                    'mensaje',
                    v_notificacion.mensaje,

                    'estado_envio',
                    'procesando',

                    'id_reclamo',
                    v_id_reclamo,

                    'intento',
                    v_intentos + 1

                )

            );

    END LOOP;


    RETURN v_resultado;

END;

$function$;


-- =====================================================
-- 2. COMPROBAR PROPIEDAD Y VIGENCIA
-- =====================================================

CREATE OR REPLACE FUNCTION
    public.reclamo_fcm_vigente(

        p_id_incidencia uuid,

        p_id_notificacion uuid,

        p_id_reclamo uuid

    )

RETURNS boolean

LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path TO ''

AS $function$

    SELECT EXISTS (

        SELECT 1

        FROM public.sincronizaciones_incidencias s

        WHERE s.id_sincronizacion = p_id_reclamo

          AND s.id_incidencia = p_id_incidencia

          AND s.servicio = 'fcm'

          AND s.estado = 'reclamado'

          AND s.datos_enviados->>'id_notificacion'
              = p_id_notificacion::text

          AND s.fecha_envio >
              clock_timestamp() - interval '10 minutes'


          -- La reclamacion debe ser la mas reciente
          -- de esta notificacion.

          AND s.id_sincronizacion = (

              SELECT x.id_sincronizacion

              FROM public.sincronizaciones_incidencias x

              WHERE x.id_incidencia = p_id_incidencia

                AND x.servicio = 'fcm'

                AND x.estado = 'reclamado'

                AND x.datos_enviados->>'id_notificacion'
                    = p_id_notificacion::text

              ORDER BY

                  x.reintentos DESC,

                  x.fecha_envio DESC NULLS LAST,

                  x.id_sincronizacion DESC

              LIMIT 1

          )


          -- Reutilizar las protecciones del SQL 72.

          AND public.incidencia_fcm_disponible(

              p_id_incidencia,

              p_id_notificacion

          )

    );

$function$;


-- =====================================================
-- 3. FINALIZACION PROTEGIDA
-- =====================================================

CREATE OR REPLACE FUNCTION
    public.finalizar_notificacion_fcm(

        p_id_notificacion uuid,

        p_id_reclamo uuid,

        p_estado text

    )

RETURNS boolean

LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''

AS $function$

DECLARE

    v_id_incidencia uuid;

BEGIN

    IF p_estado IS NULL

       OR p_estado NOT IN (

           'enviado',

           'sin_dispositivo',

           'error'

       )

    THEN

        RAISE EXCEPTION

            'Estado de finalizacion FCM invalido.'

            USING ERRCODE = '22023';

    END IF;


    -- Bloquear la fila antes de verificar
    -- la propiedad de la reclamacion.

    SELECT n.id_incidencia

    INTO v_id_incidencia

    FROM public.notificaciones n

    WHERE n.id_notificacion = p_id_notificacion

    FOR UPDATE OF n;


    IF NOT FOUND OR v_id_incidencia IS NULL THEN

        RETURN false;

    END IF;


    IF public.reclamo_fcm_vigente(

        v_id_incidencia,

        p_id_notificacion,

        p_id_reclamo

    ) IS DISTINCT FROM true THEN

        RETURN false;

    END IF;


    UPDATE public.notificaciones

    SET estado_envio = p_estado

    WHERE id_notificacion = p_id_notificacion

      AND estado_envio = 'procesando';


    RETURN FOUND;

END;

$function$;


-- =====================================================
-- 4. PROPIETARIOS Y PERMISOS
-- =====================================================

ALTER FUNCTION
    public.reclamar_notificaciones_fcm_v2(uuid)
OWNER TO postgres;

ALTER FUNCTION
    public.reclamo_fcm_vigente(uuid, uuid, uuid)
OWNER TO postgres;

ALTER FUNCTION
    public.finalizar_notificacion_fcm(uuid, uuid, text)
OWNER TO postgres;


REVOKE ALL
ON FUNCTION
    public.reclamar_notificaciones_fcm_v2(uuid)
FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL
ON FUNCTION
    public.reclamo_fcm_vigente(uuid, uuid, uuid)
FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL
ON FUNCTION
    public.finalizar_notificacion_fcm(uuid, uuid, text)
FROM PUBLIC, anon, authenticated, service_role;


GRANT EXECUTE
ON FUNCTION
    public.reclamar_notificaciones_fcm_v2(uuid)
TO service_role;

GRANT EXECUTE
ON FUNCTION
    public.reclamo_fcm_vigente(uuid, uuid, uuid)
TO service_role;

GRANT EXECUTE
ON FUNCTION
    public.finalizar_notificacion_fcm(uuid, uuid, text)
TO service_role;


-- =====================================================
-- 5. PRUEBAS INTERNAS CON ROLLBACK
-- =====================================================

DO $pruebas$

DECLARE

    v_original public.notificaciones%ROWTYPE;

    v_reclamos jsonb;

    v_reclamo_a uuid;

    v_reclamo_b uuid;

    v_total_original bigint;

    v_completada boolean := false;

BEGIN

    -- Seleccionar una notificacion historica
    -- que permita simular dos nuevos intentos.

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

      AND (

          SELECT count(*)

          FROM public.sincronizaciones_incidencias s

          WHERE s.id_incidencia = n.id_incidencia

            AND s.servicio = 'fcm'

            AND s.estado = 'reclamado'

            AND s.datos_enviados->>'id_notificacion'
                = n.id_notificacion::text

      ) <= 1

    ORDER BY n.id_notificacion

    LIMIT 1

    FOR UPDATE OF n;


    IF v_original.id_notificacion IS NULL THEN

        RAISE EXCEPTION

            'No existe una notificacion compatible para las pruebas.';

    END IF;


    SELECT count(*)

    INTO v_total_original

    FROM public.sincronizaciones_incidencias

    WHERE id_incidencia = v_original.id_incidencia;


    BEGIN

        -- =============================================
        -- PRUEBA 1: CREAR RECLAMACION A
        -- =============================================

        UPDATE public.notificaciones

        SET estado_envio = 'pendiente'

        WHERE id_notificacion =
              v_original.id_notificacion;


        EXECUTE 'SET LOCAL ROLE service_role';


        v_reclamos :=
            public.reclamar_notificaciones_fcm_v2(
                v_original.id_incidencia
            );


        SELECT (x->>'id_reclamo')::uuid

        INTO v_reclamo_a

        FROM jsonb_array_elements(v_reclamos) x

        WHERE x->>'id_notificacion'
            = v_original.id_notificacion::text;


        IF v_reclamo_a IS NULL THEN

            RAISE EXCEPTION
                'FALLO 1: no se creo la reclamacion A.';

        END IF;


        -- =============================================
        -- PRUEBA 2: RECLAMACION VIGENTE
        -- =============================================

        IF public.reclamo_fcm_vigente(

            v_original.id_incidencia,

            v_original.id_notificacion,

            v_reclamo_a

        ) IS DISTINCT FROM true THEN

            RAISE EXCEPTION
                'FALLO 2: reclamacion A no disponible.';

        END IF;


        -- =============================================
        -- PRUEBA 3: NO RECLAMAR ANTES DE EXPIRAR
        -- =============================================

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
                'FALLO 3: doble reclamacion vigente.';

        END IF;


        EXECUTE 'RESET ROLE';


        -- =============================================
        -- PRUEBA 4: EXPIRAR RECLAMACION A
        -- =============================================

        UPDATE public.sincronizaciones_incidencias

        SET fecha_envio =
            clock_timestamp() - interval '11 minutes'

        WHERE id_sincronizacion = v_reclamo_a;


        EXECUTE 'SET LOCAL ROLE service_role';


        IF public.reclamo_fcm_vigente(

            v_original.id_incidencia,

            v_original.id_notificacion,

            v_reclamo_a

        ) IS DISTINCT FROM false THEN

            RAISE EXCEPTION
                'FALLO 4: reclamacion expirada disponible.';

        END IF;


        -- =============================================
        -- PRUEBA 5: CREAR RECLAMACION B
        -- =============================================

        v_reclamos :=
            public.reclamar_notificaciones_fcm_v2(
                v_original.id_incidencia
            );


        SELECT (x->>'id_reclamo')::uuid

        INTO v_reclamo_b

        FROM jsonb_array_elements(v_reclamos) x

        WHERE x->>'id_notificacion'
            = v_original.id_notificacion::text;


        IF v_reclamo_b IS NULL

           OR v_reclamo_b = v_reclamo_a THEN

            RAISE EXCEPTION
                'FALLO 5: no se creo la reclamacion B.';

        END IF;


        -- =============================================
        -- PRUEBA 6: RECHAZAR TRABAJADOR ANTIGUO
        -- =============================================

        IF public.finalizar_notificacion_fcm(

            v_original.id_notificacion,

            v_reclamo_a,

            'enviado'

        ) IS DISTINCT FROM false THEN

            RAISE EXCEPTION
                'FALLO 6: trabajador antiguo autorizado.';

        END IF;


        -- =============================================
        -- PRUEBA 7: CONSERVAR RECLAMACION B
        -- =============================================

        IF public.reclamo_fcm_vigente(

            v_original.id_incidencia,

            v_original.id_notificacion,

            v_reclamo_b

        ) IS DISTINCT FROM true THEN

            RAISE EXCEPTION
                'FALLO 7: reclamacion B fue alterada.';

        END IF;


        -- =============================================
        -- PRUEBA 8: FINALIZAR CON RECLAMACION B
        -- =============================================

        IF public.finalizar_notificacion_fcm(

            v_original.id_notificacion,

            v_reclamo_b,

            'enviado'

        ) IS DISTINCT FROM true THEN

            RAISE EXCEPTION
                'FALLO 8: reclamacion B no pudo finalizar.';

        END IF;


        -- =============================================
        -- PRUEBA 9: NO FINALIZAR DOS VECES
        -- =============================================

        IF public.finalizar_notificacion_fcm(

            v_original.id_notificacion,

            v_reclamo_b,

            'error'

        ) IS DISTINCT FROM false THEN

            RAISE EXCEPTION
                'FALLO 9: doble finalizacion permitida.';

        END IF;


        EXECUTE 'RESET ROLE';


        -- =============================================
        -- PRUEBA 10: CONSERVAR ESTADO TERMINAL
        -- =============================================

        IF NOT EXISTS (

            SELECT 1

            FROM public.notificaciones

            WHERE id_notificacion =
                  v_original.id_notificacion

              AND estado_envio = 'enviado'

        ) THEN

            RAISE EXCEPTION
                'FALLO 10: estado terminal incorrecto.';

        END IF;


        v_completada := true;


        -- Revertir todos los cambios de prueba.

        RAISE SQLSTATE 'P76H1'

            USING MESSAGE = 'Rollback intencional.';


    EXCEPTION

        WHEN SQLSTATE 'P76H1' THEN

            IF NOT v_completada THEN

                RAISE EXCEPTION
                    'Las pruebas no finalizaron.';

            END IF;

    END;


    -- =============================================
    -- PRUEBA 11: RESTAURAR NOTIFICACION ORIGINAL
    -- =============================================

    IF NOT EXISTS (

        SELECT 1

        FROM public.notificaciones n

        WHERE n.id_notificacion =
              v_original.id_notificacion

          AND to_jsonb(n) = to_jsonb(v_original)

    ) THEN

        RAISE EXCEPTION
            'FALLO 11: notificacion original alterada.';

    END IF;


    -- =============================================
    -- PRUEBA 12: CONSERVAR HISTORIAL ORIGINAL
    -- =============================================

    IF (

        SELECT count(*)

        FROM public.sincronizaciones_incidencias

        WHERE id_incidencia = v_original.id_incidencia

    ) IS DISTINCT FROM v_total_original THEN

        RAISE EXCEPTION
            'FALLO 12: historial de sincronizacion alterado.';

    END IF;


    PERFORM set_config(

        'patitas.resultado_76h',

        '12/12 APROBADAS',

        true

    );

END;

$pruebas$;


-- =====================================================
-- 6. MANTENER ELIMINACION DESHABILITADA
-- =====================================================

REVOKE ALL

ON FUNCTION
    public.eliminar_ficha_animal(uuid, text, text)

FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 7. RESULTADOS E INSTALACION
-- =====================================================

SELECT

    current_setting('patitas.resultado_76h')
        AS pruebas,

    'INSTALACION COMPLETADA'
        AS resultado,

    false
        AS eliminacion_habilitada;


COMMIT;