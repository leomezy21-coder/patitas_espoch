-- R09-R10: núcleo privado de solicitudes y decisiones. Requiere SQL 38 y 43.
-- Etapa local: no concede/retira roles, no expone RPC públicas, no envía correo.
-- La fase de ejecución deberá consumir únicamente decisiones aprobadas y
-- comprobar nuevamente composición, cuenta activa, autorización e identidad.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $$
BEGIN
  IF to_regclass('public.solicitudes_administrativas') IS NULL
     OR to_regclass('public.electores_administrativos') IS NULL
     OR to_regclass('public.votos_administrativos') IS NULL
     OR to_regclass('public.eventos_gobernanza') IS NULL
     OR to_regclass('public.envios_gobernanza') IS NULL
     OR to_regprocedure('privado.bloquear_administradores_activos(uuid)') IS NULL THEN
    RAISE EXCEPTION 'Faltan SQL 38 o 43.';
  END IF;
END $$;

-- Comparte el bloqueo transaccional existente. No usa el rol activo como
-- criterio para contar administradores, sino sus asignaciones vigentes.
CREATE OR REPLACE FUNCTION privado.gobernanza_administradores()
RETURNS uuid[] LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_ids uuid[];
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  SELECT coalesce(array_agg(ur.id_usuario ORDER BY ur.id_usuario), ARRAY[]::uuid[])
    INTO v_ids
  FROM public.usuario_roles ur
  JOIN public.perfiles_usuario p ON p.id_usuario=ur.id_usuario
  WHERE ur.id_rol=3 AND ur.activo IS TRUE AND p.activo IS TRUE;
  RETURN v_ids;
END $$;

CREATE OR REPLACE FUNCTION privado.gobernanza_roles(p_usuario uuid)
RETURNS smallint[] LANGUAGE sql SECURITY DEFINER SET search_path = '' AS $$
  SELECT coalesce(array_agg(id_rol ORDER BY id_rol), ARRAY[]::smallint[])
  FROM public.usuario_roles WHERE id_usuario=p_usuario AND activo IS TRUE;
$$;

-- Se ejecuta bajo el mismo bloqueo antes de crear o decidir una solicitud.
CREATE OR REPLACE FUNCTION privado.gobernanza_exigir_actor(p_actor uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF p_actor IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.perfiles_usuario p
    JOIN public.usuario_roles ur ON ur.id_usuario=p.id_usuario
    WHERE p.id_usuario=p_actor AND p.activo IS TRUE AND p.id_rol=3
      AND ur.id_rol=3 AND ur.activo IS TRUE
  ) THEN
    RAISE EXCEPTION 'Se requiere un administrador con rol activo.' USING ERRCODE='42501';
  END IF;
END $$;

