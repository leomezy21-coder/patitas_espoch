BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- ============================================================
-- SQL 96
-- PROTECCION DEL CICLO DE VIDA DE LAS FICHAS DE ANIMALES
-- ============================================================

-- ============================================================
-- 1. COMPROBAR DEPENDENCIAS
-- ============================================================

DO $$
BEGIN

    IF to_regclass(
        'public.historial_revision_animales'
    ) IS NULL THEN

        RAISE EXCEPTION
            'Debes instalar primero el SQL 88.';

    END IF;

    IF to_regclass(
        'public.verificaciones_fisicas_animales'
    ) IS NULL THEN

        RAISE EXCEPTION
            'Debes instalar primero el SQL 91.';

    END IF;

    IF to_regprocedure(
        'public.reabrir_ficha_animal(uuid,bigint,text,text,text)'
    ) IS NULL THEN

        RAISE EXCEPTION
            'Debes instalar primero el SQL 94.';

    END IF;

END;
$$;


-- ============================================================
-- 2. VALIDAR OPERACIONES PENDIENTES ANTES DE ARCHIVAR
-- ============================================================

CREATE OR REPLACE FUNCTION
privado.validar_archivado_animal(
    p_id_animal uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN

    -- Compartir el bloqueo de las operaciones Gemini.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        71313001
    );

    -- Incidencias activas.

    IF EXISTS (
        SELECT 1
        FROM public.incidencias i
        WHERE i.estado IN (
            'reportada',
            'en_atencion'
        )
        AND (
            i.id_animal = p_id_animal
            OR EXISTS (
                SELECT 1
                FROM public.avistamientos a
                WHERE a.id_avistamiento = i.id_avistamiento
                  AND a.id_animal = p_id_animal
            )
        )
    ) THEN

        RAISE EXCEPTION
            'No se puede archivar la ficha porque tiene incidencias activas.'
            USING ERRCODE = '22023';

    END IF;


    -- Reevaluaciones pendientes.

    IF EXISTS (
        SELECT 1
        FROM public.reevaluaciones_comportamiento r
        WHERE r.estado IN (
            'pendiente',
            'en_revision'
        )
        AND (
            r.id_animal = p_id_animal
            OR EXISTS (
                SELECT 1
                FROM public.incidencias i
                WHERE i.id_incidencia = r.id_incidencia
                AND (
                    i.id_animal = p_id_animal
                    OR EXISTS (
                        SELECT 1
                        FROM public.avistamientos a
                        WHERE a.id_avistamiento = i.id_avistamiento
                          AND a.id_animal = p_id_animal
                    )
                )
            )
        )
    ) THEN

        RAISE EXCEPTION
            'No se puede archivar la ficha porque tiene reevaluaciones pendientes.'
            USING ERRCODE = '22023';

    END IF;


    -- Notificaciones Firebase en procesamiento.

    IF EXISTS (
        SELECT 1
        FROM public.notificaciones n
        WHERE n.estado_envio = 'procesando'
        AND (
            EXISTS (
                SELECT 1
                FROM public.avistamientos a
                WHERE a.id_avistamiento = n.id_avistamiento
                  AND a.id_animal = p_id_animal
            )
            OR EXISTS (
                SELECT 1
                FROM public.incidencias i
                WHERE i.id_incidencia = n.id_incidencia
                AND (
                    i.id_animal = p_id_animal
                    OR EXISTS (
                        SELECT 1
                        FROM public.avistamientos a
                        WHERE a.id_avistamiento = i.id_avistamiento
                          AND a.id_animal = p_id_animal
                    )
                )
            )
        )
    ) THEN

        RAISE EXCEPTION
            'Existen notificaciones Firebase en procesamiento.'
            USING ERRCODE = '55000';

    END IF;


    -- Sincronizaciones Telegram pendientes.

    IF EXISTS (
        SELECT 1
        FROM public.sincronizaciones_incidencias s
        JOIN public.incidencias i
          ON i.id_incidencia = s.id_incidencia
        WHERE s.servicio = 'telegram'
          AND s.estado = 'reclamado'
          AND (
              i.id_animal = p_id_animal
              OR EXISTS (
                  SELECT 1
                  FROM public.avistamientos a
                  WHERE a.id_avistamiento = i.id_avistamiento
                    AND a.id_animal = p_id_animal
              )
          )
    ) THEN

        RAISE EXCEPTION
            'Existen avisos Telegram en procesamiento.'
            USING ERRCODE = '55000';

    END IF;


    -- Proteccion conservadora de Gemini.
    -- Se mantiene hasta disponer de candidatos individuales.

    IF EXISTS (
        SELECT 1
        FROM public.registros_interoperabilidad r
        WHERE r.servicio = 'Gemini'
          AND r.operacion = 'identificar_fotografia'
          AND r.resultado = 'en_curso'
    ) THEN

        RAISE EXCEPTION
            'Existe un analisis fotografico en curso. Intenta nuevamente cuando finalice.'
            USING ERRCODE = '55000';

    END IF;

END;
$$;


-- ============================================================
-- 3. REEMPLAZAR EL PROCEDIMIENTO DE ARCHIVADO
-- ============================================================

