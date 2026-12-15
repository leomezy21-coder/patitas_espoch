-- ============================================================
-- PATITAS ESPOCH
-- SQL 94: Reapertura de fichas rechazadas
-- Dependencias: SQL 88 al 93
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
        'public.decisiones_revision_animales'
    ) IS NULL THEN
        RAISE EXCEPTION 'Debe instalar SQL 93.';
    END IF;

    IF to_regprocedure(
        'public.desarchivar_ficha_animal(uuid)'
    ) IS NULL THEN
        RAISE EXCEPTION
            'No existe la funcion de restauracion original.';
    END IF;
END;
$$;

-- ============================================================
-- 02. Historial de reaperturas
-- ============================================================

CREATE TABLE public.reaperturas_revision_animales (

    id_reapertura uuid PRIMARY KEY
        DEFAULT gen_random_uuid(),

    id_animal uuid NOT NULL
        REFERENCES public.animales(id_animal),

    id_decision_anterior uuid
        REFERENCES public.decisiones_revision_animales(
            id_decision
        ),

    realizado_por uuid NOT NULL
        REFERENCES public.perfiles_usuario(id_usuario),

    ciclo_anterior integer NOT NULL
        CHECK (ciclo_anterior >= 1),

    ciclo_nuevo integer NOT NULL,

    version_anterior bigint NOT NULL
        CHECK (version_anterior >= 1),

    version_nueva bigint NOT NULL,

    motivo text NOT NULL
        CHECK (
            length(btrim(motivo))
            BETWEEN 1 AND 2000
        ),

    instrucciones text NOT NULL
        CHECK (
            length(btrim(instrucciones))
            BETWEEN 1 AND 2000
        ),

    aspectos_revision text NOT NULL
        CHECK (
            length(btrim(aspectos_revision))
            BETWEEN 1 AND 2000
        ),

    fecha_reapertura timestamptz NOT NULL
        DEFAULT clock_timestamp(),

    CONSTRAINT reapertura_ciclo_consistente
        CHECK (
            ciclo_nuevo = ciclo_anterior + 1
        ),

    CONSTRAINT reapertura_version_consistente
        CHECK (
            version_nueva = version_anterior + 1
        ),

    CONSTRAINT reapertura_ciclo_unico
        UNIQUE (
            id_animal,
            ciclo_nuevo
        )

);

CREATE INDEX idx_reaperturas_revision_animal

ON public.reaperturas_revision_animales (

    id_animal,

    fecha_reapertura DESC

);

-- ============================================================
-- 03. Seguridad del historial
-- ============================================================

ALTER TABLE public.reaperturas_revision_animales
ENABLE ROW LEVEL SECURITY;

REVOKE ALL

ON TABLE public.reaperturas_revision_animales

FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER proteger_reaperturas_revision_animales

BEFORE UPDATE OR DELETE OR TRUNCATE

ON public.reaperturas_revision_animales

FOR EACH STATEMENT

EXECUTE FUNCTION
privado.proteger_historial_edicion_animal();

-- ============================================================
-- 04. Conservar la restauracion original como funcion interna
-- ============================================================

ALTER FUNCTION public.desarchivar_ficha_animal(uuid)

SET SCHEMA privado;

ALTER FUNCTION privado.desarchivar_ficha_animal(uuid)

RENAME TO desarchivar_ficha_animal_base_94;

REVOKE ALL

ON FUNCTION privado.desarchivar_ficha_animal_base_94(uuid)

FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 05. Nueva restauracion ordinaria
-- Conserva el tipo de retorno de la funcion original.
-- ============================================================

DO $migracion$

DECLARE

    v_tipo_retorno text;

    v_retorna_conjunto boolean;

    v_sentencia_retorno text;

BEGIN

    SELECT

        pg_get_function_result(p.oid),

        p.proretset

    INTO

        v_tipo_retorno,

        v_retorna_conjunto

    FROM pg_proc p

    WHERE p.oid =

        'privado.desarchivar_ficha_animal_base_94(uuid)'
        ::regprocedure;

    IF v_retorna_conjunto THEN

        RAISE EXCEPTION
            'La restauracion original retorna un conjunto.';

    END IF;

    IF v_tipo_retorno = 'void' THEN

        v_sentencia_retorno :=

            'PERFORM privado.desarchivar_ficha_animal_base_94(
                p_id_animal
            ); RETURN;';

    ELSE

        v_sentencia_retorno :=

            'RETURN privado.desarchivar_ficha_animal_base_94(
                p_id_animal
            );';

    END IF;

    EXECUTE format(

        $definicion$

        CREATE FUNCTION public.desarchivar_ficha_animal(

            p_id_animal uuid

        )

        RETURNS %s

        LANGUAGE plpgsql

        SECURITY DEFINER

        SET search_path = ''

        AS $funcion$

        DECLARE

            v_animal public.animales%%ROWTYPE;

        BEGIN

            PERFORM privado.exigir_rol_animal(

                auth.uid(),

                ARRAY[3]::smallint[]

            );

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

                    USING ERRCODE = '42501';

            END IF;

            IF v_animal.revision_administrativa = 'rechazada'

            THEN

                RAISE EXCEPTION

                    'Las fichas rechazadas requieren una reapertura.'

                    USING ERRCODE = '22023';

            END IF;

            %s

        END;

        $funcion$;

        $definicion$,

        v_tipo_retorno,

        v_sentencia_retorno

    );

