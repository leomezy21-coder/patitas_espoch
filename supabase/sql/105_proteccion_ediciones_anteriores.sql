BEGIN;

-- =====================================================
-- 1. RESTRINGIR LA EDICION PUBLICA DE DATOS
-- =====================================================

CREATE OR REPLACE FUNCTION public.editar_datos_ficha_animal(
    p_id_animal uuid,
    p_version_esperada bigint,
    p_nombre text,
    p_especie text,
    p_raza text,
    p_sexo text,
    p_caracteristicas_fisicas text,
    p_observaciones text,
    p_motivo text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

BEGIN

    -- Validar los permisos y bloquear la ficha.

    v_animal := privado.exigir_edicion_ficha_animal(
        v_usuario,
        p_id_animal,
        p_version_esperada
    );

    -- Durante la revision debe utilizarse
    -- exclusivamente la correccion unificada.

    IF v_animal.revision_administrativa
        IS DISTINCT FROM 'aprobada'
    THEN

        RAISE EXCEPTION
            'Debe utilizar el procedimiento de correccion unificada.'
            USING ERRCODE = '42501';

    END IF;

    -- Conservar las restricciones originales
    -- para las fichas aprobadas.

    RETURN privado.editar_datos_ficha_animal_interno(
        v_usuario,
        p_id_animal,
        p_version_esperada,
        p_nombre,
        p_especie,
        p_raza,
        p_sexo,
        p_caracteristicas_fisicas,
        p_observaciones,
        p_motivo
    );

END;
$$;

REVOKE ALL ON FUNCTION
    public.editar_datos_ficha_animal(
        uuid,
        bigint,
        text,
        text,
        text,
        text,
        text,
        text,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    public.editar_datos_ficha_animal(
        uuid,
        bigint,
        text,
        text,
        text,
        text,
        text,
        text,
        text
    )
TO authenticated;


-- =====================================================
-- 2. DESHABILITAR LA ACTUALIZACION PUBLICA
--    ANTERIOR DE FOTOGRAFIAS
-- =====================================================

REVOKE ALL ON FUNCTION
    public.actualizar_fotografia_ficha_animal(
        uuid,
        uuid,
        bigint,
        uuid,
        text,
        text,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 3. PROTEGER LAS FUNCIONES INTERNAS
-- =====================================================

REVOKE ALL ON FUNCTION
    privado.editar_datos_ficha_animal_interno(
        uuid,
        uuid,
        bigint,
        text,
        text,
        text,
        text,
        text,
        text,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION
    privado.actualizar_fotografia_ficha_animal_interno(
        uuid,
        uuid,
        bigint,
        uuid,
        text,
        text,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;

COMMIT;