CREATE OR REPLACE FUNCTION
public.archivar_ficha_animal(
    p_id_animal uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

BEGIN

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[3]::smallint[]
    );

    IF p_id_animal IS NULL THEN

        RAISE EXCEPTION
            'Selecciona una ficha valida.'
            USING ERRCODE = '22023';

    END IF;


    SELECT a.*
    INTO v_animal
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
    FOR UPDATE;


    IF NOT FOUND
       OR v_animal.eliminado IS TRUE
    THEN

        RAISE EXCEPTION
            'La ficha no esta disponible.'
            USING ERRCODE = '22023';

    END IF;


    -- Archivado idempotente.

    IF v_animal.activo IS FALSE THEN

        RETURN privado.ficha_animal_json(
            p_id_animal
        );

    END IF;


    -- Impedir abandonar revisiones en curso.

    IF v_animal.revision_administrativa NOT IN (
        'pendiente',
        'aprobada',
        'rechazada'
    ) THEN

        RAISE EXCEPTION
            'Debes finalizar la revision antes de archivar la ficha.'
            USING ERRCODE = '22023';

    END IF;


    IF v_animal.revision_asignada_a IS NOT NULL THEN

        RAISE EXCEPTION
            'La ficha tiene una revision asignada.'
            USING ERRCODE = '22023';

    END IF;


    PERFORM privado.validar_archivado_animal(
        p_id_animal
    );


    UPDATE public.animales
    SET activo = false
    WHERE id_animal = p_id_animal;


    INSERT INTO public.bitacora_archivo_animales (
        id_animal,
        archivado_por,
        fecha_archivo
    )
    VALUES (
        p_id_animal,
        v_usuario,
        clock_timestamp()
    );


    RETURN privado.ficha_animal_json(
        p_id_animal
    );

END;
$$;


-- ============================================================
-- 4. PROTEGER TRANSICIONES DEL CICLO DE VIDA
-- ============================================================

CREATE OR REPLACE FUNCTION
privado.fn_proteger_estado_ficha_animal()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE

    v_archivo public.bitacora_archivo_animales%ROWTYPE;

BEGIN

    -- Bloquear eliminaciones fisicas.

    IF TG_OP = 'DELETE' THEN

        RAISE EXCEPTION
            'La eliminacion fisica de fichas no esta permitida.'
            USING ERRCODE = '42501';

    END IF;


    -- Proteger nuevos registros.

    IF TG_OP = 'INSERT' THEN

        IF NEW.eliminado IS TRUE THEN

            RAISE EXCEPTION
                'Una ficha nueva no puede registrarse como eliminada.'
                USING ERRCODE = '22023';

        END IF;

        IF NEW.activo IS DISTINCT FROM TRUE THEN

            RAISE EXCEPTION
                'Una ficha nueva debe registrarse como activa.'
                USING ERRCODE = '22023';

        END IF;

        IF NEW.revision_administrativa <> 'pendiente' THEN

            RAISE EXCEPTION
                'Una ficha nueva debe iniciar pendiente de revision.'
                USING ERRCODE = '22023';

        END IF;

        RETURN NEW;

    END IF;


    -- Las fichas eliminadas son inmutables.

    IF OLD.eliminado IS TRUE THEN

        RAISE EXCEPTION
            'La ficha fue eliminada y no puede modificarse.'
            USING ERRCODE = '22023';

    END IF;


    -- Proteger eliminacion logica.

    IF NEW.eliminado IS TRUE THEN

        IF OLD.activo IS DISTINCT FROM FALSE
           OR NEW.activo IS DISTINCT FROM FALSE
        THEN

            RAISE EXCEPTION
                'Debes archivar la ficha antes de eliminarla.'
                USING ERRCODE = '22023';

        END IF;


        SELECT b.*
        INTO v_archivo
        FROM public.bitacora_archivo_animales b
        WHERE b.id_animal = OLD.id_animal
        ORDER BY b.id_registro DESC
        LIMIT 1
        FOR SHARE;


        IF NOT FOUND
           OR v_archivo.fecha_desarchivo IS NOT NULL
           OR v_archivo.desarchivado_por IS NOT NULL
        THEN

            RAISE EXCEPTION
                'No existe un archivado valido para eliminar la ficha.'
                USING ERRCODE = '22023';

        END IF;

    END IF;


    -- Impedir archivar una revision sin finalizar.

    IF OLD.activo IS TRUE
       AND NEW.activo IS FALSE
       AND NEW.eliminado IS FALSE
    THEN

        IF NEW.revision_administrativa NOT IN (
            'pendiente',
            'aprobada',
            'rechazada'
        ) THEN

            RAISE EXCEPTION
                'No se puede archivar una revision en curso.'
                USING ERRCODE = '22023';

        END IF;

        IF NEW.revision_asignada_a IS NOT NULL THEN

            RAISE EXCEPTION
                'No se puede archivar una ficha asignada.'
                USING ERRCODE = '22023';

        END IF;

        PERFORM privado.validar_archivado_animal(
            OLD.id_animal
        );

    END IF;


    -- Proteger fichas que permanecen archivadas.

    IF OLD.activo IS FALSE
       AND NEW.activo IS DISTINCT FROM TRUE
       AND NEW.eliminado IS FALSE
    THEN

        RAISE EXCEPTION
            'Debes desarchivar la ficha antes de modificarla.'
            USING ERRCODE = '22023';

    END IF;


    -- Una ficha rechazada solo puede volver a estar
    -- activa mediante un nuevo ciclo de revision.

    IF OLD.revision_administrativa = 'rechazada'
       AND OLD.activo IS FALSE
       AND NEW.activo IS TRUE
    THEN

        IF NEW.revision_administrativa <> 'pendiente'
           OR NEW.ciclo_revision <> OLD.ciclo_revision + 1
           OR NEW.revision_asignada_a IS NOT NULL
           OR NEW.revision_asignada_en IS NOT NULL
        THEN

            RAISE EXCEPTION
                'Las fichas rechazadas requieren una reapertura formal.'
                USING ERRCODE = '22023';

        END IF;

    END IF;


    -- Una ficha archivada ordinariamente conserva
    -- su estado de revision al restaurarse.

    IF OLD.activo IS FALSE
       AND NEW.activo IS TRUE
       AND OLD.revision_administrativa <> 'rechazada'
    THEN

        IF NEW.revision_administrativa
           IS DISTINCT FROM OLD.revision_administrativa
           OR NEW.ciclo_revision
           IS DISTINCT FROM OLD.ciclo_revision
        THEN

            RAISE EXCEPTION
                'La restauracion no puede modificar el estado de revision.'
                USING ERRCODE = '22023';

        END IF;

    END IF;


    -- Los ciclos de revision nunca retroceden.

    IF NEW.ciclo_revision < OLD.ciclo_revision THEN

        RAISE EXCEPTION
            'El ciclo de revision no puede retroceder.'
            USING ERRCODE = '22023';

    END IF;


    -- Las versiones de las fichas nunca retroceden.

    IF NEW.version_ficha < OLD.version_ficha THEN

        RAISE EXCEPTION
            'La version de la ficha no puede retroceder.'
            USING ERRCODE = '22023';

    END IF;


    RETURN NEW;

