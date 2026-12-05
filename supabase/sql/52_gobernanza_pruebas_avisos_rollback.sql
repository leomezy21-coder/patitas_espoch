-- SOLO Docker. Fixtures transaccionales; no invoca correo, FCM ni cron.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $$
DECLARE u uuid:=gen_random_uuid(); s uuid; ev uuid; e uuid; c uuid; t timestamptz:=clock_timestamp();
BEGIN
  IF to_regprocedure('privado.gobernanza_publicar_aviso_aplicacion(uuid)') IS NULL THEN RAISE EXCEPTION 'Falta SQL 51.'; END IF;
  INSERT INTO auth.users(id,email) VALUES(u,'gov-local-'||u::text||'@espoch.edu.ec');
  -- Solicitud histórica ficticia, sin asignar ni retirar ningún rol.
  INSERT INTO public.solicitudes_administrativas(tipo,mecanismo,estado,id_solicitante,id_afectado,motivo,fecha_creacion,fecha_resolucion,fecha_ejecucion,administradores_al_crear,total_electores,votos_requeridos,roles_anteriores,roles_posteriores)
    VALUES('renuncia','voluntario','ejecutada',u,u,'Prueba de aviso local',t,t,t,ARRAY[u],0,0,ARRAY[1,3]::smallint[],ARRAY[1]::smallint[])
    RETURNING id_solicitud INTO s;
  ev:=privado.gobernanza_evento(s,u,'ejecutada','{}'::jsonb,ARRAY[u]);
  SELECT id_envio INTO STRICT e FROM public.envios_gobernanza WHERE id_evento=ev AND canal='aplicacion';
  SELECT id_envio INTO STRICT c FROM public.envios_gobernanza WHERE id_evento=ev AND canal='correo';
  IF privado.gobernanza_publicar_aviso_aplicacion(c) IS DISTINCT FROM false THEN RAISE EXCEPTION 'FALLO: canal correo confundido.'; END IF;
  RAISE NOTICE 'OK 1: los canales externos no se procesan como aplicación.';
  IF privado.gobernanza_publicar_aviso_aplicacion(e) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FALLO: publicación.'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.notificaciones WHERE id_notificacion=e AND id_usuario=u AND id_incidencia IS NULL AND id_avistamiento IS NULL AND leida=false) THEN RAISE EXCEPTION 'FALLO: aviso interno.'; END IF;
  RAISE NOTICE 'OK 2: aviso interno creado para destinatario correcto, sin incidencia ficticia.';
  IF NOT EXISTS(SELECT 1 FROM public.envios_gobernanza WHERE id_envio=e AND estado='enviado' AND intentos=1 AND fecha_envio IS NOT NULL AND referencia_externa=e::text) THEN RAISE EXCEPTION 'FALLO: registro de envío.'; END IF;
  RAISE NOTICE 'OK 3: resultado registrado en cola.';
  PERFORM privado.gobernanza_publicar_aviso_aplicacion(e);
  IF (SELECT count(*) FROM public.notificaciones WHERE id_notificacion=e)<>1 OR (SELECT intentos FROM public.envios_gobernanza WHERE id_envio=e)<>1 THEN RAISE EXCEPTION 'FALLO: duplicación.'; END IF;
  RAISE NOTICE 'OK 4: reejecución idempotente.';
  IF (SELECT count(*) FROM public.envios_gobernanza WHERE id_evento=ev AND canal IN ('correo','push') AND estado='pendiente' AND intentos=0)<>2 THEN RAISE EXCEPTION 'FALLO: otros canales modificados.'; END IF;
  RAISE NOTICE 'OK 5: correo y FCM conservan su cola independiente.';
  IF has_function_privilege('authenticated','public.procesar_avisos_gobernanza_aplicacion(integer)','EXECUTE') OR has_function_privilege('anon','public.procesar_avisos_gobernanza_aplicacion(integer)','EXECUTE') THEN RAISE EXCEPTION 'FALLO: permiso de cliente.'; END IF;
  RAISE NOTICE 'OK 6: cliente no puede procesar la cola.';
END $$;
ROLLBACK;
