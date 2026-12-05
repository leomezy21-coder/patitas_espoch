-- R09/R10/R11: programar inicio con margen para avisos exactos; cerrar sin cambio si faltan.
-- Requiere SQL 43,44,46,51. No instala cron ni envia mensajes.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
CREATE OR REPLACE FUNCTION privado.gobernanza_aviso_plazo_confirmado(p_id uuid)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce((SELECT s.fecha_inicio_plazo IS NOT NULL AND EXISTS (
   SELECT 1 FROM public.eventos_gobernanza e WHERE e.id_solicitud=s.id_solicitud AND e.tipo_evento='plazo_iniciado')
 AND NOT EXISTS (
   SELECT 1 FROM (SELECT s.id_afectado AS id UNION SELECT id_usuario FROM public.electores_administrativos WHERE id_solicitud=s.id_solicitud) d
   CROSS JOIN (VALUES ('correo'),('aplicacion')) c(canal)
   WHERE NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza e USING(id_evento)
     WHERE e.id_solicitud=s.id_solicitud AND e.tipo_evento='plazo_iniciado' AND en.id_destinatario=d.id
       AND en.canal=c.canal AND en.estado='enviado' AND en.fecha_envio<=s.fecha_inicio_plazo)
 ) FROM public.solicitudes_administrativas s WHERE s.id_solicitud=p_id),false);
$$;


CREATE OR REPLACE FUNCTION privado.gobernanza_iniciar_plazo(p_id uuid,p_duracion interval DEFAULT interval '24 hours')
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE; v_ahora timestamptz;
BEGIN
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN false; END IF;
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF s.estado<>'pendiente' OR s.mecanismo NOT IN ('oposicion_12h','votacion') THEN RETURN false; END IF;
  IF s.fecha_inicio_plazo IS NOT NULL THEN RETURN true; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.eventos_gobernanza e WHERE e.id_solicitud=p_id AND e.tipo_evento='creada') THEN RETURN false; END IF;
  IF EXISTS (
    SELECT 1 FROM (SELECT s.id_afectado AS id UNION SELECT id_usuario FROM public.electores_administrativos WHERE id_solicitud=p_id) d
    CROSS JOIN (VALUES('aplicacion'),('correo')) c(canal)
    WHERE NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza e ON e.id_evento=en.id_evento
      WHERE e.id_solicitud=p_id AND e.tipo_evento='creada' AND en.id_destinatario=d.id AND en.canal=c.canal AND en.estado='enviado')
  ) THEN RETURN false; END IF;
  IF s.mecanismo='oposicion_12h' THEN p_duracion:=interval '12 hours';
  ELSIF p_duracion IS NULL OR p_duracion < interval '1 hour' OR p_duracion > interval '7 days' THEN
    RAISE EXCEPTION 'Duración de votación no válida.' USING ERRCODE='22023';
  END IF;
  v_ahora:=clock_timestamp()+interval '15 minutes';
  UPDATE public.solicitudes_administrativas SET fecha_inicio_plazo=v_ahora,fecha_limite=v_ahora+p_duracion WHERE id_solicitud=p_id;
  PERFORM privado.gobernanza_evento(p_id,NULL,'plazo_iniciado',jsonb_build_object('fecha_inicio',v_ahora,'fecha_limite',v_ahora+p_duracion),
    ARRAY[s.id_afectado,s.id_solicitante] || ARRAY(SELECT id_usuario FROM public.electores_administrativos WHERE id_solicitud=p_id));
  RETURN true;
END $$;

