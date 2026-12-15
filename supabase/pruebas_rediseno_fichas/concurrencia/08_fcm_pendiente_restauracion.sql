-- =====================================================
-- PATITAS ESPOCH
-- CON-05: Restauracion de datos ficticios
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $prueba$

DECLARE

    v_notificacion uuid :=
        '007d4308-223d-47f4-bed1-af500d324862';

    v_incidencia uuid :=
        '9a6c193c-4b53-4e64-a1fd-ff44774060bd';

    v_estado text;
    v_total integer;

BEGIN

    -- 01. Verificar entorno.

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'Base de datos incorrecta.';
    END IF;

    RAISE NOTICE '01. Base de pruebas verificada';

    -- 02. Comprobar que no existe una prueba activa.

    IF NOT pg_try_advisory_xact_lock(760105, 1) THEN
        RAISE EXCEPTION
            'Existe una prueba concurrente activa.';
    END IF;

    RAISE NOTICE '02. Sesiones concurrentes finalizadas';

    -- 03. Verificar estado de la notificacion.

    SELECT estado_envio
    INTO v_estado
    FROM public.notificaciones
    WHERE id_notificacion = v_notificacion
      AND id_incidencia = v_incidencia
    FOR UPDATE;

    IF NOT FOUND OR v_estado IS DISTINCT FROM 'pendiente' THEN
        RAISE EXCEPTION
            'Estado inesperado de la notificacion: %',
            v_estado;
    END IF;

    RAISE NOTICE '03. Estado pendiente verificado';

    -- 04. Comprobar que no quedaron reclamos adicionales.

    SELECT count(*)
    INTO v_total
    FROM public.sincronizaciones_incidencias
    WHERE id_incidencia = v_incidencia
      AND servicio = 'fcm';

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'Cantidad inesperada de reclamos FCM: %',
            v_total;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.sincronizaciones_incidencias
        WHERE id_incidencia = v_incidencia
          AND servicio = 'fcm'
          AND estado = 'reclamado'
          AND reintentos = 1
    ) THEN
        RAISE EXCEPTION
            'El reclamo historico fue alterado.';
    END IF;

    RAISE NOTICE '04. Reclamo historico conservado';

    -- 05. Restaurar estado original.

    UPDATE public.notificaciones
    SET estado_envio = 'enviado'
    WHERE id_notificacion = v_notificacion;

    IF NOT EXISTS (
        SELECT 1
        FROM public.notificaciones
        WHERE id_notificacion = v_notificacion
          AND estado_envio = 'enviado'
    ) THEN
        RAISE EXCEPTION
            'No se pudo restaurar la notificacion.';
    END IF;

    RAISE NOTICE '05. Estado original restaurado';

END;

$prueba$;

SELECT
    id_notificacion,
    estado_envio
FROM public.notificaciones
WHERE id_notificacion =
    '007d4308-223d-47f4-bed1-af500d324862';

COMMIT;