END;
$$;


-- ============================================================
-- 5. IMPEDIR FICHAS RECHAZADAS ACTIVAS AL FINALIZAR
--    UNA TRANSACCION
-- ============================================================

CREATE OR REPLACE FUNCTION
privado.validar_ciclo_vida_animal_final()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE

    v_animal public.animales%ROWTYPE;

BEGIN

    SELECT a.*
    INTO v_animal
    FROM public.animales a
    WHERE a.id_animal = NEW.id_animal;


    IF NOT FOUND THEN

        RETURN NULL;

    END IF;


    IF v_animal.revision_administrativa = 'rechazada'
       AND v_animal.activo IS TRUE
    THEN

        RAISE EXCEPTION
            'Una ficha rechazada debe quedar archivada.'
            USING ERRCODE = '23514';

    END IF;


    IF v_animal.eliminado IS TRUE
       AND v_animal.activo IS TRUE
    THEN

        RAISE EXCEPTION
            'Una ficha eliminada no puede permanecer activa.'
            USING ERRCODE = '23514';

    END IF;


    RETURN NULL;

END;
$$;


DROP TRIGGER IF EXISTS
    trg_validar_ciclo_vida_animal_final
ON public.animales;


CREATE CONSTRAINT TRIGGER
    trg_validar_ciclo_vida_animal_final

AFTER INSERT OR UPDATE
ON public.animales

DEFERRABLE INITIALLY DEFERRED

FOR EACH ROW

EXECUTE FUNCTION
    privado.validar_ciclo_vida_animal_final();


-- ============================================================
-- 6. PERMISOS
-- ============================================================

REVOKE ALL ON FUNCTION
    privado.validar_archivado_animal(uuid)
FROM PUBLIC, anon, authenticated, service_role;


REVOKE ALL ON FUNCTION
    privado.fn_proteger_estado_ficha_animal()
FROM PUBLIC, anon, authenticated, service_role;


REVOKE ALL ON FUNCTION
    privado.validar_ciclo_vida_animal_final()
FROM PUBLIC, anon, authenticated, service_role;


REVOKE ALL ON FUNCTION
    public.archivar_ficha_animal(uuid)
FROM PUBLIC, anon, authenticated, service_role;


GRANT EXECUTE ON FUNCTION
    public.archivar_ficha_animal(uuid)
TO authenticated;


-- ============================================================
-- 7. DOCUMENTACION
-- ============================================================

COMMENT ON FUNCTION
    privado.validar_archivado_animal(uuid)
IS
    'Impide archivar fichas con operaciones relacionadas pendientes.';


COMMENT ON FUNCTION
    privado.fn_proteger_estado_ficha_animal()
IS
    'Protege archivado, restauracion, reapertura y eliminacion logica.';


COMMENT ON FUNCTION
    privado.validar_ciclo_vida_animal_final()
IS
    'Garantiza que las fichas rechazadas o eliminadas no permanezcan activas al confirmar la transaccion.';


COMMIT;