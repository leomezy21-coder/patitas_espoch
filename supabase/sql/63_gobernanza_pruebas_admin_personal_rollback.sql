-- SOLO DOCKER. Regresión individual y colectiva para SQL 62.
-- SOLO DOCKER. La identidad se SIMULA invocando el núcleo como postgres.
-- No prueba reautenticación real, Edge Function ni entrega de correo.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $$
DECLARE a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
  u uuid; s uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); q uuid; n integer;
  v_resultado uuid; v_roles smallint[]; v_rol_activo smallint; v_total_admins integer;
BEGIN
  IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
    RAISE EXCEPTION 'Existe solicitud abierta; no ejecutar prueba.';
  END IF;
  FOREACH u IN ARRAY ARRAY[a,b,c] LOOP
    INSERT INTO auth.users(id,email) VALUES(u,'gov-ind-'||u::text||'@espoch.edu.ec');
  END LOOP;
  INSERT INTO public.usuario_roles(id_usuario,id_rol,activo) VALUES(a,3,true),(c,2,true);
  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=a;
  UPDATE public.perfiles_usuario SET id_rol=1 WHERE id_rol=3 AND id_usuario<>a;
  UPDATE public.usuario_roles SET activo=false WHERE id_rol=3 AND activo AND id_usuario<>a;
  IF cardinality(privado.gobernanza_administradores())<>1 THEN RAISE EXCEPTION 'Fixture inválida.'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) r
      WHERE has_function_privilege(r,'privado.gobernanza_ejecutar_individual_verificada(uuid,uuid,uuid,text,text)','EXECUTE')) THEN
    RAISE EXCEPTION 'FALLO: acceso directo.'; END IF;
  RAISE NOTICE 'OK 1: núcleo individual cerrado a roles API.';
  n:=privado.gobernanza_regularizar_personal_admin(a);
  IF n<>1 OR privado.gobernanza_roles(a) IS DISTINCT FROM ARRAY[1,2,3]::smallint[]
     OR (SELECT id_rol FROM public.perfiles_usuario WHERE id_usuario=a)<>3 THEN RAISE EXCEPTION 'FALLO: regularización.'; END IF;
  n:=privado.gobernanza_regularizar_personal_admin(a);
  IF n<>0 OR (SELECT count(*) FROM public.bitacora_cambio_roles WHERE id_usuario_afectado=a AND rol_nuevo=2 AND accion='asignacion')<>1 THEN RAISE EXCEPTION 'FALLO: regularización duplicada.'; END IF;
  RAISE NOTICE 'OK adicional: regularización conserva selección, audita y es idempotente.';

  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),a,a,'renuncia','Prueba último administrador');
    RAISE EXCEPTION 'FALLO: renuncia del último administrador.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  RAISE NOTICE 'OK 2: último administrador no puede renunciar.';
  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),b,c,'nombramiento','Prueba sin permiso');
    RAISE EXCEPTION 'FALLO: usuario no administrador pudo nombrar.';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),a,b,'nombramiento',' ');
    RAISE EXCEPTION 'FALLO: motivo vacío.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  RAISE NOTICE 'OK 3: rol administrativo activo y motivo obligatorios.';
  v_resultado:=privado.gobernanza_ejecutar_individual_verificada(s,a,b,'nombramiento','Nombramiento ficticio');
  v_roles:=privado.gobernanza_roles(b);
  SELECT id_rol INTO v_rol_activo FROM public.perfiles_usuario WHERE id_usuario=b;
  v_total_admins:=cardinality(privado.gobernanza_administradores());
  IF v_resultado IS DISTINCT FROM s OR v_roles IS DISTINCT FROM ARRAY[1,2,3]::smallint[]
    OR v_rol_activo IS DISTINCT FROM 1::smallint OR v_total_admins IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'FALLO: nombramiento único. ID correcto: %, roles: %, rol activo: %, administradores: %',
      v_resultado IS NOT DISTINCT FROM s,v_roles,v_rol_activo,v_total_admins;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE id_solicitud=s AND roles_anteriores=ARRAY[1]::smallint[] AND roles_posteriores=ARRAY[1,2,3]::smallint[]) OR
     (SELECT count(*) FROM public.bitacora_cambio_roles WHERE id_usuario_afectado=b AND rol_nuevo=2 AND accion='asignacion')<>1 THEN RAISE EXCEPTION 'FALLO: auditoría rol 2.'; END IF;
  RAISE NOTICE 'OK 4: nombramiento excepcional simulado conserva roles y selección.';
  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),a,c,'nombramiento','Prueba colectiva obligatoria');
    RAISE EXCEPTION 'FALLO: nombramiento directo con dos administradores.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  RAISE NOTICE 'OK 5: con dos administradores se exige aprobación colectiva.';
  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=b;
  q:=privado.gobernanza_crear_colectiva(a,b,'destitucion','Bloqueo temporal ficticio');
  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),b,b,'renuncia','Prueba congelación');
    RAISE EXCEPTION 'FALLO: renuncia durante procedimiento abierto.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM privado.gobernanza_oponerse(b,q);
  RAISE NOTICE 'OK 6: se conserva composición mientras existe solicitud abierta.';
  -- Primero ejecutar la operación; después observar el estado en sentencias separadas.
  v_resultado:=privado.gobernanza_ejecutar_individual_verificada(t,b,b,'renuncia','Renuncia ficticia');
  v_roles:=privado.gobernanza_roles(b);
  SELECT id_rol INTO v_rol_activo FROM public.perfiles_usuario WHERE id_usuario=b;
  v_total_admins:=cardinality(privado.gobernanza_administradores());
  RAISE NOTICE 'Diagnóstico renuncia: ID correcto=%, roles=%, rol activo=%, administradores=%',
    v_resultado IS NOT DISTINCT FROM t,v_roles,v_rol_activo,v_total_admins;
  IF v_resultado IS DISTINCT FROM t OR v_roles IS DISTINCT FROM ARRAY[1,2]::smallint[]
    OR v_rol_activo IS DISTINCT FROM 1::smallint OR v_total_admins IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'FALLO: renuncia. ID correcto: %, roles: %, rol activo: %, administradores: %',
      v_resultado IS NOT DISTINCT FROM t,v_roles,v_rol_activo,v_total_admins;
  END IF;
  RAISE NOTICE 'OK 7: renuncia simulada conserva general y personal; rol activo vuelve a general.';
  IF privado.gobernanza_ejecutar_individual_verificada(t,b,b,'renuncia','Renuncia ficticia') IS DISTINCT FROM t THEN
    RAISE EXCEPTION 'FALLO: reintento.'; END IF;
  SELECT count(*) INTO n FROM public.eventos_gobernanza WHERE id_solicitud=t AND tipo_evento='ejecutada';
  IF n<>1 OR (SELECT count(*) FROM public.bitacora_cambio_roles WHERE id_usuario_afectado=b AND accion='retiro' AND rol_anterior=3)<>1
    OR NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza ev USING(id_evento)
       WHERE ev.id_solicitud=t AND ev.tipo_evento='ejecutada' AND en.id_destinatario=b AND en.canal='correo' AND en.estado='pendiente')
    OR NOT EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE id_solicitud=t AND fecha_verificacion_identidad IS NOT NULL AND estado='ejecutada') THEN
    RAISE EXCEPTION 'FALLO: auditoría, idempotencia o aviso.'; END IF;
  RAISE NOTICE 'OK 8: auditoría, idempotencia y cola de correo (simulados).';
