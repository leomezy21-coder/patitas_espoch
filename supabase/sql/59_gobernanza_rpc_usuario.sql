-- R08-R11: frontera RPC para Flutter. Requiere SQL 57 y Supabase Auth.
-- No activa cron, no envía correos ni expone tablas. Probar solo en Docker.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $$ BEGIN
 IF to_regprocedure('privado.gobernanza_aviso_plazo_confirmado(uuid)') IS NULL
 OR to_regprocedure('public.procesar_plazos_gobernanza()') IS NULL THEN
   RAISE EXCEPTION 'Falta SQL 57.';
 END IF;
END $$;
CREATE OR REPLACE FUNCTION privado.gobernanza_usuario_sesion()
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_actor uuid:=auth.uid(); v_sesion uuid;
BEGIN
 BEGIN
   v_sesion:=nullif(auth.jwt()->>'session_id','')::uuid;
 EXCEPTION WHEN invalid_text_representation THEN
   RAISE EXCEPTION 'Sesión inválida.' USING ERRCODE='42501';
 END;
 IF v_actor IS NULL OR v_sesion IS NULL OR NOT EXISTS (
   SELECT 1 FROM auth.sessions se JOIN auth.users u ON u.id=se.user_id
   JOIN public.perfiles_usuario p ON p.id_usuario=u.id
   WHERE se.id=v_sesion AND se.user_id=v_actor AND (se.not_after IS NULL OR se.not_after>clock_timestamp())
   AND u.email_confirmed_at IS NOT NULL AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$' AND p.activo IS TRUE
 ) THEN RAISE EXCEPTION 'Se requiere una sesión institucional activa.' USING ERRCODE='42501'; END IF;
 RETURN v_actor;
END $$;

