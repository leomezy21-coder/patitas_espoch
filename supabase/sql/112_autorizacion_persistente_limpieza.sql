BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE privado.cola_limpieza_fotografica
ADD COLUMN borrado_autorizado_en timestamptz;

UPDATE privado.cola_limpieza_fotografica
SET borrado_autorizado_en = fecha_actualizacion
WHERE estado IN ('procesando', 'eliminada', 'fallida');

CREATE FUNCTION privado.proteger_autorizacion_limpieza()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.borrado_autorizado_en IS NOT NULL THEN
            RAISE EXCEPTION
                'No se puede eliminar un identificador retirado.'
                USING ERRCODE = 'PT409';
        END IF;

        RETURN OLD;
    END IF;

    IF OLD.borrado_autorizado_en IS NOT NULL
       AND (
           NEW.borrado_autorizado_en
               IS DISTINCT FROM OLD.borrado_autorizado_en
           OR NEW.id_solicitud
               IS DISTINCT FROM OLD.id_solicitud
           OR NEW.id_animal
               IS DISTINCT FROM OLD.id_animal
           OR NEW.public_id
               IS DISTINCT FROM OLD.public_id
           OR NEW.huella_fotografia
               IS DISTINCT FROM OLD.huella_fotografia
       )
    THEN
        RAISE EXCEPTION
            'La autorizacion de limpieza es permanente.'
            USING ERRCODE = 'PT409';
    END IF;

    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION
privado.proteger_autorizacion_limpieza()
FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER trg_proteger_autorizacion_limpieza
BEFORE UPDATE OR DELETE
ON privado.cola_limpieza_fotografica
FOR EACH ROW
EXECUTE FUNCTION privado.proteger_autorizacion_limpieza();


CREATE OR REPLACE FUNCTION public.reservar_limpieza_fotografica()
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
        borrado_autorizado_en = coalesce(
            borrado_autorizado_en,
            clock_timestamp()
        ),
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

CREATE OR REPLACE FUNCTION privado.proteger_referencia_fotografica_limpieza()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
    v_id uuid;
BEGIN

    IF TG_OP = 'UPDATE' THEN
        IF NEW.id_fotografia IS NOT DISTINCT FROM OLD.id_fotografia
           AND NEW.public_id_cloudinary IS NOT DISTINCT FROM OLD.public_id_cloudinary
           AND NEW.url_fotografia IS NOT DISTINCT FROM OLD.url_fotografia
        THEN
            RETURN NEW;
        END IF;
    END IF;

    -- Bloquear tanto el identificador directo como
    -- cualquier identificador retirado que coincida
    -- con el public_id o la URL.

    FOR v_id IN
        SELECT DISTINCT candidatos.id
        FROM (
            SELECT NEW.id_fotografia AS id

            UNION

            SELECT c.id_solicitud
            FROM privado.cola_limpieza_fotografica c
            WHERE c.public_id = NEW.public_id_cloudinary
               OR strpos(
                   coalesce(NEW.url_fotografia, ''),
                   '/' || c.public_id || '.'
               ) > 0
        ) candidatos
        WHERE candidatos.id IS NOT NULL
        ORDER BY candidatos.id
    LOOP

        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(
                'patitas:foto:' || v_id::text,
                0
            )
        );

    END LOOP;

    IF EXISTS (
        SELECT 1
        FROM privado.cola_limpieza_fotografica c
        WHERE c.borrado_autorizado_en IS NOT NULL
        AND (
            c.id_solicitud = NEW.id_fotografia
            OR c.public_id = NEW.public_id_cloudinary
            OR strpos(
                coalesce(NEW.url_fotografia, ''),
                '/' || c.public_id || '.'
            ) > 0
        )
    )
    THEN

        RAISE EXCEPTION
            'El recurso fotografico esta retirado o reservado para limpieza.'
        USING ERRCODE = 'PT409';

    END IF;

    RETURN NEW;

END;
$function$;


CREATE FUNCTION privado.proteger_referencias_adicionales_limpieza()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
    v_id uuid;
    v_public_id text;
    v_url text;
    v_propia uuid;
    v_anterior text;
    v_nueva text;
BEGIN
    IF TG_TABLE_NAME = 'solicitudes_correccion_animal' THEN

        IF TG_OP = 'UPDATE' THEN
            IF NEW.fotografia_public_id
                   IS NOT DISTINCT FROM OLD.fotografia_public_id
               AND NEW.fotografia_url
                   IS NOT DISTINCT FROM OLD.fotografia_url
               AND NEW.id_solicitud
                   IS NOT DISTINCT FROM OLD.id_solicitud
            THEN
                RETURN NEW;
            END IF;
        END IF;

        v_public_id := NEW.fotografia_public_id;
        v_url := NEW.fotografia_url;
        v_propia := NEW.id_solicitud;

    ELSE

        IF TG_OP = 'UPDATE' THEN
            IF NEW.datos_anteriores
                   IS NOT DISTINCT FROM OLD.datos_anteriores
               AND NEW.datos_nuevos
                   IS NOT DISTINCT FROM OLD.datos_nuevos
            THEN
                RETURN NEW;
            END IF;
        END IF;

        v_anterior :=
            NEW.datos_anteriores ->> 'id_fotografia';

        v_nueva :=
            NEW.datos_nuevos ->> 'id_fotografia';

    END IF;

    FOR v_id IN
        SELECT DISTINCT c.id_solicitud
        FROM privado.cola_limpieza_fotografica c
        WHERE c.public_id = v_public_id
           OR strpos(
               coalesce(v_url, ''),
               '/' || c.public_id || '.'
           ) > 0
           OR c.id_solicitud::text = v_anterior
           OR c.id_solicitud::text = v_nueva
        ORDER BY c.id_solicitud
    LOOP
        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(
                'patitas:foto:' || v_id::text,
                0
            )
        );

        IF EXISTS (
            SELECT 1
            FROM privado.cola_limpieza_fotografica c
            WHERE c.id_solicitud = v_id
              AND c.borrado_autorizado_en IS NOT NULL
        )
        THEN
            RAISE EXCEPTION
                'No se permite referenciar una fotografia retirada.'
                USING ERRCODE = 'PT409';
        END IF;
    END LOOP;

    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION
privado.proteger_referencias_adicionales_limpieza()
FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER trg_proteger_solicitudes_limpieza
BEFORE INSERT OR UPDATE OF
    fotografia_public_id,
    fotografia_url,
    id_solicitud
ON privado.solicitudes_correccion_animal
FOR EACH ROW
EXECUTE FUNCTION
    privado.proteger_referencias_adicionales_limpieza();

CREATE TRIGGER trg_proteger_historial_limpieza
BEFORE INSERT OR UPDATE OF
    datos_anteriores,
    datos_nuevos
ON public.historial_edicion_animales
FOR EACH ROW
EXECUTE FUNCTION
    privado.proteger_referencias_adicionales_limpieza();

NOTIFY pgrst, 'reload schema';

COMMIT;