CREATE OR REPLACE FUNCTION privado.gobernanza_votar(p_actor uuid,p_id uuid,p_voto text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE; v_favor integer; v_total integer;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  PERFORM privado.gobernanza_exigir_actor(p_actor);
  IF p_voto IS NULL OR p_voto NOT IN ('a_favor','en_contra') THEN RAISE EXCEPTION 'Voto inválido.' USING ERRCODE='22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.electores_administrativos WHERE id_solicitud=p_id AND id_usuario=p_actor) THEN
    RAISE EXCEPTION 'No tiene derecho a votar en esta solicitud.' USING ERRCODE='42501';
  END IF;
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN 'cerrada'; END IF;
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF s.estado<>'pendiente' OR s.mecanismo<>'votacion' OR s.fecha_limite IS NULL OR clock_timestamp()>=s.fecha_limite THEN
    RAISE EXCEPTION 'La votación no está abierta.' USING ERRCODE='22023';
  END IF;
  IF clock_timestamp()<s.fecha_inicio_plazo THEN RAISE EXCEPTION 'La votación todavía no ha iniciado.' USING ERRCODE='22023'; END IF;
  IF NOT privado.gobernanza_aviso_plazo_confirmado(p_id) THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Avisos de plazo no confirmados antes del inicio.');
    RETURN 'cancelada';
  END IF;
  IF EXISTS (SELECT 1 FROM public.votos_administrativos WHERE id_solicitud=p_id AND id_usuario=p_actor) THEN
    RAISE EXCEPTION 'Ya emitió un voto irrevocable.' USING ERRCODE='22023';
  END IF;
  INSERT INTO public.votos_administrativos(id_solicitud,id_usuario,voto) VALUES(p_id,p_actor,p_voto);
  PERFORM privado.gobernanza_evento(p_id,p_actor,'voto_emitido',jsonb_build_object('voto',p_voto));
  SELECT count(*) FILTER (WHERE voto='a_favor'),count(*) INTO v_favor,v_total FROM public.votos_administrativos WHERE id_solicitud=p_id;
  IF v_favor>=s.votos_requeridos THEN
    UPDATE public.solicitudes_administrativas SET estado='aprobada',motivo_resolucion='Umbral de votos alcanzado.' WHERE id_solicitud=p_id;
    PERFORM privado.gobernanza_evento(p_id,p_actor,'aprobada',jsonb_build_object('votos_a_favor',v_favor));
    RETURN 'aprobada';
  ELSIF v_favor+s.total_electores-v_total<s.votos_requeridos THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,p_actor,'rechazada','Umbral de aprobación matemáticamente inalcanzable.');
    RETURN 'rechazada';
  END IF;
  RETURN 'pendiente';
END $$;

CREATE OR REPLACE FUNCTION privado.gobernanza_decidir_vencimiento(p_id uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  IF s.estado<>'pendiente' THEN RETURN s.estado; END IF;
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN 'cancelada'; END IF;
  IF s.fecha_inicio_plazo IS NULL OR clock_timestamp()<s.fecha_inicio_plazo THEN RETURN 'pendiente'; END IF;
  IF NOT privado.gobernanza_aviso_plazo_confirmado(p_id) THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Avisos de plazo no confirmados antes del inicio.');
    RETURN 'cancelada';
  END IF;
  IF clock_timestamp()<s.fecha_limite THEN RETURN 'pendiente'; END IF;
  IF s.mecanismo='oposicion_12h' THEN
    UPDATE public.solicitudes_administrativas SET estado='aprobada',motivo_resolucion='Plazo de oposición vencido sin rechazo.' WHERE id_solicitud=p_id;
    PERFORM privado.gobernanza_evento(p_id,NULL,'aprobada',jsonb_build_object('mecanismo','oposicion_12h'));
    RETURN 'aprobada';
  ELSIF s.mecanismo='votacion' THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'expirada','Plazo vencido sin alcanzar el umbral.');
    RETURN 'expirada';
  END IF;
  RETURN 'pendiente';
END $$;

