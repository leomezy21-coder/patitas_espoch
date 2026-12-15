-- ============================================================
-- PATITAS ESPOCH
-- SQL 91: Verificacion fisica de animales
-- Dependencias: SQL 88, 89 y 90
-- ============================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- ============================================================
-- 01. Verificar dependencias
-- ============================================================

DO $$
BEGIN

    IF to_regclass(
        'public.historial_edicion_animales'
    ) IS NULL THEN

        RAISE EXCEPTION 'Debe instalar SQL 90.';

    END IF;

END;
$$;

-- ============================================================
-- 02. Tabla de verificaciones fisicas
-- ============================================================

CREATE TABLE public.verificaciones_fisicas_animales (

    id_verificacion uuid PRIMARY KEY
        DEFAULT gen_random_uuid(),

    id_animal uuid NOT NULL
        REFERENCES public.animales(id_animal),

    realizado_por uuid NOT NULL
        REFERENCES public.perfiles_usuario(id_usuario),

    ciclo_revision integer NOT NULL
        CHECK (ciclo_revision >= 1),

    version_ficha bigint NOT NULL
        CHECK (version_ficha >= 1),

    resultado text NOT NULL
        CHECK (
            resultado IN (
                'verificada',
                'con_observaciones',
                'no_localizada',
                'no_coincide'
            )
        ),

    animal_localizado boolean NOT NULL,

    coincide_caracteristicas boolean,

    coincide_fotografia boolean,

    observaciones text NOT NULL
        CHECK (
            length(btrim(observaciones))
            BETWEEN 1 AND 2000
        ),

    fecha_verificacion timestamptz NOT NULL
        DEFAULT clock_timestamp(),

    CONSTRAINT verificacion_fisica_resultado_consistente

    CHECK (

        (
            resultado = 'verificada'

            AND animal_localizado IS TRUE

            AND coincide_caracteristicas IS TRUE

            AND coincide_fotografia IS TRUE
        )

        OR

        (
            resultado = 'con_observaciones'

            AND animal_localizado IS TRUE

            AND coincide_caracteristicas IS NOT NULL

            AND coincide_fotografia IS NOT NULL

            AND (
                coincide_caracteristicas IS FALSE
                OR coincide_fotografia IS FALSE
            )
        )

        OR

        (
            resultado = 'no_localizada'

            AND animal_localizado IS FALSE

            AND coincide_caracteristicas IS NULL

            AND coincide_fotografia IS NULL
        )

        OR

        (
            resultado = 'no_coincide'

            AND animal_localizado IS TRUE

            AND coincide_caracteristicas IS NOT NULL

            AND coincide_fotografia IS NOT NULL

            AND (
                coincide_caracteristicas IS FALSE
                OR coincide_fotografia IS FALSE
            )
        )

    )

);

CREATE INDEX idx_verificaciones_fisicas_animal

ON public.verificaciones_fisicas_animales (

    id_animal,

    ciclo_revision,

    fecha_verificacion DESC

);

-- ============================================================
-- 03. Seguridad de la tabla
-- ============================================================

ALTER TABLE public.verificaciones_fisicas_animales
ENABLE ROW LEVEL SECURITY;

REVOKE ALL

ON TABLE public.verificaciones_fisicas_animales

FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 04. Proteger el historial
-- ============================================================

CREATE TRIGGER proteger_verificaciones_fisicas_animales

BEFORE UPDATE OR DELETE OR TRUNCATE

ON public.verificaciones_fisicas_animales

FOR EACH STATEMENT

EXECUTE FUNCTION
privado.proteger_historial_edicion_animal();

-- ============================================================
-- 05. Registrar una verificacion fisica
-- ============================================================

CREATE FUNCTION public.registrar_verificacion_fisica_animal(

    p_id_animal uuid,

    p_version_esperada bigint,

    p_resultado text,

    p_animal_localizado boolean,

    p_coincide_caracteristicas boolean,

    p_coincide_fotografia boolean,

    p_observaciones text

)

RETURNS uuid

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

    v_id_verificacion uuid;

BEGIN

    -- Comprobar rol, estado, responsable y version.

    v_animal := privado.exigir_edicion_ficha_animal(

        v_usuario,

        p_id_animal,

        p_version_esperada

    );

    -- La verificacion forma parte de una revision activa.

    IF v_animal.revision_administrativa NOT IN (

        'en_revision',

        'devuelta'

    ) THEN

        RAISE EXCEPTION

            'Debe iniciar o retomar la revision de la ficha.'

            USING ERRCODE = '22023';

    END IF;

    IF v_animal.revision_asignada_a

        IS DISTINCT FROM v_usuario

    THEN

        RAISE EXCEPTION

            'Solo el responsable puede verificar la ficha.'

            USING ERRCODE = '42501';

    END IF;

    -- Validar formulario.

    IF p_resultado IS NULL

        OR p_resultado NOT IN (

            'verificada',

            'con_observaciones',

            'no_localizada',

            'no_coincide'

        )

        OR p_animal_localizado IS NULL

        OR p_observaciones IS NULL

        OR length(btrim(p_observaciones))

            NOT BETWEEN 1 AND 2000

    THEN

        RAISE EXCEPTION

            'Completa correctamente la verificacion fisica.'

            USING ERRCODE = '22023';

    END IF;

    -- La fotografia debe existir para verificar coincidencia.

    IF p_coincide_fotografia IS TRUE

        AND NOT EXISTS (

            SELECT 1

            FROM public.fotografias f

            WHERE f.id_animal = p_id_animal

                AND f.id_avistamiento IS NULL

                AND nullif(
                    btrim(f.url_fotografia), ''
                ) IS NOT NULL

        )

    THEN

        RAISE EXCEPTION

            'La ficha no tiene una fotografia para verificar.'

            USING ERRCODE = '22023';

    END IF;

    -- Registrar la comprobacion sin alterar las anteriores.

    INSERT INTO public.verificaciones_fisicas_animales (

        id_animal,

        realizado_por,

        ciclo_revision,

        version_ficha,

        resultado,

        animal_localizado,

        coincide_caracteristicas,

        coincide_fotografia,

        observaciones

    )

    VALUES (

        p_id_animal,

        v_usuario,

        v_animal.ciclo_revision,

        v_animal.version_ficha,

        p_resultado,

        p_animal_localizado,

        p_coincide_caracteristicas,

        p_coincide_fotografia,

        btrim(p_observaciones)

    )

    RETURNING id_verificacion

    INTO v_id_verificacion;

    RETURN v_id_verificacion;

