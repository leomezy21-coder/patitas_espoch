-- ============================================================
-- PATITAS ESPOCH
-- SQL 90: Edicion de datos y fotografias de animales
-- Dependencias: SQL 88 y SQL 89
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
        'public.historial_revision_animales'
    ) IS NULL THEN
        RAISE EXCEPTION 'Debe instalar SQL 88.';
    END IF;

    IF to_regprocedure(
        'privado.puede_ver_ficha_animal(uuid)'
    ) IS NULL THEN
        RAISE EXCEPTION 'Debe instalar SQL 89.';
    END IF;
END;
$$;

-- ============================================================
-- 02. Corregir restriccion antigua de estados
-- ============================================================

ALTER TABLE public.animales
DROP CONSTRAINT IF EXISTS animales_estados_revision_validos;

ALTER TABLE public.animales
ADD CONSTRAINT animales_estados_revision_validos
CHECK (
    revision_administrativa IN (
        'pendiente',
        'en_revision',
        'pendiente_decision',
        'devuelta',
        'aprobada',
        'rechazada'
    )

    AND estado_vacunacion IN (
        'pendiente',
        'favorable',
        'desfavorable'
    )

    AND (
        sexo IS NULL
        OR sexo IN (
            'Macho',
            'Hembra',
            'No identificado'
        )
    )

    AND (
        revision_administrativa NOT IN (
            'aprobada',
            'rechazada'
        )
        OR (
            revisado_por IS NOT NULL
            AND fecha_revision IS NOT NULL
        )
    )

    AND (
        revision_administrativa <> 'rechazada'
        OR length(
            btrim(coalesce(observacion_revision, ''))
        ) > 0
    )

    AND (
        estado_vacunacion = 'pendiente'
        OR (
            vacunacion_validada_por IS NOT NULL
            AND fecha_validacion_vacunacion IS NOT NULL
        )
    )
);

-- ============================================================
-- 03. Historial de modificaciones
-- ============================================================

CREATE TABLE public.historial_edicion_animales (

    id_edicion bigint
        GENERATED ALWAYS AS IDENTITY PRIMARY KEY,

    id_animal uuid NOT NULL
        REFERENCES public.animales(id_animal),

    realizado_por uuid NOT NULL
        REFERENCES public.perfiles_usuario(id_usuario),

    ciclo_revision integer NOT NULL,

    version_anterior bigint NOT NULL,

    version_nueva bigint NOT NULL,

    tipo_edicion text NOT NULL
        CHECK (
            tipo_edicion IN (
                'datos',
                'fotografia'
            )
        ),

    motivo text NOT NULL
        CHECK (
            length(btrim(motivo))
            BETWEEN 1 AND 2000
        ),

    datos_anteriores jsonb NOT NULL,

    datos_nuevos jsonb NOT NULL,

    fecha_edicion timestamptz NOT NULL
        DEFAULT clock_timestamp(),

    CONSTRAINT historial_edicion_version_valida
        CHECK (
            version_nueva = version_anterior + 1
        ),

    CONSTRAINT historial_edicion_version_unica
        UNIQUE (id_animal, version_nueva)
);

CREATE INDEX idx_historial_edicion_animal_fecha
ON public.historial_edicion_animales (
    id_animal,
    fecha_edicion DESC
);

ALTER TABLE public.historial_edicion_animales
ENABLE ROW LEVEL SECURITY;

REVOKE ALL
ON TABLE public.historial_edicion_animales
FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 04. Proteger historial contra modificaciones
-- ============================================================

CREATE FUNCTION privado.proteger_historial_edicion_animal()

RETURNS trigger

LANGUAGE plpgsql

SET search_path = ''

AS $funcion$
BEGIN

    RAISE EXCEPTION
        'El historial de modificaciones no puede alterarse.'
        USING ERRCODE = '42501';

END;
$funcion$;

