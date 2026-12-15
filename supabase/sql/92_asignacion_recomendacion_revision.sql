-- ============================================================
-- PATITAS ESPOCH
-- SQL 92: Asignacion y recomendaciones de revision
-- Dependencias: SQL 88, 89, 90 y 91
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
        'public.verificaciones_fisicas_animales'
    ) IS NULL THEN
        RAISE EXCEPTION 'Debe instalar SQL 91.';
    END IF;
END;
$$;

-- ============================================================
-- 02. Tabla de recomendaciones
-- ============================================================

CREATE TABLE public.recomendaciones_revision_animales (

    id_recomendacion uuid PRIMARY KEY
        DEFAULT gen_random_uuid(),

    id_animal uuid NOT NULL
        REFERENCES public.animales(id_animal),

    realizado_por uuid NOT NULL
        REFERENCES public.perfiles_usuario(id_usuario),

    id_verificacion uuid NOT NULL
        REFERENCES public.verificaciones_fisicas_animales(
            id_verificacion
        ),

    ciclo_revision integer NOT NULL
        CHECK (ciclo_revision >= 1),

    version_ficha bigint NOT NULL
        CHECK (version_ficha >= 1),

    recomendacion text NOT NULL
        CHECK (
            recomendacion IN (
                'favorable',
                'desfavorable'
            )
        ),

    motivo text NOT NULL
        CHECK (
            length(btrim(motivo))
            BETWEEN 1 AND 2000
        ),

    aspectos_pendientes text,

    fecha_recomendacion timestamptz NOT NULL
        DEFAULT clock_timestamp(),

    CONSTRAINT recomendacion_aspectos_validos

    CHECK (
        aspectos_pendientes IS NULL
        OR length(btrim(aspectos_pendientes))
            BETWEEN 1 AND 2000
    ),

    CONSTRAINT recomendacion_desfavorable_justificada

    CHECK (
        recomendacion <> 'desfavorable'
        OR nullif(
            btrim(aspectos_pendientes), ''
        ) IS NOT NULL
    )

);

CREATE INDEX idx_recomendaciones_revision_animal

ON public.recomendaciones_revision_animales (

    id_animal,

    ciclo_revision,

    fecha_recomendacion DESC

);

ALTER TABLE public.recomendaciones_revision_animales
ENABLE ROW LEVEL SECURITY;

REVOKE ALL

ON TABLE public.recomendaciones_revision_animales

FROM PUBLIC, anon, authenticated, service_role;

CREATE TRIGGER proteger_recomendaciones_revision_animales

BEFORE UPDATE OR DELETE OR TRUNCATE

ON public.recomendaciones_revision_animales

FOR EACH STATEMENT

EXECUTE FUNCTION
privado.proteger_historial_edicion_animal();

-- ============================================================
-- 03. Bloquear ficha para gestionar su revision
-- ============================================================

CREATE FUNCTION privado.bloquear_ficha_revision(

    p_id_animal uuid,

    p_version_esperada bigint

)

RETURNS public.animales

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_animal public.animales%ROWTYPE;

BEGIN

    PERFORM privado.exigir_rol_animal(

        auth.uid(),

        ARRAY[2, 3]::smallint[]

    );

    SELECT a.*

    INTO v_animal

    FROM public.animales a

    WHERE a.id_animal = p_id_animal

    FOR UPDATE;

    IF NOT FOUND

        OR v_animal.eliminado IS TRUE

        OR v_animal.activo IS FALSE

    THEN

        RAISE EXCEPTION

            'La ficha no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    IF p_version_esperada IS NULL

        OR v_animal.version_ficha
            IS DISTINCT FROM p_version_esperada

    THEN

        RAISE EXCEPTION

            'La ficha fue modificada. Actualiza los datos.'

            USING ERRCODE = '40001';

    END IF;

    RETURN v_animal;

END;

$funcion$;

-- ============================================================
-- 04. Tomar una ficha disponible
-- ============================================================

CREATE FUNCTION public.tomar_revision_animal(

    p_id_animal uuid,

    p_version_esperada bigint

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

BEGIN

    v_animal := privado.bloquear_ficha_revision(

        p_id_animal,

        p_version_esperada

    );

    IF v_animal.revision_administrativa NOT IN (

        'pendiente',

        'en_revision',

        'devuelta'

    ) THEN

        RAISE EXCEPTION

            'La ficha no admite asignaciones.'

            USING ERRCODE = '22023';

    END IF;

    IF v_animal.revision_asignada_a = v_usuario THEN

        RETURN privado.ficha_animal_json(
            p_id_animal
        );

    END IF;

    IF v_animal.revision_asignada_a IS NOT NULL THEN

        RAISE EXCEPTION

            'La ficha ya tiene un responsable.'

            USING ERRCODE = '42501';

    END IF;

    UPDATE public.animales

    SET

        revision_asignada_a = v_usuario,

        revision_asignada_en = clock_timestamp(),

        revision_iniciada_en = coalesce(

            revision_iniciada_en,

            clock_timestamp()

        ),

        revision_actualizada_en = clock_timestamp(),

        revision_administrativa = 'en_revision'

    WHERE id_animal = p_id_animal;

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

        p_id_animal,

        v_animal.ciclo_revision,

        v_animal.revision_administrativa,

        'en_revision',

        'asignacion',

        v_usuario,

        jsonb_build_object(

            'responsable', v_usuario,

            'tipo', 'voluntaria'

        )

    );

    RETURN privado.ficha_animal_json(
        p_id_animal
    );