END;
$funcion$;

-- ============================================================
-- 06. Obtener la ultima verificacion del ciclo actual
-- ============================================================

CREATE FUNCTION privado.ultima_verificacion_fisica_animal(

    p_id_animal uuid

)

RETURNS public.verificaciones_fisicas_animales

LANGUAGE sql

STABLE

SECURITY DEFINER

SET search_path = ''

AS $funcion$

    SELECT v.*

    FROM public.verificaciones_fisicas_animales v

    JOIN public.animales a

        ON a.id_animal = v.id_animal

    WHERE v.id_animal = p_id_animal

        AND a.eliminado IS FALSE

        AND v.ciclo_revision = a.ciclo_revision

    ORDER BY

        v.fecha_verificacion DESC,

        v.id_verificacion DESC

    LIMIT 1;

$funcion$;

-- ============================================================
-- 07. Consultar verificacion actual
-- ============================================================

CREATE FUNCTION public.obtener_verificacion_fisica_animal(

    p_id_animal uuid

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_animal public.animales%ROWTYPE;

    v_verificacion public.verificaciones_fisicas_animales%ROWTYPE;

BEGIN

    PERFORM privado.exigir_rol_animal(

        auth.uid(),

        ARRAY[2, 3]::smallint[]

    );

    IF privado.puede_ver_ficha_animal(
        p_id_animal
    ) IS NOT TRUE THEN

        RAISE EXCEPTION

            'La verificacion no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    SELECT a.*

    INTO v_animal

    FROM public.animales a

    WHERE a.id_animal = p_id_animal

        AND a.eliminado IS FALSE

    FOR SHARE;

    IF NOT FOUND THEN

        RAISE EXCEPTION

            'La ficha no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    v_verificacion :=

        privado.ultima_verificacion_fisica_animal(

            p_id_animal

        );

    IF v_verificacion.id_verificacion IS NULL THEN

        RETURN jsonb_build_object(

            'existe', false,

            'vigente', false,

            'resultado', 'pendiente',

            'ciclo_revision', v_animal.ciclo_revision,

            'version_actual', v_animal.version_ficha

        );

    END IF;

    RETURN to_jsonb(v_verificacion)

        || jsonb_build_object(

            'existe', true,

            'vigente',

                v_verificacion.version_ficha
                    = v_animal.version_ficha

                AND v_animal.activo IS TRUE

                AND v_animal.revision_administrativa
                    <> 'rechazada',

            'version_actual',

                v_animal.version_ficha

        );

END;
$funcion$;

-- ============================================================
-- 08. Consultar historial completo
-- ============================================================

CREATE FUNCTION public.obtener_historial_verificacion_fisica_animal(

    p_id_animal uuid

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_resultado jsonb;

BEGIN

    PERFORM privado.exigir_rol_animal(

        auth.uid(),

        ARRAY[2, 3]::smallint[]

    );

    IF privado.puede_ver_ficha_animal(
        p_id_animal
    ) IS NOT TRUE THEN

        RAISE EXCEPTION

            'El historial no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    SELECT coalesce(

        jsonb_agg(

            to_jsonb(v)

            ORDER BY

                v.fecha_verificacion DESC,

                v.id_verificacion DESC

        ),

        '[]'::jsonb

    )

    INTO v_resultado

    FROM public.verificaciones_fisicas_animales v

    WHERE v.id_animal = p_id_animal;

    RETURN v_resultado;

END;
$funcion$;

-- ============================================================
-- 09. Permisos de ejecucion
-- ============================================================

REVOKE ALL ON FUNCTION

    privado.ultima_verificacion_fisica_animal(uuid),

    public.registrar_verificacion_fisica_animal(

        uuid, bigint, text,

        boolean, boolean, boolean,

        text

    ),

    public.obtener_verificacion_fisica_animal(uuid),

    public.obtener_historial_verificacion_fisica_animal(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION

    public.registrar_verificacion_fisica_animal(

        uuid, bigint, text,

        boolean, boolean, boolean,

        text

    ),

    public.obtener_verificacion_fisica_animal(uuid),

    public.obtener_historial_verificacion_fisica_animal(uuid)

TO authenticated;

-- ============================================================
-- 10. Documentacion
-- ============================================================

COMMENT ON TABLE public.verificaciones_fisicas_animales

IS 'Historial inmutable de verificaciones fisicas por ciclo y version de ficha.';

COMMENT ON FUNCTION

public.registrar_verificacion_fisica_animal(

    uuid, bigint, text,

    boolean, boolean, boolean,

    text

)

IS 'Registra la comprobacion fisica realizada por el responsable de revision.';

COMMENT ON FUNCTION

public.obtener_verificacion_fisica_animal(uuid)

IS 'Consulta la ultima verificacion del ciclo e indica si corresponde a la version actual.';

COMMIT;

-- ============================================================
-- FIN SQL 91
-- ============================================================