REVOKE ALL
ON FUNCTION privado.proteger_historial_edicion_animal()
FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER proteger_historial_edicion_animal

BEFORE UPDATE OR DELETE OR TRUNCATE

ON public.historial_edicion_animales

FOR EACH STATEMENT

EXECUTE FUNCTION
privado.proteger_historial_edicion_animal();

-- ============================================================
-- 05. Regla central de autorizacion de edicion
-- ============================================================

CREATE FUNCTION privado.exigir_edicion_ficha_animal(

    p_usuario uuid,

    p_id_animal uuid,

    p_version_esperada bigint

)

RETURNS public.animales

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_animal public.animales%ROWTYPE;

BEGIN

    PERFORM privado.exigir_rol_animal(
        p_usuario,
        ARRAY[2, 3]::smallint[]
    );

    SELECT a.*
    INTO v_animal
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
    FOR UPDATE;

    IF NOT FOUND
        OR v_animal.eliminado IS TRUE
    THEN

        RAISE EXCEPTION
            'La ficha no esta disponible.'
            USING ERRCODE = '42501';

    END IF;

    IF v_animal.activo IS FALSE THEN

        RAISE EXCEPTION
            'No se puede editar una ficha archivada.'
            USING ERRCODE = '22023';

    END IF;

    IF v_animal.revision_administrativa NOT IN (
        'pendiente',
        'en_revision',
        'devuelta',
        'aprobada'
    ) THEN

        RAISE EXCEPTION
            'El estado actual no permite editar la ficha.'
            USING ERRCODE = '22023';

    END IF;

    IF v_animal.revision_administrativa IN (
        'en_revision',
        'devuelta'
    )
    AND v_animal.revision_asignada_a
        IS DISTINCT FROM p_usuario
    THEN

        RAISE EXCEPTION
            'La ficha debe estar asignada al responsable.'
            USING ERRCODE = '42501';

    END IF;

    IF v_animal.revision_administrativa = 'pendiente'
        AND v_animal.revision_asignada_a IS NOT NULL
        AND v_animal.revision_asignada_a
            IS DISTINCT FROM p_usuario
    THEN

        RAISE EXCEPTION
            'La ficha esta asignada a otra persona.'
            USING ERRCODE = '42501';

    END IF;

    IF p_version_esperada IS NULL
        OR v_animal.version_ficha
            IS DISTINCT FROM p_version_esperada
    THEN

        RAISE EXCEPTION
            'La ficha fue modificada. Actualiza los datos.'
            USING ERRCODE = '40001';

    END IF;

    RETURN v_animal;

END;
$funcion$;

REVOKE ALL
ON FUNCTION privado.exigir_edicion_ficha_animal(
    uuid, uuid, bigint
)
FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 06. RPC: Editar datos basicos
-- ============================================================

