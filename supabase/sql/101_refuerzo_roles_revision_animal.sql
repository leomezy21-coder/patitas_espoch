BEGIN;

CREATE OR REPLACE FUNCTION privado.exigir_rol_animal(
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
        RAISE EXCEPTION
            'No tienes permiso para esta operacion.'
            USING ERRCODE = '42501';
    END IF;

    -- Comprobar el perfil activo y bloquearlo
    -- durante la transaccion.
    SELECT p.id_rol
    INTO v_rol
    FROM public.perfiles_usuario p
    WHERE p.id_usuario = p_usuario
      AND p.activo IS TRUE
    FOR SHARE;

    -- Comprobar que el rol seleccionado este permitido.
    IF v_rol IS NULL
       OR (v_rol = ANY(p_roles)) IS NOT TRUE THEN
        RAISE EXCEPTION
            'No tienes permiso para esta operacion.'
            USING ERRCODE = '42501';
    END IF;

    -- Comprobar que el rol seleccionado
    -- continue asignado y activo.
    PERFORM 1
    FROM public.usuario_roles ur
    WHERE ur.id_usuario = p_usuario
      AND ur.id_rol = v_rol
      AND ur.activo IS TRUE
    FOR SHARE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'No tienes permiso para esta operacion.'
            USING ERRCODE = '42501';
    END IF;

    RETURN v_rol;
END;
$$;

REVOKE ALL ON FUNCTION
    privado.exigir_rol_animal(uuid, smallint[])
FROM PUBLIC, anon, authenticated, service_role;

COMMIT;