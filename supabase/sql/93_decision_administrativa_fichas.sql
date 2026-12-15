-- ============================================================
-- PATITAS ESPOCH
-- SQL 93: Decision administrativa de fichas animales
-- Dependencias: SQL 88 al 92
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
        'public.recomendaciones_revision_animales'
    ) IS NULL THEN
        RAISE EXCEPTION 'Debe instalar SQL 92.';
    END IF;
END;
$$;

-- ============================================================
-- 02. Historial de decisiones administrativas
-- ============================================================

CREATE TABLE public.decisiones_revision_animales (

    id_decision uuid PRIMARY KEY
        DEFAULT gen_random_uuid(),

    id_animal uuid NOT NULL
        REFERENCES public.animales(id_animal),

    id_recomendacion uuid NOT NULL
        REFERENCES public.recomendaciones_revision_animales(
            id_recomendacion
        ),

    realizado_por uuid NOT NULL
        REFERENCES public.perfiles_usuario(id_usuario),

    ciclo_revision integer NOT NULL
        CHECK (ciclo_revision >= 1),

    version_ficha bigint NOT NULL
        CHECK (version_ficha >= 1),

    decision text NOT NULL
        CHECK (
            decision IN (
                'aprobada',
                'devuelta',
                'rechazada'
            )
        ),

    motivo text NOT NULL
        CHECK (
            length(btrim(motivo))
            BETWEEN 1 AND 2000
        ),

    categoria_rechazo text,

    instrucciones_correccion text,

    fecha_decision timestamptz NOT NULL
        DEFAULT clock_timestamp(),

    CONSTRAINT decision_recomendacion_unica
        UNIQUE (id_recomendacion),

    CONSTRAINT decision_categoria_valida
        CHECK (
            categoria_rechazo IS NULL
            OR categoria_rechazo IN (
                'animal_no_localizado',
                'identidad_no_confirmada',
                'datos_incorrectos',
                'registro_duplicado',
                'fuera_del_alcance',
                'evidencia_insuficiente',
                'otro'
            )
        ),

    CONSTRAINT decision_rechazo_justificado
        CHECK (
            (
                decision = 'rechazada'
                AND categoria_rechazo IS NOT NULL
            )
            OR (
                decision <> 'rechazada'
                AND categoria_rechazo IS NULL
            )
        ),

    CONSTRAINT decision_correcciones_validas
        CHECK (
            instrucciones_correccion IS NULL
            OR length(btrim(instrucciones_correccion))
                BETWEEN 1 AND 2000
        ),

    CONSTRAINT decision_devolucion_justificada
        CHECK (
            decision <> 'devuelta'
            OR nullif(
                btrim(instrucciones_correccion), ''
            ) IS NOT NULL
        )

);

CREATE INDEX idx_decisiones_revision_animal
ON public.decisiones_revision_animales (
    id_animal,
    ciclo_revision,
    fecha_decision DESC
);

ALTER TABLE public.decisiones_revision_animales
ENABLE ROW LEVEL SECURITY;

REVOKE ALL
ON TABLE public.decisiones_revision_animales
FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 03. Proteger historial de decisiones
-- ============================================================

CREATE TRIGGER proteger_decisiones_revision_animales

BEFORE UPDATE OR DELETE OR TRUNCATE

ON public.decisiones_revision_animales

FOR EACH STATEMENT

EXECUTE FUNCTION
privado.proteger_historial_edicion_animal();

-- ============================================================
-- 04. RPC: Decision administrativa
-- ============================================================