CREATE FUNCTION public.editar_datos_ficha_animal(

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

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_anterior public.animales%ROWTYPE;

    v_nuevo public.animales%ROWTYPE;

    v_datos_anteriores jsonb;

    v_datos_nuevos jsonb;

BEGIN

    v_anterior := privado.exigir_edicion_ficha_animal(
        v_usuario,
        p_id_animal,
        p_version_esperada
    );

    IF p_nombre IS NULL
        OR length(btrim(p_nombre))
            NOT BETWEEN 1 AND 100

        OR p_especie IS NULL
        OR p_especie NOT IN ('Perro', 'Gato')

        OR p_sexo IS NULL
        OR p_sexo NOT IN (
            'Macho',
            'Hembra',
            'No identificado'
        )

        OR length(coalesce(p_raza, '')) > 100

        OR length(
            coalesce(p_caracteristicas_fisicas, '')
        ) > 2000

        OR length(
            coalesce(p_observaciones, '')
        ) > 2000

        OR p_motivo IS NULL
        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000
    THEN

        RAISE EXCEPTION
            'Revisa los datos y el motivo de modificacion.'
            USING ERRCODE = '22023';

    END IF;

    -- Los cambios criticos de una ficha aprobada
    -- requeriran un procedimiento especial posterior.

    IF v_anterior.revision_administrativa = 'aprobada'
        AND (
            p_especie IS DISTINCT FROM v_anterior.especie

            OR p_sexo IS DISTINCT FROM v_anterior.sexo

            OR nullif(btrim(p_raza), '')
                IS DISTINCT FROM v_anterior.raza

            OR nullif(
                btrim(p_caracteristicas_fisicas), ''
            ) IS DISTINCT FROM
                v_anterior.caracteristicas_fisicas
        )
    THEN

        RAISE EXCEPTION
            'Los cambios criticos requieren una nueva revision.'
            USING ERRCODE = '22023';

    END IF;

    v_datos_anteriores := jsonb_build_object(

        'nombre', v_anterior.nombre,

        'especie', v_anterior.especie,

        'raza', v_anterior.raza,

        'sexo', v_anterior.sexo,

        'caracteristicas_fisicas',
            v_anterior.caracteristicas_fisicas,

        'observaciones', v_anterior.observaciones

    );

    v_datos_nuevos := jsonb_build_object(

        'nombre', btrim(p_nombre),

        'especie', p_especie,

        'raza', nullif(btrim(p_raza), ''),

        'sexo', p_sexo,

        'caracteristicas_fisicas',
            nullif(
                btrim(p_caracteristicas_fisicas), ''
            ),

        'observaciones',
            nullif(btrim(p_observaciones), '')

    );

    -- No generar versiones innecesarias.

    IF v_datos_anteriores = v_datos_nuevos THEN

        RETURN privado.ficha_animal_json(
            p_id_animal
        );

    END IF;

    UPDATE public.animales

    SET

        nombre = btrim(p_nombre),

        especie = p_especie,

        raza = nullif(btrim(p_raza), ''),

        sexo = p_sexo,

        caracteristicas_fisicas = nullif(
            btrim(p_caracteristicas_fisicas), ''
        ),

        observaciones = nullif(
            btrim(p_observaciones), ''
        ),

        version_ficha = version_ficha + 1,

        revision_actualizada_en = clock_timestamp()

    WHERE id_animal = p_id_animal

    RETURNING *
    INTO v_nuevo;

    INSERT INTO public.historial_edicion_animales (

        id_animal,

        realizado_por,

        ciclo_revision,

        version_anterior,

        version_nueva,

        tipo_edicion,

        motivo,

        datos_anteriores,

        datos_nuevos

    )
    VALUES (

        p_id_animal,

        v_usuario,

        v_nuevo.ciclo_revision,

        v_anterior.version_ficha,

        v_nuevo.version_ficha,

        'datos',

        btrim(p_motivo),

        v_datos_anteriores,

        v_datos_nuevos

    );

    RETURN privado.ficha_animal_json(
        p_id_animal
    );

END;
$funcion$;

-- ============================================================
-- 07. RPC: Registrar nueva fotografia principal
-- Exclusiva para el backend
-- ============================================================

CREATE FUNCTION public.actualizar_fotografia_ficha_animal(

    p_usuario uuid,

    p_id_animal uuid,

    p_version_esperada bigint,

    p_id_fotografia uuid,

    p_url_fotografia text,

    p_public_id text,

    p_motivo text

)

RETURNS uuid

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_animal public.animales%ROWTYPE;

    v_foto_anterior public.fotografias%ROWTYPE;

    v_foto_existente public.fotografias%ROWTYPE;

    v_public_id_esperado text;

    v_version_nueva bigint;

BEGIN

    PERFORM privado.exigir_rol_animal(
        p_usuario,
        ARRAY[2, 3]::smallint[]
    );

    IF p_id_animal IS NULL
        OR p_id_fotografia IS NULL
        OR p_motivo IS NULL
        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000
    THEN

        RAISE EXCEPTION
            'Datos de fotografia invalidos.'
            USING ERRCODE = '22023';

    END IF;

    v_public_id_esperado :=
        'patitas_espoch/animales/'
        || p_id_animal::text
        || '/'
        || p_id_fotografia::text;

    IF p_public_id IS DISTINCT FROM
        v_public_id_esperado

        OR p_url_fotografia IS NULL

        OR length(p_url_fotografia) > 2048

        OR p_url_fotografia !~
            '^https://res\.cloudinary\.com/[A-Za-z0-9_-]+/image/upload/v[0-9]+/patitas_espoch/animales/[0-9a-f-]+/[0-9a-f-]+\.(jpg|jpeg|png|webp)$'

        OR p_url_fotografia !~
            ('/' || v_public_id_esperado
                || '\.(jpg|jpeg|png|webp)$')

    THEN

        RAISE EXCEPTION
            'La URL o el identificador no son validos.'
            USING ERRCODE = '22023';

    END IF;

    -- Serializar operaciones sobre la misma fotografia.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            'patitas:foto:' || p_id_fotografia::text,
            0
        )
    );

    -- Bloquear la ficha antes de comprobar reintentos.

    SELECT a.*
    INTO v_animal
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
    FOR UPDATE;

    IF NOT FOUND
        OR v_animal.eliminado IS TRUE
        OR v_animal.activo IS FALSE
    THEN

        RAISE EXCEPTION
            'La ficha no esta disponible.'
            USING ERRCODE = '42501';

    END IF;

    -- Reintento idempotente de una fotografia existente.

    SELECT f.*
    INTO v_foto_existente
    FROM public.fotografias f
    WHERE f.id_fotografia = p_id_fotografia;

    IF FOUND THEN

        IF v_foto_existente.id_animal
                IS DISTINCT FROM p_id_animal

            OR v_foto_existente.subida_por
                IS DISTINCT FROM p_usuario

            OR v_foto_existente.id_avistamiento
                IS NOT NULL

            OR v_foto_existente.public_id_cloudinary
                IS DISTINCT FROM p_public_id

            OR v_foto_existente.url_fotografia
                IS DISTINCT FROM p_url_fotografia

        THEN

            RAISE EXCEPTION
                'Identificador de fotografia ya utilizado.'
                USING ERRCODE = '42501';

        END IF;

        RETURN p_id_fotografia;

    END IF;

    v_animal := privado.exigir_edicion_ficha_animal(
        p_usuario,
        p_id_animal,
        p_version_esperada
    );

    -- Las fotografias de fichas aprobadas requieren
    -- el procedimiento de actualizacion posterior.

    IF v_animal.revision_administrativa = 'aprobada'
    THEN

        RAISE EXCEPTION
            'La fotografia requiere revision de identidad.'
            USING ERRCODE = '22023';

    END IF;

    SELECT f.*
    INTO v_foto_anterior
    FROM public.fotografias f
    WHERE f.id_animal = p_id_animal
        AND f.id_avistamiento IS NULL
    ORDER BY
        f.fecha_subida DESC,
        f.id_fotografia DESC
    LIMIT 1;

    INSERT INTO public.fotografias (

        id_fotografia,

        id_animal,

        id_avistamiento,

        url_fotografia,

        public_id_cloudinary,

        subida_por,

        fecha_subida

    )
    VALUES (

        p_id_fotografia,

        p_id_animal,

        NULL,

        p_url_fotografia,

        p_public_id,

        p_usuario,

        clock_timestamp()

    );

    UPDATE public.animales

    SET

        version_ficha = version_ficha + 1,

        revision_actualizada_en = clock_timestamp()

    WHERE id_animal = p_id_animal

    RETURNING version_ficha
    INTO v_version_nueva;

    INSERT INTO public.historial_edicion_animales (

        id_animal,

        realizado_por,

        ciclo_revision,

        version_anterior,

        version_nueva,

        tipo_edicion,

        motivo,

        datos_anteriores,

        datos_nuevos

    )
    VALUES (

        p_id_animal,

        p_usuario,

        v_animal.ciclo_revision,

        v_animal.version_ficha,

        v_version_nueva,

        'fotografia',

        btrim(p_motivo),

        jsonb_build_object(

            'id_fotografia',
                v_foto_anterior.id_fotografia

        ),

        jsonb_build_object(

            'id_fotografia',
                p_id_fotografia

        )

    );

    RETURN p_id_fotografia;