END;

$migracion$;

REVOKE ALL

ON FUNCTION public.desarchivar_ficha_animal(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE

ON FUNCTION public.desarchivar_ficha_animal(uuid)

TO authenticated;

-- ============================================================
-- 06. RPC: Reabrir ficha rechazada
-- ============================================================

CREATE FUNCTION public.reabrir_ficha_animal(

    p_id_animal uuid,

    p_version_esperada bigint,

    p_motivo text,

    p_instrucciones text,

    p_aspectos_revision text

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

    v_animal_nuevo public.animales%ROWTYPE;

    v_id_decision_anterior uuid;

    v_id_reapertura uuid;

BEGIN

    -- Exclusivamente administradores activos.

    PERFORM privado.exigir_rol_animal(

        v_usuario,

        ARRAY[3]::smallint[]

    );

    -- Bloquear la ficha para evitar operaciones simultaneas.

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

            USING ERRCODE = '42501';

    END IF;

    IF v_animal.revision_administrativa <> 'rechazada'

    THEN

        RAISE EXCEPTION

            'Solo se pueden reabrir fichas rechazadas.'

            USING ERRCODE = '22023';

    END IF;

    IF v_animal.activo IS TRUE THEN

        RAISE EXCEPTION

            'La ficha rechazada debe estar archivada.'

            USING ERRCODE = '22023';

    END IF;

    IF p_version_esperada IS NULL

        OR v_animal.version_ficha
            IS DISTINCT FROM p_version_esperada

    THEN

        RAISE EXCEPTION

            'La ficha fue modificada. Actualiza los datos.'

            USING ERRCODE = '40001';

    END IF;

    -- Validar la justificacion de reapertura.

    IF p_motivo IS NULL

        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000

        OR p_instrucciones IS NULL

        OR length(btrim(p_instrucciones))
            NOT BETWEEN 1 AND 2000

        OR p_aspectos_revision IS NULL

        OR length(btrim(p_aspectos_revision))
            NOT BETWEEN 1 AND 2000

    THEN

        RAISE EXCEPTION

            'Completa el motivo, las instrucciones y los aspectos de revision.'

            USING ERRCODE = '22023';

    END IF;

    -- Recuperar la decision de rechazo anterior.
    -- Puede ser NULL para fichas anteriores al SQL 93.

    SELECT d.id_decision

    INTO v_id_decision_anterior

    FROM public.decisiones_revision_animales d

    WHERE d.id_animal = p_id_animal

        AND d.ciclo_revision = v_animal.ciclo_revision

        AND d.decision = 'rechazada'

    ORDER BY

        d.fecha_decision DESC,

        d.id_decision DESC

    LIMIT 1;

    -- Restaurar mediante el procedimiento original.
    -- No se concede acceso directo a esta funcion interna.

    PERFORM privado.desarchivar_ficha_animal_base_94(

        p_id_animal

    );

    -- Iniciar un nuevo ciclo de revision.

    UPDATE public.animales

    SET

        revision_administrativa = 'pendiente',

        ciclo_revision = ciclo_revision + 1,

        version_ficha = version_ficha + 1,

        revision_asignada_a = NULL,

        revision_asignada_en = NULL,

        revision_iniciada_en = NULL,

        revision_actualizada_en = clock_timestamp(),

        revisado_por = NULL,

        fecha_revision = NULL,

        observacion_revision = NULL

    WHERE id_animal = p_id_animal

        AND activo IS TRUE

        AND eliminado IS FALSE

    RETURNING *

    INTO v_animal_nuevo;

    IF NOT FOUND THEN

        RAISE EXCEPTION

            'No se pudo iniciar el nuevo ciclo de revision.';

    END IF;

    -- Registrar la reapertura.

    INSERT INTO public.reaperturas_revision_animales (

        id_animal,

        id_decision_anterior,

        realizado_por,

        ciclo_anterior,

        ciclo_nuevo,

        version_anterior,

        version_nueva,

        motivo,

        instrucciones,

        aspectos_revision

    )

    VALUES (

        p_id_animal,

        v_id_decision_anterior,

        v_usuario,

        v_animal.ciclo_revision,

        v_animal_nuevo.ciclo_revision,

        v_animal.version_ficha,

        v_animal_nuevo.version_ficha,

        btrim(p_motivo),

        btrim(p_instrucciones),

        btrim(p_aspectos_revision)

    )

    RETURNING id_reapertura

    INTO v_id_reapertura;

    -- Devolver la ficha actualizada.

    RETURN jsonb_build_object(

        'id_reapertura',

            v_id_reapertura,

        'ciclo_anterior',

            v_animal.ciclo_revision,

        'ciclo_nuevo',

            v_animal_nuevo.ciclo_revision,

        'version_nueva',

            v_animal_nuevo.version_ficha,

        'ficha',

            privado.ficha_animal_json(
                p_id_animal
            )

    );

END;

$funcion$;

-- ============================================================
-- 07. Consultar historial de reaperturas
-- ============================================================

CREATE FUNCTION public.obtener_historial_reaperturas_animal(

    p_id_animal uuid

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_rol smallint;

    v_resultado jsonb;

BEGIN

    v_rol := privado.exigir_rol_animal(

        v_usuario,

        ARRAY[1, 2, 3]::smallint[]

    );

    IF privado.puede_ver_ficha_animal(

        p_id_animal

    ) IS NOT TRUE THEN

        RAISE EXCEPTION

            'El historial no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    IF v_rol = 1

        AND NOT EXISTS (

            SELECT 1

            FROM public.animales a

            WHERE a.id_animal = p_id_animal

                AND a.registrado_por = v_usuario

        )

    THEN

        RAISE EXCEPTION

            'No tienes permiso para consultar las reaperturas.'

            USING ERRCODE = '42501';

    END IF;

    SELECT coalesce(

        jsonb_agg(

            jsonb_build_object(

                'id_reapertura',

                    r.id_reapertura,

                'id_animal',

                    r.id_animal,

                'ciclo_anterior',

                    r.ciclo_anterior,

                'ciclo_nuevo',

                    r.ciclo_nuevo,

                'version_anterior',

                    r.version_anterior,

                'version_nueva',

                    r.version_nueva,

                'motivo',

                    r.motivo,

                'instrucciones',

                    r.instrucciones,

                'aspectos_revision',

                    r.aspectos_revision,

                'fecha_reapertura',

                    r.fecha_reapertura,

                'realizado_por',

                    CASE

                        WHEN v_rol IN (2, 3)

                        THEN r.realizado_por

                        ELSE NULL

                    END,

                'id_decision_anterior',

                    CASE

                        WHEN v_rol IN (2, 3)

                        THEN r.id_decision_anterior

                        ELSE NULL

                    END

            )

            ORDER BY

                r.fecha_reapertura DESC,

                r.id_reapertura DESC

        ),

        '[]'::jsonb

    )

    INTO v_resultado

    FROM public.reaperturas_revision_animales r

    WHERE r.id_animal = p_id_animal;

    RETURN v_resultado;

END;

$funcion$;

-- ============================================================
-- 08. Permisos de ejecucion
-- ============================================================

REVOKE ALL ON FUNCTION

    public.reabrir_ficha_animal(

        uuid, bigint, text, text, text

    ),

    public.obtener_historial_reaperturas_animal(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION

    public.reabrir_ficha_animal(

        uuid, bigint, text, text, text

    ),

    public.obtener_historial_reaperturas_animal(uuid)

TO authenticated;

-- ============================================================
-- 09. Documentacion
-- ============================================================

COMMENT ON TABLE public.reaperturas_revision_animales

IS 'Historial inmutable de reaperturas de fichas rechazadas.';

COMMENT ON FUNCTION public.desarchivar_ficha_animal(uuid)

IS 'Restaura fichas archivadas, excepto fichas rechazadas.';

COMMENT ON FUNCTION

public.reabrir_ficha_animal(

    uuid, bigint, text, text, text

)

IS 'Reabre una ficha rechazada e inicia un nuevo ciclo de revision.';

COMMENT ON FUNCTION

public.obtener_historial_reaperturas_animal(uuid)

IS 'Consulta el historial de reaperturas con acceso controlado.';

COMMIT;

-- ============================================================
-- FIN SQL 94
-- ============================================================