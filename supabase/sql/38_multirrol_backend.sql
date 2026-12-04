-- PATITAS ESPOCH: Fase 1 - Backend multirrol (RF-02 / R02 / R03).
-- Ejecutar como postgres en Supabase local DESPUES de 01, 02, 12, 22, 31, 33 y 34.
-- Transaccional y no destructivo: conserva public.perfiles_usuario.id_rol como rol
-- seleccionado global por usuario, migra los roles existentes a public.usuario_roles
-- y garantiza el rol obligatorio usuario_general (1).
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- 0. Verificacion explicita de dependencias requeridas (sin omisiones silenciosas)
DO $$
BEGIN
  IF to_regclass('public.roles') IS NULL
     OR to_regclass('public.perfiles_usuario') IS NULL
     OR to_regclass('public.bitacora_cambio_roles') IS NULL
     OR to_regclass('public.notificaciones') IS NULL
     OR to_regclass('public.incidencias') IS NULL
     OR to_regclass('public.vinculaciones_telegram') IS NULL
     OR to_regclass('public.sincronizaciones_incidencias') IS NULL
     OR to_regprocedure('public.actualizar_estado_incidencia(uuid,text,text)') IS NULL
     OR to_regprocedure('public.reclamar_aviso_telegram_piloto(uuid)') IS NULL
     OR to_regprocedure('privado.exigir_rol_animal(uuid,smallint[])') IS NULL THEN
    RAISE EXCEPTION 'Faltan dependencias previas requeridas (01, 02, 12, 22, 31, 33 o 34).';
  END IF;
END $$;

-- 1. Tabla intermedia de roles asignados por usuario (N:M) y bloqueo de escritura directa en perfiles_usuario
REVOKE INSERT, UPDATE, DELETE ON public.perfiles_usuario FROM PUBLIC, anon, authenticated;

CREATE TABLE IF NOT EXISTS public.usuario_roles (
  id_usuario uuid NOT NULL REFERENCES public.perfiles_usuario(id_usuario) ON DELETE CASCADE,
  id_rol smallint NOT NULL REFERENCES public.roles(id_rol),
  fecha_asignacion timestamptz NOT NULL DEFAULT now(),
  asignado_por uuid NULL REFERENCES public.perfiles_usuario(id_usuario),
  activo boolean NOT NULL DEFAULT true,
  PRIMARY KEY (id_usuario, id_rol)
);

CREATE INDEX IF NOT EXISTS idx_usuario_roles_rol_activo
  ON public.usuario_roles (id_rol, activo, id_usuario);

ALTER TABLE public.usuario_roles ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.usuario_roles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.usuario_roles TO authenticated;

DROP POLICY IF EXISTS consultar_usuario_roles_propio_o_admin
  ON public.usuario_roles;

CREATE POLICY consultar_usuario_roles_propio_o_admin
  ON public.usuario_roles
  FOR SELECT
  TO authenticated
  USING (
    id_usuario = auth.uid()
    OR EXISTS (
      SELECT 1
      FROM public.perfiles_usuario p
      WHERE p.id_usuario = auth.uid()
        AND p.id_rol = 3::smallint
        AND p.activo IS TRUE
    )
  );

-- 2. Migracion no destructiva de usuarios existentes:
--    - Todos reciben usuario_general (1) obligatorio.
--    - Quienes ya poseen rol 2 o 3 conservan su asignacion sin conceder roles superiores nuevos.
INSERT INTO public.usuario_roles (id_usuario, id_rol, fecha_asignacion, asignado_por, activo)
SELECT p.id_usuario, 1::smallint, coalesce(p.fecha_registro, now()), NULL, true
FROM public.perfiles_usuario p
ON CONFLICT (id_usuario, id_rol) DO UPDATE
  SET activo = true;

INSERT INTO public.usuario_roles (id_usuario, id_rol, fecha_asignacion, asignado_por, activo)
SELECT p.id_usuario, p.id_rol, coalesce(p.fecha_registro, now()), NULL, true
FROM public.perfiles_usuario p
WHERE p.id_rol IN (2::smallint, 3::smallint)
ON CONFLICT (id_usuario, id_rol) DO UPDATE
  SET activo = true;

-- 3. Extender bitacora R03 de forma compatible para distinguir asignacion/retiro/cambio
ALTER TABLE public.bitacora_cambio_roles
  ADD COLUMN IF NOT EXISTS accion text NOT NULL DEFAULT 'cambio';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conrelid = 'public.bitacora_cambio_roles'::regclass
      AND conname = 'chk_bitacora_cambio_roles_accion'
  ) THEN
    ALTER TABLE public.bitacora_cambio_roles
      ADD CONSTRAINT chk_bitacora_cambio_roles_accion
      CHECK (accion IN ('cambio', 'asignacion', 'retiro'));
  END IF;
