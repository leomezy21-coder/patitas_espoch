BEGIN;

CREATE OR REPLACE FUNCTION public.iniciar_solicitud_correccion_animal(
    p_usuario uuid,
    p_id_solicitud uuid,
    p_id_animal uuid,
    p_version_esperada bigint,
    p_corregir_datos boolean,
    p_corregir_fotografia boolean,
    p_huella_solicitud text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE

    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

    v_animal public.animales%ROWTYPE;

    v_token uuid;

BEGIN

    -- 1. Validar permisos actuales.

    PERFORM privado.exigir_rol_animal(
        p_usuario,
        ARRAY[2, 3]::smallint[]
    );

    -- 2. Validar los parametros.

    IF p_id_solicitud IS NULL
        OR p_id_animal IS NULL
        OR p_version_esperada IS NULL
        OR p_version_esperada < 0
        OR p_corregir_datos IS NULL
        OR p_corregir_fotografia IS NULL
        OR NOT (
            p_corregir_datos
            OR p_corregir_fotografia
        )
        OR p_huella_solicitud IS NULL
        OR p_huella_solicitud !~ '^[a-f0-9]{64}$'
    THEN

        RAISE EXCEPTION
            'Solicitud de correccion invalida.'
            USING ERRCODE = '22023';

    END IF;

    -- 3. Serializar el registro de la misma solicitud.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            'patitas:correccion:'
            || p_id_solicitud::text,
            0
        )
    );

    -- 4. Buscar una solicitud anterior.

    SELECT s.*
    INTO v_solicitud
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = p_id_solicitud
    FOR UPDATE;

    IF FOUND THEN

        -- Impedir reutilizar el identificador
        -- con parametros diferentes.

        IF v_solicitud.id_usuario
            IS DISTINCT FROM p_usuario

            OR v_solicitud.id_animal
                IS DISTINCT FROM p_id_animal

            OR v_solicitud.version_esperada
                IS DISTINCT FROM p_version_esperada

            OR v_solicitud.corregir_datos
                IS DISTINCT FROM p_corregir_datos

            OR v_solicitud.corregir_fotografia
                IS DISTINCT FROM p_corregir_fotografia

            OR v_solicitud.huella_solicitud
                IS DISTINCT FROM p_huella_solicitud

        THEN

            RAISE EXCEPTION
                'Identificador de solicitud ya utilizado.'
                USING ERRCODE = '42501';

        END IF;

        -- Recuperar una correccion completada.

        IF v_solicitud.estado = 'completada' THEN

            RETURN v_solicitud.resultado;

        END IF;

        -- No recuperar solicitudes canceladas.

        IF v_solicitud.estado = 'cancelada' THEN

            RAISE EXCEPTION
                'La solicitud fue cancelada.'
                USING ERRCODE = '22023';

        END IF;

        -- Impedir procesamiento simultaneo.

        IF v_solicitud.token_procesamiento IS NOT NULL
            AND v_solicitud.procesamiento_hasta
                > clock_timestamp()
        THEN

            RETURN jsonb_build_object(
                'id_solicitud', p_id_solicitud,
                'estado', 'ocupada',
                'reintentar_despues',
                    v_solicitud.procesamiento_hasta
            );

        END IF;

        -- Validar nuevamente la autorizacion.

        v_animal := privado.exigir_correccion_ficha_animal(
            p_usuario,
            p_id_animal,
            p_version_esperada,
            p_corregir_datos,
            p_corregir_fotografia,
            v_solicitud.id_verificacion
        );

        IF v_animal.ciclo_revision
            IS DISTINCT FROM v_solicitud.ciclo_revision
        THEN

            RAISE EXCEPTION
                'El ciclo de revision ha cambiado.'
                USING ERRCODE = '40001';

        END IF;

    ELSE

        -- 5. Autorizar una nueva solicitud.

        v_animal := privado.exigir_correccion_ficha_animal(
            p_usuario,
            p_id_animal,
            p_version_esperada,
            p_corregir_datos,
            p_corregir_fotografia
        );

        INSERT INTO privado.solicitudes_correccion_animal (
            id_solicitud,
            id_animal,
            id_usuario,
            id_verificacion,
            ciclo_revision,
            version_esperada,
            corregir_datos,
            corregir_fotografia,
            huella_solicitud,
            estado
        )
        VALUES (
            p_id_solicitud,
            p_id_animal,
            p_usuario,
            (privado.ultima_verificacion_fisica_animal(p_id_animal)).id_verificacion,
            v_animal.ciclo_revision,
            p_version_esperada,
            p_corregir_datos,
            p_corregir_fotografia,
            p_huella_solicitud,
            'pendiente'
        );

    END IF;

    -- 6. Generar un token exclusivo de procesamiento.

    v_token := pg_catalog.gen_random_uuid();

    UPDATE privado.solicitudes_correccion_animal
    SET

        estado = CASE
            WHEN fotografia_public_id IS NOT NULL
                AND fotografia_url IS NOT NULL
            THEN 'fotografia_subida'
            ELSE 'procesando'
        END,

        token_procesamiento = v_token,

        procesamiento_hasta =
            clock_timestamp() + interval '5 minutes',

        intentos = intentos + 1,

        codigo_error = NULL,

        fecha_actualizacion = clock_timestamp()

    WHERE id_solicitud = p_id_solicitud

    RETURNING *
    INTO v_solicitud;

    -- 7. Devolver informacion al servidor.

    RETURN jsonb_build_object(
        'id_solicitud', v_solicitud.id_solicitud,
        'id_animal', v_solicitud.id_animal,
        'estado', v_solicitud.estado,
        'token_procesamiento', v_token,
        'procesamiento_hasta',
            v_solicitud.procesamiento_hasta,
        'corregir_datos',
            v_solicitud.corregir_datos,
        'corregir_fotografia',
            v_solicitud.corregir_fotografia,
        'fotografia_public_id',
            v_solicitud.fotografia_public_id,
        'fotografia_url',
            v_solicitud.fotografia_url,
        'intentos', v_solicitud.intentos
    );

END;
$$;

-- Acceso exclusivo desde el servidor.

REVOKE ALL ON FUNCTION
    public.iniciar_solicitud_correccion_animal(
        uuid,
        uuid,
        uuid,
        bigint,
        boolean,
        boolean,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    public.iniciar_solicitud_correccion_animal(
        uuid,
        uuid,
        uuid,
        bigint,
        boolean,
        boolean,
        text
    )
TO service_role;

COMMIT;