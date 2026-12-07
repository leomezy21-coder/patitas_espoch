-- =====================================================
-- PATITAS ESPOCH
-- 70_generar_incidencias_automaticas_fuera_zona.sql
--
-- Generacion automatica de incidencias a partir
-- de avistamientos fuera de la zona habitual.
--
-- Requiere las migraciones 66, 67, 68 y 69.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. IDENTIFICAR EL ORIGEN DE LAS INCIDENCIAS
-- =====================================================

ALTER TABLE public.incidencias

ADD COLUMN generada_automaticamente
    boolean NOT NULL DEFAULT false;

ALTER TABLE public.incidencias

ADD CONSTRAINT incidencias_automaticas_consistentes

CHECK (
    generada_automaticamente IS FALSE

    OR (
        tipo IS NOT DISTINCT FROM 'fuera_zona'
        AND id_animal IS NOT NULL
        AND id_avistamiento IS NOT NULL
    )
);

-- =====================================================
-- 2. IMPEDIR INCIDENCIAS AUTOMATICAS DUPLICADAS
-- =====================================================

-- Un avistamiento solo puede originar una incidencia
-- automatica, incluso si esta fue resuelta.

CREATE UNIQUE INDEX
    idx_incidencia_automatica_avistamiento

ON public.incidencias (
    id_avistamiento
)

WHERE generada_automaticamente IS TRUE;

-- Un animal no puede tener simultaneamente dos
-- incidencias automaticas activas por fuera de zona.

CREATE UNIQUE INDEX
    idx_incidencia_automatica_animal_activa

ON public.incidencias (
    id_animal
)

WHERE generada_automaticamente IS TRUE

AND estado IN (
    'reportada',
    'en_atencion'
);

-- =====================================================
-- 3. GENERAR INCIDENCIA AL COMPLETAR EL AVISTAMIENTO
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.generar_incidencia_automatica_fuera_zona()

RETURNS trigger

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path TO ''

AS $function$

DECLARE

    v_avistamiento public.avistamientos%ROWTYPE;

    v_id_incidencia uuid;

    v_zona_habitual text;

    v_zona_detectada text;

    v_nombre_animal text;

    v_descripcion text;

    v_fecha timestamptz;

BEGIN

    -- Las fotografias de fichas no generan incidencias.

    IF NEW.id_avistamiento IS NULL THEN
        RETURN NEW;
    END IF;

    -- Esperar hasta que exista una fotografia registrada.

    IF nullif(btrim(NEW.url_fotografia), '') IS NULL THEN
        RETURN NEW;
    END IF;

    -- Consultar y bloquear el avistamiento.

    SELECT v.*

    INTO v_avistamiento

    FROM public.avistamientos v

    WHERE v.id_avistamiento = NEW.id_avistamiento

    FOR SHARE;

    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    -- Solo generar incidencias cuando la geocerca
    -- confirme que esta fuera de su zona habitual.

    IF v_avistamiento.fuera_zona_habitual
        IS DISTINCT FROM TRUE THEN

        RETURN NEW;

    END IF;

    IF v_avistamiento.id_zona_habitual_referencia IS NULL
        OR v_avistamiento.id_animal IS NULL
        OR v_avistamiento.ubicacion IS NULL THEN

        RETURN NEW;

    END IF;

    -- Evitar asociaciones inconsistentes entre la foto
    -- y el animal del avistamiento.

    IF NEW.id_animal IS NOT NULL
        AND NEW.id_animal IS DISTINCT FROM
            v_avistamiento.id_animal THEN

        RAISE EXCEPTION
            'La fotografia no corresponde al animal del avistamiento.'
            USING ERRCODE = '22023';

    END IF;

    -- Solo se generan incidencias para fichas activas
    -- y no eliminadas.

    SELECT a.nombre

    INTO v_nombre_animal

    FROM public.animales a

    WHERE a.id_animal = v_avistamiento.id_animal

      AND a.activo IS TRUE

      AND a.eliminado IS FALSE

    FOR SHARE;

    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    -- Comprobar que el usuario reportante sigue activo.

    PERFORM 1

    FROM public.perfiles_usuario p

    WHERE p.id_usuario = v_avistamiento.id_usuario

      AND p.activo IS TRUE

      AND p.id_rol IN (1, 2, 3)

    FOR SHARE;

    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    -- Serializar la generacion automatica por animal.
    -- Evita duplicados entre reportes simultaneos.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            'patitas:incidencia_fuera_zona:'
            || v_avistamiento.id_animal::text,
            0
        )
    );

    -- No volver a generar una incidencia para
    -- un avistamiento que ya origino un reporte
    -- de fuera de zona.

    IF EXISTS (

        SELECT 1

        FROM public.incidencias i

        WHERE i.id_avistamiento =
            v_avistamiento.id_avistamiento

          AND i.tipo = 'fuera_zona'

    ) THEN

        RETURN NEW;

    END IF;

    -- No crear otra incidencia automatica mientras
    -- exista una incidencia activa por fuera de zona,
    -- sea manual o automatica.

    IF EXISTS (

        SELECT 1

        FROM public.incidencias i

        WHERE i.id_animal = v_avistamiento.id_animal

          AND i.tipo = 'fuera_zona'

          AND i.estado IN (
              'reportada',
              'en_atencion'
          )

    ) THEN

        RETURN NEW;

    END IF;

    -- =================================================
    -- 4. CONSTRUIR LA DESCRIPCION
    -- =================================================

    SELECT z.nombre

    INTO v_zona_habitual

    FROM public.zonas z

    WHERE z.id_zona =
        v_avistamiento.id_zona_habitual_referencia;

    SELECT z.nombre

    INTO v_zona_detectada

    FROM public.zonas z

    WHERE z.id_zona = coalesce(
        v_avistamiento.id_zona_detectada,
        v_avistamiento.id_campus_detectado
    );

    v_descripcion :=
        'Incidencia generada automaticamente por geocerca. '
        || 'El animal '
        || coalesce(v_nombre_animal, 'comunitario')
        || ' fue reportado fuera de su zona habitual. '
        || 'Zona habitual de referencia: '
        || coalesce(v_zona_habitual, 'No disponible')
        || '. ';

    IF v_avistamiento.dentro_campus IS FALSE THEN

        v_descripcion := v_descripcion
            || 'El avistamiento se registro fuera del campus. ';

    ELSE

        v_descripcion := v_descripcion
            || 'Zona detectada: '
            || coalesce(
                v_zona_detectada,
                'Sin sector identificado'
            )
            || '. ';

    END IF;

    IF nullif(
        btrim(v_avistamiento.observaciones),
        ''
    ) IS NOT NULL THEN

        v_descripcion := v_descripcion
            || 'Observaciones del avistamiento: '
            || v_avistamiento.observaciones;

    END IF;

    v_descripcion := left(v_descripcion, 2000);

    -- =================================================
    -- 5. REGISTRAR LA INCIDENCIA
    -- =================================================

    v_id_incidencia := pg_catalog.gen_random_uuid();

    v_fecha := clock_timestamp();

    INSERT INTO public.incidencias (

        id_incidencia,

        id_animal,

        id_avistamiento,

        id_usuario_reporta,

        id_usuario_responsable,

        id_zona,

        tipo,

        descripcion,

        ubicacion,

        estado,

        fecha_registro,

        fecha_actualizacion,

        fecha_resolucion,

        generada_automaticamente

    )

    VALUES (

        v_id_incidencia,

        v_avistamiento.id_animal,

        v_avistamiento.id_avistamiento,

        v_avistamiento.id_usuario,

        NULL,

        coalesce(
            v_avistamiento.id_zona_detectada,
            v_avistamiento.id_campus_detectado
        ),

        'fuera_zona',

        v_descripcion,

        v_avistamiento.ubicacion,

        'reportada',

        v_fecha,

        v_fecha,

        NULL,

        true

    );

    -- =================================================
    -- 6. REGISTRAR EL ESTADO INICIAL EN EL HISTORIAL
    -- =================================================

    INSERT INTO public.historial_estados_incidencias (

        id_incidencia,

        estado_anterior,

        estado_nuevo,

        cambiado_por,

        fecha_cambio

    )

    VALUES (

        v_id_incidencia,

        NULL,

        'reportada',

        v_avistamiento.id_usuario,

        v_fecha

    );

    -- El trigger existente de incidencias generara
    -- las notificaciones internas correspondientes.

    RETURN NEW;

