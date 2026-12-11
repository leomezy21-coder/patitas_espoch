-- P08: Correccion del programador FCM.
-- Validada el 10 de diciembre de 2026.
-- Corrige la expiracion de 300 a 600 segundos.
-- Aplicar solo si existe el programador con la configuracion anterior.
-- No ejecutar nuevamente en produccion si ya fue corregido.
-- No forma parte de la reconstruccion T18.

BEGIN;

DO $$
DECLARE
    v_id bigint;
    v_original text;
    v_nuevo text;
    v_coincidencias integer;

    v_patron text :=
        'listar_incidencias_fcm_elegibles[[:space:]]*\([[:space:]]*3[[:space:]]*,[[:space:]]*3[[:space:]]*,[[:space:]]*300[[:space:]]*\)';
BEGIN
    SELECT jobid, command
    INTO STRICT v_id, v_original
    FROM cron.job
    WHERE jobname = 'patitas-i03-despacho-fcm'
      AND active;

    SELECT count(*)
    INTO v_coincidencias
    FROM regexp_matches(v_original,v_patron,'g');

    IF v_coincidencias <> 1 THEN
        RAISE EXCEPTION 'Configuracion inesperada: % coincidencias',v_coincidencias;
    END IF;

    v_nuevo := regexp_replace(
        v_original,
        v_patron,
        'listar_incidencias_fcm_elegibles(3, 3, 600)'
    );

    PERFORM cron.alter_job(
        job_id := v_id,
        command := v_nuevo
    );

    IF NOT EXISTS (
        SELECT 1 FROM cron.job
        WHERE jobid = v_id
          AND command = v_nuevo
    ) THEN
        RAISE EXCEPTION 'Verificacion incorrecta';
    END IF;

    RAISE NOTICE 'FCM corregido a 600 segundos';
END $$;

COMMIT;

SELECT
    jobid,
    jobname,
    active,
    substring(
        command FROM
        'listar_incidencias_fcm_elegibles\([^)]*\)'
    ) AS llamada_fcm
FROM cron.job
WHERE jobname = 'patitas-i03-despacho-fcm';