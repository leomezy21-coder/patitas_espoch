BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE FUNCTION privado.proteger_referencia_fotografica_limpieza()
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
        WHERE c.estado IN (
            'procesando',
            'eliminada',
            'fallida'
        )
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

REVOKE ALL ON FUNCTION
privado.proteger_referencia_fotografica_limpieza()
FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER trg_proteger_referencia_fotografica_limpieza
BEFORE INSERT OR UPDATE OF
    id_fotografia,
    public_id_cloudinary,
    url_fotografia
ON public.fotografias
FOR EACH ROW
EXECUTE FUNCTION
    privado.proteger_referencia_fotografica_limpieza();

-- Impedir que una solicitud cancelada vuelva
-- a convertirse en una solicitud recuperable.

CREATE FUNCTION privado.proteger_cancelacion_fotografica_definitiva()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN

    IF OLD.estado = 'cancelada'
       AND (
           NEW.estado IS DISTINCT FROM OLD.estado
           OR NEW.id_solicitud IS DISTINCT FROM OLD.id_solicitud
           OR NEW.id_animal IS DISTINCT FROM OLD.id_animal
           OR NEW.corregir_fotografia IS DISTINCT FROM OLD.corregir_fotografia
           OR NEW.fotografia_public_id IS DISTINCT FROM OLD.fotografia_public_id
           OR NEW.fotografia_url IS DISTINCT FROM OLD.fotografia_url
           OR NEW.huella_fotografia IS DISTINCT FROM OLD.huella_fotografia
           OR NEW.token_procesamiento IS NOT NULL
           OR NEW.procesamiento_hasta IS NOT NULL
       )
    THEN

        RAISE EXCEPTION
            'La cancelacion de la solicitud es definitiva.'
        USING ERRCODE = 'PT409';

    END IF;

    RETURN NEW;

END;
$function$;

REVOKE ALL ON FUNCTION
privado.proteger_cancelacion_fotografica_definitiva()
FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER trg_proteger_cancelacion_fotografica_definitiva
BEFORE UPDATE
ON privado.solicitudes_correccion_animal
FOR EACH ROW
EXECUTE FUNCTION
    privado.proteger_cancelacion_fotografica_definitiva();

COMMIT;