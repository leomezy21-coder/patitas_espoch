BEGIN;

CREATE OR REPLACE FUNCTION public.finalizar_solicitud_correccion_fallida(
    p_usuario uuid,
    p_id_solicitud uuid,
    p_token_procesamiento uuid,
    p_huella_solicitud text,
    p_codigo_error text,
    p_cancelar boolean DEFAULT FALSE
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE

    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

BEGIN

    -- 1. Validar los parametros.

    IF p_usuario IS NULL
        OR p_id_solicitud IS NULL
        OR p_cancelar IS NULL
        OR p_codigo_error IS NULL
        OR p_codigo_error NOT IN (
            'ERROR_CLOUDINARY',
            'ERROR_POSTGRESQL',
            'ERROR_CONEXION',
            'VERSION_DESACTUALIZADA',
            'PERMISOS_RETIRADOS',
            'VERIFICACION_INVALIDA',
            'DATOS_INVALIDOS',
            'SIN_CAMBIOS',
            'ERROR_INTERNO',
            'CANCELADA_USUARIO'
        )
        OR (
            p_cancelar IS TRUE
            AND p_codigo_error <> 'CANCELADA_USUARIO'
        )
        OR (
            p_cancelar IS FALSE
            AND p_codigo_error = 'CANCELADA_USUARIO'
        )
    THEN

        RAISE EXCEPTION
            'Parametros de finalizacion invalidos.'
            USING ERRCODE = '22023';

    END IF;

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

    -- 4. Proteger las operaciones completadas.

    IF v_solicitud.estado = 'completada' THEN

        RETURN v_solicitud.resultado;

    END IF;

    -- 5. Mantener las cancelaciones definitivas.

    IF v_solicitud.estado = 'cancelada' THEN

        RETURN jsonb_build_object(
            'id_solicitud', p_id_solicitud,
            'estado', 'cancelada',
            'recuperable', FALSE
        );

    END IF;

    -- 6. Impedir que una ejecucion anterior
    -- modifique una solicitud reclamada nuevamente.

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

    -- 7. Registrar el error y liberar el procesamiento.
    -- Conservar las referencias fotograficas existentes.

    UPDATE privado.solicitudes_correccion_animal
    SET

        estado = CASE
            WHEN p_cancelar
            THEN 'cancelada'
            ELSE 'fallida'
        END,

        codigo_error = p_codigo_error,

        token_procesamiento = NULL,

        procesamiento_hasta = NULL,

        fecha_actualizacion = clock_timestamp(),

        fecha_finalizacion = CASE
            WHEN p_cancelar
            THEN clock_timestamp()
            ELSE NULL
        END

    WHERE id_solicitud = p_id_solicitud

    RETURNING *
    INTO v_solicitud;

    -- 8. Devolver el estado al servidor.

    RETURN jsonb_build_object(
        'id_solicitud',
            v_solicitud.id_solicitud,

        'id_animal',
            v_solicitud.id_animal,

        'estado',
            v_solicitud.estado,

        'codigo_error',
            v_solicitud.codigo_error,

        'recuperable',
            v_solicitud.estado = 'fallida',

        'fotografia_confirmada',
            v_solicitud.fotografia_public_id IS NOT NULL,

        'intentos',
            v_solicitud.intentos
    );

END;
$$;

-- Acceso exclusivo desde el servidor.

REVOKE ALL ON FUNCTION
    public.finalizar_solicitud_correccion_fallida(
        uuid,
        uuid,
        uuid,
        text,
        text,
        boolean
    )
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    public.finalizar_solicitud_correccion_fallida(
        uuid,
        uuid,
        uuid,
        text,
        text,
        boolean
    )
TO service_role;

COMMIT;