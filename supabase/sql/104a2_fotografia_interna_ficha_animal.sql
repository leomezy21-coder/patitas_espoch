BEGIN;

CREATE OR REPLACE FUNCTION privado.actualizar_fotografia_ficha_animal_interno(p_usuario uuid, p_id_animal uuid, p_version_esperada bigint, p_id_fotografia uuid, p_url_fotografia text, p_public_id text, p_motivo text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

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
$function$

;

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