END;
$funcion$;

-- ============================================================
-- 08. RPC: Consultar historial de modificaciones
-- ============================================================

CREATE FUNCTION public.obtener_historial_edicion_animal(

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

    IF NOT privado.puede_ver_ficha_animal(
        p_id_animal
    ) THEN

        RAISE EXCEPTION
            'El historial no esta disponible.'
            USING ERRCODE = '42501';

    END IF;

    SELECT coalesce(

        jsonb_agg(

            to_jsonb(h)

            ORDER BY h.version_nueva DESC

        ),

        '[]'::jsonb

    )

    INTO v_resultado

    FROM public.historial_edicion_animales h

    WHERE h.id_animal = p_id_animal;

    RETURN v_resultado;

END;
$funcion$;

-- ============================================================
-- 09. RPC: Consultar fotografias anteriores
-- ============================================================

CREATE FUNCTION public.obtener_historial_fotografias_animal(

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

    IF NOT privado.puede_ver_ficha_animal(
        p_id_animal
    ) THEN

        RAISE EXCEPTION
            'Las fotografias no estan disponibles.'
            USING ERRCODE = '42501';

    END IF;

    SELECT coalesce(

        jsonb_agg(

            jsonb_build_object(

                'id_fotografia',
                    f.id_fotografia,

                'url_fotografia',
                    f.url_fotografia,

                'fecha_subida',
                    f.fecha_subida,

                'subida_por',
                    f.subida_por

            )

            ORDER BY

                f.fecha_subida DESC,

                f.id_fotografia DESC

        ),

        '[]'::jsonb

    )

    INTO v_resultado

    FROM public.fotografias f

    WHERE f.id_animal = p_id_animal

        AND f.id_avistamiento IS NULL;

    RETURN v_resultado;

END;
$funcion$;

-- ============================================================
-- 10. Permisos de ejecucion
-- ============================================================

REVOKE ALL ON FUNCTION

    public.editar_datos_ficha_animal(
        uuid, bigint,
        text, text, text, text,
        text, text, text
    ),

    public.obtener_historial_edicion_animal(uuid),

    public.obtener_historial_fotografias_animal(uuid),

    public.actualizar_fotografia_ficha_animal(
        uuid, uuid, bigint, uuid,
        text, text, text
    )

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION

    public.editar_datos_ficha_animal(
        uuid, bigint,
        text, text, text, text,
        text, text, text
    ),

    public.obtener_historial_edicion_animal(uuid),

    public.obtener_historial_fotografias_animal(uuid)

TO authenticated;

GRANT EXECUTE ON FUNCTION

    public.actualizar_fotografia_ficha_animal(
        uuid, uuid, bigint, uuid,
        text, text, text
    )

TO service_role;

-- ============================================================
-- 11. Documentacion
-- ============================================================

COMMENT ON TABLE public.historial_edicion_animales
IS 'Historial inmutable de modificaciones de fichas animales.';

COMMENT ON FUNCTION
privado.exigir_edicion_ficha_animal(uuid, uuid, bigint)
IS 'Valida permisos, estado, responsable y version de la ficha.';

COMMENT ON FUNCTION
public.actualizar_fotografia_ficha_animal(
    uuid, uuid, bigint, uuid, text, text, text
)
IS 'Registra fotografias verificadas por el backend sin eliminar las anteriores.';

COMMIT;

-- ============================================================
-- FIN SQL 90
-- ============================================================