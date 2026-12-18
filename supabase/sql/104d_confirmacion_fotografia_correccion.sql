BEGIN;

CREATE OR REPLACE FUNCTION public.confirmar_fotografia_correccion_animal(
    p_usuario uuid,
    p_id_solicitud uuid,
    p_token_procesamiento uuid,
    p_huella_solicitud text,
    p_public_id text,
    p_url_fotografia text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE

    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

    v_animal public.animales%ROWTYPE;

    v_public_id_esperado text;

BEGIN

    -- 1. Validar permisos actuales.

    PERFORM privado.exigir_rol_animal(
        p_usuario,
        ARRAY[2, 3]::smallint[]
    );

    -- 2. Bloquear la solicitud.

    SELECT s.*
    INTO v_solicitud
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = p_id_solicitud
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'Solicitud de correccion no encontrada.'
            USING ERRCODE = '22023';

    END IF;

    -- 3. Validar propietario y huella.

    IF v_solicitud.id_usuario
        IS DISTINCT FROM p_usuario

        OR v_solicitud.huella_solicitud
            IS DISTINCT FROM p_huella_solicitud

    THEN

        RAISE EXCEPTION
            'La solicitud no corresponde a esta operacion.'
            USING ERRCODE = '42501';

    END IF;

    -- 4. Comprobar que requiere fotografia.

    IF v_solicitud.corregir_fotografia IS NOT TRUE THEN

        RAISE EXCEPTION
            'La solicitud no requiere fotografia.'
            USING ERRCODE = '22023';

    END IF;

    -- 5. Validar el identificador determinista.

    v_public_id_esperado :=
        'patitas_espoch/animales/'
        || v_solicitud.id_animal::text
        || '/'
        || p_id_solicitud::text;

    IF p_public_id
        IS DISTINCT FROM v_public_id_esperado

        OR p_url_fotografia IS NULL

        OR length(p_url_fotografia) > 2048

        OR p_url_fotografia !~
            '^https://res\.cloudinary\.com/[A-Za-z0-9_-]+/image/upload/v[0-9]+/patitas_espoch/animales/[0-9a-f-]+/[0-9a-f-]+\.(jpg|jpeg|png|webp)$'

        OR p_url_fotografia !~
            (
                '/' || v_public_id_esperado
                || '\.(jpg|jpeg|png|webp)$'
            )

    THEN

        RAISE EXCEPTION
            'La referencia de fotografia no es valida.'
            USING ERRCODE = '22023';

    END IF;

    -- 6. Recuperar una operacion completada.

    IF v_solicitud.estado = 'completada' THEN

        IF v_solicitud.fotografia_public_id
            IS DISTINCT FROM p_public_id

            OR v_solicitud.fotografia_url
                IS DISTINCT FROM p_url_fotografia

        THEN

            RAISE EXCEPTION
                'La fotografia no coincide con la registrada.'
                USING ERRCODE = '42501';

        END IF;

        RETURN v_solicitud.resultado;

    END IF;

    -- 7. Validar el token de procesamiento.

    IF v_solicitud.estado NOT IN (
        'procesando',
        'fotografia_subida'
    )

        OR p_token_procesamiento IS NULL

        OR v_solicitud.token_procesamiento
            IS DISTINCT FROM p_token_procesamiento

        OR v_solicitud.procesamiento_hasta IS NULL

        OR v_solicitud.procesamiento_hasta
            <= clock_timestamp()

    THEN

        RAISE EXCEPTION
            'El procesamiento no se encuentra vigente.'
            USING ERRCODE = '42501';

    END IF;

    -- 8. Mantener el orden de bloqueos.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            'patitas:foto:' || p_id_solicitud::text,
            0
        )
    );

    -- 9. Validar nuevamente la autorizacion.

    v_animal := privado.exigir_correccion_ficha_animal(
        p_usuario,
        v_solicitud.id_animal,
        v_solicitud.version_esperada,
        v_solicitud.corregir_datos,
        v_solicitud.corregir_fotografia,
        v_solicitud.id_verificacion
    );

    IF v_animal.ciclo_revision
        IS DISTINCT FROM v_solicitud.ciclo_revision
    THEN

        RAISE EXCEPTION
            'El ciclo de revision ha cambiado.'
            USING ERRCODE = '40001';

    END IF;
    -- Revalidar el token despues de adquirir los bloqueos.

    IF v_solicitud.estado NOT IN (
        'procesando',
        'fotografia_subida'
    )
        OR p_token_procesamiento IS NULL
        OR v_solicitud.token_procesamiento
            IS DISTINCT FROM p_token_procesamiento
        OR v_solicitud.procesamiento_hasta IS NULL
        OR v_solicitud.procesamiento_hasta
            <= clock_timestamp()
    THEN
        RAISE EXCEPTION
            'El procesamiento perdio vigencia durante la espera de bloqueos.'
            USING ERRCODE = '42501';
    END IF;
    -- 10. Impedir sustituir una fotografia confirmada.

    IF v_solicitud.fotografia_public_id IS NOT NULL
        OR v_solicitud.fotografia_url IS NOT NULL
    THEN

        IF v_solicitud.fotografia_public_id
            IS DISTINCT FROM p_public_id

            OR v_solicitud.fotografia_url
                IS DISTINCT FROM p_url_fotografia

        THEN

            RAISE EXCEPTION
                'La solicitud ya contiene otra fotografia.'
                USING ERRCODE = '42501';

        END IF;

    END IF;

    -- 11. Impedir reutilizar una fotografia registrada.

    IF EXISTS (
        SELECT 1
        FROM public.fotografias f
        WHERE f.id_fotografia = p_id_solicitud
            OR f.public_id_cloudinary = p_public_id
    ) THEN

        RAISE EXCEPTION
            'La fotografia ya se encuentra registrada.'
            USING ERRCODE = '42501';

    END IF;

    -- 12. Registrar la referencia de Cloudinary.

    UPDATE privado.solicitudes_correccion_animal
    SET

        estado = 'fotografia_subida',

        fotografia_public_id = p_public_id,

        fotografia_url = p_url_fotografia,

        fecha_actualizacion = clock_timestamp()

    WHERE id_solicitud = p_id_solicitud

    RETURNING *
    INTO v_solicitud;

    -- 13. Devolver el resultado al servidor.

    RETURN jsonb_build_object(
        'id_solicitud', v_solicitud.id_solicitud,
        'id_animal', v_solicitud.id_animal,
        'estado', v_solicitud.estado,
        'fotografia_public_id',
            v_solicitud.fotografia_public_id,
        'fotografia_url',
            v_solicitud.fotografia_url,
        'procesamiento_hasta',
            v_solicitud.procesamiento_hasta
    );

END;
$$;

-- Acceso exclusivo desde el servidor.

REVOKE ALL ON FUNCTION
    public.confirmar_fotografia_correccion_animal(
        uuid,
        uuid,
        uuid,
        text,
        text,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    public.confirmar_fotografia_correccion_animal(
        uuid,
        uuid,
        uuid,
        text,
        text,
        text
    )
TO service_role;

COMMIT;