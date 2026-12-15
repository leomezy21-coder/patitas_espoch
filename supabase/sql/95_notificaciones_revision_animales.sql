-- ============================================================
-- PATITAS ESPOCH
-- SQL 95: Notificaciones automaticas de revision de animales
-- Dependencias: SQL 88 al 94
-- ============================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- ============================================================
-- 01. Verificar dependencias
-- ============================================================

DO $$
BEGIN
    IF to_regclass(
        'public.reaperturas_revision_animales'
    ) IS NULL THEN
        RAISE EXCEPTION 'Debe instalar SQL 94.';
    END IF;

    IF to_regclass('public.usuario_roles') IS NULL THEN
        RAISE EXCEPTION 'No existe usuario_roles.';
    END IF;
END;
$$;

-- ============================================================
-- 02. Ampliar la tabla existente de notificaciones
-- ============================================================

ALTER TABLE public.notificaciones

ADD COLUMN IF NOT EXISTS id_animal uuid
    REFERENCES public.animales(id_animal),

ADD COLUMN IF NOT EXISTS tipo_evento_revision text,

ADD COLUMN IF NOT EXISTS ciclo_revision integer,

ADD COLUMN IF NOT EXISTS version_ficha bigint;

ALTER TABLE public.notificaciones

ADD CONSTRAINT notificaciones_revision_consistente

CHECK (

    tipo_evento_revision IS NULL

    OR (

        id_animal IS NOT NULL

        AND id_incidencia IS NULL

        AND id_avistamiento IS NULL

        AND ciclo_revision IS NOT NULL

        AND ciclo_revision >= 1

        AND version_ficha IS NOT NULL

        AND version_ficha >= 1

        AND tipo_evento_revision IN (

            'registro',
            'asignacion',
            'reasignacion',
            'liberacion',
            'recomendacion',
            'aprobacion',
            'devolucion',
            'rechazo',
            'reapertura'

        )

    )

);

CREATE INDEX idx_notificaciones_revision_animal

ON public.notificaciones (

    id_animal,
    fecha_envio DESC

)

WHERE id_animal IS NOT NULL;

-- Evitar duplicados del mismo evento y destinatario.

CREATE UNIQUE INDEX uq_notificaciones_evento_revision

ON public.notificaciones (

    id_animal,
    id_usuario,
    ciclo_revision,
    version_ficha,
    tipo_evento_revision

)

WHERE tipo_evento_revision IS NOT NULL;

-- ============================================================
-- 03. Comprobar acceso a una notificacion de animal
-- ============================================================

CREATE FUNCTION privado.notificacion_animal_visible(

    p_id_animal uuid

)

RETURNS boolean

LANGUAGE sql

STABLE

SECURITY DEFINER

SET search_path = ''

AS $funcion$

    SELECT

        p_id_animal IS NULL

        OR privado.puede_ver_ficha_animal(p_id_animal);

$funcion$;

