-- =====================================================
-- PATITAS ESPOCH
-- 76j_concurrencia_fcm_sesion_b.sql
--
-- Reconstruccion de la prueba de concurrencia FCM.
--
-- Ejecutar exclusivamente mientras la sesion A
-- mantiene bloqueada la notificacion de prueba.
--
-- No realiza envios a Firebase.
-- No confirma cambios permanentes.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '20s';


-- =====================================================
-- 1. TABLA TEMPORAL DE RESULTADOS
-- =====================================================

CREATE TEMP TABLE resultados_concurrencia_fcm_b (
    orden integer,
    prueba text,
    resultado text,
    detalle text
) ON COMMIT DROP;


-- =====================================================
-- 2. PRUEBAS DE CONCURRENCIA
-- =====================================================

DO $prueba$
DECLARE

    v_id_notificacion uuid :=
        '007d4308-223d-47f4-bed1-af500d324862';

    v_id_incidencia uuid :=
        '9a6c193c-4b53-4e64-a1fd-ff44774060bd';

    v_reclamo_anterior uuid;

    v_columna_id name;

    v_reclamaciones jsonb;

    v_finalizacion boolean;

    v_estado_original text;

BEGIN

    -- =================================================
    -- VERIFICAR EL REGISTRO DE PRUEBA
    -- =================================================

    SELECT n.estado_envio
    INTO v_estado_original
    FROM public.notificaciones n
    WHERE n.id_notificacion = v_id_notificacion
      AND n.id_incidencia = v_id_incidencia;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'No existe la notificacion de prueba.';
    END IF;

    IF v_estado_original IS DISTINCT FROM 'enviado' THEN
        RAISE EXCEPTION
            'La notificacion no tiene el estado original esperado.';
    END IF;


    -- Identificar la clave primaria de la bitacora.

    SELECT a.attname
    INTO v_columna_id
    FROM pg_index i
    JOIN pg_attribute a
      ON a.attrelid = i.indrelid
     AND a.attnum = i.indkey[0]
    WHERE i.indrelid =
          'public.sincronizaciones_incidencias'::regclass
      AND i.indisprimary
      AND i.indnkeyatts = 1;

    IF v_columna_id IS NULL THEN
        RAISE EXCEPTION
            'No se encontro la clave primaria de sincronizaciones.';
    END IF;


    -- Recuperar la reclamacion anterior confirmada.

    SELECT
        (to_jsonb(s) ->> v_columna_id::text)::uuid
    INTO v_reclamo_anterior
    FROM public.sincronizaciones_incidencias s
    WHERE s.id_incidencia = v_id_incidencia
      AND s.servicio = 'fcm'
      AND s.estado = 'reclamado'
      AND s.datos_enviados ->> 'id_notificacion'
          = v_id_notificacion::text
    ORDER BY
        s.reintentos DESC,
        s.fecha_envio DESC NULLS LAST
    LIMIT 1;

    IF v_reclamo_anterior IS NULL THEN
        RAISE EXCEPTION
            'No se encontro la reclamacion anterior.';
    END IF;


    -- =================================================
    -- PRUEBA B1
    -- La sesion A mantiene bloqueada la notificacion.
    -- =================================================

    BEGIN

        PERFORM 1
        FROM public.notificaciones
        WHERE id_notificacion = v_id_notificacion
        FOR UPDATE NOWAIT;

        RAISE EXCEPTION
            'La sesion A no mantiene bloqueada la notificacion.';

    EXCEPTION

        WHEN lock_not_available THEN

            INSERT INTO resultados_concurrencia_fcm_b
            VALUES (
                1,
                'Bloqueo concurrente de notificacion',
                'APROBADA',
                'La notificacion permanece bloqueada por otra sesion.'
            );

    END;


    -- =================================================
    -- PRUEBA B2
    -- Impedir una reclamacion duplicada.
    -- =================================================

    SELECT public.reclamar_notificaciones_fcm_v2(
        v_id_incidencia
    )
    INTO v_reclamaciones;

    IF jsonb_typeof(v_reclamaciones)
        IS DISTINCT FROM 'array' THEN

        RAISE EXCEPTION
            'La RPC no devolvio un arreglo valido.';

    END IF;

    IF EXISTS (

        SELECT 1
        FROM jsonb_array_elements(v_reclamaciones) AS r
        WHERE r ->> 'id_notificacion'
            = v_id_notificacion::text

    ) THEN

        RAISE EXCEPTION
            'PRUEBA FALLIDA: reclamacion duplicada.';

    END IF;

    INSERT INTO resultados_concurrencia_fcm_b
    VALUES (
        2,
        'Prevencion de reclamacion duplicada',
        'APROBADA',
        'La segunda sesion no reclamo la misma notificacion.'
    );


    -- =================================================
    -- PRUEBA B3
    -- Impedir que una reclamacion anterior finalice
    -- mientras la nueva operacion mantiene el bloqueo.
    -- =================================================

    BEGIN

        SELECT public.finalizar_notificacion_fcm(
            v_id_notificacion,
            v_reclamo_anterior,
            'enviado'
        )
        INTO v_finalizacion;

        RAISE EXCEPTION
            'La finalizacion no encontro el bloqueo esperado. Resultado: %',
            v_finalizacion;

    EXCEPTION

        WHEN lock_not_available THEN

            INSERT INTO resultados_concurrencia_fcm_b
            VALUES (
                3,
                'Finalizacion de reclamacion anterior',
                'APROBADA',
                'IMPEDIDA POR BLOQUEO'
            );

    END;

END;
$prueba$;


-- =====================================================
-- 3. MOSTRAR RESULTADOS INDIVIDUALES
-- =====================================================

SELECT
    prueba,
    resultado,
    detalle
FROM resultados_concurrencia_fcm_b
ORDER BY orden;


-- =====================================================
-- 4. RESUMEN DE RESULTADOS
-- =====================================================

SELECT
    count(*) AS pruebas_ejecutadas,

    count(*) FILTER (
        WHERE resultado = 'APROBADA'
    ) AS pruebas_aprobadas,

    count(*) FILTER (
        WHERE resultado <> 'APROBADA'
    ) AS pruebas_fallidas,

    max(detalle) FILTER (
        WHERE orden = 3
    ) AS finalizacion_antigua

FROM resultados_concurrencia_fcm_b;


-- =====================================================
-- 5. REVERTIR TODAS LAS OPERACIONES
-- =====================================================

ROLLBACK;