-- ============================================================
-- PATITAS ESPOCH
-- 114d: Continuidad de recomendaciones y decisiones
-- ============================================================

BEGIN;

-- ============================================================
-- Confirmacion explicita de observaciones resueltas.
-- ============================================================

ALTER TABLE public.recomendaciones_revision_animales
ADD COLUMN IF NOT EXISTS
    observaciones_resueltas_confirmadas boolean
    NOT NULL DEFAULT FALSE;

COMMENT ON COLUMN
    public.recomendaciones_revision_animales.observaciones_resueltas_confirmadas
IS
    'Confirmacion explicita del responsable sobre la resolucion de las observaciones de la verificacion presencial original.';


-- ============================================================
-- Validacion centralizada de evidencia favorable.
-- ============================================================

CREATE OR REPLACE FUNCTION
    privado.puede_recomendar_favorablemente_animal(
        p_id_animal uuid,
        p_id_verificacion uuid,
        p_observaciones_confirmadas boolean
    )
RETURNS boolean
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $funcion$
DECLARE
    v_continuidad jsonb;
BEGIN

    v_continuidad :=
        privado.evaluar_continuidad_verificacion_animal(
            p_id_animal
        );

    -- Exigir continuidad vigente.

    IF (v_continuidad ->> 'vigente')::boolean
        IS DISTINCT FROM TRUE
    THEN
        RETURN FALSE;
    END IF;

    -- Exigir la evidencia presencial exacta.

    IF (v_continuidad ->> 'id_verificacion')::uuid
        IS DISTINCT FROM p_id_verificacion
        OR p_id_verificacion IS NULL
    THEN
        RETURN FALSE;
    END IF;

    -- El animal debe haber sido localizado.

    IF (v_continuidad ->> 'animal_localizado')::boolean
        IS DISTINCT FROM TRUE
    THEN
        RETURN FALSE;
    END IF;

    -- Una verificacion originalmente favorable
    -- no necesita confirmar correcciones.

    IF v_continuidad ->> 'resultado_original'
        = 'verificada'
    THEN
        RETURN TRUE;
    END IF;

    -- Los demas resultados no autorizan
    -- una recomendacion favorable.

    IF v_continuidad ->> 'resultado_original'
        IS DISTINCT FROM 'con_observaciones'
    THEN
        RETURN FALSE;
    END IF;

    -- Debe existir una correccion completada.

    IF (v_continuidad ->> 'continuidad_por_correccion')::boolean
        IS DISTINCT FROM TRUE
    THEN
        RETURN FALSE;
    END IF;

    -- No deben existir categorias pendientes.

    IF (v_continuidad ->> 'datos_pendientes')::boolean
        IS DISTINCT FROM FALSE

        OR (v_continuidad ->> 'fotografia_pendiente')::boolean
        IS DISTINCT FROM FALSE
    THEN
        RETURN FALSE;
    END IF;

    -- Exigir confirmacion explicita del responsable.

    RETURN p_observaciones_confirmadas IS TRUE;

END;
$funcion$;

REVOKE ALL ON FUNCTION
    privado.puede_recomendar_favorablemente_animal(
        uuid, uuid, boolean
    )
FROM PUBLIC, anon, authenticated, service_role;


-- emitir_recomendacion_revision_animal
CREATE OR REPLACE FUNCTION public.emitir_recomendacion_revision_animal(p_id_animal uuid, p_version_esperada bigint, p_recomendacion text, p_motivo text, p_aspectos_pendientes text, p_observaciones_confirmadas boolean)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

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

        OR (
            privado.evaluar_continuidad_verificacion_animal(
                p_id_animal
            ) ->> 'vigente'
        )::boolean IS DISTINCT FROM TRUE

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

        AND NOT privado.puede_recomendar_favorablemente_animal(
            p_id_animal,
            v_verificacion.id_verificacion,
            p_observaciones_confirmadas
        )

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

        aspectos_pendientes,
        observaciones_resueltas_confirmadas
    )

    VALUES (

        p_id_animal,

        v_usuario,

        v_verificacion.id_verificacion,

        v_animal.ciclo_revision,

        v_animal.version_ficha,

        p_recomendacion,

        btrim(p_motivo),

        nullif(btrim(p_aspectos_pendientes), ''),
        (
            p_observaciones_confirmadas IS TRUE
            AND p_recomendacion = 'favorable'
            AND v_verificacion.resultado = 'con_observaciones'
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

$function$;

CREATE OR REPLACE FUNCTION
public.emitir_recomendacion_revision_animal(
    p_id_animal uuid,
    p_version_esperada bigint,
    p_recomendacion text,
    p_motivo text,
    p_aspectos_pendientes text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $compatibilidad$
BEGIN

    RETURN public.emitir_recomendacion_revision_animal(
        p_id_animal,
        p_version_esperada,
        p_recomendacion,
        p_motivo,
        p_aspectos_pendientes,
        FALSE
    );

END;
$compatibilidad$;

REVOKE ALL ON FUNCTION
public.emitir_recomendacion_revision_animal(
    uuid, bigint, text, text, text, boolean
)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
public.emitir_recomendacion_revision_animal(
    uuid, bigint, text, text, text, boolean
)
TO authenticated;


-- decidir_revision_animal
CREATE OR REPLACE FUNCTION public.decidir_revision_animal(p_id_animal uuid, p_version_esperada bigint, p_id_recomendacion uuid, p_decision text, p_motivo text, p_categoria_rechazo text, p_instrucciones_correccion text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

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
            USING ERRCODE = 'PT409';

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

        AND (
            privado.evaluar_continuidad_verificacion_animal(
                p_id_animal
            ) ->> 'vigente'
        )::boolean IS TRUE

        AND (
            privado.evaluar_continuidad_verificacion_animal(
                p_id_animal
            ) ->> 'id_verificacion'
        )::uuid = v.id_verificacion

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

            OR NOT privado.puede_recomendar_favorablemente_animal(
                p_id_animal,
                v_verificacion.id_verificacion,
                v_recomendacion.observaciones_resueltas_confirmadas
            )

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

$function$;

COMMIT;
