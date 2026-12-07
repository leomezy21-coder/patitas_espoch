-- =====================================================
-- PATITAS ESPOCH
-- 69_proteger_modificaciones_fichas_eliminadas.sql
--
-- Proteccion de escrituras sobre fichas eliminadas
-- y evaluaciones de fichas archivadas.
--
-- Requiere los scripts 64, 66, 67 y 68.
-- La eliminacion permanece deshabilitada.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. VALIDAR Y BLOQUEAR REFERENCIAS A ANIMALES
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.proteger_animal_escritura(
        p_id_animal uuid,
        p_exigir_activa boolean DEFAULT false
    )
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_activo boolean;
    v_eliminado boolean;

BEGIN

    -- Permitir referencias opcionales sin animal.

    IF p_id_animal IS NULL THEN
        RETURN;
    END IF;

    -- El bloqueo evita que el animal sea eliminado
    -- mientras se ejecuta una operacion relacionada.

    SELECT a.activo, a.eliminado
    INTO v_activo, v_eliminado
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
    FOR SHARE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha del animal no esta disponible.'
            USING ERRCODE = '22023';

    END IF;

    IF v_eliminado IS TRUE THEN

        RAISE EXCEPTION
            'No se permiten modificaciones sobre una ficha eliminada.'
            USING ERRCODE = '22023';

    END IF;

    IF p_exigir_activa IS TRUE
        AND v_activo IS DISTINCT FROM TRUE THEN

        RAISE EXCEPTION
            'Debes desarchivar la ficha antes de modificarla.'
            USING ERRCODE = '22023';

    END IF;

END;

$function$;

-- =====================================================
-- 2. VALIDAR REFERENCIAS A AVISTAMIENTOS
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.proteger_avistamiento_escritura(
        p_id_avistamiento uuid
    )
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_id_animal uuid;

BEGIN

    IF p_id_avistamiento IS NULL THEN
        RETURN;
    END IF;

    SELECT v.id_animal
    INTO v_id_animal
    FROM public.avistamientos v
    WHERE v.id_avistamiento = p_id_avistamiento
    FOR SHARE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'El avistamiento no esta disponible.'
            USING ERRCODE = '22023';

    END IF;

    PERFORM privado.proteger_animal_escritura(
        v_id_animal,
        false
    );

END;

$function$;

-- =====================================================
-- 3. VALIDAR REFERENCIAS A INCIDENCIAS
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.proteger_incidencia_escritura(
        p_id_incidencia uuid
    )
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_id_animal uuid;
    v_id_avistamiento uuid;

BEGIN

    IF p_id_incidencia IS NULL THEN
        RETURN;
    END IF;

    SELECT
        i.id_animal,
        i.id_avistamiento

    INTO
        v_id_animal,
        v_id_avistamiento

    FROM public.incidencias i

    WHERE i.id_incidencia = p_id_incidencia

    FOR SHARE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La incidencia no esta disponible.'
            USING ERRCODE = '22023';

    END IF;

    PERFORM privado.proteger_animal_escritura(
        v_id_animal,
        false
    );

    PERFORM privado.proteger_avistamiento_escritura(
        v_id_avistamiento
    );

END;

$function$;

-- =====================================================
-- 4. PROTEGER LA TABLA PRINCIPAL DE ANIMALES
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.fn_proteger_estado_ficha_animal()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_archivo public.bitacora_archivo_animales%ROWTYPE;

BEGIN

    -- Una ficha nueva no puede nacer eliminada.

    IF TG_OP = 'INSERT' THEN

        IF NEW.eliminado IS TRUE THEN

            RAISE EXCEPTION
                'Una ficha nueva no puede registrarse como eliminada.'
                USING ERRCODE = '22023';

        END IF;

        RETURN NEW;

    END IF;

    -- Una ficha eliminada queda protegida contra
    -- actualizaciones y eliminaciones fisicas.

    IF OLD.eliminado IS TRUE THEN

        RAISE EXCEPTION
            'La ficha fue eliminada y no puede modificarse.'
            USING ERRCODE = '22023';

    END IF;

    -- La eliminacion fisica de otras fichas conserva
    -- las restricciones y permisos existentes.

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    -- No permitir eliminar directamente una ficha activa.

    IF NEW.eliminado IS TRUE THEN

        IF OLD.activo IS DISTINCT FROM FALSE THEN

            RAISE EXCEPTION
                'Debes archivar la ficha antes de eliminarla.'
                USING ERRCODE = '22023';

        END IF;

        -- Verificar tambien el registro de archivado.

        SELECT b.*
        INTO v_archivo

        FROM public.bitacora_archivo_animales b

        WHERE b.id_animal = OLD.id_animal

        ORDER BY b.id_registro DESC

        LIMIT 1
        FOR SHARE;

        IF NOT FOUND
            OR v_archivo.fecha_desarchivo IS NOT NULL
            OR v_archivo.desarchivado_por IS NOT NULL THEN

            RAISE EXCEPTION
                'No existe un archivado valido para eliminar la ficha.'
                USING ERRCODE = '22023';

        END IF;

    END IF;

    -- Mientras permanezca archivada, no se permiten
    -- modificaciones directas de la ficha.
    --
    -- Se permite cambiar a activa o eliminada mediante
    -- las operaciones correspondientes.

    IF OLD.activo IS FALSE
        AND NEW.activo IS DISTINCT FROM TRUE
        AND NEW.eliminado IS FALSE THEN

        RAISE EXCEPTION
            'Debes desarchivar la ficha antes de modificarla.'
            USING ERRCODE = '22023';

    END IF;

    RETURN NEW;

END;

$function$;

CREATE TRIGGER trg_proteger_estado_ficha_animal

