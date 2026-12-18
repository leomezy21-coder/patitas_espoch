BEGIN;

-- =====================================================
-- 1. PERSISTENCIA DEL CONTENIDO DE LA SOLICITUD
-- =====================================================

ALTER TABLE privado.solicitudes_correccion_animal

    ADD COLUMN IF NOT EXISTS contenido_solicitud jsonb,

    ADD COLUMN IF NOT EXISTS huella_fotografia text;


ALTER TABLE privado.solicitudes_correccion_animal

    ADD CONSTRAINT solicitud_correccion_huella_foto_valida

    CHECK (
        huella_fotografia IS NULL
        OR (
            corregir_fotografia IS TRUE
            AND huella_fotografia ~ '^[a-f0-9]{64}$'
        )
    );


-- =====================================================
-- 2. CONSTRUIR EL CONTENIDO NORMALIZADO
-- =====================================================

CREATE OR REPLACE FUNCTION privado.contenido_correccion_animal(
    p_usuario uuid,
    p_id_solicitud uuid,
    p_id_animal uuid,
    p_version_esperada bigint,
    p_corregir_datos boolean,
    p_corregir_fotografia boolean,
    p_nombre text,
    p_especie text,
    p_raza text,
    p_sexo text,
    p_caracteristicas_fisicas text,
    p_observaciones text,
    p_motivo text,
    p_huella_fotografia text
)
RETURNS jsonb
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO ''
AS $$
BEGIN

    -- Validar los parametros principales.

    IF p_usuario IS NULL

        OR p_id_solicitud IS NULL

        OR p_id_animal IS NULL

        OR p_version_esperada IS NULL

        OR p_version_esperada < 0

        OR p_corregir_datos IS NULL

        OR p_corregir_fotografia IS NULL

        OR NOT (
            p_corregir_datos
            OR p_corregir_fotografia
        )

        OR p_motivo IS NULL

        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000

    THEN

        RAISE EXCEPTION
            'Contenido de correccion invalido.'
            USING ERRCODE = '22023';

    END IF;


    -- Validar la huella de la fotografia.

    IF p_corregir_fotografia THEN

        IF p_huella_fotografia IS NULL

            OR p_huella_fotografia
                !~ '^[a-f0-9]{64}$'

        THEN

            RAISE EXCEPTION
                'Huella de fotografia invalida.'
                USING ERRCODE = '22023';

        END IF;

    ELSE

        IF p_huella_fotografia IS NOT NULL THEN

            RAISE EXCEPTION
                'La solicitud no requiere fotografia.'
                USING ERRCODE = '22023';

        END IF;

    END IF;


    -- Construir una representacion uniforme.

    RETURN jsonb_build_object(

        'version_formato', 1,

        'id_usuario', p_usuario,

        'id_solicitud', p_id_solicitud,

        'id_animal', p_id_animal,

        'version_esperada', p_version_esperada,

        'corregir_datos', p_corregir_datos,

        'corregir_fotografia', p_corregir_fotografia,

        'datos', CASE

            WHEN p_corregir_datos THEN

                jsonb_build_object(

                    'nombre', p_nombre,

                    'especie', p_especie,

                    'raza', p_raza,

                    'sexo', p_sexo,

                    'caracteristicas_fisicas',
                        p_caracteristicas_fisicas,

                    'observaciones',
                        p_observaciones

                )

            ELSE NULL::jsonb

        END,

        'motivo', btrim(p_motivo),

        'huella_fotografia', p_huella_fotografia

    );

END;
$$;


-- =====================================================
-- 3. CALCULAR LA HUELLA SHA-256
-- =====================================================

CREATE OR REPLACE FUNCTION privado.calcular_huella_correccion_animal(
    p_contenido jsonb
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO ''
AS $$
BEGIN

    IF p_contenido IS NULL

        OR jsonb_typeof(p_contenido) <> 'object'

    THEN

        RAISE EXCEPTION
            'Contenido de solicitud invalido.'
            USING ERRCODE = '22023';

    END IF;

    RETURN pg_catalog.encode(

        pg_catalog.sha256(

            pg_catalog.convert_to(
                p_contenido::text,
                'UTF8'
            )

        ),

        'hex'

    );

END;
$$;


-- =====================================================
-- 4. COMPROBAR LA INTEGRIDAD DEL CONTENIDO
-- =====================================================

CREATE OR REPLACE FUNCTION privado.validar_huella_correccion_animal(
    p_contenido jsonb,
    p_huella_esperada text
)
RETURNS void
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO ''
AS $$
BEGIN

    IF p_huella_esperada IS NULL

        OR p_huella_esperada !~ '^[a-f0-9]{64}$'

        OR privado.calcular_huella_correccion_animal(
            p_contenido
        ) IS DISTINCT FROM p_huella_esperada

    THEN

        RAISE EXCEPTION
            'El contenido de la solicitud ha cambiado.'
            USING ERRCODE = '42501';

    END IF;

END;
$$;


-- =====================================================
-- 5. PROTEGER LAS FUNCIONES INTERNAS
-- =====================================================

REVOKE ALL ON FUNCTION
    privado.contenido_correccion_animal(
        uuid,
        uuid,
        uuid,
        bigint,
        boolean,
        boolean,
        text,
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
    privado.calcular_huella_correccion_animal(jsonb)
FROM PUBLIC, anon, authenticated, service_role;


REVOKE ALL ON FUNCTION
    privado.validar_huella_correccion_animal(jsonb, text)
FROM PUBLIC, anon, authenticated, service_role;

COMMIT;