CREATE OR REPLACE FUNCTION privado.gobernanza_ejecutar_colectiva(p_id uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  s public.solicitudes_administrativas%ROWTYPE;
  v_roles smallint[]; v_posteriores smallint[];
  v_electores uuid[]; v_esperados uuid[]; v_favor integer;
  v_ahora timestamptz; v_activo smallint; v_cuenta_activa boolean;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  IF s.estado <> 'aprobada' THEN RETURN s.estado; END IF;
  IF s.tipo NOT IN ('nombramiento','destitucion') OR s.mecanismo NOT IN ('oposicion_12h','votacion') THEN
    RAISE EXCEPTION 'Procedimiento requiere otra vía de verificación.' USING ERRCODE='42501';
  END IF;
  -- Bloqueo del perfil afectado antes de releer sus asignaciones y selección.
  SELECT p.id_rol,p.activo INTO v_activo,v_cuenta_activa
  FROM public.perfiles_usuario p WHERE p.id_usuario=s.id_afectado FOR UPDATE;
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN 'cancelada'; END IF;
  v_roles:=privado.gobernanza_roles(s.id_afectado);
  IF v_cuenta_activa IS DISTINCT FROM true OR v_roles IS DISTINCT FROM s.roles_anteriores
      OR NOT (s.id_solicitante=ANY(s.administradores_al_crear))
      OR NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id=s.id_afectado AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$') THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Cuenta, roles o participantes cambiaron.');
    RETURN 'cancelada';
  END IF;
  IF s.fecha_inicio_plazo IS NULL OR s.fecha_limite IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.eventos_gobernanza WHERE id_solicitud=p_id AND tipo_evento='aprobada'
  ) THEN RAISE EXCEPTION 'No existe decisión verificable.' USING ERRCODE='42501'; END IF;
  IF clock_timestamp()<s.fecha_inicio_plazo OR NOT privado.gobernanza_aviso_plazo_confirmado(p_id) THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Avisos de plazo no confirmados antes del inicio.');
    RETURN 'cancelada';
  END IF;
  -- Confirma entregas obligatorias; no acepta una aprobación prematura.
  IF EXISTS (
    SELECT 1 FROM (SELECT s.id_afectado AS id UNION SELECT id_usuario FROM public.electores_administrativos WHERE id_solicitud=p_id) d
    CROSS JOIN (VALUES('aplicacion'),('correo')) c(canal)
    WHERE NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza e USING(id_evento)
      WHERE e.id_solicitud=p_id AND e.tipo_evento='creada' AND en.id_destinatario=d.id AND en.canal=c.canal AND en.estado='enviado')
  ) THEN RAISE EXCEPTION 'Faltan avisos iniciales obligatorios.' USING ERRCODE='42501'; END IF;
  IF s.mecanismo='oposicion_12h' THEN
    IF s.tipo<>'destitucion' OR cardinality(s.administradores_al_crear)<>2
       OR clock_timestamp()<s.fecha_limite OR s.fecha_limite-s.fecha_inicio_plazo<>interval '12 hours' THEN
      RAISE EXCEPTION 'No ha concluido un plazo válido de oposición.' USING ERRCODE='42501';
    END IF;
  ELSE
    v_esperados:=CASE WHEN s.tipo='destitucion' THEN array_remove(s.administradores_al_crear,s.id_afectado) ELSE s.administradores_al_crear END;
    SELECT coalesce(array_agg(id_usuario ORDER BY id_usuario),ARRAY[]::uuid[]) INTO v_electores
      FROM public.electores_administrativos WHERE id_solicitud=p_id;
    SELECT count(*)::integer INTO v_favor FROM public.votos_administrativos
      WHERE id_solicitud=p_id AND voto='a_favor' AND fecha_voto>=s.fecha_inicio_plazo AND fecha_voto<s.fecha_limite;
    IF v_electores IS DISTINCT FROM v_esperados OR cardinality(v_electores)<>s.total_electores
       OR s.total_electores<2 OR s.votos_requeridos<>greatest(2,ceil(s.total_electores*0.75)::integer)
       OR v_favor<s.votos_requeridos OR s.id_afectado=ANY(v_electores) THEN
      RAISE EXCEPTION 'Electorado o votos insuficientes.' USING ERRCODE='42501';
    END IF;
  END IF;
  IF s.tipo='destitucion' THEN
    IF NOT (3::smallint=ANY(v_roles)) OR NOT (s.id_afectado=ANY(s.administradores_al_crear))
       OR privado.bloquear_administradores_activos(s.id_afectado)<1 THEN
      PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Retiro incompatible con protección administrativa.'); RETURN 'cancelada';
    END IF;
    v_posteriores:=array_remove(v_roles,3::smallint);
  ELSE
    IF 3::smallint=ANY(v_roles) THEN
      PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','El candidato ya posee rol administrador.'); RETURN 'cancelada';
    END IF;
    v_posteriores:=array_append(v_roles,3::smallint);
  END IF;
  v_ahora:=clock_timestamp();
  -- Cierra la solicitud ANTES del cambio para que el trigger de congelación
  -- no lo bloquee. El bloqueo común sigue adquirido; todo es atómico y no
  -- hay excepción capturada que permita confirmar un cambio incompleto.
  UPDATE public.solicitudes_administrativas SET estado='ejecutada',fecha_resolucion=v_ahora,
    fecha_ejecucion=v_ahora,roles_posteriores=v_posteriores WHERE id_solicitud=p_id AND estado='aprobada';
  IF NOT FOUND THEN RAISE EXCEPTION 'La decisión cambió.' USING ERRCODE='40001'; END IF;
  IF s.tipo='destitucion' THEN
    IF v_activo=3 THEN UPDATE public.perfiles_usuario SET id_rol=1 WHERE id_usuario=s.id_afectado; END IF;
    UPDATE public.usuario_roles SET activo=false WHERE id_usuario=s.id_afectado AND id_rol=3 AND activo IS TRUE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Asignación no disponible.'; END IF;
  ELSE
    INSERT INTO public.usuario_roles(id_usuario,id_rol,activo,asignado_por,fecha_asignacion)
    VALUES(s.id_afectado,3,true,s.id_solicitante,v_ahora)
    ON CONFLICT(id_usuario,id_rol) DO UPDATE SET activo=true,asignado_por=excluded.asignado_por,fecha_asignacion=excluded.fecha_asignacion;
  END IF;
  IF privado.gobernanza_roles(s.id_afectado) IS DISTINCT FROM v_posteriores THEN
    RAISE EXCEPTION 'Resultado de roles inesperado.';
  END IF;
  INSERT INTO public.bitacora_cambio_roles(id_administrador,id_usuario_afectado,rol_anterior,rol_nuevo,fecha_cambio,accion)
  VALUES(s.id_solicitante,s.id_afectado,CASE WHEN s.tipo='destitucion' THEN 3 ELSE 1 END,
    CASE WHEN s.tipo='destitucion' THEN 1 ELSE 3 END,v_ahora,CASE WHEN s.tipo='destitucion' THEN 'retiro' ELSE 'asignacion' END);
  PERFORM privado.gobernanza_evento(p_id,NULL,'ejecutada',jsonb_build_object('tipo',s.tipo,'roles_anteriores',v_roles,
    'roles_posteriores',v_posteriores,'motivo',s.motivo,'fecha_ejecucion',v_ahora),
    ARRAY[s.id_solicitante,s.id_afectado] || s.administradores_al_crear);
  RETURN 'ejecutada';
