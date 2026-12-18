BEGIN;

CREATE OR REPLACE FUNCTION public.confirmar_correccion_ficha_animal(
    p_usuario uuid,
    p_id_solicitud uuid,
    p_token_procesamiento uuid,
    p_huella_solicitud text,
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

    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

    v_animal public.animales%ROWTYPE;

    v_version_actual bigint;

    v_id_fotografia uuid;
    v_id_fotografia_guardada uuid;

v_version_antes_fotografia bigint;

v_version_despues_fotografia bigint;

    v_resultado jsonb;

BEGIN

    -- 1. Validar los permisos actuales.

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

    -- 4. Recuperar una operacion ya completada.

    IF v_solicitud.estado = 'completada' THEN
        RETURN v_solicitud.resultado;
    END IF;

    -- 5. Validar el procesamiento exclusivo.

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
            'La solicitud no tiene procesamiento vigente.'
            USING ERRCODE = '42501';
    END IF;

    -- 6. Validar el motivo.

    IF p_motivo IS NULL
        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000
    THEN
        RAISE EXCEPTION
            'El motivo de correccion no es valido.'
            USING ERRCODE = '22023';
    END IF;

    -- 7. Validar la fotografia y adquirir su bloqueo.

    IF v_solicitud.corregir_fotografia THEN

        IF v_solicitud.estado <> 'fotografia_subida'
            OR v_solicitud.fotografia_public_id IS NULL
            OR v_solicitud.fotografia_url IS NULL
        THEN
            RAISE EXCEPTION
                'La fotografia no ha sido confirmada.'
                USING ERRCODE = '22023';
        END IF;

        v_id_fotografia := p_id_solicitud;

        IF v_solicitud.fotografia_public_id
            IS DISTINCT FROM (
                'patitas_espoch/animales/'
                || v_solicitud.id_animal::text
                || '/'
                || v_id_fotografia::text
            )
        THEN
            RAISE EXCEPTION
                'Identificador de fotografia incorrecto.'
                USING ERRCODE = '22023';
        END IF;

        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(
                'patitas:foto:'
                || v_id_fotografia::text,
                0
            )
        );

    END IF;

    -- 8. Validar la autorizacion de correccion.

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

    v_version_actual := v_animal.version_ficha;

    -- 9. Aplicar los cambios de datos.

    IF v_solicitud.corregir_datos THEN

        PERFORM privado.editar_datos_ficha_animal_interno(
            p_usuario,
            v_solicitud.id_animal,
            v_version_actual,
            p_nombre,
            p_especie,
            p_raza,
            p_sexo,
            p_caracteristicas_fisicas,
            p_observaciones,
            p_motivo
        );

        SELECT a.version_ficha
        INTO STRICT v_version_actual
        FROM public.animales a
        WHERE a.id_animal = v_solicitud.id_animal;

    END IF;

    -- 10. Aplicar y comprobar la nueva fotografia.

IF v_solicitud.corregir_fotografia THEN

    v_version_antes_fotografia := v_version_actual;

    v_id_fotografia_guardada :=
        privado.actualizar_fotografia_ficha_animal_interno(
            p_usuario,
            v_solicitud.id_animal,
            v_version_actual,
            v_id_fotografia,
            v_solicitud.fotografia_url,
            v_solicitud.fotografia_public_id,
            p_motivo
        );

    -- Comprobar el identificador devuelto.

    IF v_id_fotografia_guardada
        IS DISTINCT FROM v_id_fotografia
    THEN

        RAISE EXCEPTION
            'La fotografia guardada no corresponde a la solicitud.'
            USING ERRCODE = '23514';

    END IF;

    -- Comprobar la persistencia de la fotografia.

    IF NOT EXISTS (
        SELECT 1
        FROM public.fotografias f
        WHERE f.id_fotografia = v_id_fotografia
          AND f.id_animal = v_solicitud.id_animal
          AND f.id_avistamiento IS NULL
          AND f.subida_por = p_usuario
          AND f.public_id_cloudinary =
              v_solicitud.fotografia_public_id
          AND f.url_fotografia =
              v_solicitud.fotografia_url
    ) THEN

        RAISE EXCEPTION
            'No se pudo comprobar el guardado de la fotografia.'
            USING ERRCODE = '23514';

    END IF;

    -- Comprobar el incremento exclusivo de la version.

    SELECT a.version_ficha
    INTO STRICT v_version_despues_fotografia
    FROM public.animales a
    WHERE a.id_animal = v_solicitud.id_animal;

    IF v_version_despues_fotografia
        IS DISTINCT FROM (v_version_antes_fotografia + 1)
    THEN

        RAISE EXCEPTION
            'La fotografia no genero la version esperada.'
            USING ERRCODE = '23514';

    END IF;

    -- Comprobar el historial de la operacion.

    IF NOT EXISTS (
        SELECT 1
        FROM public.historial_edicion_animales h
        WHERE h.id_animal = v_solicitud.id_animal
          AND h.realizado_por = p_usuario
          AND h.ciclo_revision = v_solicitud.ciclo_revision
          AND h.tipo_edicion = 'fotografia'
          AND h.version_anterior = v_version_antes_fotografia
          AND h.version_nueva = v_version_despues_fotografia
          AND h.datos_nuevos ->> 'id_fotografia' =
              v_id_fotografia::text
    ) THEN

        RAISE EXCEPTION
            'No se registro el historial de la fotografia.'
            USING ERRCODE = '23514';

    END IF;

    v_version_actual := v_version_despues_fotografia;

END IF;



    -- 11. Recuperar la version definitiva.

    SELECT a.version_ficha
    INTO STRICT v_version_actual
    FROM public.animales a
    WHERE a.id_animal = v_solicitud.id_animal;

    IF v_version_actual
        <= v_solicitud.version_esperada
    THEN
        RAISE EXCEPTION
            'No se realizaron cambios efectivos.'
            USING ERRCODE = '22023';
    END IF;

    -- 12. Construir el resultado persistente.

    v_resultado := jsonb_build_object(
        'id_solicitud', p_id_solicitud,
        'id_animal', v_solicitud.id_animal,
        'estado', 'completada',
        'version_anterior', v_solicitud.version_esperada,
        'version_resultante', v_version_actual,
        'id_fotografia', v_id_fotografia,
        'requiere_verificacion', TRUE
    );

    -- 13. Confirmar la solicitud.

    UPDATE privado.solicitudes_correccion_animal
    SET
        estado = 'completada',
        version_resultante = v_version_actual,
        resultado = v_resultado,
        codigo_error = NULL,
        token_procesamiento = NULL,
        procesamiento_hasta = NULL,
        fecha_actualizacion = clock_timestamp(),
        fecha_finalizacion = clock_timestamp()
    WHERE id_solicitud = p_id_solicitud;

    RETURN v_resultado;

END;
$$;

-- Acceso exclusivo desde el servidor.

REVOKE ALL ON FUNCTION
    public.confirmar_correccion_ficha_animal(
        uuid,
        uuid,
        uuid,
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

GRANT EXECUTE ON FUNCTION
    public.confirmar_correccion_ficha_animal(
        uuid,
        uuid,
        uuid,
        text,
        text,
        text,
        text,
        text,
        text,
        text,
        text
    )
TO service_role;

COMMIT;