END;

$function$;

-- =====================================================
-- 7. INSTALAR TRIGGER EN FOTOGRAFIAS
-- =====================================================

CREATE TRIGGER
    trg_generar_incidencia_automatica_fuera_zona

AFTER INSERT

ON public.fotografias

FOR EACH ROW

WHEN (NEW.id_avistamiento IS NOT NULL)

EXECUTE FUNCTION
    privado.generar_incidencia_automatica_fuera_zona();

-- =====================================================
-- 8. PROTEGER LA IDENTIDAD DE AVISTAMIENTOS
--    VINCULADOS A INCIDENCIAS
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.proteger_identidad_avistamiento_con_incidencia()

RETURNS trigger

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path TO ''

AS $function$

BEGIN

    IF NEW.id_animal IS DISTINCT FROM OLD.id_animal THEN

        IF EXISTS (

            SELECT 1

            FROM public.incidencias i

            WHERE i.id_avistamiento = OLD.id_avistamiento

        ) THEN

            RAISE EXCEPTION
                'Este avistamiento tiene una incidencia vinculada. Su identidad requiere revision antes de modificarse.'
                USING ERRCODE = '22023';

        END IF;

    END IF;

    RETURN NEW;

END;

$function$;

CREATE TRIGGER
    trg_proteger_identidad_avistamiento_con_incidencia

BEFORE UPDATE OF id_animal

ON public.avistamientos

FOR EACH ROW

EXECUTE FUNCTION
    privado.proteger_identidad_avistamiento_con_incidencia();

-- =====================================================
-- 9. PROTEGER LOS PERMISOS
-- =====================================================

ALTER FUNCTION
    privado.generar_incidencia_automatica_fuera_zona()

OWNER TO postgres;

ALTER FUNCTION
    privado.proteger_identidad_avistamiento_con_incidencia()

OWNER TO postgres;

REVOKE ALL

ON FUNCTION
    privado.generar_incidencia_automatica_fuera_zona()

FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL

ON FUNCTION
    privado.proteger_identidad_avistamiento_con_incidencia()

FROM PUBLIC, anon, authenticated, service_role;

-- =====================================================
-- 10. MANTENER DESHABILITADA LA ELIMINACION DE FICHAS
-- =====================================================

REVOKE ALL

ON FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)

FROM PUBLIC, anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;