END $$;

-- 4. Funciones auxiliares privadas para multirrol y serializacion comun del ultimo administrador
CREATE OR REPLACE FUNCTION privado.exigir_rol_asignado(
  p_usuario uuid,
  p_roles smallint[]
)
RETURNS smallint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_rol smallint;
BEGIN
  IF p_usuario IS NULL THEN
    RAISE EXCEPTION 'No tienes permiso para esta operacion.' USING ERRCODE = '42501';
  END IF;

  PERFORM 1
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = p_usuario
    AND p.activo IS TRUE
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No tienes permiso para esta operacion.' USING ERRCODE = '42501';
  END IF;

  SELECT ur.id_rol
    INTO v_rol
  FROM public.usuario_roles ur
  WHERE ur.id_usuario = p_usuario
    AND ur.activo IS TRUE
    AND ur.id_rol = ANY(p_roles)
  ORDER BY ur.id_rol
  LIMIT 1
  FOR SHARE;

  IF v_rol IS NULL THEN
    RAISE EXCEPTION 'No tienes permiso para esta operacion.' USING ERRCODE = '42501';
  END IF;

  RETURN v_rol;
END;
$$;

-- Mecanismo transaccional comun de serializacion para proteger al ultimo administrador activo.
CREATE OR REPLACE FUNCTION privado.bloquear_administradores_activos(
  p_excluir_usuario uuid DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_total integer;
BEGIN
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('patitas_espoch_ultimo_administrador', 0)
  );

  PERFORM ur.id_usuario
  FROM public.usuario_roles ur
  JOIN public.perfiles_usuario p ON p.id_usuario = ur.id_usuario
  WHERE ur.id_rol = 3::smallint
    AND ur.activo IS TRUE
    AND p.activo IS TRUE
  ORDER BY ur.id_usuario
  FOR UPDATE OF ur;

  SELECT count(*)::integer
    INTO v_total
  FROM public.usuario_roles ur
  JOIN public.perfiles_usuario p ON p.id_usuario = ur.id_usuario
  WHERE ur.id_rol = 3::smallint
    AND ur.activo IS TRUE
    AND p.activo IS TRUE
    AND (p_excluir_usuario IS NULL OR ur.id_usuario <> p_excluir_usuario);

  RETURN coalesce(v_total, 0);
END;
$$;

CREATE OR REPLACE FUNCTION privado.contar_administradores_asignados()
RETURNS integer
LANGUAGE sql
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT privado.bloquear_administradores_activos(NULL);
$$;

-- Garantiza que perfiles_usuario.id_rol corresponda siempre a una asignacion vigente en usuario_roles.
CREATE OR REPLACE FUNCTION privado.validar_rol_seleccionado_perfil()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_tiene_rol boolean;
BEGIN
  IF NEW.id_rol IS NULL OR NEW.id_rol NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'El rol seleccionado no es valido.' USING ERRCODE = '22023';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.id_rol <> 1::smallint THEN
      RAISE EXCEPTION 'Todo perfil nuevo debe iniciar con rol usuario general.' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id_rol IS DISTINCT FROM OLD.id_rol THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.usuario_roles ur
      WHERE ur.id_usuario = NEW.id_usuario
        AND ur.id_rol = NEW.id_rol
        AND ur.activo IS TRUE
    ) INTO v_tiene_rol;

    IF NOT v_tiene_rol THEN
      RAISE EXCEPTION 'No es posible seleccionar un rol no asignado a esta cuenta.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validar_rol_seleccionado_perfil ON public.perfiles_usuario;
CREATE TRIGGER trg_validar_rol_seleccionado_perfil
  BEFORE INSERT OR UPDATE OF id_rol ON public.perfiles_usuario
  FOR EACH ROW
  EXECUTE FUNCTION privado.validar_rol_seleccionado_perfil();

CREATE OR REPLACE FUNCTION privado.proteger_usuario_roles()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_restantes integer;
  v_existe_perfil boolean;
