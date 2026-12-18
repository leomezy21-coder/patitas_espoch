BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE privado.cola_limpieza_fotografica
ADD COLUMN token_procesamiento uuid,
ADD COLUMN procesamiento_hasta timestamptz;

ALTER TABLE privado.cola_limpieza_fotografica
ADD CONSTRAINT limpieza_procesamiento_coherente
CHECK (
    (
        estado = 'procesando'
        AND token_procesamiento IS NOT NULL
        AND procesamiento_hasta IS NOT NULL
    )
    OR
    (
        estado <> 'procesando'
        AND token_procesamiento IS NULL
        AND procesamiento_hasta IS NULL
    )
);

-- ==================================================
-- 1. COMPROBAR REFERENCIAS EXISTENTES
-- ==================================================

CREATE FUNCTION privado.fotografia_limpieza_referenciada(
    p_public_id text,
    p_id_solicitud uuid
)
RETURNS boolean
LANGUAGE sql
SECURITY DEFINER
SET search_path TO ''
AS $function$

    SELECT EXISTS (
        SELECT 1
        FROM public.fotografias f
        WHERE f.public_id_cloudinary = p_public_id
           OR f.id_fotografia = p_id_solicitud
           OR strpos(
                coalesce(f.url_fotografia, ''),
                '/' || p_public_id || '.'
           ) > 0
    )
    OR EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal s
        WHERE s.id_solicitud <> p_id_solicitud
        AND (
            s.fotografia_public_id = p_public_id
            OR strpos(
                coalesce(s.fotografia_url, ''),
                '/' || p_public_id || '.'
            ) > 0
        )
    )
    OR EXISTS (
        SELECT 1
        FROM public.historial_edicion_animales h
        WHERE h.datos_anteriores ->> 'id_fotografia'
                = p_id_solicitud::text
           OR h.datos_nuevos ->> 'id_fotografia'
                = p_id_solicitud::text
    );

$function$;

REVOKE ALL ON FUNCTION
privado.fotografia_limpieza_referenciada(text, uuid)
FROM PUBLIC, anon, authenticated, service_role;


-- ==================================================
-- 2. RESERVAR UNA OPERACION DE LIMPIEZA
-- ==================================================

CREATE FUNCTION public.reservar_limpieza_fotografica()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
    v_cola privado.cola_limpieza_fotografica%ROWTYPE;
    v_token uuid;
BEGIN

    SELECT c.*
    INTO v_cola
    FROM privado.cola_limpieza_fotografica c
    WHERE (
        c.estado IN ('pendiente', 'fallida')
        AND c.disponible_desde <= clock_timestamp()
    )
    OR (
        c.estado = 'procesando'
        AND c.procesamiento_hasta <= clock_timestamp()
    )
    ORDER BY c.disponible_desde, c.id_limpieza
    LIMIT 1
    FOR UPDATE SKIP LOCKED;

    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            'patitas:foto:' || v_cola.id_solicitud::text,
            0
        )
    );

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal s
        WHERE s.id_solicitud = v_cola.id_solicitud
          AND s.estado = 'cancelada'
          AND s.corregir_fotografia IS TRUE
    )
    OR privado.fotografia_limpieza_referenciada(
        v_cola.public_id,
        v_cola.id_solicitud
    )
    THEN

        UPDATE privado.cola_limpieza_fotografica
        SET estado = 'conservada',
            token_procesamiento = NULL,
            procesamiento_hasta = NULL,
            fecha_actualizacion = clock_timestamp(),
            fecha_finalizacion = clock_timestamp(),
            ultimo_error = NULL
        WHERE id_limpieza = v_cola.id_limpieza;

        RETURN jsonb_build_object(
            'id_limpieza', v_cola.id_limpieza,
            'estado', 'conservada'
        );

    END IF;

    v_token := gen_random_uuid();

    UPDATE privado.cola_limpieza_fotografica
    SET estado = 'procesando',
        token_procesamiento = v_token,
        procesamiento_hasta =
            clock_timestamp() + interval '5 minutes',
        intentos = intentos + 1,
        fecha_actualizacion = clock_timestamp(),
        ultimo_error = NULL
    WHERE id_limpieza = v_cola.id_limpieza;

    RETURN jsonb_build_object(
        'id_limpieza', v_cola.id_limpieza,
        'id_solicitud', v_cola.id_solicitud,
        'id_animal', v_cola.id_animal,
        'public_id', v_cola.public_id,
        'huella_fotografia', v_cola.huella_fotografia,
        'token_procesamiento', v_token,
        'estado', 'procesando'
    );

END;
$function$;


-- ==================================================
-- 3. REGISTRAR EL RESULTADO
-- ==================================================

CREATE FUNCTION public.finalizar_limpieza_fotografica(
    p_id_limpieza uuid,
    p_token uuid,
    p_resultado text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
    v_cola privado.cola_limpieza_fotografica%ROWTYPE;
BEGIN

    IF p_resultado IS NULL
       OR p_resultado NOT IN (
           'eliminada',
           'conservada',
           'fallida'
       )
    THEN
        RAISE EXCEPTION 'Resultado de limpieza invalido.'
        USING ERRCODE = '22023';
    END IF;

    SELECT c.*
    INTO v_cola
    FROM privado.cola_limpieza_fotografica c
    WHERE c.id_limpieza = p_id_limpieza
    FOR UPDATE;

    IF NOT FOUND
       OR v_cola.estado <> 'procesando'
       OR p_token IS NULL
       OR v_cola.token_procesamiento IS DISTINCT FROM p_token
       OR v_cola.procesamiento_hasta <= clock_timestamp()
    THEN
        RAISE EXCEPTION 'Reserva de limpieza no vigente.'
        USING ERRCODE = '42501';
    END IF;

    UPDATE privado.cola_limpieza_fotografica
    SET estado = p_resultado,
        token_procesamiento = NULL,
        procesamiento_hasta = NULL,
        fecha_actualizacion = clock_timestamp(),

        fecha_finalizacion = CASE
            WHEN p_resultado = 'fallida'
            THEN NULL
            ELSE clock_timestamp()
        END,

        disponible_desde = CASE
            WHEN p_resultado = 'fallida'
            THEN clock_timestamp() + interval '1 hour'
            ELSE disponible_desde
        END,

        ultimo_error = CASE
            WHEN p_resultado = 'fallida'
            THEN 'ERROR_LIMPIEZA_EXTERNA'
            ELSE NULL
        END

    WHERE id_limpieza = p_id_limpieza;

    RETURN jsonb_build_object(
        'id_limpieza', p_id_limpieza,
        'estado', p_resultado
    );

END;
$function$;


-- ==================================================
-- 4. RESTRINGIR ACCESO
-- ==================================================

REVOKE ALL ON FUNCTION
public.reservar_limpieza_fotografica()
FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL ON FUNCTION
public.finalizar_limpieza_fotografica(uuid, uuid, text)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
public.reservar_limpieza_fotografica()
TO service_role;

GRANT EXECUTE ON FUNCTION
public.finalizar_limpieza_fotografica(uuid, uuid, text)
TO service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;