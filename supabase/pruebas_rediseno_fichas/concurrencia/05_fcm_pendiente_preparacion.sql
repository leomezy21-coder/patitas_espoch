-- =====================================================
-- PATITAS ESPOCH
-- CON-05: Preparacion de notificacion pendiente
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

    -- 01. Proteger la base principal.

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'Base de datos incorrecta. Prueba cancelada.';
    END IF;

    RAISE NOTICE '01. Base de pruebas verificada';

    -- 02. Verificar la notificacion original.

    SELECT estado_envio
    INTO v_estado
    FROM public.notificaciones
    WHERE id_notificacion = v_notificacion
      AND id_incidencia = v_incidencia
    FOR UPDATE;

    IF NOT FOUND OR v_estado IS DISTINCT FROM 'enviado' THEN
        RAISE EXCEPTION
            'La notificacion no tiene el estado original esperado.';
    END IF;

    RAISE NOTICE '02. Notificacion original verificada';

    -- 03. Verificar el reclamo historico.

    SELECT count(*)
    INTO v_total
    FROM public.sincronizaciones_incidencias
    WHERE id_incidencia = v_incidencia
      AND servicio = 'fcm';

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'Cantidad inesperada de registros FCM: %', v_total;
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
            'No se encontro el reclamo historico esperado.';
    END IF;

    RAISE NOTICE '03. Reclamo historico verificado';

    -- 04. Impedir interferencias de otras notificaciones.

    IF EXISTS (
        SELECT 1
        FROM public.notificaciones
        WHERE id_incidencia = v_incidencia
          AND id_notificacion <> v_notificacion
          AND estado_envio IN (
              'pendiente',
              'procesando',
              'error'
          )
    ) THEN
        RAISE EXCEPTION
            'Existen otras notificaciones elegibles.';
    END IF;

    RAISE NOTICE '04. Notificacion objetivo aislada';

    -- 05. Preparar el estado pendiente.

    UPDATE public.notificaciones
    SET estado_envio = 'pendiente'
    WHERE id_notificacion = v_notificacion;

    IF NOT EXISTS (
        SELECT 1
        FROM public.notificaciones
        WHERE id_notificacion = v_notificacion
          AND estado_envio = 'pendiente'
    ) THEN
        RAISE EXCEPTION
            'No se pudo preparar la notificacion.';
    END IF;

    RAISE NOTICE '05. Notificacion pendiente preparada';

END;

$prueba$;

SELECT
    id_notificacion,
    estado_envio
FROM public.notificaciones
WHERE id_notificacion =
    '007d4308-223d-47f4-bed1-af500d324862';

COMMIT;
