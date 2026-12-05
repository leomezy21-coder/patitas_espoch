-- R09/R10: ejecución atómica de decisiones colectivas. Requiere 38,43,44.
-- No expone RPC ni instala cron; renuncia/administrador único quedan bloqueados
-- hasta contar con reautenticación real. Aplicar primero en Docker.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $$ BEGIN
  IF to_regprocedure('privado.gobernanza_composicion_valida(uuid)') IS NULL
     OR to_regprocedure('privado.gobernanza_decidir_vencimiento(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Falta SQL 44.';
  END IF;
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
REVOKE ALL ON FUNCTION privado.gobernanza_ejecutar_colectiva(uuid) FROM PUBLIC,anon,authenticated,service_role;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF has_function_privilege(r,'privado.gobernanza_ejecutar_colectiva(uuid)','EXECUTE') THEN
      RAISE EXCEPTION 'Permiso inesperado: %',r;
    END IF;
  END LOOP;
  RAISE NOTICE 'OK: ejecutor privado sin acceso desde roles API.';
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
