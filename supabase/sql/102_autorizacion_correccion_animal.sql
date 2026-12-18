BEGIN;

CREATE OR REPLACE FUNCTION privado.exigir_correccion_ficha_animal(
    p_usuario uuid,
    p_id_animal uuid,
    p_version_esperada bigint,
    p_corregir_datos boolean,
    p_corregir_fotografia boolean,
    p_id_verificacion uuid DEFAULT NULL
)
RETURNS public.animales
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
    v_animal public.animales%ROWTYPE;
    v_verificacion public.verificaciones_fisicas_animales%ROWTYPE;
BEGIN

    -- 1. Validar la solicitud de correccion.

    IF p_corregir_datos IS NULL
        OR p_corregir_fotografia IS NULL
        OR NOT (
            p_corregir_datos
            OR p_corregir_fotografia
        )
    THEN
        RAISE EXCEPTION
            'Debe seleccionar una correccion.'
            USING ERRCODE = '22023';
    END IF;

    -- 2. Reutilizar las validaciones existentes:
    -- permisos, estado, responsable y version.

    v_animal := privado.exigir_edicion_ficha_animal(
        p_usuario,
        p_id_animal,
        p_version_esperada
    );

    -- 3. Exigir una revision activa.

    IF v_animal.revision_administrativa NOT IN (
        'en_revision',
        'devuelta'
    ) THEN
        RAISE EXCEPTION
            'Debe iniciar o retomar la revision.'
            USING ERRCODE = '22023';
    END IF;

    -- 4. Comprobar el responsable actual.

    IF v_animal.revision_asignada_a
        IS DISTINCT FROM p_usuario
    THEN
        RAISE EXCEPTION
            'Solo el responsable puede corregir la ficha.'
            USING ERRCODE = '42501';
    END IF;

    -- 5. Obtener la ultima verificacion del ciclo.

    v_verificacion :=
        privado.ultima_verificacion_fisica_animal(
            p_id_animal
        );

    IF v_verificacion.id_verificacion IS NULL THEN
        RAISE EXCEPTION
            'Debe realizar primero la verificacion fisica.'
            USING ERRCODE = '22023';
    END IF;

    IF p_id_verificacion IS NOT NULL
        AND v_verificacion.id_verificacion IS DISTINCT FROM p_id_verificacion
    THEN
        RAISE EXCEPTION 'La verificacion original ha cambiado.'
            USING ERRCODE = '40001';
    END IF;

    -- 6. Comprobar que la evidencia siga vigente.

    IF v_verificacion.ciclo_revision
        IS DISTINCT FROM v_animal.ciclo_revision
        OR v_verificacion.version_ficha
            IS DISTINCT FROM v_animal.version_ficha
        OR v_verificacion.realizado_por
            IS DISTINCT FROM p_usuario
    THEN
        RAISE EXCEPTION
            'Debe realizar una nueva verificacion fisica.'
            USING ERRCODE = '40001';
    END IF;

    -- 7. Exigir que el animal haya sido localizado
    -- y que la verificacion justifique correcciones.

    IF v_verificacion.animal_localizado IS NOT TRUE
        OR v_verificacion.resultado
            IS DISTINCT FROM 'con_observaciones'
    THEN
        RAISE EXCEPTION
            'La verificacion no autoriza correcciones.'
            USING ERRCODE = '22023';
    END IF;

    -- 8. Autorizar la correccion de datos.

    IF p_corregir_datos IS TRUE
        AND v_verificacion.coincide_caracteristicas
            IS DISTINCT FROM FALSE
    THEN
        RAISE EXCEPTION
            'La verificacion no justifica corregir los datos.'
            USING ERRCODE = '22023';
    END IF;

    -- 9. Autorizar la correccion de fotografia.

    IF p_corregir_fotografia IS TRUE
        AND v_verificacion.coincide_fotografia
            IS DISTINCT FROM FALSE
    THEN
        RAISE EXCEPTION
            'La verificacion no justifica corregir la fotografia.'
            USING ERRCODE = '22023';
    END IF;

    RETURN v_animal;

END;
$$;

-- La funcion es exclusivamente de uso interno.

REVOKE ALL ON FUNCTION
    privado.exigir_correccion_ficha_animal(
        uuid,
        uuid,
        bigint,
        boolean,
        boolean,
        uuid
    )
FROM PUBLIC, anon, authenticated, service_role;

COMMIT;