REVOKE ALL ON FUNCTION

    privado.notificacion_animal_visible(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION

    privado.notificacion_animal_visible(uuid)

TO authenticated;

-- Mantener las politicas anteriores y agregar
-- una restriccion para las referencias directas.

CREATE POLICY excluir_notificaciones_fichas_no_visibles

ON public.notificaciones

AS RESTRICTIVE

FOR SELECT

TO authenticated

USING (

    privado.notificacion_animal_visible(id_animal)

);

-- ============================================================
-- 04. Proteger las nuevas columnas
-- ============================================================

REVOKE INSERT, UPDATE, DELETE, TRUNCATE

ON TABLE public.notificaciones

FROM PUBLIC, anon, authenticated;

REVOKE INSERT (

    id_animal,
    tipo_evento_revision,
    ciclo_revision,
    version_ficha

)

ON public.notificaciones

FROM PUBLIC, anon, authenticated;

REVOKE UPDATE (

    id_animal,
    tipo_evento_revision,
    ciclo_revision,
    version_ficha

)

ON public.notificaciones

FROM PUBLIC, anon, authenticated;

GRANT SELECT (

    id_animal,
    tipo_evento_revision,
    ciclo_revision,
    version_ficha

)

ON public.notificaciones

TO authenticated;

-- ============================================================
-- 05. Proteger referencias directas
-- ============================================================

CREATE FUNCTION privado.proteger_notificacion_revision_animal()

RETURNS trigger

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

BEGIN

    IF NEW.id_animal IS NOT NULL THEN

        IF NOT EXISTS (

            SELECT 1

            FROM public.animales a

            WHERE a.id_animal = NEW.id_animal

                AND a.eliminado IS FALSE

        ) THEN

            RAISE EXCEPTION

                'La notificacion referencia una ficha no disponible.'

                USING ERRCODE = '42501';

        END IF;

    END IF;

    -- Las notificaciones de revision no deben ingresar
    -- al mecanismo FCM exclusivo de incidencias.

    IF NEW.tipo_evento_revision IS NOT NULL

        AND NEW.estado_envio = 'procesando'

    THEN

        RAISE EXCEPTION

            'La notificacion de revision no admite reclamos FCM de incidencias.'

            USING ERRCODE = '22023';

    END IF;

    RETURN NEW;

END;

$funcion$;

CREATE TRIGGER trg_proteger_notificacion_revision_animal

BEFORE INSERT OR UPDATE OF

    id_animal,
    tipo_evento_revision,
    estado_envio

ON public.notificaciones

FOR EACH ROW

EXECUTE FUNCTION

    privado.proteger_notificacion_revision_animal();

REVOKE ALL ON FUNCTION

    privado.proteger_notificacion_revision_animal()

FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 06. Generar notificaciones de revision
-- ============================================================

CREATE FUNCTION privado.generar_notificaciones_revision_animal()

RETURNS trigger

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_evento text;

    v_nombre text;

    v_titulo text;

    v_mensaje text;

    v_actor uuid := auth.uid();

    v_responsable_anterior uuid;

    v_responsable_nuevo uuid;

    v_notificar_registrante boolean := false;

    v_notificar_personal boolean := false;

    v_notificar_administradores boolean := false;

    v_notificar_responsable_anterior boolean := false;

    v_notificar_responsable_nuevo boolean := false;

BEGIN

    IF NEW.eliminado IS TRUE THEN

        RETURN NEW;

    END IF;

    v_nombre := coalesce(

        nullif(btrim(NEW.nombre), ''),

        'Animal comunitario'

    );

    v_responsable_nuevo := NEW.revision_asignada_a;

    -- ========================================================
    -- Nuevo registro
    -- ========================================================

    IF TG_OP = 'INSERT' THEN

        IF NEW.revision_administrativa <> 'pendiente' THEN

            RETURN NEW;

        END IF;

        v_evento := 'registro';

        v_actor := NEW.registrado_por;

        v_titulo := 'Nueva ficha pendiente';

        v_mensaje :=

            'Se ha registrado la ficha de '

            || v_nombre

            || ' y requiere revision.';

        v_notificar_personal := true;

        v_notificar_administradores := true;

    ELSE

        v_responsable_anterior := OLD.revision_asignada_a;

        -- ====================================================
        -- Reapertura
        -- ====================================================

        IF NEW.ciclo_revision > OLD.ciclo_revision

            AND NEW.revision_administrativa = 'pendiente'

        THEN

            v_evento := 'reapertura';

            v_titulo := 'Ficha reabierta';

            v_mensaje :=

                'La ficha de '

                || v_nombre

                || ' ha iniciado un nuevo ciclo de revision.';

            v_notificar_registrante := true;

            v_notificar_personal := true;

            v_notificar_administradores := true;

        -- ====================================================
        -- Aprobacion
        -- ====================================================

        ELSIF NEW.revision_administrativa = 'aprobada'

            AND OLD.revision_administrativa <> 'aprobada'

        THEN

            v_evento := 'aprobacion';

            v_titulo := 'Registro aprobado';

            v_mensaje :=

                'La ficha de '

                || v_nombre

                || ' ha sido aprobada.';

            v_notificar_registrante := true;

        -- ====================================================
        -- Rechazo
        -- ====================================================

        ELSIF NEW.revision_administrativa = 'rechazada'

            AND OLD.revision_administrativa <> 'rechazada'

        THEN

            v_evento := 'rechazo';

            v_titulo := 'Registro rechazado';

            v_mensaje :=

                'La ficha de '

                || v_nombre

                || ' ha sido rechazada. Consulta la decision administrativa.';

            v_notificar_registrante := true;

            v_notificar_responsable_anterior := true;

            v_notificar_responsable_nuevo := true;

        -- ====================================================
        -- Devolucion para correcciones
        -- ====================================================

        ELSIF NEW.revision_administrativa = 'devuelta'

            AND OLD.revision_administrativa <> 'devuelta'

        THEN

            v_evento := 'devolucion';

            v_titulo := 'Correcciones solicitadas';

            v_mensaje :=

                'Se han solicitado correcciones en la ficha de '

                || v_nombre

                || '. Consulta las instrucciones.';

            v_notificar_responsable_anterior := true;

            v_notificar_responsable_nuevo := true;

            IF v_responsable_anterior IS NULL

                AND v_responsable_nuevo IS NULL

            THEN

                v_notificar_administradores := true;

            END IF;

        -- ====================================================
        -- Recomendacion enviada
        -- ====================================================

        ELSIF NEW.revision_administrativa = 'pendiente_decision'

            AND OLD.revision_administrativa <> 'pendiente_decision'

        THEN

            v_evento := 'recomendacion';

            v_titulo := 'Recomendacion recibida';

            v_mensaje :=

                'La ficha de '

                || v_nombre

                || ' esta pendiente de decision administrativa.';

            v_notificar_administradores := true;

        -- ====================================================
        -- Asignacion, reasignacion y liberacion
        -- ====================================================

        ELSIF NEW.revision_asignada_a

            IS DISTINCT FROM OLD.revision_asignada_a

        THEN

            IF NEW.revision_asignada_a IS NULL THEN

                v_evento := 'liberacion';

                v_titulo := 'Revision liberada';

                v_mensaje :=

                    'La revision de '

                    || v_nombre

                    || ' requiere un responsable.';

                v_notificar_administradores := true;

            ELSIF OLD.revision_asignada_a IS NULL THEN

                v_evento := 'asignacion';

                v_titulo := 'Revision asignada';

                v_mensaje :=

                    'Se te ha asignado la revision de '

                    || v_nombre

                    || '.';

                v_notificar_responsable_nuevo := true;

            ELSE

                v_evento := 'reasignacion';

                v_titulo := 'Revision reasignada';

                v_mensaje :=

                    'Se ha cambiado el responsable de revision de '

                    || v_nombre

                    || '.';

                v_notificar_responsable_anterior := true;

                v_notificar_responsable_nuevo := true;

            END IF;

        ELSE

            RETURN NEW;

        END IF;

    END IF;

    -- ========================================================
    -- Registrar notificaciones sin duplicar destinatarios
    -- ========================================================

    INSERT INTO public.notificaciones (

        id_usuario,

        id_animal,

        titulo,

        mensaje,

        leida,

        estado_envio,

        fecha_envio,

        tipo_evento_revision,

        ciclo_revision,

        version_ficha

    )

    SELECT

        p.id_usuario,

        NEW.id_animal,

        left(v_titulo, 150),

        v_mensaje,

        false,

        NULL,

        clock_timestamp(),

        v_evento,

        NEW.ciclo_revision,

        NEW.version_ficha

    FROM public.perfiles_usuario p

    WHERE p.activo IS TRUE

        AND (

            (

                v_notificar_registrante

                AND p.id_usuario = NEW.registrado_por

            )

            OR (

                v_notificar_responsable_anterior

                AND p.id_usuario = v_responsable_anterior

            )

            OR (

                v_notificar_responsable_nuevo

                AND p.id_usuario = v_responsable_nuevo

            )

            OR EXISTS (

                SELECT 1

                FROM public.usuario_roles ur

                WHERE ur.id_usuario = p.id_usuario

                    AND ur.activo IS TRUE

                    AND (

                        (

                            v_notificar_personal

                            AND ur.id_rol = 2

                        )

                        OR (

                            v_notificar_administradores

                            AND ur.id_rol = 3

                        )

                    )

            )

        )

        AND (

            p.id_usuario IS DISTINCT FROM v_actor

            OR v_evento IN ('aprobacion', 'rechazo')

        )

    ON CONFLICT (

        id_animal,

        id_usuario,

        ciclo_revision,

        version_ficha,

        tipo_evento_revision

    )

    WHERE tipo_evento_revision IS NOT NULL

    DO NOTHING;

    RETURN NEW;

END;

$funcion$;

REVOKE ALL ON FUNCTION

    privado.generar_notificaciones_revision_animal()

FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 07. Activar las notificaciones automaticas
-- ============================================================

CREATE TRIGGER trg_notificaciones_revision_animal

AFTER INSERT OR UPDATE OF

    revision_administrativa,

    revision_asignada_a,

    ciclo_revision

ON public.animales

FOR EACH ROW

EXECUTE FUNCTION

    privado.generar_notificaciones_revision_animal();

-- ============================================================
-- 08. Actualizar lectura de notificaciones
-- Mantener compatibilidad con Flutter.
-- ============================================================

CREATE OR REPLACE FUNCTION

public.patitas_marcar_notificacion_leida(

    p_id_notificacion uuid

)

RETURNS boolean

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    filas_actualizadas integer;

BEGIN

    IF auth.uid() IS NULL

        OR NOT coalesce(

            privado.es_usuario_activo(),

            false

        )

    THEN

        RETURN false;

    END IF;

    UPDATE public.notificaciones

    SET leida = true

    WHERE id_notificacion = p_id_notificacion

        AND id_usuario = auth.uid()

        AND leida = false

        AND privado.notificacion_referencia_vigente(

            id_incidencia,

            id_avistamiento

        )

        AND privado.notificacion_animal_visible(

            id_animal

        );

    GET DIAGNOSTICS

        filas_actualizadas = ROW_COUNT;

    RETURN filas_actualizadas > 0;

END;

$funcion$;

REVOKE ALL ON FUNCTION

    public.patitas_marcar_notificacion_leida(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION

    public.patitas_marcar_notificacion_leida(uuid)

TO authenticated;

-- ============================================================
-- 09. Documentacion
-- ============================================================

COMMENT ON COLUMN public.notificaciones.id_animal

IS 'Referencia directa a la ficha de animal.';

COMMENT ON COLUMN public.notificaciones.tipo_evento_revision

IS 'Evento del proceso de revision que genero la notificacion.';

COMMENT ON COLUMN public.notificaciones.ciclo_revision

IS 'Ciclo de revision en el que se genero el aviso.';

COMMENT ON COLUMN public.notificaciones.version_ficha

IS 'Version de ficha asociada al evento.';

COMMENT ON FUNCTION

privado.generar_notificaciones_revision_animal()

IS 'Genera notificaciones internas de revision en la misma transaccion.';

COMMIT;

-- ============================================================
-- FIN SQL 95
-- ============================================================