CREATE OR REPLACE FUNCTION public.crear_solicitud_gobernanza(p_afectado uuid,p_tipo text,p_motivo text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_actor uuid;
BEGIN
 PERFORM privado.bloquear_administradores_activos(NULL);
 v_actor:=privado.gobernanza_usuario_sesion();
 -- Impide cambiar el rol seleccionado del actor durante la autorización.
 PERFORM 1 FROM public.perfiles_usuario WHERE id_usuario=v_actor FOR SHARE;
 RETURN privado.gobernanza_crear_colectiva(v_actor,p_afectado,p_tipo,p_motivo);
END $$;
CREATE OR REPLACE FUNCTION public.oponerse_solicitud_gobernanza(p_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_actor uuid;
BEGIN
 PERFORM privado.bloquear_administradores_activos(NULL);
 v_actor:=privado.gobernanza_usuario_sesion();
 PERFORM 1 FROM public.perfiles_usuario WHERE id_usuario=v_actor FOR SHARE;
 RETURN privado.gobernanza_oponerse(v_actor,p_id);
END $$;
CREATE OR REPLACE FUNCTION public.votar_solicitud_gobernanza(p_id uuid,p_voto text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_actor uuid;
BEGIN
 PERFORM privado.bloquear_administradores_activos(NULL);
 v_actor:=privado.gobernanza_usuario_sesion();
 PERFORM 1 FROM public.perfiles_usuario WHERE id_usuario=v_actor FOR SHARE;
 -- Aprobar no ejecuta cambios directamente: el procesador de servidor lo hace.
 RETURN privado.gobernanza_votar(v_actor,p_id,p_voto);
END $$;

-- Consulta paginada: administrador con rol activo ve historial administrativo;
-- demás cuentas activas solo solicitudes en que fueron participantes directos.
-- No se devuelven secretos, datos de sesiones, correos ni votos individuales ajenos.
CREATE OR REPLACE FUNCTION public.consultar_gobernanza(p_id uuid DEFAULT NULL,p_limite integer DEFAULT 20,p_desplazamiento integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_actor uuid:=privado.gobernanza_usuario_sesion(); v_admin boolean; v_total integer; v_abierta uuid; v_filas jsonb; v_ahora timestamptz:=clock_timestamp();
BEGIN
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 50 OR p_desplazamiento IS NULL OR p_desplazamiento<0 THEN
   RAISE EXCEPTION 'Paginación inválida.' USING ERRCODE='22023';
 END IF;
 SELECT EXISTS(SELECT 1 FROM public.perfiles_usuario p JOIN public.usuario_roles ur ON ur.id_usuario=p.id_usuario
   WHERE p.id_usuario=v_actor AND p.activo IS TRUE AND p.id_rol=3 AND ur.id_rol=3 AND ur.activo IS TRUE) INTO v_admin;
 IF v_admin THEN
   SELECT count(*)::integer INTO v_total FROM public.usuario_roles ur JOIN public.perfiles_usuario p USING(id_usuario)
    WHERE ur.id_rol=3 AND ur.activo IS TRUE AND p.activo IS TRUE;
   SELECT id_solicitud INTO v_abierta FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada');
 END IF;
 SELECT coalesce(jsonb_agg(q.dato ORDER BY q.abierta DESC,q.fecha_creacion DESC,q.id_solicitud),'[]'::jsonb) INTO v_filas
 FROM (
   SELECT s.id_solicitud,s.fecha_creacion,(s.estado IN ('pendiente','aprobada')) AS abierta,
   jsonb_build_object(
     'id_solicitud',s.id_solicitud,'tipo',s.tipo,'mecanismo',s.mecanismo,'estado',s.estado,
     'id_solicitante',s.id_solicitante,'solicitante',ps.nombre_completo,
     'id_afectado',s.id_afectado,'afectado',pa.nombre_completo,'motivo',s.motivo,
     'fecha_creacion',s.fecha_creacion,'fecha_inicio_plazo',s.fecha_inicio_plazo,'fecha_limite',s.fecha_limite,
     'fecha_resolucion',s.fecha_resolucion,'fecha_ejecucion',s.fecha_ejecucion,'motivo_resolucion',s.motivo_resolucion,
     'roles_anteriores',s.roles_anteriores,'roles_posteriores',s.roles_posteriores,
     'total_electores',s.total_electores,'votos_requeridos',s.votos_requeridos,
     'votos_a_favor',(SELECT count(*) FROM public.votos_administrativos v WHERE v.id_solicitud=s.id_solicitud AND v.voto='a_favor'),
     'votos_en_contra',(SELECT count(*) FROM public.votos_administrativos v WHERE v.id_solicitud=s.id_solicitud AND v.voto='en_contra'),
     'mi_voto',(SELECT voto FROM public.votos_administrativos v WHERE v.id_solicitud=s.id_solicitud AND v.id_usuario=v_actor),
     'puede_oponerse',v_admin AND s.id_afectado=v_actor AND s.estado='pendiente' AND s.mecanismo='oposicion_12h' AND (s.fecha_limite IS NULL OR v_ahora<s.fecha_limite),
     'puede_votar',v_admin AND s.estado='pendiente' AND s.mecanismo='votacion' AND coalesce(v_ahora>=s.fecha_inicio_plazo AND v_ahora<s.fecha_limite,false)
       AND EXISTS(SELECT 1 FROM public.electores_administrativos e WHERE e.id_solicitud=s.id_solicitud AND e.id_usuario=v_actor)
       AND NOT EXISTS(SELECT 1 FROM public.votos_administrativos v WHERE v.id_solicitud=s.id_solicitud AND v.id_usuario=v_actor)
       AND privado.gobernanza_aviso_plazo_confirmado(s.id_solicitud)
   ) AS dato
   FROM public.solicitudes_administrativas s
   JOIN public.perfiles_usuario ps ON ps.id_usuario=s.id_solicitante
   JOIN public.perfiles_usuario pa ON pa.id_usuario=s.id_afectado
   WHERE (p_id IS NULL OR s.id_solicitud=p_id)
   AND (v_admin OR s.id_afectado=v_actor OR s.id_solicitante=v_actor OR EXISTS(
     SELECT 1 FROM public.electores_administrativos e WHERE e.id_solicitud=s.id_solicitud AND e.id_usuario=v_actor))
   ORDER BY abierta DESC,s.fecha_creacion DESC,s.id_solicitud LIMIT p_limite OFFSET p_desplazamiento
 ) q;
 RETURN jsonb_build_object('es_administrador',v_admin,'total_administradores',v_total,'solicitud_abierta',v_abierta,'hora_servidor',v_ahora,'solicitudes',v_filas);
END $$;
REVOKE ALL ON FUNCTION privado.gobernanza_usuario_sesion() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.crear_solicitud_gobernanza(uuid,text,text),public.oponerse_solicitud_gobernanza(uuid),public.votar_solicitud_gobernanza(uuid,text),public.consultar_gobernanza(uuid,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.crear_solicitud_gobernanza(uuid,text,text),public.oponerse_solicitud_gobernanza(uuid),public.votar_solicitud_gobernanza(uuid,text),public.consultar_gobernanza(uuid,integer,integer) TO authenticated;
NOTIFY pgrst,'reload schema';
COMMIT;
