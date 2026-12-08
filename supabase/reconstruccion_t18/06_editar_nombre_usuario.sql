CREATE OR REPLACE FUNCTION public.actualizar_mi_nombre(
    p_nombre_completo text
)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_usuario uuid := auth.uid();
    v_nombre text;
BEGIN
    IF v_usuario IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado';
    END IF;

    v_nombre := btrim(
        regexp_replace(
            p_nombre_completo,
            '[[:space:]]+',
            ' ',
            'g'
        )
    );

    IF v_nombre IS NULL
       OR char_length(v_nombre) NOT BETWEEN 2 AND 100 THEN
        RAISE EXCEPTION 'El nombre debe tener entre 2 y 100 caracteres';
    END IF;

    UPDATE public.perfiles_usuario
    SET nombre_completo = v_nombre
    WHERE id_usuario = v_usuario
      AND activo = true
    RETURNING nombre_completo INTO v_nombre;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Perfil inexistente o inactivo';
    END IF;

    RETURN v_nombre;
END;
$$;

REVOKE ALL ON FUNCTION
public.actualizar_mi_nombre(text)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
public.actualizar_mi_nombre(text)
TO authenticated;