END $$;

CREATE OR REPLACE FUNCTION privado.gobernanza_publicar_aviso_aplicacion(p_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  en public.envios_gobernanza%ROWTYPE;
  ev public.eventos_gobernanza%ROWTYPE;
  s public.solicitudes_administrativas%ROWTYPE;
  v_titulo text; v_mensaje text; v_tipo text;
BEGIN
  SELECT * INTO en FROM public.envios_gobernanza WHERE id_envio=p_id FOR UPDATE;
  IF NOT FOUND OR en.canal<>'aplicacion' THEN RETURN false; END IF;
  IF en.estado='enviado' THEN RETURN true; END IF;
  IF en.estado NOT IN ('pendiente','error') THEN RETURN false; END IF;
  SELECT * INTO STRICT ev FROM public.eventos_gobernanza WHERE id_evento=en.id_evento;
  SELECT * INTO STRICT s FROM public.solicitudes_administrativas WHERE id_solicitud=ev.id_solicitud;
  IF NOT EXISTS (SELECT 1 FROM public.perfiles_usuario WHERE id_usuario=en.id_destinatario AND activo IS TRUE) THEN
    UPDATE public.envios_gobernanza SET estado='omitido',intentos=intentos+1,
      fecha_ultimo_intento=clock_timestamp(),proximo_intento=NULL,ultimo_error='Cuenta inactiva.' WHERE id_envio=p_id;
    RETURN false;
  END IF;
  v_tipo:=CASE s.tipo WHEN 'destitucion' THEN 'Retiro administrativo' WHEN 'nombramiento' THEN 'Nombramiento administrativo' ELSE 'Renuncia administrativa' END;
  v_titulo:=v_tipo||' - '||CASE ev.tipo_evento
    WHEN 'creada' THEN 'Nueva solicitud' WHEN 'plazo_iniciado' THEN 'Plazo programado'
    WHEN 'ejecutada' THEN 'Operación ejecutada' WHEN 'rechazada' THEN 'Solicitud rechazada'
    WHEN 'cancelada' THEN 'Solicitud cancelada' WHEN 'expirada' THEN 'Solicitud expirada'
    WHEN 'aprobada' THEN 'Solicitud aprobada' ELSE 'Actualización' END;
  v_mensaje:=CASE ev.tipo_evento
    WHEN 'creada' THEN 'Se registró una solicitud administrativa. El plazo se iniciará después de los avisos obligatorios. Los permisos actuales se conservan.'
    WHEN 'plazo_iniciado' THEN 'El plazo está programado. Consulte la solicitud. Inicio (Ecuador): '||to_char(s.fecha_inicio_plazo AT TIME ZONE 'America/Guayaquil','DD/MM/YYYY HH24:MI:SS')||'. Límite (Ecuador): '||to_char(s.fecha_limite AT TIME ZONE 'America/Guayaquil','DD/MM/YYYY HH24:MI:SS')||'. El procedimiento se cancela si faltan avisos obligatorios.'
    WHEN 'ejecutada' THEN 'Se ejecutó una decisión administrativa. La cuenta no ha sido eliminada; los demás roles se conservan.'
    WHEN 'rechazada' THEN 'La solicitud fue rechazada. No se modificaron los permisos por esta solicitud.'
    WHEN 'cancelada' THEN 'La solicitud fue cancelada.'
    WHEN 'expirada' THEN 'La solicitud terminó sin alcanzar la aprobación necesaria.'
    ELSE 'Consulte el estado de la solicitud administrativa.' END;
  v_mensaje:=v_mensaje||' Referencia: '||s.id_solicitud::text;
  -- UUID del envío como ID estable: una fila de cola = una notificación interna.
  -- No se reutiliza el canal FCM de incidencias ni se inventa una incidencia.
  INSERT INTO public.notificaciones(id_notificacion,id_usuario,id_incidencia,id_avistamiento,titulo,mensaje,leida,estado_envio,fecha_envio)
    VALUES(en.id_envio,en.id_destinatario,NULL,NULL,left(v_titulo,150),v_mensaje,false,'enviado',clock_timestamp());
  UPDATE public.envios_gobernanza SET estado='enviado',intentos=intentos+1,
    fecha_ultimo_intento=clock_timestamp(),fecha_envio=clock_timestamp(),proximo_intento=NULL,
    referencia_externa=en.id_envio::text,ultimo_error=NULL WHERE id_envio=p_id;
  RETURN true;
END $$;

CREATE OR REPLACE FUNCTION public.procesar_plazos_gobernanza()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE; v_estado text; v_inicio boolean;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada') FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('estado','sin_solicitudes'); END IF;
  IF s.mecanismo NOT IN ('oposicion_12h','votacion') THEN RAISE EXCEPTION 'Procedimiento no colectivo.' USING ERRCODE='42501'; END IF;
  IF NOT privado.gobernanza_composicion_valida(s.id_solicitud) THEN RETURN jsonb_build_object('estado','cancelada'); END IF;
  IF s.estado='pendiente' AND s.fecha_inicio_plazo IS NULL THEN
    IF clock_timestamp()>=s.fecha_creacion+interval '24 hours' THEN
      PERFORM privado.gobernanza_cerrar_sin_cambio(s.id_solicitud,NULL,'cancelada','No se completaron los avisos iniciales en 24 horas.');
      RETURN jsonb_build_object('estado','cancelada');
    END IF;
    v_inicio:=privado.gobernanza_iniciar_plazo(s.id_solicitud);
    RETURN jsonb_build_object('estado','pendiente','plazo_programado',v_inicio);
  END IF;
  v_estado:=privado.gobernanza_decidir_vencimiento(s.id_solicitud);
  IF v_estado='aprobada' THEN v_estado:=privado.gobernanza_ejecutar_colectiva(s.id_solicitud); END IF;
  RETURN jsonb_build_object('estado',v_estado);
END $$;
REVOKE ALL ON FUNCTION privado.gobernanza_aviso_plazo_confirmado(uuid), privado.gobernanza_iniciar_plazo(uuid,interval), privado.gobernanza_votar(uuid,uuid,text), privado.gobernanza_decidir_vencimiento(uuid), privado.gobernanza_ejecutar_colectiva(uuid), privado.gobernanza_publicar_aviso_aplicacion(uuid), public.procesar_plazos_gobernanza() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.procesar_plazos_gobernanza() TO service_role;
DO $$ BEGIN
 IF has_function_privilege('anon','public.procesar_plazos_gobernanza()','EXECUTE') OR has_function_privilege('authenticated','public.procesar_plazos_gobernanza()','EXECUTE') OR NOT has_function_privilege('service_role','public.procesar_plazos_gobernanza()','EXECUTE') THEN RAISE EXCEPTION 'Permisos incorrectos.'; END IF;
 RAISE NOTICE 'OK: procesamiento de plazos restringido al servidor.';
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
