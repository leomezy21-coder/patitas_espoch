-- SOLO Docker: sin conexiones SMTP; resultados simulados y ROLLBACK.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $$
DECLARE u uuid:=gen_random_uuid(); s uuid; ev uuid; e uuid; t timestamptz:=clock_timestamp(); r record; b boolean;
BEGIN
  -- Aislar las filas ya existentes durante las pruebas, sin persistir cambios.
  UPDATE public.envios_gobernanza SET proximo_intento=clock_timestamp()+interval '1 day' WHERE canal='correo' AND proximo_intento IS NOT NULL;
  INSERT INTO auth.users(id,email,email_confirmed_at) VALUES(u,'gov-correo-'||u::text||'@espoch.edu.ec',t);
  INSERT INTO public.solicitudes_administrativas(tipo,mecanismo,estado,id_solicitante,id_afectado,motivo,fecha_creacion,fecha_resolucion,fecha_ejecucion,administradores_al_crear,total_electores,votos_requeridos,roles_anteriores,roles_posteriores)
    VALUES('renuncia','voluntario','ejecutada',u,u,'Prueba cola SMTP',t,t,t,ARRAY[u],0,0,ARRAY[1,3]::smallint[],ARRAY[1]::smallint[]) RETURNING id_solicitud INTO s;
  ev:=privado.gobernanza_evento(s,u,'ejecutada','{}'::jsonb,ARRAY[u]);
  SELECT id_envio INTO STRICT e FROM public.envios_gobernanza WHERE id_evento=ev AND canal='correo';
  SELECT * INTO STRICT r FROM public.reclamar_correos_gobernanza(1);
  IF r.id_envio<>e OR r.intento<>1 OR r.correo IS DISTINCT FROM ('gov-correo-'||u::text||'@espoch.edu.ec') THEN RAISE EXCEPTION 'FALLO reclamo.'; END IF;
  RAISE NOTICE 'OK 1: destinatario verificado y reclamo atomico.';
  IF EXISTS(SELECT 1 FROM public.reclamar_correos_gobernanza(1)) THEN RAISE EXCEPTION 'FALLO doble reclamo.'; END IF;
  RAISE NOTICE 'OK 2: no se reclama dos veces.';
  b:=public.finalizar_correo_gobernanza(e,2,'aceptado');
  IF b IS DISTINCT FROM false THEN RAISE EXCEPTION 'FALLO intento obsoleto.'; END IF;
  RAISE NOTICE 'OK 3: intento incorrecto no puede finalizar.';
  b:=public.finalizar_correo_gobernanza(e,1,'reintentar');
  IF NOT b OR NOT EXISTS(SELECT 1 FROM public.envios_gobernanza WHERE id_envio=e AND estado='error' AND proximo_intento>clock_timestamp()) THEN RAISE EXCEPTION 'FALLO reintento.'; END IF;
  RAISE NOTICE 'OK 4: fallo temporal programa reintento.';
  UPDATE public.envios_gobernanza SET proximo_intento=clock_timestamp()-interval '1 second' WHERE id_envio=e;
  SELECT * INTO STRICT r FROM public.reclamar_correos_gobernanza(1);
  IF r.id_envio<>e OR r.intento<>2 THEN RAISE EXCEPTION 'FALLO segundo intento.'; END IF;
  b:=public.finalizar_correo_gobernanza(e,2,'aceptado');
  IF NOT b OR NOT EXISTS(SELECT 1 FROM public.envios_gobernanza WHERE id_envio=e AND estado='enviado' AND fecha_envio IS NOT NULL AND proximo_intento IS NULL) THEN RAISE EXCEPTION 'FALLO aceptacion.'; END IF;
  RAISE NOTICE 'OK 5: aceptacion SMTP registrada.';
  IF EXISTS(SELECT 1 FROM public.reclamar_correos_gobernanza(1)) THEN RAISE EXCEPTION 'FALLO reenvio.'; END IF;
  RAISE NOTICE 'OK 6: correo aceptado no vuelve a enviarse.';
  ev:=privado.gobernanza_evento(s,u,'actualizacion_prueba','{}'::jsonb,ARRAY[u]);
  SELECT id_envio INTO STRICT e FROM public.envios_gobernanza WHERE id_evento=ev AND canal='correo';
  SELECT * INTO STRICT r FROM public.reclamar_correos_gobernanza(1);
  UPDATE public.envios_gobernanza SET proximo_intento=clock_timestamp()-interval '1 second' WHERE id_envio=e;
  IF EXISTS(SELECT 1 FROM public.reclamar_correos_gobernanza(1)) THEN RAISE EXCEPTION 'FALLO reenvio incierto.'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.envios_gobernanza WHERE id_envio=e AND estado='error' AND proximo_intento IS NULL) THEN RAISE EXCEPTION 'FALLO lease.'; END IF;
  RAISE NOTICE 'OK 7: entrega incierta queda para revision.';
  IF has_function_privilege('authenticated','public.reclamar_correos_gobernanza(integer)','EXECUTE') OR has_function_privilege('authenticated','public.finalizar_correo_gobernanza(uuid,integer,text)','EXECUTE') THEN RAISE EXCEPTION 'FALLO permisos.'; END IF;
  RAISE NOTICE 'OK 8: clientes sin acceso a cola SMTP.';
END $$;
ROLLBACK;
