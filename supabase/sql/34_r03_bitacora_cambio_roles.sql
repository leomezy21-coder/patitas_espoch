-- PATITAS ESPOCH: bitacora de cambios de rol (R03 / RF-02).
-- Ejecutar como postgres en SQL Editor DESPUES de 12_asignacion_roles.sql.
-- Agrega la tabla public.bitacora_cambio_roles y actualiza privado.asignar_rol_usuario
-- para registrar cada cambio efectivo de rol en la misma transaccion, conservando
-- todas las validaciones y la respuesta JSON consumida por Flutter.
BEGIN;

CREATE TABLE IF NOT EXISTS public.bitacora_cambio_roles (
  id_registro bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  id_administrador uuid NOT NULL REFERENCES public.perfiles_usuario(id_usuario),
  id_usuario_afectado uuid NOT NULL REFERENCES public.perfiles_usuario(id_usuario),
  rol_anterior smallint NOT NULL REFERENCES public.roles(id_rol),
  rol_nuevo smallint NOT NULL REFERENCES public.roles(id_rol),
  fecha_cambio timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT chk_bitacora_cambio_roles_distintos CHECK (rol_anterior <> rol_nuevo)
);

CREATE INDEX IF NOT EXISTS idx_bitacora_cambio_roles_afectado_fecha
  ON public.bitacora_cambio_roles (id_usuario_afectado, fecha_cambio DESC);

CREATE INDEX IF NOT EXISTS idx_bitacora_cambio_roles_fecha
  ON public.bitacora_cambio_roles (fecha_cambio DESC);

ALTER TABLE public.bitacora_cambio_roles ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.bitacora_cambio_roles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.bitacora_cambio_roles TO authenticated;

DROP POLICY IF EXISTS consultar_bitacora_cambio_roles_admin
  ON public.bitacora_cambio_roles;

CREATE POLICY consultar_bitacora_cambio_roles_admin
  ON public.bitacora_cambio_roles
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.perfiles_usuario p
      WHERE p.id_usuario = auth.uid()
        AND p.id_rol = 3::smallint
        AND p.activo IS TRUE
    )
  );

CREATE OR REPLACE FUNCTION privado.asignar_rol_usuario(
  p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_actor uuid := auth.uid(); v_rol_actor smallint;
  v_rol_actual smallint; v_activo boolean; v_correo text;
  v_codigo text; v_nombre text;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE='42501';
  END IF;
  -- Actor Y destino en orden UUID: dos administradores que se cambien mutuamente
  -- no pueden bloquear filas en orden inverso ni usar una autorizacion obsoleta.
  -- Se comprueba el rol DESPUES de adquirir ambos bloqueos.
  PERFORM p.id_usuario FROM public.perfiles_usuario p
    WHERE p.id_usuario IN (v_actor, p_id_usuario)
    ORDER BY p.id_usuario FOR UPDATE;
  SELECT p.id_rol INTO v_rol_actor FROM public.perfiles_usuario p
    WHERE p.id_usuario = v_actor AND p.activo IS TRUE;
  IF v_rol_actor IS DISTINCT FROM 3::smallint THEN
    RAISE EXCEPTION 'Solo un administrador activo puede gestionar roles.' USING ERRCODE='42501';
  END IF;
  IF p_id_usuario IS NULL OR p_id_usuario = v_actor OR
     p_id_rol IS NULL OR p_id_rol NOT IN (1, 2, 3) OR
     p_rol_esperado IS NULL OR p_rol_esperado NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'No se puede modificar el propio rol o el rol solicitado no es valido.' USING ERRCODE='22023';
  END IF;
  SELECT p.id_rol, p.activo, p.nombre_completo
    INTO v_rol_actual, v_activo, v_nombre
    FROM public.perfiles_usuario p WHERE p.id_usuario = p_id_usuario;
  SELECT u.email INTO v_correo FROM auth.users u WHERE u.id = p_id_usuario FOR SHARE;
  IF v_rol_actual IS NULL OR v_activo IS DISTINCT FROM true OR
     v_correo IS NULL OR lower(v_correo) !~ '^[^@\s]+@espoch\.edu\.ec$' THEN
    RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE='22023';
  END IF;
  SELECT r.nombre INTO v_codigo FROM public.roles r WHERE r.id_rol = p_id_rol;
  IF v_codigo IS DISTINCT FROM (CASE p_id_rol
      WHEN 1 THEN 'usuario_general' WHEN 2 THEN 'personal_autorizado' WHEN 3 THEN 'administrador' END) THEN
    RAISE EXCEPTION 'El catalogo de roles no coincide con el proyecto.' USING ERRCODE='22023';
  END IF;
  IF v_rol_actual <> p_rol_esperado THEN
    RAISE EXCEPTION 'El rol actual cambio. Actualiza la lista.' USING ERRCODE='40001';
  END IF;

  UPDATE public.perfiles_usuario
    SET id_rol = p_id_rol
    WHERE id_usuario = p_id_usuario;

  IF v_rol_actual IS DISTINCT FROM p_id_rol THEN
    INSERT INTO public.bitacora_cambio_roles (
      id_administrador,
      id_usuario_afectado,
      rol_anterior,
      rol_nuevo,
      fecha_cambio
    ) VALUES (
      v_actor,
      p_id_usuario,
      v_rol_actual,
      p_id_rol,
      now()
    );
  END IF;

  RETURN jsonb_build_object(
    'id_usuario', p_id_usuario,
    'correo', v_correo,
    'nombre_completo', v_nombre,
    'id_rol', p_id_rol,
    'rol', v_codigo,
    'activo', v_activo
  );
END;
$$;

ALTER FUNCTION privado.asignar_rol_usuario(uuid, smallint, smallint) OWNER TO postgres;
REVOKE ALL ON FUNCTION privado.asignar_rol_usuario(uuid, smallint, smallint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION privado.asignar_rol_usuario(uuid, smallint, smallint) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
