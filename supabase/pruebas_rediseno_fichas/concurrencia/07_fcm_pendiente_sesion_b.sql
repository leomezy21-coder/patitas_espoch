-- =====================================================
-- PATITAS ESPOCH
-- CON-05: Reclamacion FCM concurrente - Sesion B
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '25s';

DO $validacion$

DECLARE

    v_bloqueo boolean := false;
    v_intento integer;

BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION 'Base de datos incorrecta.';
    END IF;

    -- Esperar el marcador de la sesion A.

    FOR v_intento IN 1..40 LOOP

        IF EXISTS (
            SELECT 1
            FROM pg_locks
            WHERE locktype = 'advisory'
              AND database = (
                  SELECT oid
                  FROM pg_database
                  WHERE datname = current_database()
              )
              AND classid = 760105
              AND objid = 1
              AND objsubid = 2
              AND granted
              AND pid <> pg_backend_pid()
        ) THEN

            v_bloqueo := true;
            EXIT;

        END IF;

        PERFORM pg_sleep(0.25);

    END LOOP;

    IF NOT v_bloqueo THEN
        RAISE EXCEPTION
            'PRUEBA NO CONCLUYENTE: sesion A no encontrada.';
    END IF;

    RAISE NOTICE '01. Sesion A localizada';

    -- Verificar visibilidad del estado confirmado.

    IF NOT EXISTS (
        SELECT 1
        FROM public.notificaciones
        WHERE id_notificacion =
            '007d4308-223d-47f4-bed1-af500d324862'
          AND estado_envio = 'pendiente'
    ) THEN
        RAISE EXCEPTION
            'La notificacion pendiente no es visible.';
    END IF;

    RAISE NOTICE '02. Notificacion pendiente visible';

    -- Verificar bloqueo real de la fila.

    v_bloqueo := false;

    BEGIN

        PERFORM 1
        FROM public.notificaciones
        WHERE id_notificacion =
            '007d4308-223d-47f4-bed1-af500d324862'
        FOR UPDATE NOWAIT;

    EXCEPTION

        WHEN lock_not_available THEN
            v_bloqueo := true;

    END;

    IF NOT v_bloqueo THEN
        RAISE EXCEPTION
            'La notificacion no esta bloqueada.';
    END IF;

    RAISE NOTICE '03. Bloqueo real confirmado';

END;

$validacion$;

SET LOCAL ROLE service_role;

DO $prueba$

DECLARE

    v_incidencia uuid :=
        '9a6c193c-4b53-4e64-a1fd-ff44774060bd';

    v_resultado jsonb;

BEGIN

    IF current_user <> 'service_role' THEN
        RAISE EXCEPTION 'Rol incorrecto.';
    END IF;

    RAISE NOTICE '04. Rol service_role verificado';

    v_resultado :=
        public.reclamar_notificaciones_fcm_v2(
            v_incidencia
        );

    IF v_resultado IS DISTINCT FROM '[]'::jsonb THEN
        RAISE EXCEPTION
            'Reclamacion inesperada: %', v_resultado;
    END IF;

    RAISE NOTICE '05. Reclamo duplicado impedido';

END;

$prueba$;

RESET ROLE;

SELECT
    pg_backend_pid() AS sesion,
    '5/5 APROBADAS' AS pruebas,
    'SIN RECLAMOS DUPLICADOS' AS resultado;

ROLLBACK;