-- R08-R11: administrador incluye Personal Autorizado. Requiere SQL 57 y 59.
-- No modifica la selección activa, no cambia los plazos ni expone RPC nuevas.
-- La regularización de cuentas existentes es explícita y auditada.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $$ BEGIN
 IF to_regprocedure('privado.gobernanza_aviso_plazo_confirmado(uuid)') IS NULL OR
    to_regprocedure('privado.gobernanza_usuario_sesion()') IS NULL THEN
   RAISE EXCEPTION 'Faltan SQL 57 y 59.';
 END IF;
 PERFORM privado.bloquear_administradores_activos(NULL);
 IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
   RAISE EXCEPTION 'Hay una solicitud abierta. No cambiar reglas hasta finalizarla.';
 END IF;
END $$;

-- Solo el núcleo de nombramientos y el mantenimiento explícito invocan este auxiliar.
CREATE OR REPLACE FUNCTION privado.gobernanza_asignar_personal_base(p_actor uuid,p_afectado uuid,p_fecha timestamptz)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_actor IS NULL OR p_afectado IS NULL OR p_fecha IS NULL THEN RAISE EXCEPTION 'Datos de asignación incompletos.'; END IF;
 INSERT INTO public.usuario_roles(id_usuario,id_rol,activo,asignado_por,fecha_asignacion)
 VALUES(p_afectado,2,true,p_actor,p_fecha)
 ON CONFLICT(id_usuario,id_rol) DO UPDATE SET activo=true,asignado_por=excluded.asignado_por,fecha_asignacion=excluded.fecha_asignacion
 WHERE public.usuario_roles.activo IS DISTINCT FROM true;
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO public.bitacora_cambio_roles(id_administrador,id_usuario_afectado,rol_anterior,rol_nuevo,fecha_cambio,accion)
 VALUES(p_actor,p_afectado,1,2,p_fecha,'asignacion');
 RETURN true;
END $$;

