-- ============================================================
-- PATITAS ESPOCH
-- SQL 88: Estados e historial de revision de fichas animales
-- ============================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- ============================================================
-- 01. Proteccion del entorno de desarrollo
-- ============================================================

DO $$
BEGIN
    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION
            'Ejecutar sobre la base local principal.';
    END IF;
END;
$$;

-- ============================================================
-- 02. Ampliar los estados de revision administrativa
-- ============================================================

DO $$
DECLARE
    v_restriccion record;
BEGIN

    FOR v_restriccion IN

        SELECT c.conname

        FROM pg_constraint c

        WHERE c.conrelid = 'public.animales'::regclass

          AND c.contype = 'c'

          AND pg_get_constraintdef(c.oid)
              LIKE '%revision_administrativa%'

          AND pg_get_constraintdef(c.oid)
              LIKE '%pendiente%'

          AND pg_get_constraintdef(c.oid)
              LIKE '%aprobada%'

          AND pg_get_constraintdef(c.oid)
              LIKE '%rechazada%'

          AND cardinality(c.conkey) = 1

    LOOP

        EXECUTE format(
            'ALTER TABLE public.animales DROP CONSTRAINT %I',
            v_restriccion.conname
        );

    END LOOP;

END;
$$;

ALTER TABLE public.animales

ADD CONSTRAINT animales_revision_administrativa_v2_check

CHECK (

    revision_administrativa IN (

        'pendiente',
        'en_revision',
        'pendiente_decision',
        'devuelta',
        'aprobada',
        'rechazada'

    )

);

-- ============================================================
-- 03. Campos del nuevo proceso de revision
-- ============================================================

ALTER TABLE public.animales

ADD COLUMN IF NOT EXISTS ciclo_revision
    integer NOT NULL DEFAULT 1,

ADD COLUMN IF NOT EXISTS revision_asignada_a
    uuid REFERENCES public.perfiles_usuario(id_usuario),

ADD COLUMN IF NOT EXISTS revision_asignada_en
    timestamptz,

ADD COLUMN IF NOT EXISTS revision_iniciada_en
    timestamptz,

ADD COLUMN IF NOT EXISTS revision_actualizada_en
    timestamptz,

ADD COLUMN IF NOT EXISTS version_ficha
    bigint NOT NULL DEFAULT 1;

ALTER TABLE public.animales

ADD CONSTRAINT animales_ciclo_revision_positivo

CHECK (ciclo_revision >= 1);

ALTER TABLE public.animales

ADD CONSTRAINT animales_version_ficha_positiva

CHECK (version_ficha >= 1);

ALTER TABLE public.animales

ADD CONSTRAINT animales_asignacion_revision_consistente

CHECK (

    (
        revision_asignada_a IS NULL

        AND revision_asignada_en IS NULL
    )

    OR

    (
        revision_asignada_a IS NOT NULL

        AND revision_asignada_en IS NOT NULL
    )

);

-- ============================================================
-- 04. Historial del proceso de revision
-- ============================================================

CREATE TABLE public.historial_revision_animales (

    id_historial bigint
        GENERATED ALWAYS AS IDENTITY
        PRIMARY KEY,

    id_animal uuid NOT NULL

        REFERENCES public.animales(id_animal)

        ON DELETE RESTRICT,

    ciclo_revision integer NOT NULL

        CHECK (ciclo_revision >= 1),

    estado_anterior text,

    estado_nuevo text NOT NULL,

    accion text NOT NULL,

    realizado_por uuid

        REFERENCES public.perfiles_usuario(id_usuario)

        ON DELETE RESTRICT,

    motivo text,

    detalles jsonb NOT NULL DEFAULT '{}'::jsonb,

    fecha_evento timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT historial_revision_estado_anterior_check

        CHECK (

            estado_anterior IS NULL

            OR estado_anterior IN (

                'pendiente',
                'en_revision',
                'pendiente_decision',
                'devuelta',
                'aprobada',
                'rechazada'

            )

        ),

    CONSTRAINT historial_revision_estado_nuevo_check

        CHECK (

            estado_nuevo IN (

                'pendiente',
                'en_revision',
                'pendiente_decision',
                'devuelta',
                'aprobada',
                'rechazada'

            )

        ),

    CONSTRAINT historial_revision_accion_check

        CHECK (

            accion IN (

                'migracion_inicial',
                'registro',
                'asignacion',
                'reasignacion',
                'liberacion',
                'inicio_revision',
                'edicion',
                'verificacion_fisica',
                'recomendacion',
                'aprobacion',
                'devolucion',
                'rechazo',
                'reapertura',
                'cambio_estado'

            )

        ),

    CONSTRAINT historial_revision_motivo_check

        CHECK (

            motivo IS NULL

            OR char_length(motivo) <= 2000

        ),

    CONSTRAINT historial_revision_detalles_check

        CHECK (

            jsonb_typeof(detalles) = 'object'

        )

);

-- ============================================================
-- 05. Indices
-- ============================================================

CREATE INDEX idx_animales_revision_operativa

ON public.animales (

    revision_administrativa,
    activo

)

WHERE eliminado IS FALSE;

CREATE INDEX idx_animales_revision_asignada

ON public.animales (

    revision_asignada_a,
    revision_administrativa

)

WHERE eliminado IS FALSE;

CREATE INDEX idx_historial_revision_animal_fecha

ON public.historial_revision_animales (

    id_animal,
    fecha_evento DESC,
    id_historial DESC

);