CREATE FUNCTION public.decidir_revision_animal(

    p_id_animal uuid,

    p_version_esperada bigint,

    p_id_recomendacion uuid,

    p_decision text,

    p_motivo text,

    p_categoria_rechazo text,

    p_instrucciones_correccion text

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

    v_recomendacion
        public.recomendaciones_revision_animales%ROWTYPE;

    v_verificacion
        public.verificaciones_fisicas_animales%ROWTYPE;

    v_id_decision uuid;

BEGIN

    -- Exclusivamente administradores activos.

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[3]::smallint[]
    );

    -- Bloquear la ficha y comprobar su version.

    v_animal := privado.bloquear_ficha_revision(
        p_id_animal,
        p_version_esperada
    );

    IF v_animal.revision_administrativa
        <> 'pendiente_decision'
    THEN

        RAISE EXCEPTION
            'La ficha no esta pendiente de decision.'
            USING ERRCODE = '22023';

    END IF;

    -- Validar formulario administrativo.

    IF p_decision IS NULL

        OR p_decision NOT IN (
            'aprobada',
            'devuelta',
            'rechazada'
        )

        OR p_motivo IS NULL

        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000

        OR length(
            coalesce(p_instrucciones_correccion, '')
        ) > 2000

    THEN

        RAISE EXCEPTION
            'Completa correctamente la decision.'
            USING ERRCODE = '22023';

    END IF;

    IF p_decision = 'devuelta'

        AND nullif(
            btrim(p_instrucciones_correccion), ''
        ) IS NULL

    THEN

        RAISE EXCEPTION
            'Indica las correcciones que deben realizarse.'
            USING ERRCODE = '22023';

    END IF;

    IF p_decision = 'rechazada'

        AND (
            p_categoria_rechazo IS NULL

            OR p_categoria_rechazo NOT IN (
                'animal_no_localizado',
                'identidad_no_confirmada',
                'datos_incorrectos',
                'registro_duplicado',
                'fuera_del_alcance',
                'evidencia_insuficiente',
                'otro'
            )
        )

    THEN

        RAISE EXCEPTION
            'Selecciona una categoria de rechazo.'
            USING ERRCODE = '22023';

    END IF;

    IF p_decision <> 'rechazada'
        AND p_categoria_rechazo IS NOT NULL
    THEN

        RAISE EXCEPTION
            'La categoria solo corresponde a un rechazo.'
            USING ERRCODE = '22023';

    END IF;

    -- Recuperar la recomendacion vigente.

    v_recomendacion :=
        privado.ultima_recomendacion_revision_animal(
            p_id_animal
        );

    IF v_recomendacion.id_recomendacion IS NULL

        OR v_recomendacion.id_recomendacion
            IS DISTINCT FROM p_id_recomendacion

        OR v_recomendacion.version_ficha
            IS DISTINCT FROM v_animal.version_ficha

        OR v_recomendacion.ciclo_revision
            IS DISTINCT FROM v_animal.ciclo_revision

        OR v_recomendacion.realizado_por
            IS DISTINCT FROM v_animal.revision_asignada_a

    THEN

        RAISE EXCEPTION
            'La recomendacion ya no esta vigente.'
            USING ERRCODE = '40001';

    END IF;

    -- Evitar decisiones duplicadas.

    IF EXISTS (

        SELECT 1

        FROM public.decisiones_revision_animales d

        WHERE d.id_recomendacion =
            v_recomendacion.id_recomendacion

    ) THEN

        RAISE EXCEPTION
            'Esta recomendacion ya tiene una decision.'
            USING ERRCODE = '22023';

    END IF;

    -- Recuperar la verificacion asociada.

    SELECT v.*

    INTO v_verificacion

    FROM public.verificaciones_fisicas_animales v

    WHERE v.id_verificacion =
        v_recomendacion.id_verificacion

        AND v.id_animal = p_id_animal

        AND v.ciclo_revision =
            v_animal.ciclo_revision

        AND v.version_ficha =
            v_animal.version_ficha

        AND v.realizado_por =
            v_recomendacion.realizado_por;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La verificacion asociada no es valida.'
            USING ERRCODE = '22023';

    END IF;

    -- La aprobacion requiere recomendacion y
    -- verificacion fisica favorables.

    IF p_decision = 'aprobada'

        AND (

            v_recomendacion.recomendacion
                <> 'favorable'

            OR v_verificacion.resultado
                <> 'verificada'

        )

    THEN

        RAISE EXCEPTION
            'No se puede aprobar sin una revision favorable.'
            USING ERRCODE = '22023';

    END IF;

    -- Registrar la decision administrativa.

    INSERT INTO public.decisiones_revision_animales (

        id_animal,

        id_recomendacion,

        realizado_por,

        ciclo_revision,

        version_ficha,

        decision,

        motivo,

        categoria_rechazo,

        instrucciones_correccion

    )

    VALUES (

        p_id_animal,

        v_recomendacion.id_recomendacion,

        v_usuario,

        v_animal.ciclo_revision,

        v_animal.version_ficha,

        p_decision,

        btrim(p_motivo),

        p_categoria_rechazo,

        nullif(
            btrim(p_instrucciones_correccion), ''
        )

    )

    RETURNING id_decision

    INTO v_id_decision;

    -- ========================================================
    -- APROBACION
    -- ========================================================

    IF p_decision = 'aprobada' THEN

        UPDATE public.animales

        SET

            revision_administrativa = 'aprobada',

            revisado_por = v_usuario,

            fecha_revision = clock_timestamp(),

            observacion_revision = btrim(p_motivo),

            revision_asignada_a = NULL,

            revision_asignada_en = NULL,

            revision_actualizada_en = clock_timestamp()

        WHERE id_animal = p_id_animal;

    -- ========================================================
    -- DEVOLUCION PARA CORRECCIONES
    -- ========================================================

    ELSIF p_decision = 'devuelta' THEN

        UPDATE public.animales

        SET

            revision_administrativa = 'devuelta',

            revisado_por = v_usuario,

            fecha_revision = clock_timestamp(),

            observacion_revision = btrim(p_motivo),

            revision_actualizada_en = clock_timestamp(),

            version_ficha = version_ficha + 1

        WHERE id_animal = p_id_animal;

    -- ========================================================
    -- RECHAZO Y ARCHIVADO AUTOMATICO
    -- ========================================================

    ELSIF p_decision = 'rechazada' THEN

        UPDATE public.animales

        SET

            revision_administrativa = 'rechazada',

            revisado_por = v_usuario,

            fecha_revision = clock_timestamp(),

            observacion_revision = btrim(p_motivo),

            revision_asignada_a = NULL,

            revision_asignada_en = NULL,

            revision_actualizada_en = clock_timestamp()

        WHERE id_animal = p_id_animal;

        -- Reutilizar el procedimiento existente de archivado.
        -- Si falla, se revierte toda la decision.

        PERFORM public.archivar_ficha_animal(
            p_id_animal
        );

        IF EXISTS (

            SELECT 1

            FROM public.animales a

            WHERE a.id_animal = p_id_animal

                AND a.activo IS TRUE

        ) THEN

            RAISE EXCEPTION
                'No se pudo archivar la ficha rechazada.';

        END IF;

    END IF;

    RETURN jsonb_build_object(

        'id_decision', v_id_decision,

        'decision', p_decision,

        'ficha',

            privado.ficha_animal_json(
                p_id_animal
            )

    );