BEGIN
  IF OLD.id_rol = 1::smallint AND (
    TG_OP = 'DELETE'
    OR NEW.activo IS DISTINCT FROM true
    OR NEW.id_rol IS DISTINCT FROM 1::smallint
  ) THEN
    SELECT EXISTS (
      SELECT 1 FROM public.perfiles_usuario p WHERE p.id_usuario = OLD.id_usuario
    ) INTO v_existe_perfil;
    IF v_existe_perfil THEN
      RAISE EXCEPTION 'El rol usuario general es obligatorio y no puede retirarse.'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  IF OLD.id_rol = 3::smallint AND OLD.activo IS TRUE AND (
    TG_OP = 'DELETE'
    OR NEW.activo IS DISTINCT FROM true
    OR NEW.id_rol IS DISTINCT FROM 3::smallint
  ) THEN
    v_restantes := privado.bloquear_administradores_activos(OLD.id_usuario);
    IF v_restantes < 1 THEN
      RAISE EXCEPTION 'Debe permanecer al menos un administrador activo en el sistema.'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_proteger_usuario_roles ON public.usuario_roles;
CREATE TRIGGER trg_proteger_usuario_roles
  BEFORE UPDATE OR DELETE ON public.usuario_roles
  FOR EACH ROW
  EXECUTE FUNCTION privado.proteger_usuario_roles();

CREATE OR REPLACE FUNCTION privado.proteger_ultimo_admin_en_perfil()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_es_admin boolean;
  v_restantes integer;
BEGIN
  IF OLD.activo IS TRUE AND (TG_OP = 'DELETE' OR NEW.activo IS DISTINCT FROM true) THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.usuario_roles ur
      WHERE ur.id_usuario = OLD.id_usuario
        AND ur.id_rol = 3::smallint
        AND ur.activo IS TRUE
    ) INTO v_es_admin;

    IF v_es_admin THEN
      v_restantes := privado.bloquear_administradores_activos(OLD.id_usuario);
      IF v_restantes < 1 THEN
        RAISE EXCEPTION 'No se puede desactivar o eliminar al ultimo administrador activo.'
          USING ERRCODE = '22023';
      END IF;
    END IF;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_proteger_ultimo_admin_perfil ON public.perfiles_usuario;
CREATE TRIGGER trg_proteger_ultimo_admin_perfil
  BEFORE UPDATE OF activo OR DELETE ON public.perfiles_usuario
  FOR EACH ROW
  EXECUTE FUNCTION privado.proteger_ultimo_admin_en_perfil();

-- 5. Alta de nuevos usuarios: rol general (1) en perfiles_usuario y usuario_roles
CREATE OR REPLACE FUNCTION privado.crear_perfil_usuario()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF lower(btrim(COALESCE(NEW.email, ''))) !~ '^[^@\s]+@espoch\.edu\.ec$' THEN
    RAISE EXCEPTION 'Solo se permite el registro con correo institucional @espoch.edu.ec.'
      USING ERRCODE = 'check_violation';
  END IF;

  INSERT INTO public.perfiles_usuario (id_usuario, id_rol, nombre_completo)
  VALUES (
    NEW.id,
    1,
    NULLIF(left(btrim(COALESCE(NEW.raw_user_meta_data ->> 'nombre_completo', '')), 150), '')
  )
  ON CONFLICT (id_usuario) DO NOTHING;

  INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo)
  VALUES (NEW.id, 1::smallint, NULL, true)
  ON CONFLICT (id_usuario, id_rol) DO UPDATE
    SET activo = true;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS crear_perfil_al_registrar_usuario ON auth.users;
CREATE TRIGGER crear_perfil_al_registrar_usuario
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION privado.crear_perfil_usuario();