END $$;
ROLLBACK;
SELECT count(*) AS solicitudes_existentes FROM public.solicitudes_administrativas;


-- SOLO DOCKER. Pruebas del SQL 57; reloj simulado exclusivamente por datos ficticios.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $$
DECLARE a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid(); u uuid;
 s uuid; t timestamptz; v jsonb; r text; aviso uuid;
BEGIN
 IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN RAISE EXCEPTION 'Hay una solicitud abierta; no ejecutar pruebas.'; END IF;
 FOREACH u IN ARRAY ARRAY[a,b,c] LOOP
   INSERT INTO auth.users(id,email) VALUES(u,'gov-plazo-'||u::text||'@espoch.edu.ec');
 END LOOP;
 INSERT INTO public.usuario_roles(id_usuario,id_rol,activo) VALUES(a,3,true),(a,2,true),(b,3,true),(b,2,true);
 UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario IN(a,b);
 UPDATE public.perfiles_usuario SET id_rol=1 WHERE id_rol=3 AND id_usuario NOT IN(a,b);
 UPDATE public.usuario_roles SET activo=false WHERE id_rol=3 AND activo AND id_usuario NOT IN(a,b);
 IF cardinality(privado.gobernanza_administradores())<>2 THEN RAISE EXCEPTION 'Fixture inválida.'; END IF;
 IF has_function_privilege('authenticated','public.procesar_plazos_gobernanza()','EXECUTE') OR has_function_privilege('anon','public.procesar_plazos_gobernanza()','EXECUTE') OR NOT has_function_privilege('service_role','public.procesar_plazos_gobernanza()','EXECUTE') THEN RAISE EXCEPTION 'FALLO 1: permisos.'; END IF;
 RAISE NOTICE 'OK 1: procesamiento reservado al servidor.';
 s:=privado.gobernanza_crear_colectiva(a,b,'destitucion','Prueba avisos no confirmados');
 v:=public.procesar_plazos_gobernanza();
 IF v->>'plazo_programado'<>'false' OR (SELECT fecha_inicio_plazo FROM public.solicitudes_administrativas WHERE id_solicitud=s) IS NOT NULL THEN RAISE EXCEPTION 'FALLO 2: programó sin avisos.'; END IF;
 RAISE NOTICE 'OK 2: sin avisos iniciales no programa el plazo.';
 UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp() FROM public.eventos_gobernanza e WHERE en.id_evento=e.id_evento AND e.id_solicitud=s AND e.tipo_evento='creada' AND en.canal IN ('aplicacion','correo');
 v:=public.procesar_plazos_gobernanza();
 SELECT fecha_inicio_plazo INTO t FROM public.solicitudes_administrativas WHERE id_solicitud=s;
 IF v->>'plazo_programado'<>'true' OR t<=clock_timestamp() OR NOT EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE id_solicitud=s AND fecha_limite=t+interval '12 hours') OR NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza e USING(id_evento) WHERE e.id_solicitud=s AND e.tipo_evento='plazo_iniciado' AND en.id_destinatario=b AND en.canal='correo') THEN RAISE EXCEPTION 'FALLO 3: plazo o cola.'; END IF;
 PERFORM public.procesar_plazos_gobernanza();
 IF (SELECT count(*) FROM public.eventos_gobernanza WHERE id_solicitud=s AND tipo_evento='plazo_iniciado')<>1 THEN RAISE EXCEPTION 'FALLO 3: duplicado.'; END IF;
 SELECT en.id_envio INTO STRICT aviso FROM public.envios_gobernanza en JOIN public.eventos_gobernanza e USING(id_evento) WHERE e.id_solicitud=s AND e.tipo_evento='plazo_iniciado' AND en.id_destinatario=b AND en.canal='aplicacion';
 IF NOT privado.gobernanza_publicar_aviso_aplicacion(aviso) THEN RAISE EXCEPTION 'FALLO 3: aviso interno.'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.notificaciones WHERE id_notificacion=aviso AND strpos(mensaje,to_char((t+interval '12 hours') AT TIME ZONE 'America/Guayaquil','DD/MM/YYYY HH24:MI:SS'))>0) THEN RAISE EXCEPTION 'FALLO 3: fecha no comunicada.'; END IF;
 RAISE NOTICE 'OK 3: plazo exacto de 12 horas y aviso sin duplicados.';
 -- Simular que pasó el instante de inicio, sin confirmación del segundo aviso.
 t:=clock_timestamp()-interval '1 hour';
 UPDATE public.solicitudes_administrativas SET fecha_creacion=t-interval '1 hour',fecha_inicio_plazo=t,fecha_limite=t+interval '12 hours' WHERE id_solicitud=s;
 v:=public.procesar_plazos_gobernanza();
 IF v->>'estado'<>'cancelada' OR NOT (3::smallint=ANY(privado.gobernanza_roles(b))) THEN RAISE EXCEPTION 'FALLO 4: cancelación segura.'; END IF;
 RAISE NOTICE 'OK 4: aviso con fecha no confirmado cancela sin destituir.';
 -- La oposición antes del inicio también protege al afectado.
 s:=privado.gobernanza_crear_colectiva(a,b,'destitucion','Prueba oposición anticipada');
 IF NOT privado.gobernanza_oponerse(b,s) THEN RAISE EXCEPTION 'FALLO 5: oposición.'; END IF;
 v:=public.procesar_plazos_gobernanza();
 IF v->>'estado'<>'sin_solicitudes' OR NOT (3::smallint=ANY(privado.gobernanza_roles(b))) THEN RAISE EXCEPTION 'FALLO 5: rol.'; END IF;
 RAISE NOTICE 'OK 5: oposición anticipada conserva permisos.';
 -- Invertir participantes para no infringir bloqueo de 24 horas tras rechazo.
 s:=privado.gobernanza_crear_colectiva(b,a,'destitucion','Prueba vencimiento con avisos');
 UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp() FROM public.eventos_gobernanza e WHERE en.id_evento=e.id_evento AND e.id_solicitud=s AND e.tipo_evento='creada' AND en.canal IN ('aplicacion','correo');
 PERFORM public.procesar_plazos_gobernanza();
 t:=clock_timestamp()-interval '13 hours';
 UPDATE public.solicitudes_administrativas SET fecha_creacion=t-interval '1 hour',fecha_inicio_plazo=t,fecha_limite=t+interval '12 hours' WHERE id_solicitud=s;
 UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=t-interval '1 minute' FROM public.eventos_gobernanza e WHERE en.id_evento=e.id_evento AND e.id_solicitud=s AND e.tipo_evento='plazo_iniciado' AND en.canal IN ('aplicacion','correo');
 v:=public.procesar_plazos_gobernanza();
 IF v->>'estado'<>'ejecutada' OR privado.gobernanza_roles(a) IS DISTINCT FROM ARRAY[1,2]::smallint[] OR cardinality(privado.gobernanza_administradores())<>1 THEN RAISE EXCEPTION 'FALLO 6: ejecución.'; END IF;
 v:=public.procesar_plazos_gobernanza();
 IF v->>'estado'<>'sin_solicitudes' OR (SELECT count(*) FROM public.eventos_gobernanza WHERE id_solicitud=s AND tipo_evento='ejecutada')<>1 THEN RAISE EXCEPTION 'FALLO 6: idempotencia.'; END IF;
 RAISE NOTICE 'OK 6: vencimiento ejecutado una sola vez; último administrador protegido.';
 -- Recuperar dos administradores ficticios y verificar votaciones.
 UPDATE public.usuario_roles SET activo=true WHERE id_usuario=a AND id_rol=3;
 UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=a;
 s:=privado.gobernanza_crear_colectiva(a,c,'nombramiento','Prueba voto programado');
 UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp() FROM public.eventos_gobernanza e WHERE en.id_evento=e.id_evento AND e.id_solicitud=s AND e.tipo_evento='creada' AND en.canal IN ('aplicacion','correo');
 PERFORM public.procesar_plazos_gobernanza();
 BEGIN
   PERFORM privado.gobernanza_votar(a,s,'a_favor');
   RAISE EXCEPTION 'FALLO 7: voto anticipado.';
 EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
 END;
 IF EXISTS (SELECT 1 FROM public.votos_administrativos WHERE id_solicitud=s) THEN RAISE EXCEPTION 'FALLO 7: voto guardado.'; END IF;
 RAISE NOTICE 'OK 7: votación no admite votos antes del inicio.';
 t:=clock_timestamp()-interval '1 minute';
 UPDATE public.solicitudes_administrativas SET fecha_creacion=t-interval '1 hour',fecha_inicio_plazo=t,fecha_limite=t+interval '24 hours' WHERE id_solicitud=s;
 UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=t-interval '1 minute' FROM public.eventos_gobernanza e WHERE en.id_evento=e.id_evento AND e.id_solicitud=s AND e.tipo_evento='plazo_iniciado' AND en.canal IN ('aplicacion','correo');
 r:=privado.gobernanza_votar(a,s,'a_favor');
 IF r<>'pendiente' THEN RAISE EXCEPTION 'FALLO 8: primer voto.'; END IF;
 r:=privado.gobernanza_votar(b,s,'a_favor');
 IF r<>'aprobada' THEN RAISE EXCEPTION 'FALLO 8: segundo voto.'; END IF;
 v:=public.procesar_plazos_gobernanza();
 IF v->>'estado'<>'ejecutada' OR privado.gobernanza_roles(c) IS DISTINCT FROM ARRAY[1,2,3]::smallint[] THEN RAISE EXCEPTION 'FALLO 8: nombramiento.'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE id_solicitud=s AND roles_anteriores=ARRAY[1]::smallint[] AND roles_posteriores=ARRAY[1,2,3]::smallint[]) OR
    (SELECT count(*) FROM public.bitacora_cambio_roles WHERE id_usuario_afectado=c AND rol_nuevo=2 AND accion='asignacion')<>1 THEN RAISE EXCEPTION 'FALLO: auditoría colectiva del rol 2.'; END IF;
 RAISE NOTICE 'OK 8: votación válida ejecuta nombramiento colectivo y registra rol 2.';
END $$;
ROLLBACK;