END;

$funcion$;

-- ============================================================
-- 05. Consultar historial de decisiones
-- ============================================================

CREATE FUNCTION public.obtener_historial_decisiones_animal(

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
            'No tienes permiso para consultar las decisiones.'
            USING ERRCODE = '42501';

    END IF;

    SELECT coalesce(

        jsonb_agg(

            jsonb_build_object(

                'id_decision',
                    d.id_decision,

                'id_animal',
                    d.id_animal,

                'ciclo_revision',
                    d.ciclo_revision,

                'version_ficha',
                    d.version_ficha,

                'decision',
                    d.decision,

                'motivo',
                    d.motivo,

                'categoria_rechazo',
                    d.categoria_rechazo,

                'instrucciones_correccion',
                    d.instrucciones_correccion,

                'fecha_decision',
                    d.fecha_decision,

                'realizado_por',

                    CASE

                        WHEN v_rol IN (2, 3)

                        THEN d.realizado_por

                        ELSE NULL

                    END,

                'id_recomendacion',

                    CASE

                        WHEN v_rol IN (2, 3)

                        THEN d.id_recomendacion

                        ELSE NULL

                    END

            )

            ORDER BY

                d.fecha_decision DESC,

                d.id_decision DESC

        ),

        '[]'::jsonb

    )

    INTO v_resultado

    FROM public.decisiones_revision_animales d

    WHERE d.id_animal = p_id_animal;

    RETURN v_resultado;

END;

$funcion$;

-- ============================================================
-- 06. Deshabilitar aprobacion administrativa antigua
-- ============================================================

REVOKE ALL

ON FUNCTION public.revisar_registro_animal(
    uuid, text, text
)

FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON FUNCTION public.revisar_registro_animal(
    uuid, text, text
)

IS 'RPC antigua deshabilitada. Utilizar decidir_revision_animal.';

-- ============================================================
-- 07. Permisos de ejecucion
-- ============================================================

REVOKE ALL ON FUNCTION

    public.decidir_revision_animal(
        uuid, bigint, uuid,
        text, text, text, text
    ),

    public.obtener_historial_decisiones_animal(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION

    public.decidir_revision_animal(
        uuid, bigint, uuid,
        text, text, text, text
    ),

    public.obtener_historial_decisiones_animal(uuid)

TO authenticated;

-- ============================================================
-- 08. Documentacion
-- ============================================================

COMMENT ON TABLE public.decisiones_revision_animales

IS 'Historial inmutable de decisiones administrativas sobre fichas.';

COMMENT ON FUNCTION public.decidir_revision_animal(
    uuid, bigint, uuid,
    text, text, text, text
)

IS 'Aprueba, devuelve o rechaza una ficha con recomendacion vigente.';

COMMENT ON FUNCTION
public.obtener_historial_decisiones_animal(uuid)

IS 'Consulta las decisiones administrativas con acceso controlado.';

COMMIT;

-- ============================================================
-- FIN SQL 93
-- ============================================================