-- Mantenimiento reservado a postgres: el operador identifica al administrador que autoriza.
-- No activa cuentas ni cambia su rol seleccionado; no modifica solicitudes históricas.
CREATE OR REPLACE FUNCTION privado.gobernanza_regularizar_personal_admin(p_actor uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_usuario uuid; v_total integer:=0;
BEGIN
 PERFORM privado.bloquear_administradores_activos(NULL);
 PERFORM privado.gobernanza_exigir_actor(p_actor);
 IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
   RAISE EXCEPTION 'Hay una solicitud administrativa abierta.' USING ERRCODE='22023';
 END IF;
 FOR v_usuario IN SELECT ur.id_usuario FROM public.usuario_roles ur WHERE ur.id_rol=3 AND ur.activo IS TRUE ORDER BY ur.id_usuario
 LOOP
   PERFORM 1 FROM public.perfiles_usuario WHERE id_usuario=v_usuario FOR UPDATE;
   IF privado.gobernanza_asignar_personal_base(p_actor,v_usuario,clock_timestamp()) THEN v_total:=v_total+1; END IF;
 END LOOP;
 RETURN v_total;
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
    v_posteriores:=ARRAY[1,2,3]::smallint[];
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
    PERFORM privado.gobernanza_asignar_personal_base(s.id_solicitante,s.id_afectado,v_ahora);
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

CREATE OR REPLACE FUNCTION privado.gobernanza_ejecutar_individual_verificada(
  p_id uuid,p_actor uuid,p_afectado uuid,p_tipo text,p_motivo text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  v_admins uuid[]; v_roles smallint[]; v_posteriores smallint[];
  v_mecanismo text; v_ahora timestamptz; v_activo smallint;
  s public.solicitudes_administrativas%ROWTYPE;
BEGIN
  IF p_id IS NULL OR p_actor IS NULL OR p_afectado IS NULL OR p_tipo IS NULL
    OR p_tipo NOT IN ('renuncia','nombramiento') OR p_motivo IS NULL
    OR char_length(btrim(p_motivo)) NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'Solicitud inválida o motivo obligatorio.' USING ERRCODE='22023';
  END IF;
  v_admins:=privado.gobernanza_administradores();
  -- Un identificador de operación permite reintentar sin duplicar auditoría.
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF FOUND THEN
    IF s.estado='ejecutada' AND s.id_solicitante=p_actor AND s.id_afectado=p_afectado
       AND s.tipo=p_tipo AND s.mecanismo IN ('voluntario','administrador_unico')
       AND s.motivo=btrim(p_motivo) THEN RETURN p_id; END IF;
    RAISE EXCEPTION 'Identificador de operación ya utilizado.' USING ERRCODE='22023';
  END IF;
  -- Bloquea perfiles en orden estable y vuelve a comprobar rol activo y cuenta.
  PERFORM p.id_usuario FROM public.perfiles_usuario p
  WHERE p.id_usuario IN (p_actor,p_afectado) ORDER BY p.id_usuario FOR UPDATE;
  PERFORM privado.gobernanza_exigir_actor(p_actor);
  IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
    RAISE EXCEPTION 'Existe una solicitud administrativa abierta.' USING ERRCODE='22023';
  END IF;
  SELECT p.id_rol INTO v_activo FROM public.perfiles_usuario p JOIN auth.users u ON u.id=p.id_usuario
    WHERE p.id_usuario=p_afectado AND p.activo IS TRUE AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$';
  IF v_activo IS NULL THEN RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE='22023'; END IF;
  v_roles:=privado.gobernanza_roles(p_afectado);
  IF NOT (1::smallint=ANY(v_roles)) THEN RAISE EXCEPTION 'Falta rol general obligatorio.' USING ERRCODE='22023'; END IF;
  IF p_tipo='renuncia' THEN
    IF p_actor<>p_afectado OR NOT (3::smallint=ANY(v_roles)) THEN
      RAISE EXCEPTION 'Solo se admite renunciar al propio rol administrador.' USING ERRCODE='42501';
    END IF;
    IF privado.bloquear_administradores_activos(p_actor)<1 THEN
      RAISE EXCEPTION 'Debe permanecer al menos un administrador activo.' USING ERRCODE='22023';
    END IF;
    v_mecanismo:='voluntario'; v_posteriores:=array_remove(v_roles,3::smallint);
  ELSE
    IF cardinality(v_admins)<>1 OR v_admins[1]<>p_actor THEN
      RAISE EXCEPTION 'El nombramiento debe someterse a aprobación colectiva.' USING ERRCODE='22023';
    END IF;
    IF p_actor=p_afectado OR 3::smallint=ANY(v_roles) THEN
      RAISE EXCEPTION 'El candidato ya posee rol administrador o es el solicitante.' USING ERRCODE='22023';
    END IF;
    v_mecanismo:='administrador_unico'; v_posteriores:=ARRAY[1,2,3]::smallint[];
  END IF;
  v_ahora:=clock_timestamp();
  -- Marca temporal del núcleo; la futura frontera confiable debe haber verificado
  -- realmente la identidad inmediatamente antes de llamar. No aceptar bool del cliente.
  INSERT INTO public.solicitudes_administrativas(id_solicitud,tipo,mecanismo,estado,id_solicitante,id_afectado,motivo,
    fecha_creacion,fecha_verificacion_identidad,fecha_resolucion,fecha_ejecucion,administradores_al_crear,
    total_electores,votos_requeridos,roles_anteriores,roles_posteriores,motivo_resolucion)
  VALUES(p_id,p_tipo,v_mecanismo,'ejecutada',p_actor,p_afectado,btrim(p_motivo),v_ahora,v_ahora,v_ahora,v_ahora,
    v_admins,0,0,v_roles,v_posteriores,'Procedimiento individual verificado.');
  IF p_tipo='renuncia' THEN
    IF v_activo=3 THEN UPDATE public.perfiles_usuario SET id_rol=1 WHERE id_usuario=p_actor; END IF;
    UPDATE public.usuario_roles SET activo=false WHERE id_usuario=p_actor AND id_rol=3 AND activo IS TRUE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Asignación administrativa inexistente.'; END IF;
  ELSE
    PERFORM privado.gobernanza_asignar_personal_base(p_actor,p_afectado,v_ahora);
    INSERT INTO public.usuario_roles(id_usuario,id_rol,activo,asignado_por,fecha_asignacion)
    VALUES(p_afectado,3,true,p_actor,v_ahora)
    ON CONFLICT(id_usuario,id_rol) DO UPDATE SET activo=true,asignado_por=excluded.asignado_por,fecha_asignacion=excluded.fecha_asignacion;
  END IF;
  IF privado.gobernanza_roles(p_afectado) IS DISTINCT FROM v_posteriores
    OR privado.bloquear_administradores_activos(NULL)<1 THEN RAISE EXCEPTION 'Resultado administrativo inválido.'; END IF;
  INSERT INTO public.bitacora_cambio_roles(id_administrador,id_usuario_afectado,rol_anterior,rol_nuevo,fecha_cambio,accion)
  VALUES(p_actor,p_afectado,CASE WHEN p_tipo='renuncia' THEN 3 ELSE 1 END,
    CASE WHEN p_tipo='renuncia' THEN 1 ELSE 3 END,v_ahora,CASE WHEN p_tipo='renuncia' THEN 'retiro' ELSE 'asignacion' END);
  PERFORM privado.gobernanza_evento(p_id,p_actor,'identidad_verificada',jsonb_build_object('fecha',v_ahora));
  PERFORM privado.gobernanza_evento(p_id,p_actor,'ejecutada',jsonb_build_object('tipo',p_tipo,'mecanismo',v_mecanismo,
    'motivo',btrim(p_motivo),'roles_anteriores',v_roles,'roles_posteriores',v_posteriores,'fecha_ejecucion',v_ahora),
    ARRAY[p_actor,p_afectado] || v_admins);
  RETURN p_id;
END $$;

REVOKE ALL ON FUNCTION privado.gobernanza_asignar_personal_base(uuid,uuid,timestamptz), privado.gobernanza_regularizar_personal_admin(uuid), privado.gobernanza_ejecutar_colectiva(uuid), privado.gobernanza_ejecutar_individual_verificada(uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
DO $$ DECLARE r text; f text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  FOREACH f IN ARRAY ARRAY['privado.gobernanza_asignar_personal_base(uuid,uuid,timestamptz)','privado.gobernanza_regularizar_personal_admin(uuid)','privado.gobernanza_ejecutar_colectiva(uuid)','privado.gobernanza_ejecutar_individual_verificada(uuid,uuid,uuid,text,text)'] LOOP
   IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'Permiso inesperado: %, %',r,f; END IF;
  END LOOP;
 END LOOP;
 RAISE NOTICE 'OK: nombramientos asignan los tres roles; mantenimiento privado.';
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
