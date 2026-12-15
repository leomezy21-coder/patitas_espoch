-- =====================================================
-- PATITAS ESPOCH
-- CON-05: Reclamacion FCM concurrente - Sesion A
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '90s';

DO $validacion$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION 'Base de datos incorrecta.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.notificaciones
        WHERE id_notificacion =
            '007d4308-223d-47f4-bed1-af500d324862'
          AND estado_envio = 'pendiente'
    ) THEN
        RAISE EXCEPTION
            'La notificacion no esta pendiente.';
    END IF;

END;
$validacion$;

SET LOCAL ROLE service_role;

DO $prueba$

DECLARE

    v_incidencia uuid :=
        '9a6c193c-4b53-4e64-a1fd-ff44774060bd';

    v_notificacion uuid :=
        '007d4308-223d-47f4-bed1-af500d324862';

    v_resultado jsonb;
    v_reclamo jsonb;
    v_id_reclamo uuid;

BEGIN

    IF current_user <> 'service_role' THEN
        RAISE EXCEPTION 'Rol incorrecto.';
    END IF;

    v_resultado :=
        public.reclamar_notificaciones_fcm_v2(
            v_incidencia
        );

    IF jsonb_typeof(v_resultado)
        IS DISTINCT FROM 'array' THEN

        RAISE EXCEPTION
            'Respuesta inesperada: %', v_resultado;

    END IF;

    IF jsonb_array_length(v_resultado) <> 1 THEN
        RAISE EXCEPTION
            'Se esperaba exactamente un reclamo: %',
            v_resultado;
    END IF;

    v_reclamo := v_resultado -> 0;

    IF (v_reclamo ->> 'id_notificacion')::uuid
        IS DISTINCT FROM v_notificacion THEN

        RAISE EXCEPTION
            'Se reclamo una notificacion incorrecta.';

    END IF;

    v_id_reclamo :=
        (v_reclamo ->> 'id_reclamo')::uuid;

    IF v_id_reclamo IS NULL THEN
        RAISE EXCEPTION
            'No se genero el identificador del reclamo.';
    END IF;

    PERFORM set_config(
        'patitas.con05_reclamo',
        v_id_reclamo::text,
        true
    );

    -- Marcador para sincronizar ambas sesiones.

    PERFORM pg_advisory_xact_lock(760105, 1);

    RAISE NOTICE 'Sesion A: rol service_role verificado';
    RAISE NOTICE 'Sesion A: notificacion reclamada';
    RAISE NOTICE 'Sesion A: bloqueo preparado';
    RAISE NOTICE 'Reclamo generado: %', v_id_reclamo;

END;

$prueba$;

RESET ROLE;

SELECT pg_sleep(45);

SELECT
    pg_backend_pid() AS sesion,
    current_setting(
        'patitas.con05_reclamo'
    ) AS id_reclamo,
    'BLOQUEO MANTENIDO' AS resultado;

ROLLBACK;