BEFORE INSERT OR UPDATE OR DELETE

ON public.animales

FOR EACH ROW

EXECUTE FUNCTION
    privado.fn_proteger_estado_ficha_animal();

-- =====================================================
-- 5. PROTEGER LAS TABLAS RELACIONADAS
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.fn_proteger_datos_animal_relacionados()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_filas jsonb[] := ARRAY[]::jsonb[];

    v_fila jsonb;

    v_exigir_activa boolean;

BEGIN

    -- Comprobar el estado anterior y el nuevo.
    -- Evita eludir la proteccion cambiando el ID
    -- del animal asociado a un registro existente.

    IF TG_OP IN ('UPDATE', 'DELETE') THEN

        v_filas := array_append(
            v_filas,
            to_jsonb(OLD)
        );

    END IF;

    IF TG_OP IN ('INSERT', 'UPDATE') THEN

        v_filas := array_append(
            v_filas,
            to_jsonb(NEW)
        );

    END IF;

    -- Las evaluaciones requieren una ficha activa.
    -- Los nuevos reportes tambien requieren una
    -- ficha activa cuando tienen un animal asociado.

    v_exigir_activa :=

        TG_TABLE_NAME IN (
            'comportamientos',
            'vacunaciones',
            'reevaluaciones_comportamiento',
            'historial_reevaluaciones_comportamiento'
        )

        OR

        (
            TG_OP = 'INSERT'

            AND TG_TABLE_NAME IN (
                'avistamientos',
                'incidencias'
            )
        );

    FOREACH v_fila IN ARRAY v_filas

    LOOP

        -- Validar referencia directa al animal.

        IF v_fila ? 'id_animal' THEN

            PERFORM privado.proteger_animal_escritura(
                (v_fila->>'id_animal')::uuid,
                v_exigir_activa
            );

        END IF;

        -- Validar candidatos de identificacion.

        IF v_fila ? 'id_animal_candidato' THEN

            PERFORM privado.proteger_animal_escritura(
                (v_fila->>'id_animal_candidato')::uuid,
                false
            );

        END IF;

        -- Validar referencias indirectas a traves
        -- de avistamientos.
        --
        -- No se consulta a si misma la tabla
        -- avistamientos durante su escritura.

        IF TG_TABLE_NAME <> 'avistamientos'

            AND v_fila ? 'id_avistamiento' THEN

            PERFORM privado.proteger_avistamiento_escritura(
                (v_fila->>'id_avistamiento')::uuid
            );

        END IF;

        -- Proteger historial y registros asociados
        -- a incidencias de animales eliminados.

        IF TG_TABLE_NAME <> 'incidencias'

            AND v_fila ? 'id_incidencia' THEN

            PERFORM privado.proteger_incidencia_escritura(
                (v_fila->>'id_incidencia')::uuid
            );

        END IF;

    END LOOP;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    RETURN NEW;

END;

$function$;

-- =====================================================
-- 6. INSTALAR TRIGGERS EN TABLAS RELACIONADAS
-- =====================================================

DO $$

DECLARE

    v_tabla text;

BEGIN

    FOREACH v_tabla IN ARRAY ARRAY[

        'avistamientos',

        'incidencias',

        'comportamientos',

        'vacunaciones',

        'fotografias',

        'coincidencias_fotograficas',

        'reevaluaciones_comportamiento',

        'historial_reevaluaciones_comportamiento',

        'historial_estados_incidencias',

        'bitacora_archivo_animales'

    ]

    LOOP

        -- Si falta una tabla, detener la migracion.

        IF to_regclass(
            format('public.%I', v_tabla)
        ) IS NULL THEN

            RAISE EXCEPTION
                'No se encontro la tabla %.',
                v_tabla;

        END IF;

        EXECUTE format(

            'CREATE TRIGGER
                trg_proteger_datos_animal_relacionados

            BEFORE INSERT OR UPDATE OR DELETE

            ON public.%I

            FOR EACH ROW

            EXECUTE FUNCTION
                privado.fn_proteger_datos_animal_relacionados()',

            v_tabla

        );

    END LOOP;

END;

$$;

-- =====================================================
-- 7. PROTEGER LAS FUNCIONES PRIVADAS
-- =====================================================

ALTER FUNCTION
    privado.proteger_animal_escritura(uuid, boolean)
OWNER TO postgres;

ALTER FUNCTION
    privado.proteger_avistamiento_escritura(uuid)
OWNER TO postgres;

ALTER FUNCTION
    privado.proteger_incidencia_escritura(uuid)
OWNER TO postgres;

ALTER FUNCTION
    privado.fn_proteger_estado_ficha_animal()
OWNER TO postgres;

ALTER FUNCTION
    privado.fn_proteger_datos_animal_relacionados()
OWNER TO postgres;

REVOKE ALL
ON FUNCTION privado.proteger_animal_escritura(
    uuid, boolean
)
FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL
ON FUNCTION privado.proteger_avistamiento_escritura(uuid)
FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL
ON FUNCTION privado.proteger_incidencia_escritura(uuid)
FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL
ON FUNCTION privado.fn_proteger_estado_ficha_animal()
FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL
ON FUNCTION privado.fn_proteger_datos_animal_relacionados()
FROM PUBLIC, anon, authenticated, service_role;

-- =====================================================
-- 8. MANTENER DESHABILITADA LA ELIMINACION
-- =====================================================

REVOKE ALL
ON FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)
FROM PUBLIC, anon, authenticated, service_role;

-- =====================================================
-- 9. ACTUALIZAR CACHE DE POSTGREST
-- =====================================================

NOTIFY pgrst, 'reload schema';

COMMIT;