CREATE OR REPLACE FUNCTION privado.usuario_administracion_json(p_id_usuario uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT jsonb_build_object(
    'id_usuario', p.id_usuario,
    'correo', u.email,
    'nombre_completo', p.nombre_completo,
    'id_rol', p.id_rol,
    'rol', r.nombre,
    'activo', p.activo,
    'roles_asignados', coalesce((
      SELECT jsonb_agg(
        jsonb_build_object(
          'id_rol', ur.id_rol,
          'rol', r2.nombre,
          'fecha_asignacion', ur.fecha_asignacion
        )
        ORDER BY ur.id_rol
      )
      FROM public.usuario_roles ur
      JOIN public.roles r2 ON r2.id_rol = ur.id_rol
      WHERE ur.id_usuario = p.id_usuario
        AND ur.activo IS TRUE
    ), '[]'::jsonb)
  )
  FROM public.perfiles_usuario p
  JOIN auth.users u ON u.id = p.id_usuario
  JOIN public.roles r ON r.id_rol = p.id_rol
  WHERE p.id_usuario = p_id_usuario;
$$;

-- 6. RPCs seguras multirrol
CREATE OR REPLACE FUNCTION public.obtener_mis_roles_asignados()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_usuario uuid := auth.uid();
  v_rol_activo smallint;
  v_nombre_rol text;
  v_roles jsonb;
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  SELECT p.id_rol, r.nombre
    INTO v_rol_activo, v_nombre_rol
  FROM public.perfiles_usuario p
  JOIN public.roles r ON r.id_rol = p.id_rol
  WHERE p.id_usuario = v_usuario
    AND p.activo IS TRUE
  FOR SHARE OF p;

  IF v_rol_activo IS NULL THEN
    RAISE EXCEPTION 'Cuenta institucional inactiva o no encontrada.' USING ERRCODE = '42501';
  END IF;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'id_rol', ur.id_rol,
      'rol', r.nombre,
      'fecha_asignacion', ur.fecha_asignacion
    )
    ORDER BY ur.id_rol
  ), '[]'::jsonb)
    INTO v_roles
  FROM public.usuario_roles ur
  JOIN public.roles r ON r.id_rol = ur.id_rol
  WHERE ur.id_usuario = v_usuario
    AND ur.activo IS TRUE;

  RETURN jsonb_build_object(
    'id_usuario', v_usuario,
    'id_rol', v_rol_activo,
    'rol', v_nombre_rol,
    'roles_asignados', v_roles
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.seleccionar_rol_activo(p_id_rol smallint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_usuario uuid := auth.uid();
  v_activo boolean;
  v_tiene_rol boolean;
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  IF p_id_rol IS NULL OR p_id_rol NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'El rol solicitado no es valido.' USING ERRCODE = '22023';
  END IF;

  SELECT p.activo
    INTO v_activo
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = v_usuario
  FOR UPDATE;

  IF v_activo IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Tu cuenta institucional esta inactiva.' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.usuario_roles ur
    WHERE ur.id_usuario = v_usuario
      AND ur.id_rol = p_id_rol
      AND ur.activo IS TRUE
  ) INTO v_tiene_rol;

  IF NOT v_tiene_rol THEN
    RAISE EXCEPTION 'No tienes asignado el rol solicitado.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.perfiles_usuario
     SET id_rol = p_id_rol
   WHERE id_usuario = v_usuario;

  RETURN public.obtener_mis_roles_asignados();
END;
$$;

CREATE OR REPLACE FUNCTION privado.listar_usuarios_administracion(
  p_busqueda text, p_limite integer, p_desplazamiento integer
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_rol smallint;
  v_resultado jsonb;
BEGIN
  SELECT p.id_rol INTO v_rol
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = v_actor AND p.activo IS TRUE
  FOR SHARE;

  IF v_rol IS DISTINCT FROM 3::smallint THEN
    RAISE EXCEPTION 'Solo un administrador activo puede gestionar roles.' USING ERRCODE = '42501';
  END IF;

  IF p_busqueda IS NULL OR length(btrim(p_busqueda)) > 150 OR
     p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 50 OR
     p_desplazamiento IS NULL OR p_desplazamiento < 0 THEN
    RAISE EXCEPTION 'Parametros de consulta no validos.' USING ERRCODE = '22023';
  END IF;

  SELECT coalesce(jsonb_agg(t.dato ORDER BY t.correo, t.id_usuario), '[]'::jsonb)
    INTO v_resultado
  FROM (
    SELECT u.email AS correo, p.id_usuario,
           privado.usuario_administracion_json(p.id_usuario) AS dato
    FROM public.perfiles_usuario p
    JOIN auth.users u ON u.id = p.id_usuario
    WHERE lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$'
      AND strpos(lower(u.email), lower(btrim(p_busqueda))) > 0
    ORDER BY u.email, p.id_usuario
    LIMIT p_limite OFFSET p_desplazamiento
  ) t;

  RETURN v_resultado;
END;
$$;

CREATE OR REPLACE FUNCTION public.agregar_rol_usuario(
  p_id_usuario uuid,
  p_id_rol smallint
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_rol_actor smallint;
  v_rol_actual smallint;
  v_activo boolean;
  v_correo text;
  v_es_admin_destino boolean;
  v_ya_tenia boolean;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  PERFORM p.id_usuario
  FROM public.perfiles_usuario p
  WHERE p.id_usuario IN (v_actor, p_id_usuario)
  ORDER BY p.id_usuario
  FOR UPDATE;

  SELECT p.id_rol INTO v_rol_actor
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = v_actor AND p.activo IS TRUE;

  IF v_rol_actor IS DISTINCT FROM 3::smallint THEN
    RAISE EXCEPTION 'Solo un administrador activo puede gestionar roles.' USING ERRCODE = '42501';
  END IF;

  IF p_id_usuario IS NULL OR p_id_usuario = v_actor OR p_id_rol IS NULL OR p_id_rol NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'No se puede modificar el propio rol o el rol solicitado no es valido.' USING ERRCODE = '22023';
  END IF;

  IF p_id_rol = 3::smallint THEN
    RAISE EXCEPTION 'La asignacion del rol administrador requiere el procedimiento de gobernanza administrativa.'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.id_rol, p.activo
    INTO v_rol_actual, v_activo
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = p_id_usuario;

  SELECT u.email INTO v_correo
  FROM auth.users u
  WHERE u.id = p_id_usuario
  FOR SHARE;

  IF v_rol_actual IS NULL OR v_activo IS DISTINCT FROM true OR
     v_correo IS NULL OR lower(v_correo) !~ '^[^@\s]+@espoch\.edu\.ec$' THEN
    RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE = '22023';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.usuario_roles ur
    WHERE ur.id_usuario = p_id_usuario AND ur.id_rol = 3::smallint AND ur.activo IS TRUE
  ) INTO v_es_admin_destino;

  IF v_es_admin_destino THEN
    RAISE EXCEPTION 'No se pueden modificar directamente los roles de otro administrador.'
      USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo)
  VALUES (p_id_usuario, 1::smallint, v_actor, true)
  ON CONFLICT (id_usuario, id_rol) DO UPDATE SET activo = true;

  IF p_id_rol = 2::smallint THEN
    SELECT EXISTS (
      SELECT 1 FROM public.usuario_roles ur
      WHERE ur.id_usuario = p_id_usuario AND ur.id_rol = 2::smallint AND ur.activo IS TRUE
    ) INTO v_ya_tenia;

    INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo, fecha_asignacion)
    VALUES (p_id_usuario, 2::smallint, v_actor, true, now())
    ON CONFLICT (id_usuario, id_rol) DO UPDATE
      SET activo = true,
          asignado_por = v_actor,
          fecha_asignacion = now();

    IF NOT v_ya_tenia THEN
      INSERT INTO public.bitacora_cambio_roles (
        id_administrador, id_usuario_afectado, rol_anterior, rol_nuevo, fecha_cambio, accion
      ) VALUES (
        v_actor, p_id_usuario, 1::smallint, 2::smallint, now(), 'asignacion'
      );
    END IF;
  END IF;

  RETURN privado.usuario_administracion_json(p_id_usuario);