-- Registro y cola transaccional. Las filas pendientes NO equivalen a envíos.
-- El consumidor de R11 decidirá si hay dispositivo para push y gestionará correo.
CREATE OR REPLACE FUNCTION privado.gobernanza_evento(
  p_solicitud uuid, p_actor uuid, p_tipo text, p_detalles jsonb,
  p_destinatarios uuid[] DEFAULT ARRAY[]::uuid[]
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_evento uuid;
BEGIN
  INSERT INTO public.eventos_gobernanza(id_solicitud,id_actor,tipo_evento,detalles)
  VALUES(p_solicitud,p_actor,p_tipo,coalesce(p_detalles,'{}'::jsonb))
  RETURNING id_evento INTO v_evento;
  INSERT INTO public.envios_gobernanza(id_evento,id_destinatario,canal)
  SELECT DISTINCT v_evento,d.id,c.canal
  FROM unnest(coalesce(p_destinatarios,ARRAY[]::uuid[])) d(id)
  CROSS JOIN (VALUES ('aplicacion'),('correo'),('push')) c(canal)
  WHERE d.id IS NOT NULL
  ON CONFLICT (id_evento,id_destinatario,canal) DO NOTHING;
  RETURN v_evento;
END $$;

-- Cierra exclusivamente decisiones negativas. No modifica roles.
CREATE OR REPLACE FUNCTION privado.gobernanza_cerrar_sin_cambio(
  p_id uuid,p_actor uuid,p_estado text,p_motivo text
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  IF p_estado IS NULL OR p_estado NOT IN ('rechazada','cancelada','expirada') THEN
    RAISE EXCEPTION 'Estado de cierre inválido.' USING ERRCODE='22023';
  END IF;
  UPDATE public.solicitudes_administrativas
  SET estado=p_estado,fecha_resolucion=clock_timestamp(),motivo_resolucion=p_motivo
  WHERE id_solicitud=p_id AND estado IN ('pendiente','aprobada')
  RETURNING * INTO s;
  IF NOT FOUND THEN RETURN; END IF;
  PERFORM privado.gobernanza_evento(p_id,p_actor,p_estado,
    jsonb_build_object('motivo',p_motivo),
    ARRAY[s.id_solicitante,s.id_afectado] || s.administradores_al_crear);
END $$;

-- Impide cambios de composición mientras exista una solicitud abierta.
-- El SQL de ejecución deberá definir la única excepción transaccional para
-- aplicar una decisión autorizada. En esta etapa NO existe tal excepción.
CREATE OR REPLACE FUNCTION privado.gobernanza_congelar_roles_admin()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_cambio boolean := false;
BEGIN
  IF TG_OP='INSERT' THEN
    v_cambio := NEW.id_rol=3 AND NEW.activo IS TRUE;
  ELSIF TG_OP='DELETE' THEN
    v_cambio := OLD.id_rol=3 AND OLD.activo IS TRUE;
  ELSE
    v_cambio := (OLD.id_rol=3 OR NEW.id_rol=3) AND
      (OLD.id_usuario IS DISTINCT FROM NEW.id_usuario OR OLD.id_rol IS DISTINCT FROM NEW.id_rol
       OR OLD.activo IS DISTINCT FROM NEW.activo);
  END IF;
  IF v_cambio THEN
    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('patitas_espoch_ultimo_administrador',0));
    IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
      RAISE EXCEPTION 'La composición administrativa está protegida por una solicitud abierta.' USING ERRCODE='42501';
    END IF;
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END $$;

CREATE OR REPLACE FUNCTION privado.gobernanza_congelar_perfiles()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF TG_OP='UPDATE' THEN
    IF OLD.activo IS NOT DISTINCT FROM NEW.activo AND OLD.id_usuario IS NOT DISTINCT FROM NEW.id_usuario THEN
      RETURN NEW;
    END IF;
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('patitas_espoch_ultimo_administrador',0));
  IF EXISTS (
    SELECT 1 FROM public.solicitudes_administrativas s
    WHERE s.estado IN ('pendiente','aprobada')
      AND (OLD.id_usuario=ANY(s.administradores_al_crear) OR OLD.id_usuario=s.id_afectado)
  ) OR (EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada'))
    AND EXISTS (SELECT 1 FROM public.usuario_roles ur WHERE ur.id_usuario=OLD.id_usuario AND ur.id_rol=3 AND ur.activo IS TRUE)) THEN
    RAISE EXCEPTION 'No se puede alterar un perfil participante durante una solicitud administrativa.' USING ERRCODE='42501';
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_gobernanza_congelar_roles_admin ON public.usuario_roles;
CREATE TRIGGER trg_gobernanza_congelar_roles_admin
BEFORE INSERT OR UPDATE OR DELETE ON public.usuario_roles
FOR EACH ROW EXECUTE FUNCTION privado.gobernanza_congelar_roles_admin();
DROP TRIGGER IF EXISTS trg_gobernanza_congelar_perfiles ON public.perfiles_usuario;
CREATE TRIGGER trg_gobernanza_congelar_perfiles
BEFORE UPDATE OF activo,id_usuario OR DELETE ON public.perfiles_usuario
FOR EACH ROW EXECUTE FUNCTION privado.gobernanza_congelar_perfiles();

