-- Solo Docker. No contacta Firebase; resultados de proveedor simulados.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $$
DECLARE u uuid:=gen_random_uuid(); s uuid; ev uuid; e uuid; t timestamptz:=clock_timestamp(); r record; b boolean;
BEGIN
 UPDATE public.envios_gobernanza SET proximo_intento=clock_timestamp()+interval '1 day' WHERE canal='push' AND proximo_intento IS NOT NULL;
 INSERT INTO auth.users(id,email,email_confirmed_at) VALUES(u,'gov-push-'||u::text||'@espoch.edu.ec',t);
 INSERT INTO public.solicitudes_administrativas(tipo,mecanismo,estado,id_solicitante,id_afectado,motivo,fecha_creacion,fecha_resolucion,fecha_ejecucion,administradores_al_crear,total_electores,votos_requeridos,roles_anteriores,roles_posteriores)
 VALUES('renuncia','voluntario','ejecutada',u,u,'Prueba cola push',t,t,t,ARRAY[u],0,0,ARRAY[1,3]::smallint[],ARRAY[1]::smallint[]) RETURNING id_solicitud INTO s;
 ev:=privado.gobernanza_evento(s,u,'ejecutada','{}'::jsonb,ARRAY[u]);
 SELECT id_envio INTO STRICT e FROM public.envios_gobernanza WHERE id_evento=ev AND canal='push';
 SELECT * INTO STRICT r FROM public.reclamar_push_gobernanza(1);
 IF r.id_envio<>e OR r.intento<>1 OR r.id_solicitud<>s OR cardinality(r.dispositivos)<>0 THEN RAISE EXCEPTION 'FALLO reclamo o aislamiento de dispositivos.'; END IF;
 RAISE NOTICE 'OK 1: reclamo atomico, sin dispositivos ajenos.';
 IF EXISTS(SELECT 1 FROM public.reclamar_push_gobernanza(1)) THEN RAISE EXCEPTION 'FALLO reclamo doble.'; END IF;
 RAISE NOTICE 'OK 2: no se reclama dos veces.';
 b:=public.finalizar_push_gobernanza(e,2,'aceptado');
 IF b IS DISTINCT FROM false THEN RAISE EXCEPTION 'FALLO intento incorrecto.'; END IF;
 RAISE NOTICE 'OK 3: intento incorrecto no finaliza.';
 b:=public.finalizar_push_gobernanza(e,1,'sin_dispositivo');
 IF NOT b OR NOT EXISTS(SELECT 1 FROM public.envios_gobernanza WHERE id_envio=e AND estado='omitido' AND proximo_intento IS NULL) THEN RAISE EXCEPTION 'FALLO sin dispositivo.'; END IF;
 RAISE NOTICE 'OK 4: sin dispositivo finaliza como omitido.';
 ev:=privado.gobernanza_evento(s,u,'actualizacion_prueba','{}'::jsonb,ARRAY[u]);
 SELECT id_envio INTO STRICT e FROM public.envios_gobernanza WHERE id_evento=ev AND canal='push';
 SELECT * INTO STRICT r FROM public.reclamar_push_gobernanza(1);
 b:=public.finalizar_push_gobernanza(e,1,'reintentar');
 IF NOT b OR NOT EXISTS(SELECT 1 FROM public.envios_gobernanza WHERE id_envio=e AND estado='error' AND proximo_intento>clock_timestamp()) THEN RAISE EXCEPTION 'FALLO reintento.'; END IF;
 UPDATE public.envios_gobernanza SET proximo_intento=clock_timestamp()-interval '1 second' WHERE id_envio=e;
 SELECT * INTO STRICT r FROM public.reclamar_push_gobernanza(1);
 IF r.id_envio<>e OR r.intento<>2 THEN RAISE EXCEPTION 'FALLO segundo intento.'; END IF;
 RAISE NOTICE 'OK 5: fallo temporal permite reintento limitado.';
 b:=public.finalizar_push_gobernanza(e,2,'aceptado');
 IF NOT b OR NOT EXISTS(SELECT 1 FROM public.envios_gobernanza WHERE id_envio=e AND estado='enviado' AND fecha_envio IS NOT NULL AND proximo_intento IS NULL) THEN RAISE EXCEPTION 'FALLO aceptacion simulada.'; END IF;
 IF EXISTS(SELECT 1 FROM public.reclamar_push_gobernanza(1)) THEN RAISE EXCEPTION 'FALLO reenvio.'; END IF;
 RAISE NOTICE 'OK 6: aceptacion simulada registrada y sin reenvio.';
 ev:=privado.gobernanza_evento(s,u,'actualizacion_prueba_2','{}'::jsonb,ARRAY[u]);
 SELECT id_envio INTO STRICT e FROM public.envios_gobernanza WHERE id_evento=ev AND canal='push';
 SELECT * INTO STRICT r FROM public.reclamar_push_gobernanza(1);
 UPDATE public.envios_gobernanza SET proximo_intento=clock_timestamp()-interval '1 second' WHERE id_envio=e;
 IF EXISTS(SELECT 1 FROM public.reclamar_push_gobernanza(1)) THEN RAISE EXCEPTION 'FALLO reenvio incierto.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.envios_gobernanza WHERE id_envio=e AND estado='error' AND proximo_intento IS NULL) THEN RAISE EXCEPTION 'FALLO entrega incierta.'; END IF;
 RAISE NOTICE 'OK 7: entrega incierta no se reenvia.';
 IF EXISTS(SELECT 1 FROM public.envios_gobernanza WHERE id_evento=ev AND canal IN ('correo','aplicacion') AND estado<>'pendiente') THEN RAISE EXCEPTION 'FALLO aislamiento de canales.'; END IF;
 IF has_function_privilege('authenticated','public.reclamar_push_gobernanza(integer)','EXECUTE') OR has_function_privilege('anon','public.finalizar_push_gobernanza(uuid,integer,text)','EXECUTE') THEN RAISE EXCEPTION 'FALLO permisos.'; END IF;
 RAISE NOTICE 'OK 8: otros canales intactos y acceso restringido.';
END $$;
ROLLBACK;
