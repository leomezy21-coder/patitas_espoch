-- R11: preparar tres trabajos de produccion, SIN activarlos.
-- Ejecutar solo tras instalar SQL 38,43,44,46,48,50,51,53,55,57,59 en remoto
-- y desplegar ambas Edge Functions. No requiere guardar secretos en este archivo.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $$
DECLARE v_job bigint;
BEGIN
 IF to_regprocedure('public.procesar_plazos_gobernanza()') IS NULL
 OR to_regprocedure('public.procesar_avisos_gobernanza_aplicacion(integer)') IS NULL
 OR to_regprocedure('public.reclamar_correos_gobernanza(integer)') IS NULL
 OR to_regprocedure('public.reclamar_push_gobernanza(integer)') IS NULL THEN
   RAISE EXCEPTION 'Falta instalar el backend de gobernanza.';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname='pg_cron')
 OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname='pg_net')
 OR to_regclass('vault.decrypted_secrets') IS NULL THEN
   RAISE EXCEPTION 'Se requieren pg_cron, pg_net y Vault. No se modifico ninguna extension.';
 END IF;
 IF EXISTS (SELECT 1 FROM cron.job WHERE active AND jobname IN (
    'patitas-gobernanza-plazos-avisos','patitas-gobernanza-correo','patitas-gobernanza-fcm')) THEN
   RAISE EXCEPTION 'Ya hay trabajos activos de gobernanza. No se modificaron.';
 END IF;
 -- Un solo trabajo SQL: primero procesa decisiones, luego publica sus avisos.
 v_job:=cron.schedule('patitas-gobernanza-plazos-avisos','* * * * *',
   $cmd$SELECT public.procesar_plazos_gobernanza(); SELECT public.procesar_avisos_gobernanza_aplicacion(30);$cmd$);
 PERFORM cron.alter_job(v_job,active:=false);
 -- El secreto se obtiene de Vault al ejecutar el trabajo, nunca del repositorio.
 -- Si no existe un secreto valido, no se hace ninguna peticion HTTP.
 v_job:=cron.schedule('patitas-gobernanza-correo','* * * * *',
   $cmd$SELECT net.http_post(
    url:='https://hugmqahijyqkehrgyuvw.supabase.co/functions/v1/notificar-gobernanza-correo',
    headers:=jsonb_build_object('Content-Type','application/json','x-patitas-gobernanza-secret',s.decrypted_secret),
    body:='{}'::jsonb,timeout_milliseconds:=60000)
   FROM vault.decrypted_secrets s WHERE s.name='patitas_gobernanza_cron_secret'
     AND s.decrypted_secret ~ '^[0-9a-f]{64}$';$cmd$);
 PERFORM cron.alter_job(v_job,active:=false);
 v_job:=cron.schedule('patitas-gobernanza-fcm','* * * * *',
   $cmd$SELECT net.http_post(
    url:='https://hugmqahijyqkehrgyuvw.supabase.co/functions/v1/notificar-gobernanza-fcm',
    headers:=jsonb_build_object('Content-Type','application/json','x-patitas-gobernanza-secret',s.decrypted_secret),
    body:='{}'::jsonb,timeout_milliseconds:=60000)
   FROM vault.decrypted_secrets s WHERE s.name='patitas_gobernanza_cron_secret'
     AND s.decrypted_secret ~ '^[0-9a-f]{64}$';$cmd$);
 PERFORM cron.alter_job(v_job,active:=false);
 IF (SELECT count(*) FROM cron.job WHERE jobname IN ('patitas-gobernanza-plazos-avisos','patitas-gobernanza-correo','patitas-gobernanza-fcm') AND NOT active)<>3
 OR EXISTS (SELECT 1 FROM cron.job WHERE jobname IN ('patitas-gobernanza-plazos-avisos','patitas-gobernanza-correo','patitas-gobernanza-fcm') AND active) THEN
   RAISE EXCEPTION 'No se pudo verificar que los tres trabajos esten desactivados.';
 END IF;
 RAISE NOTICE 'OK: tres trabajos preparados y desactivados. No se enviaron avisos.';
END $$;
SELECT jobname,schedule,active FROM cron.job WHERE jobname IN ('patitas-gobernanza-plazos-avisos','patitas-gobernanza-correo','patitas-gobernanza-fcm') ORDER BY jobname;
COMMIT;