-- Valida de nuevo la fotografía de participantes. Si hay una alteración
-- excepcional (p. ej. mantenimiento), cancela la decisión antes de aplicarla.
CREATE OR REPLACE FUNCTION privado.gobernanza_composicion_valida(p_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE; v_admins uuid[];
BEGIN
  v_admins := privado.gobernanza_administradores();
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF NOT FOUND OR s.estado NOT IN ('pendiente','aprobada') THEN RETURN false; END IF;
  IF s.administradores_al_crear IS DISTINCT FROM v_admins OR NOT EXISTS (
    SELECT 1 FROM public.perfiles_usuario p WHERE p.id_usuario=s.id_afectado AND p.activo IS TRUE
  ) OR NOT (1::smallint=ANY(privado.gobernanza_roles(s.id_afectado))) THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Composición o cuenta afectada ya no válida.');
    RETURN false;
  END IF;
  RETURN true;
END $$;

-- Solicitudes colectivas. Renuncia y nombramiento con administrador único
-- quedarán en una función separada con reautenticación real en el servidor.
CREATE OR REPLACE FUNCTION privado.gobernanza_crear_colectiva(
  p_actor uuid,p_afectado uuid,p_tipo text,p_motivo text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_admins uuid[]; v_electores uuid[]; v_roles smallint[];
  v_mecanismo text; v_n integer; v_umbral integer; v_id uuid;
BEGIN
  v_admins := privado.gobernanza_administradores();
  PERFORM privado.gobernanza_exigir_actor(p_actor);
  IF p_tipo IS NULL OR p_tipo NOT IN ('destitucion','nombramiento') OR p_afectado IS NULL
     OR p_actor=p_afectado OR p_motivo IS NULL OR char_length(btrim(p_motivo)) NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'Solicitud inválida o motivo obligatorio.' USING ERRCODE='22023';
  END IF;
  IF cardinality(v_admins)<2 THEN
    RAISE EXCEPTION 'Se requiere al menos dos administradores para el procedimiento colectivo.' USING ERRCODE='22023';
  END IF;
  IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
    RAISE EXCEPTION 'Ya existe una solicitud administrativa abierta.' USING ERRCODE='22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.perfiles_usuario p JOIN auth.users u ON u.id=p.id_usuario
     WHERE p.id_usuario=p_afectado AND p.activo IS TRUE AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$') THEN
    RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE='22023';
  END IF;
  v_roles := privado.gobernanza_roles(p_afectado);
  IF NOT (1::smallint=ANY(v_roles)) THEN RAISE EXCEPTION 'El destino no tiene el rol general obligatorio.'; END IF;
  IF p_tipo='destitucion' THEN
    IF NOT (p_afectado=ANY(v_admins)) THEN RAISE EXCEPTION 'El destino no es administrador activo.' USING ERRCODE='22023'; END IF;
    IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas s WHERE s.tipo='destitucion'
      AND s.id_afectado=p_afectado AND s.estado='rechazada'
      AND s.fecha_resolucion > clock_timestamp()-interval '24 hours') THEN
      RAISE EXCEPTION 'Existe un bloqueo de 24 horas para ese administrador.' USING ERRCODE='22023';
    END IF;
    IF cardinality(v_admins)=2 THEN
      v_mecanismo := 'oposicion_12h'; v_electores := ARRAY[]::uuid[];
    ELSE
      v_mecanismo := 'votacion'; v_electores := array_remove(v_admins,p_afectado);
    END IF;
  ELSE
    IF 3::smallint=ANY(v_roles) THEN RAISE EXCEPTION 'El candidato ya tiene rol administrador.' USING ERRCODE='22023'; END IF;
    v_mecanismo := 'votacion'; v_electores := v_admins;
  END IF;
  v_n := cardinality(v_electores);
  v_umbral := CASE WHEN v_n=0 THEN 0 ELSE greatest(2,ceil(v_n*0.75)::integer) END;
  INSERT INTO public.solicitudes_administrativas(tipo,mecanismo,id_solicitante,id_afectado,motivo,
    administradores_al_crear,total_electores,votos_requeridos,roles_anteriores)
  VALUES(p_tipo,v_mecanismo,p_actor,p_afectado,btrim(p_motivo),v_admins,v_n,v_umbral,v_roles)
  RETURNING id_solicitud INTO v_id;
  INSERT INTO public.electores_administrativos(id_solicitud,id_usuario)
  SELECT v_id,e.id FROM unnest(v_electores) e(id);
  PERFORM privado.gobernanza_evento(v_id,p_actor,'creada',
    jsonb_build_object('mecanismo',v_mecanismo,'total_electores',v_n,'votos_requeridos',v_umbral),
    ARRAY[p_afectado] || v_electores);
  RETURN v_id;
END $$;

-- Política conservadora propuesta: no iniciar el plazo mientras no consten
-- entregas iniciales de correo y aplicación al afectado y a los electores.
-- La duración de votación se configura por el servidor, no por Flutter.
-- La hora de apertura efectiva deberá comunicarse a los destinatarios en R11.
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
  v_ahora:=clock_timestamp();
  UPDATE public.solicitudes_administrativas SET fecha_inicio_plazo=v_ahora,fecha_limite=v_ahora+p_duracion WHERE id_solicitud=p_id;
  PERFORM privado.gobernanza_evento(p_id,NULL,'plazo_iniciado',jsonb_build_object('fecha_limite',v_ahora+p_duracion));
  RETURN true;
END $$;

CREATE OR REPLACE FUNCTION privado.gobernanza_oponerse(p_actor uuid,p_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  PERFORM privado.gobernanza_exigir_actor(p_actor);
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF NOT FOUND OR s.id_afectado IS DISTINCT FROM p_actor OR s.mecanismo<>'oposicion_12h' THEN
    RAISE EXCEPTION 'No puede oponerse a esa solicitud.' USING ERRCODE='42501';
  END IF;
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN false; END IF;
  IF s.estado<>'pendiente' OR (s.fecha_limite IS NOT NULL AND clock_timestamp()>=s.fecha_limite) THEN
    RAISE EXCEPTION 'La solicitud no admite oposición.' USING ERRCODE='22023';
  END IF;
  PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,p_actor,'rechazada','Oposición del administrador afectado.');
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

-- Solo decisión; cron y ejecución efectiva se incorporarán en otra etapa.
CREATE OR REPLACE FUNCTION privado.gobernanza_decidir_vencimiento(p_id uuid)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  IF s.estado<>'pendiente' THEN RETURN s.estado; END IF;
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN 'cancelada'; END IF;
  IF s.fecha_limite IS NULL OR clock_timestamp()<s.fecha_limite THEN RETURN 'pendiente'; END IF;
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

-- Todas las funciones del bloque permanecen cerradas a la API, incluido
-- service_role. Las futuras RPC serán específicas y comprobarán auth.uid().
DO $$
DECLARE f record; r text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure AS firma FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='privado' AND p.proname LIKE 'gobernanza\_%' ESCAPE '\'
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role',f.firma);
    FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
      IF has_function_privilege(r,f.firma::oid,'EXECUTE') THEN
        RAISE EXCEPTION 'Permiso inesperado %: %',r,f.firma;
      END IF;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'OK: funciones privadas de gobernanza sin acceso directo desde roles API.';
END $$;
NOTIFY pgrst, 'reload schema';
COMMIT;
