-- R08/R10: núcleo transaccional privado para RN-01 y excepción RN-11.
-- No verifica contraseñas por sí mismo. Solo podrá invocarse desde una futura
-- frontera de servidor que valide la identidad. NO exponer a clientes ni a service_role.
-- Aplicar primero en Docker después de 38,43,44,46.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $$ BEGIN
  IF to_regprocedure('privado.gobernanza_ejecutar_colectiva(uuid)') IS NULL
     OR to_regprocedure('privado.gobernanza_evento(uuid,uuid,text,jsonb,uuid[])') IS NULL THEN
    RAISE EXCEPTION 'Faltan SQL 44 y 46.';
  END IF;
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
    v_mecanismo:='administrador_unico'; v_posteriores:=array_append(v_roles,3::smallint);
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
REVOKE ALL ON FUNCTION privado.gobernanza_ejecutar_individual_verificada(uuid,uuid,uuid,text,text) FROM PUBLIC,anon,authenticated,service_role;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    IF has_function_privilege(r,'privado.gobernanza_ejecutar_individual_verificada(uuid,uuid,uuid,text,text)','EXECUTE') THEN
      RAISE EXCEPTION 'Permiso inesperado: %',r;
    END IF;
  END LOOP;
  RAISE NOTICE 'OK: núcleo individual privado; sin entrada desde API.';
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
