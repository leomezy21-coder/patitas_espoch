-- ============================================================
-- PATITAS ESPOCH
-- 114c: Integracion de correccion y verificacion presencial
-- ============================================================

BEGIN;

-- exigir_correccion_ficha_animal
CREATE OR REPLACE FUNCTION privado.exigir_correccion_ficha_animal(p_usuario uuid, p_id_animal uuid, p_version_esperada bigint, p_corregir_datos boolean, p_corregir_fotografia boolean, p_id_verificacion uuid DEFAULT NULL::uuid)
 RETURNS animales
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
            USING ERRCODE = 'PT409';
    END IF;

    -- 6. Comprobar que la evidencia siga vigente.

    IF v_verificacion.ciclo_revision
        IS DISTINCT FROM v_animal.ciclo_revision
        OR (
            privado.evaluar_continuidad_verificacion_animal(
                p_id_animal
            ) ->> 'vigente'
        )::boolean IS DISTINCT FROM TRUE
        OR v_verificacion.realizado_por
            IS DISTINCT FROM p_usuario
    THEN
        RAISE EXCEPTION
            'Debe realizar una nueva verificacion fisica.'
            USING ERRCODE = 'PT409';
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

    -- Impedir correcciones sobre categorias ya resueltas.

    IF p_corregir_datos IS TRUE
        AND (
            privado.evaluar_continuidad_verificacion_animal(
                p_id_animal
            ) ->> 'datos_pendientes'
        )::boolean IS DISTINCT FROM TRUE
    THEN
        RAISE EXCEPTION
            'No existen observaciones de datos pendientes de correccion.'
            USING ERRCODE = 'PT409';
    END IF;

    IF p_corregir_fotografia IS TRUE
        AND (
            privado.evaluar_continuidad_verificacion_animal(
                p_id_animal
            ) ->> 'fotografia_pendiente'
        )::boolean IS DISTINCT FROM TRUE
    THEN
        RAISE EXCEPTION
            'No existen observaciones de fotografia pendientes de correccion.'
            USING ERRCODE = 'PT409';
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
$function$;

-- iniciar_solicitud_correccion_animal
CREATE OR REPLACE FUNCTION public.iniciar_solicitud_correccion_animal(p_usuario uuid, p_id_solicitud uuid, p_id_animal uuid, p_version_esperada bigint, p_corregir_datos boolean, p_corregir_fotografia boolean, p_huella_solicitud text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
                USING ERRCODE = 'PT409';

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
$function$;

-- confirmar_correccion_ficha_animal
CREATE OR REPLACE FUNCTION public.confirmar_correccion_ficha_animal(p_usuario uuid, p_id_solicitud uuid, p_token_procesamiento uuid, p_huella_solicitud text, p_nombre text, p_especie text, p_raza text, p_sexo text, p_caracteristicas_fisicas text, p_observaciones text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
            USING ERRCODE = 'PT409';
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
$function$;

-- obtener_verificacion_fisica_animal
CREATE OR REPLACE FUNCTION public.obtener_verificacion_fisica_animal(p_id_animal uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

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

            'continuidad',
                privado.evaluar_continuidad_verificacion_animal(
                    p_id_animal
                ),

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
$function$;

-- reabrir_verificacion_fisica_animal
CREATE OR REPLACE FUNCTION public.reabrir_verificacion_fisica_animal(p_id_animal uuid, p_version_esperada bigint, p_id_verificacion_esperada uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_usuario uuid := auth.uid();
    v_animal public.animales%ROWTYPE;
    v_verificacion public.verificaciones_fisicas_animales%ROWTYPE;
    v_version_nueva bigint;
BEGIN
    -- El mismo bloqueo de fila que usan recomendacion y decision.
    -- Comprueba rol autorizado, ficha activa y version esperada.
    v_animal := privado.bloquear_ficha_revision(
        p_id_animal, p_version_esperada
    );

    -- Una recomendacion ya enviada debe seguir el flujo administrativo.
    -- No se reabren fichas aprobadas, rechazadas ni pendientes de decision.
    IF v_animal.revision_administrativa NOT IN ('en_revision', 'devuelta') THEN
        RAISE EXCEPTION 'El estado actual no permite reabrir la verificacion.'
            USING ERRCODE = '22023';
    END IF;

    IF v_usuario IS NULL OR v_animal.revision_asignada_a IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION 'Solo el responsable actual puede reabrir la verificacion.'
            USING ERRCODE = '42501';
    END IF;

    IF p_motivo IS NULL OR length(btrim(p_motivo)) NOT BETWEEN 1 AND 2000
        OR p_motivo !~ '[^[:space:]]' THEN
        RAISE EXCEPTION 'Indica un motivo de reapertura de 1 a 2000 caracteres.'
            USING ERRCODE = '22023';
    END IF;

    v_verificacion := privado.ultima_verificacion_fisica_animal(p_id_animal);

    -- La version sola no distingue dos verificaciones de una misma ficha.
    -- Exigir tambien el ID exacto que el usuario estaba consultando.
    IF p_id_verificacion_esperada IS NULL
        OR v_verificacion.id_verificacion IS NULL
        OR v_verificacion.id_verificacion IS DISTINCT FROM p_id_verificacion_esperada
        OR v_verificacion.ciclo_revision IS DISTINCT FROM v_animal.ciclo_revision
        OR (
            privado.evaluar_continuidad_verificacion_animal(
                p_id_animal
            ) ->> 'vigente'
        )::boolean IS DISTINCT FROM TRUE
        OR v_verificacion.realizado_por IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION 'La verificacion ya no esta vigente. Actualiza la ficha.'
            USING ERRCODE = 'PT409';
    END IF;

    -- La version es el mecanismo existente de control de concurrencia.
    -- Invalidar la evidencia inmediatamente, sin borrar historial ni cambiar
    -- datos del animal, fotografias, ciclo, responsable o estado.
    UPDATE public.animales
    SET version_ficha = version_ficha + 1,
        revision_actualizada_en = clock_timestamp()
    WHERE id_animal = p_id_animal
    RETURNING version_ficha INTO v_version_nueva;

    -- Motivo y detalle quedan en el historial inmutable de revision.
    -- El motivo sigue la politica de lectura del historial existente.
    INSERT INTO public.historial_revision_animales (
        id_animal, ciclo_revision, estado_anterior, estado_nuevo,
        accion, realizado_por, motivo, detalles, fecha_evento
    ) VALUES (
        p_id_animal, v_animal.ciclo_revision,
        v_animal.revision_administrativa, v_animal.revision_administrativa,
        'reapertura_verificacion', v_usuario, btrim(p_motivo),
        jsonb_build_object(
            'id_verificacion_invalidada', v_verificacion.id_verificacion,
            'resultado_anterior', v_verificacion.resultado,
            'version_anterior', v_animal.version_ficha,
            'version_nueva', v_version_nueva
        ),
        clock_timestamp()
    );

    RETURN jsonb_build_object(
        'id_animal', p_id_animal,
        'id_verificacion_invalidada', v_verificacion.id_verificacion,
        'ciclo_revision', v_animal.ciclo_revision,
        'version_actual', v_version_nueva,
        'vigente', false
    );
END;
$function$;

COMMIT;