END;

$funcion$;

-- ============================================================
-- 05. Asignar o reasignar mediante administrador
-- ============================================================

CREATE FUNCTION public.asignar_revision_animal(

    p_id_animal uuid,

    p_version_esperada bigint,

    p_responsable uuid,

    p_motivo text

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

    v_accion text;

BEGIN

    PERFORM privado.exigir_rol_animal(

        v_usuario,

        ARRAY[3]::smallint[]

    );

    v_animal := privado.bloquear_ficha_revision(

        p_id_animal,

        p_version_esperada

    );

    IF v_animal.revision_administrativa NOT IN (

        'pendiente',

        'en_revision',

        'devuelta'

    ) THEN

        RAISE EXCEPTION

            'El estado actual no admite asignaciones.'

            USING ERRCODE = '22023';

    END IF;

    IF p_responsable IS NULL

        OR p_motivo IS NULL

        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000

    THEN

        RAISE EXCEPTION

            'Selecciona un responsable y registra el motivo.'

            USING ERRCODE = '22023';

    END IF;

    -- El responsable debe tener un rol operativo seleccionado
    -- y una cuenta activa.

    PERFORM privado.exigir_rol_animal(

        p_responsable,

        ARRAY[2, 3]::smallint[]

    );

    IF v_animal.revision_asignada_a
        IS NOT DISTINCT FROM p_responsable

    THEN

        RETURN privado.ficha_animal_json(
            p_id_animal
        );

    END IF;

    v_accion := CASE

        WHEN v_animal.revision_asignada_a IS NULL

        THEN 'asignacion'

        ELSE 'reasignacion'

    END;

    UPDATE public.animales

    SET

        revision_asignada_a = p_responsable,

        revision_asignada_en = clock_timestamp(),

        revision_iniciada_en = coalesce(

            revision_iniciada_en,

            clock_timestamp()

        ),

        revision_actualizada_en = clock_timestamp(),

        revision_administrativa = 'en_revision'

    WHERE id_animal = p_id_animal;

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

    VALUES (

        p_id_animal,

        v_animal.ciclo_revision,

        v_animal.revision_administrativa,

        'en_revision',

        v_accion,

        v_usuario,

        btrim(p_motivo),

        jsonb_build_object(

            'responsable_anterior',
                v_animal.revision_asignada_a,

            'responsable_nuevo',
                p_responsable

        )

    );

    RETURN privado.ficha_animal_json(
        p_id_animal
    );

END;

$funcion$;

-- ============================================================
-- 06. Liberar una asignacion
-- ============================================================

CREATE FUNCTION public.liberar_revision_animal(

    p_id_animal uuid,

    p_version_esperada bigint,

    p_motivo text

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_rol smallint;

    v_animal public.animales%ROWTYPE;

    v_estado_nuevo text;

BEGIN

    v_rol := privado.exigir_rol_animal(

        v_usuario,

        ARRAY[2, 3]::smallint[]

    );

    v_animal := privado.bloquear_ficha_revision(

        p_id_animal,

        p_version_esperada

    );

    IF v_animal.revision_administrativa NOT IN (

        'en_revision',

        'devuelta'

    ) THEN

        RAISE EXCEPTION

            'No se puede liberar la revision en este estado.'

            USING ERRCODE = '22023';

    END IF;

    IF v_animal.revision_asignada_a IS NULL THEN

        RAISE EXCEPTION

            'La ficha no tiene un responsable.'

            USING ERRCODE = '22023';

    END IF;

    IF v_rol <> 3

        AND v_animal.revision_asignada_a
            IS DISTINCT FROM v_usuario

    THEN

        RAISE EXCEPTION

            'No puedes liberar esta asignacion.'

            USING ERRCODE = '42501';

    END IF;

    IF p_motivo IS NULL

        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000

    THEN

        RAISE EXCEPTION

            'Registra el motivo de liberacion.'

            USING ERRCODE = '22023';

    END IF;

    v_estado_nuevo := CASE

        WHEN v_animal.revision_administrativa = 'devuelta'

        THEN 'devuelta'

        ELSE 'pendiente'

    END;

    UPDATE public.animales

    SET

        revision_asignada_a = NULL,

        revision_asignada_en = NULL,

        revision_actualizada_en = clock_timestamp(),

        revision_administrativa = v_estado_nuevo

    WHERE id_animal = p_id_animal;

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

    VALUES (

        p_id_animal,

        v_animal.ciclo_revision,

        v_animal.revision_administrativa,

        v_estado_nuevo,

        'liberacion',

        v_usuario,

        btrim(p_motivo),

        jsonb_build_object(

            'responsable_anterior',

            v_animal.revision_asignada_a

        )

    );

    RETURN privado.ficha_animal_json(
        p_id_animal
    );

END;

$funcion$;

-- ============================================================
-- 07. Emitir recomendacion
-- ============================================================

CREATE FUNCTION public.emitir_recomendacion_revision_animal(

    p_id_animal uuid,

    p_version_esperada bigint,

    p_recomendacion text,

    p_motivo text,

    p_aspectos_pendientes text

)

RETURNS uuid

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

    v_verificacion public.verificaciones_fisicas_animales%ROWTYPE;

    v_id_recomendacion uuid;

BEGIN

    v_animal := privado.bloquear_ficha_revision(

        p_id_animal,

        p_version_esperada

    );

    IF v_animal.revision_administrativa NOT IN (

        'en_revision',

        'devuelta'

    ) THEN

        RAISE EXCEPTION

            'La ficha no admite recomendaciones.'

            USING ERRCODE = '22023';

    END IF;

    IF v_animal.revision_asignada_a
        IS DISTINCT FROM v_usuario

    THEN

        RAISE EXCEPTION

            'Solo el responsable puede emitir la recomendacion.'

            USING ERRCODE = '42501';

    END IF;

    IF p_recomendacion IS NULL

        OR p_recomendacion NOT IN (

            'favorable',

            'desfavorable'

        )

        OR p_motivo IS NULL

        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000

        OR length(
            coalesce(p_aspectos_pendientes, '')
        ) > 2000

    THEN

        RAISE EXCEPTION

            'Completa correctamente la recomendacion.'

            USING ERRCODE = '22023';

    END IF;

    IF p_recomendacion = 'desfavorable'

        AND nullif(
            btrim(p_aspectos_pendientes), ''
        ) IS NULL

    THEN

        RAISE EXCEPTION

            'Especifica los aspectos que deben corregirse.'

            USING ERRCODE = '22023';

    END IF;

    v_verificacion :=

        privado.ultima_verificacion_fisica_animal(

            p_id_animal

        );

    IF v_verificacion.id_verificacion IS NULL

        OR v_verificacion.version_ficha
            IS DISTINCT FROM v_animal.version_ficha

        OR v_verificacion.ciclo_revision
            IS DISTINCT FROM v_animal.ciclo_revision

    THEN

        RAISE EXCEPTION

            'Se requiere una verificacion fisica vigente.'

            USING ERRCODE = '22023';

    END IF;

    IF v_verificacion.realizado_por
        IS DISTINCT FROM v_usuario

    THEN

        RAISE EXCEPTION

            'El responsable actual debe realizar su verificacion.'

            USING ERRCODE = '22023';

    END IF;

    IF p_recomendacion = 'favorable'

        AND v_verificacion.resultado <> 'verificada'

    THEN

        RAISE EXCEPTION

            'La verificacion fisica debe ser favorable.'

            USING ERRCODE = '22023';

    END IF;

    INSERT INTO public.recomendaciones_revision_animales (

        id_animal,

        realizado_por,

        id_verificacion,

        ciclo_revision,

        version_ficha,

        recomendacion,

        motivo,

        aspectos_pendientes

    )

    VALUES (

        p_id_animal,

        v_usuario,

        v_verificacion.id_verificacion,

        v_animal.ciclo_revision,

        v_animal.version_ficha,

        p_recomendacion,

        btrim(p_motivo),

        nullif(
            btrim(p_aspectos_pendientes), ''
        )

    )

    RETURNING id_recomendacion

    INTO v_id_recomendacion;

    UPDATE public.animales

    SET

        revision_administrativa = 'pendiente_decision',

        revision_actualizada_en = clock_timestamp()

    WHERE id_animal = p_id_animal;

    RETURN v_id_recomendacion;

END;

$funcion$;

-- ============================================================
-- 08. Obtener ultima recomendacion del ciclo actual
-- ============================================================

CREATE FUNCTION privado.ultima_recomendacion_revision_animal(

    p_id_animal uuid

)

RETURNS public.recomendaciones_revision_animales

LANGUAGE sql

STABLE

SECURITY DEFINER

SET search_path = ''

AS $funcion$

    SELECT r.*

    FROM public.recomendaciones_revision_animales r

    JOIN public.animales a

        ON a.id_animal = r.id_animal

    WHERE r.id_animal = p_id_animal

        AND a.eliminado IS FALSE

        AND r.ciclo_revision = a.ciclo_revision

    ORDER BY

        r.fecha_recomendacion DESC,

        r.id_recomendacion DESC

    LIMIT 1;

$funcion$;

-- ============================================================
-- 09. Consultar recomendacion actual
-- ============================================================

CREATE FUNCTION public.obtener_recomendacion_revision_animal(

    p_id_animal uuid

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_animal public.animales%ROWTYPE;

    v_recomendacion public.recomendaciones_revision_animales%ROWTYPE;

BEGIN

    PERFORM privado.exigir_rol_animal(

        auth.uid(),

        ARRAY[2, 3]::smallint[]

    );

    IF privado.puede_ver_ficha_animal(
        p_id_animal
    ) IS NOT TRUE THEN

        RAISE EXCEPTION

            'La recomendacion no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    SELECT a.*

    INTO v_animal

    FROM public.animales a

    WHERE a.id_animal = p_id_animal

        AND a.eliminado IS FALSE

    FOR SHARE;

    IF NOT FOUND THEN

        RAISE EXCEPTION

            'La ficha no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    v_recomendacion :=

        privado.ultima_recomendacion_revision_animal(

            p_id_animal

        );

    IF v_recomendacion.id_recomendacion IS NULL THEN

        RETURN jsonb_build_object(

            'existe', false,

            'vigente', false

        );

    END IF;

    RETURN to_jsonb(v_recomendacion)

        || jsonb_build_object(

            'existe', true,

            'vigente',

                v_recomendacion.version_ficha
                    = v_animal.version_ficha

                AND v_animal.activo IS TRUE

                AND v_animal.revision_administrativa
                    = 'pendiente_decision'

        );

END;

$funcion$;

-- ============================================================
-- 10. Consultar historial de recomendaciones
-- ============================================================

CREATE FUNCTION public.obtener_historial_recomendaciones_animal(

    p_id_animal uuid

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_resultado jsonb;

BEGIN

    PERFORM privado.exigir_rol_animal(

        auth.uid(),

        ARRAY[2, 3]::smallint[]

    );

    IF privado.puede_ver_ficha_animal(
        p_id_animal
    ) IS NOT TRUE THEN

        RAISE EXCEPTION

            'El historial no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    SELECT coalesce(

        jsonb_agg(

            to_jsonb(r)

            ORDER BY

                r.fecha_recomendacion DESC,

                r.id_recomendacion DESC

        ),

        '[]'::jsonb

    )

    INTO v_resultado

    FROM public.recomendaciones_revision_animales r

    WHERE r.id_animal = p_id_animal;

    RETURN v_resultado;

END;

$funcion$;

-- ============================================================
-- 11. Permisos de ejecucion
-- ============================================================

REVOKE ALL ON FUNCTION

    privado.bloquear_ficha_revision(uuid, bigint),

    privado.ultima_recomendacion_revision_animal(uuid),

    public.tomar_revision_animal(uuid, bigint),

    public.asignar_revision_animal(
        uuid, bigint, uuid, text
    ),

    public.liberar_revision_animal(
        uuid, bigint, text
    ),

    public.emitir_recomendacion_revision_animal(
        uuid, bigint, text, text, text
    ),

    public.obtener_recomendacion_revision_animal(uuid),

    public.obtener_historial_recomendaciones_animal(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION

    public.tomar_revision_animal(uuid, bigint),

    public.asignar_revision_animal(
        uuid, bigint, uuid, text
    ),

    public.liberar_revision_animal(
        uuid, bigint, text
    ),

    public.emitir_recomendacion_revision_animal(
        uuid, bigint, text, text, text
    ),

    public.obtener_recomendacion_revision_animal(uuid),

    public.obtener_historial_recomendaciones_animal(uuid)

TO authenticated;

-- ============================================================
-- 12. Documentacion
-- ============================================================

COMMENT ON TABLE public.recomendaciones_revision_animales

IS 'Historial inmutable de recomendaciones por ciclo y version de ficha.';

COMMENT ON FUNCTION public.tomar_revision_animal(uuid, bigint)

IS 'Permite al personal competente tomar una ficha sin responsable.';

COMMENT ON FUNCTION public.asignar_revision_animal(
    uuid, bigint, uuid, text
)

IS 'Permite al administrador asignar o reasignar responsables.';

COMMENT ON FUNCTION public.emitir_recomendacion_revision_animal(
    uuid, bigint, text, text, text
)

IS 'Registra una recomendacion y envia la ficha a decision administrativa.';

COMMIT;

-- ============================================================
-- FIN SQL 92
-- ============================================================