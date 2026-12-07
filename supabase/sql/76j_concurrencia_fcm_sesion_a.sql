-- =====================================================
-- PATITAS ESPOCH
-- 76j_concurrencia_fcm_sesion_a.sql
-- Prueba de bloqueo y reclamacion FCM.
-- No envia notificaciones reales.
-- =====================================================

BEGIN;

SET LOCAL application_name = 'patitas_76j_sesion_a';
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '55s';

DO $prueba$
DECLARE

    v_notificacion uuid :=
        '007d4308-223d-47f4-bed1-af500d324862';

    v_incidencia uuid :=
        '9a6c193c-4b53-4e64-a1fd-ff44774060bd';

    v_reclamos jsonb;

    v_reclamo uuid;

    v_intento integer;

    v_intentos_originales integer;

BEGIN

    -- Verificar y bloquear la notificacion original.

    PERFORM 1
    FROM public.notificaciones
    WHERE id_notificacion = v_notificacion
      AND id_incidencia = v_incidencia
      AND estado_envio = 'enviado'
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'La notificacion original cambio de estado.';
    END IF;

    -- Evitar interferir con otros despachos.

    IF EXISTS (
        SELECT 1
        FROM public.notificaciones
        WHERE id_incidencia = v_incidencia
          AND estado_envio IN (
              'pendiente',
              'procesando',
              'error'
          )
    ) THEN
        RAISE EXCEPTION
            'Existen otros despachos pendientes.';
    END IF;

    SELECT count(*)
    INTO v_intentos_originales
    FROM public.sincronizaciones_incidencias
    WHERE id_incidencia = v_incidencia
      AND servicio = 'fcm'
      AND estado = 'reclamado'
      AND datos_enviados->>'id_notificacion'
          = v_notificacion::text;

    IF v_intentos_originales <> 1 THEN
        RAISE EXCEPTION
            'El historial original cambio.';
    END IF;

    -- Preparacion temporal.
    -- El cambio no sera confirmado.

    UPDATE public.notificaciones
    SET estado_envio = 'pendiente'
    WHERE id_notificacion = v_notificacion;

    -- Reclamar utilizando el rol de Firebase.

    EXECUTE 'SET LOCAL ROLE service_role';

    v_reclamos :=
        public.reclamar_notificaciones_fcm_v2(
            v_incidencia
        );

    SELECT
        (x->>'id_reclamo')::uuid,
        (x->>'intento')::integer
    INTO
        v_reclamo,
        v_intento
    FROM jsonb_array_elements(v_reclamos) x
    WHERE x->>'id_notificacion'
        = v_notificacion::text;

    IF v_reclamo IS NULL
       OR v_intento IS DISTINCT FROM 2
    THEN
        RAISE EXCEPTION
            'FALLO: segundo reclamo no generado.';
    END IF;

    IF public.reclamo_fcm_vigente(
        v_incidencia,
        v_notificacion,
        v_reclamo
    ) IS DISTINCT FROM true THEN
        RAISE EXCEPTION
            'FALLO: reclamo no vigente.';
    END IF;

    EXECUTE 'RESET ROLE';

    PERFORM set_config(
        'patitas.resultado_76j_a',
        '2/2 APROBADAS',
        true
    );

    PERFORM set_config(
        'patitas.reclamo_76j_a',
        v_reclamo::text,
        true
    );

END;
$prueba$;

-- Mantener temporalmente el bloqueo
-- para ejecutar la sesion B.

SELECT pg_sleep(40);

SELECT
    current_setting(
        'patitas.resultado_76j_a'
    ) AS pruebas,

    current_setting(
        'patitas.reclamo_76j_a'
    ) AS id_reclamo_prueba,

    'SESION A COMPLETADA' AS resultado;

ROLLBACK;