CREATE INDEX idx_historial_revision_animal_ciclo

ON public.historial_revision_animales (

    id_animal,
    ciclo_revision

);

-- ============================================================
-- 06. Seguridad del historial
-- ============================================================

ALTER TABLE public.historial_revision_animales

ENABLE ROW LEVEL SECURITY;

REVOKE ALL PRIVILEGES

ON TABLE public.historial_revision_animales

FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL PRIVILEGES

ON SEQUENCE public.historial_revision_animales_id_historial_seq

FROM PUBLIC, anon, authenticated, service_role;

-- El acceso al historial se realizara mediante RPC controladas.
-- No se habilita lectura directa en esta migracion.

-- ============================================================
-- 07. Registrar estado inicial de fichas existentes
-- ============================================================

INSERT INTO public.historial_revision_animales (

    id_animal,
    ciclo_revision,
    estado_anterior,
    estado_nuevo,
    accion,
    realizado_por,
    motivo,
    detalles

)

SELECT

    a.id_animal,

    a.ciclo_revision,

    NULL,

    a.revision_administrativa,

    'migracion_inicial',

    NULL,

    'Estado existente al incorporar el nuevo flujo de revision.',

    jsonb_build_object(

        'activo', a.activo,

        'eliminado', a.eliminado,

        'origen', 'sql_88',

        'verificacion_fisica_acreditada', false

    )

FROM public.animales a;

-- ============================================================
-- 08. Proteger el historial contra modificaciones
-- ============================================================

CREATE OR REPLACE FUNCTION
privado.proteger_historial_revision_animales()

RETURNS trigger

LANGUAGE plpgsql

SET search_path = ''

AS $funcion$

BEGIN

    RAISE EXCEPTION

        'El historial de revision no puede modificarse ni eliminarse.'

        USING ERRCODE = '42501';

END;

$funcion$;

REVOKE ALL

ON FUNCTION privado.proteger_historial_revision_animales()

FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER proteger_historial_revision_animales

BEFORE UPDATE OR DELETE OR TRUNCATE

ON public.historial_revision_animales

FOR EACH STATEMENT

EXECUTE FUNCTION
privado.proteger_historial_revision_animales();

-- ============================================================
-- 09. Registrar automaticamente los cambios de revision
-- ============================================================

CREATE OR REPLACE FUNCTION
privado.registrar_historial_revision_animal()

RETURNS trigger

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_estado_anterior text;

    v_accion text;

    v_actor uuid;

BEGIN

    v_actor := auth.uid();

    IF TG_OP = 'INSERT' THEN

        v_estado_anterior := NULL;

        v_accion := 'registro';

        v_actor := NEW.registrado_por;

    ELSE

        IF NEW.revision_administrativa

            IS NOT DISTINCT FROM

            OLD.revision_administrativa

        THEN

            RETURN NEW;

        END IF;

        v_estado_anterior :=
            OLD.revision_administrativa;

        v_accion := CASE NEW.revision_administrativa

            WHEN 'en_revision' THEN
                'inicio_revision'

            WHEN 'pendiente_decision' THEN
                'recomendacion'

            WHEN 'devuelta' THEN
                'devolucion'

            WHEN 'aprobada' THEN
                'aprobacion'

            WHEN 'rechazada' THEN
                'rechazo'

            WHEN 'pendiente' THEN

                CASE

                    WHEN OLD.revision_administrativa =
                        'rechazada'

                    THEN 'reapertura'

                    ELSE 'cambio_estado'

                END

            ELSE 'cambio_estado'

        END;

    END IF;

    INSERT INTO public.historial_revision_animales (

        id_animal,
        ciclo_revision,
        estado_anterior,
        estado_nuevo,
        accion,
        realizado_por,
        detalles

    )

    VALUES (

        NEW.id_animal,

        NEW.ciclo_revision,

        v_estado_anterior,

        NEW.revision_administrativa,

        v_accion,

        v_actor,

        jsonb_build_object(

            'activo', NEW.activo,

            'eliminado', NEW.eliminado,

            'version_ficha', NEW.version_ficha

        )

    );

    RETURN NEW;

END;

$funcion$;

REVOKE ALL

ON FUNCTION privado.registrar_historial_revision_animal()

FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER registrar_historial_revision_animal

AFTER INSERT OR UPDATE OF revision_administrativa

ON public.animales

FOR EACH ROW

EXECUTE FUNCTION
privado.registrar_historial_revision_animal();

-- ============================================================
-- 10. Documentacion de la estructura
-- ============================================================

COMMENT ON COLUMN public.animales.ciclo_revision IS

'Numero de ciclo de revision. Aumenta cuando se reabre una ficha.';

COMMENT ON COLUMN public.animales.revision_asignada_a IS

'Personal autorizado responsable de revisar la ficha.';

COMMENT ON COLUMN public.animales.revision_asignada_en IS

'Fecha de asignacion de la revision.';

COMMENT ON COLUMN public.animales.revision_iniciada_en IS

'Fecha de inicio del trabajo de revision.';

COMMENT ON COLUMN public.animales.revision_actualizada_en IS

'Fecha de la ultima actualizacion del proceso de revision.';

COMMENT ON COLUMN public.animales.version_ficha IS

'Version utilizada para controlar modificaciones concurrentes.';

COMMENT ON TABLE public.historial_revision_animales IS

'Historial permanente del proceso de revision de fichas animales.';

COMMIT;

-- ============================================================
-- FIN SQL 88
-- ============================================================