END;
$$;

CREATE OR REPLACE FUNCTION public.retirar_rol_usuario(
  p_id_usuario uuid,
  p_id_rol smallint
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_rol_actor smallint;
  v_rol_actual smallint;
  v_activo boolean;
  v_correo text;
  v_es_admin_destino boolean;
  v_tenia_rol boolean;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  PERFORM p.id_usuario
  FROM public.perfiles_usuario p
  WHERE p.id_usuario IN (v_actor, p_id_usuario)
  ORDER BY p.id_usuario
  FOR UPDATE;

  SELECT p.id_rol INTO v_rol_actor
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = v_actor AND p.activo IS TRUE;

  IF v_rol_actor IS DISTINCT FROM 3::smallint THEN
    RAISE EXCEPTION 'Solo un administrador activo puede gestionar roles.' USING ERRCODE = '42501';
  END IF;

  IF p_id_usuario IS NULL OR p_id_usuario = v_actor OR p_id_rol IS NULL OR p_id_rol NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'No se puede modificar el propio rol o el rol solicitado no es valido.' USING ERRCODE = '22023';
  END IF;

  IF p_id_rol = 1::smallint THEN
    RAISE EXCEPTION 'El rol usuario general es obligatorio y no puede retirarse.'
      USING ERRCODE = '22023';
  END IF;

  IF p_id_rol = 3::smallint THEN
    RAISE EXCEPTION 'El retiro del rol administrador requiere el procedimiento de gobernanza administrativa.'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.id_rol, p.activo
    INTO v_rol_actual, v_activo
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = p_id_usuario;

  SELECT u.email INTO v_correo
  FROM auth.users u
  WHERE u.id = p_id_usuario
  FOR SHARE;

  IF v_rol_actual IS NULL OR v_activo IS DISTINCT FROM true OR
     v_correo IS NULL OR lower(v_correo) !~ '^[^@\s]+@espoch\.edu\.ec$' THEN
    RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE = '22023';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.usuario_roles ur
    WHERE ur.id_usuario = p_id_usuario AND ur.id_rol = 3::smallint AND ur.activo IS TRUE
  ) INTO v_es_admin_destino;

  IF v_es_admin_destino THEN
    RAISE EXCEPTION 'No se pueden modificar directamente los roles de otro administrador.'
      USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.usuario_roles ur
    WHERE ur.id_usuario = p_id_usuario AND ur.id_rol = p_id_rol AND ur.activo IS TRUE
  ) INTO v_tenia_rol;

  IF v_tenia_rol THEN
    UPDATE public.usuario_roles
       SET activo = false
     WHERE id_usuario = p_id_usuario
       AND id_rol = p_id_rol;

    INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo)
    VALUES (p_id_usuario, 1::smallint, v_actor, true)
    ON CONFLICT (id_usuario, id_rol) DO UPDATE SET activo = true;

    IF v_rol_actual = p_id_rol THEN
      UPDATE public.perfiles_usuario
         SET id_rol = 1::smallint
       WHERE id_usuario = p_id_usuario;
    END IF;

    INSERT INTO public.bitacora_cambio_roles (
      id_administrador, id_usuario_afectado, rol_anterior, rol_nuevo, fecha_cambio, accion
    ) VALUES (
      v_actor, p_id_usuario, p_id_rol, 1::smallint, now(), 'retiro'
    );
  END IF;

  RETURN privado.usuario_administracion_json(p_id_usuario);
END;
$$;

-- RPC heredada asignar_rol_usuario: valida p_rol_esperado y delega a agregar/retirar
-- sin cambiar arbitrariamente perfiles_usuario.id_rol de otro usuario.
CREATE OR REPLACE FUNCTION privado.asignar_rol_usuario(
  p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_rol_actor smallint;
  v_rol_actual smallint;
  v_activo boolean;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  PERFORM p.id_usuario FROM public.perfiles_usuario p
    WHERE p.id_usuario IN (v_actor, p_id_usuario)
    ORDER BY p.id_usuario FOR UPDATE;

  SELECT p.id_rol INTO v_rol_actor FROM public.perfiles_usuario p
    WHERE p.id_usuario = v_actor AND p.activo IS TRUE;
  IF v_rol_actor IS DISTINCT FROM 3::smallint THEN
    RAISE EXCEPTION 'Solo un administrador activo puede gestionar roles.' USING ERRCODE = '42501';
  END IF;

  IF p_id_usuario IS NULL OR p_id_usuario = v_actor OR
     p_id_rol IS NULL OR p_id_rol NOT IN (1, 2, 3) OR
     p_rol_esperado IS NULL OR p_rol_esperado NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'No se puede modificar el propio rol o el rol solicitado no es valido.' USING ERRCODE = '22023';
  END IF;

  IF p_id_rol = 3::smallint OR p_rol_esperado = 3::smallint THEN
    RAISE EXCEPTION 'Los cambios del rol administrador requieren el procedimiento de gobernanza administrativa.'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.id_rol, p.activo INTO v_rol_actual, v_activo
    FROM public.perfiles_usuario p WHERE p.id_usuario = p_id_usuario;

  IF v_rol_actual IS NULL OR v_activo IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE = '22023';
  END IF;

  IF v_rol_actual <> p_rol_esperado THEN
    RAISE EXCEPTION 'El rol actual cambio. Actualiza la lista.' USING ERRCODE = '40001';
  END IF;

  IF p_id_rol = 2::smallint THEN
    RETURN public.agregar_rol_usuario(p_id_usuario, 2::smallint);
  END IF;

  RETURN public.retirar_rol_usuario(p_id_usuario, 2::smallint);
END;
$$;

-- 7. Adaptacion FCM (I03): destinatarios segun roles asignados en usuario_roles
CREATE OR REPLACE FUNCTION privado.generar_notificaciones_nueva_incidencia()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_nombre_animal text;
  v_etiqueta_tipo text;
  v_titulo varchar(150);
  v_mensaje text;
BEGIN
  SELECT coalesce(nullif(btrim(a.nombre), ''), 'Animal comunitario')
    INTO v_nombre_animal
    FROM public.animales a
   WHERE a.id_animal = NEW.id_animal;

  v_etiqueta_tipo := CASE NEW.tipo
    WHEN 'herido' THEN 'Herido'
    WHEN 'desorientado' THEN 'Desorientado'
    WHEN 'fuera_zona' THEN 'Fuera de zona habitual'
    ELSE 'Requiere atención'
  END;

  v_titulo := left('Nueva incidencia: ' || coalesce(v_nombre_animal, 'Animal') || ' (' || v_etiqueta_tipo || ')', 150);
  v_mensaje := left(btrim(NEW.descripcion), 500);

  INSERT INTO public.notificaciones (
    id_usuario, id_incidencia, id_avistamiento, titulo, mensaje, leida, estado_envio, fecha_envio
  )
  SELECT
    p.id_usuario,
    NEW.id_incidencia,
    NEW.id_avistamiento,
    v_titulo,
    v_mensaje,
    false,
    'pendiente',
    coalesce(NEW.fecha_registro, clock_timestamp())
  FROM public.perfiles_usuario p
  WHERE p.activo IS TRUE
    AND EXISTS (
      SELECT 1
      FROM public.usuario_roles ur
      WHERE ur.id_usuario = p.id_usuario
        AND ur.id_rol IN (2::smallint, 3::smallint)
        AND ur.activo IS TRUE
    )
    AND p.id_usuario <> NEW.id_usuario_reporta
    AND NOT EXISTS (
      SELECT 1
      FROM public.notificaciones n
      WHERE n.id_incidencia = NEW.id_incidencia
        AND n.id_usuario = p.id_usuario
        AND n.titulo = v_titulo
    );

  RETURN NEW;
END $$;

-- 8. Adaptacion Telegram (I04) y transicion de incidencias (obligatoria, sin omision silenciosa)
DROP FUNCTION IF EXISTS privado.aplicar_transicion_incidencia(uuid, uuid, text, text);

CREATE OR REPLACE FUNCTION privado.aplicar_transicion_incidencia(
  p_id_usuario uuid,
  p_id_incidencia uuid,
  p_estado_esperado text,
  p_nuevo_estado text,
  p_validar_por_asignacion boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_usuario uuid := p_id_usuario;
  v_estado_esperado text := lower(btrim(coalesce(p_estado_esperado, '')));
  v_nuevo_estado text := lower(btrim(coalesce(p_nuevo_estado, '')));
  v_ahora timestamptz := clock_timestamp();
  v_actual public.incidencias%ROWTYPE;
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Debes iniciar sesion para gestionar incidencias.'
      USING ERRCODE = '42501';
  END IF;

  IF coalesce(p_validar_por_asignacion, false) THEN
    PERFORM privado.exigir_rol_asignado(v_usuario, ARRAY[2]::smallint[]);
  ELSE
    PERFORM privado.exigir_rol_animal(v_usuario, ARRAY[2, 3]::smallint[]);
  END IF;

  IF p_id_incidencia IS NULL THEN
    RAISE EXCEPTION 'Identificador de incidencia obligatorio.'
      USING ERRCODE = '22023';
  END IF;

  IF v_estado_esperado NOT IN ('reportada', 'en_atencion', 'resuelta')
     OR v_nuevo_estado NOT IN ('en_atencion', 'resuelta') THEN
    RAISE EXCEPTION 'Transicion de estado no permitida: solo se permite avanzar de reportada a en_atencion y de en_atencion a resuelta.'
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_actual
  FROM public.incidencias
  WHERE id_incidencia = p_id_incidencia
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'La incidencia seleccionada no existe.'
      USING ERRCODE = '22023';
  END IF;

  IF v_actual.estado IS DISTINCT FROM v_estado_esperado THEN
    RAISE EXCEPTION 'El estado de la incidencia cambio recientemente. Recarga la informacion antes de continuar.'
      USING ERRCODE = '40001';
  END IF;

  IF NOT (
    (v_actual.estado = 'reportada' AND v_nuevo_estado = 'en_atencion')
    OR (v_actual.estado = 'en_atencion' AND v_nuevo_estado = 'resuelta')
  ) THEN
    RAISE EXCEPTION 'Transicion de estado no permitida: solo se permite avanzar de reportada a en_atencion y de en_atencion a resuelta.'
      USING ERRCODE = '22023';
  END IF;

  UPDATE public.incidencias
  SET
    estado = v_nuevo_estado,
    id_usuario_responsable = coalesce(v_actual.id_usuario_responsable, v_usuario),
    fecha_actualizacion = v_ahora,
    fecha_resolucion = CASE
      WHEN v_nuevo_estado = 'resuelta' THEN v_ahora
      ELSE NULL
    END
  WHERE id_incidencia = p_id_incidencia;

  INSERT INTO public.historial_estados_incidencias (
    id_incidencia, estado_anterior, estado_nuevo, cambiado_por, fecha_cambio
  ) VALUES (
    p_id_incidencia, v_actual.estado, v_nuevo_estado, v_usuario, v_ahora
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.actualizar_estado_incidencia(
  p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
BEGIN
  PERFORM privado.aplicar_transicion_incidencia(
    auth.uid(), p_id_incidencia, p_estado_esperado, p_nuevo_estado, false
  );
  RETURN privado.incidencia_json(p_id_incidencia);
END;
$$;

CREATE OR REPLACE FUNCTION privado.actualizar_incidencia_desde_telegram(
  p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint,
  p_estado_esperado text, p_nuevo_estado text
) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $$
DECLARE
  v_usuario uuid;
  v_estado text;
BEGIN
  IF p_id_incidencia IS NULL OR coalesce(p_id_mensaje, 0) <= 0
     OR coalesce(p_telegram_user_id, 0) <= 0
     OR NOT coalesce(
       (p_estado_esperado = 'reportada' AND p_nuevo_estado = 'en_atencion')
       OR (p_estado_esperado = 'en_atencion' AND p_nuevo_estado = 'resuelta'), false
     ) THEN
    RAISE EXCEPTION 'Acción de Telegram inválida.' USING ERRCODE = '22023';
  END IF;

  BEGIN
    SELECT id_usuario INTO STRICT v_usuario
    FROM public.vinculaciones_telegram
    WHERE telegram_user_id = p_telegram_user_id AND activo
    FOR SHARE;
  EXCEPTION WHEN no_data_found OR too_many_rows THEN
    RAISE EXCEPTION 'Vinculación de Telegram no disponible.' USING ERRCODE = '42501';
  END;

  PERFORM privado.exigir_rol_asignado(v_usuario, ARRAY[2]::smallint[]);

  IF NOT EXISTS (
    SELECT 1 FROM public.sincronizaciones_incidencias
    WHERE id_incidencia = p_id_incidencia AND servicio = 'telegram'
      AND datos_enviados ->> 'operacion' = 'aviso_prueba_i04'
      AND estado = 'enviado' AND respuesta = 'id_mensaje=' || p_id_mensaje::text
  ) THEN
    RAISE EXCEPTION 'El mensaje no corresponde a una incidencia del piloto.' USING ERRCODE = '42501';
  END IF;

  BEGIN
    PERFORM privado.aplicar_transicion_incidencia(
      v_usuario, p_id_incidencia, p_estado_esperado, p_nuevo_estado, true
    );
  EXCEPTION WHEN serialization_failure THEN
    SELECT estado INTO v_estado
    FROM public.incidencias WHERE id_incidencia = p_id_incidencia;
    IF v_estado IS DISTINCT FROM p_nuevo_estado AND v_estado IS DISTINCT FROM 'resuelta' THEN
      RAISE;
    END IF;
    RETURN v_estado;
  END;
  RETURN p_nuevo_estado;
END;
$$;

-- 9. Permisos explicitos
ALTER FUNCTION privado.exigir_rol_asignado(uuid, smallint[]) OWNER TO postgres;
ALTER FUNCTION privado.bloquear_administradores_activos(uuid) OWNER TO postgres;
ALTER FUNCTION privado.contar_administradores_asignados() OWNER TO postgres;
ALTER FUNCTION privado.validar_rol_seleccionado_perfil() OWNER TO postgres;
ALTER FUNCTION privado.proteger_usuario_roles() OWNER TO postgres;
ALTER FUNCTION privado.proteger_ultimo_admin_en_perfil() OWNER TO postgres;
ALTER FUNCTION privado.usuario_administracion_json(uuid) OWNER TO postgres;
ALTER FUNCTION privado.aplicar_transicion_incidencia(uuid, uuid, text, text, boolean) OWNER TO postgres;
ALTER FUNCTION public.obtener_mis_roles_asignados() OWNER TO postgres;
ALTER FUNCTION public.seleccionar_rol_activo(smallint) OWNER TO postgres;
ALTER FUNCTION public.agregar_rol_usuario(uuid, smallint) OWNER TO postgres;
ALTER FUNCTION public.retirar_rol_usuario(uuid, smallint) OWNER TO postgres;

REVOKE ALL ON FUNCTION
  privado.exigir_rol_asignado(uuid, smallint[]),
  privado.bloquear_administradores_activos(uuid),
  privado.contar_administradores_asignados(),
  privado.validar_rol_seleccionado_perfil(),
  privado.proteger_usuario_roles(),
  privado.proteger_ultimo_admin_en_perfil(),
  privado.usuario_administracion_json(uuid),
  privado.aplicar_transicion_incidencia(uuid, uuid, text, text, boolean),
  public.obtener_mis_roles_asignados(),
  public.seleccionar_rol_activo(smallint),
  public.agregar_rol_usuario(uuid, smallint),
  public.retirar_rol_usuario(uuid, smallint)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
  public.obtener_mis_roles_asignados(),
  public.seleccionar_rol_activo(smallint),
  public.agregar_rol_usuario(uuid, smallint),
  public.retirar_rol_usuario(uuid, smallint)
TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
