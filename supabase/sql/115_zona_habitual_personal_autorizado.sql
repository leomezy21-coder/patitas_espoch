-- ============================================================
-- PATITAS ESPOCH
-- 115: Asignacion de zona habitual por personal autorizado
--      responsable del ciclo de revision y validacion en
--      recomendacion favorable / aprobacion administrativa.
-- ============================================================

BEGIN;

CREATE OR REPLACE FUNCTION privado.tiene_zona_habitual_valida_animal(
    p_id_animal uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $funcion$
    SELECT EXISTS (
        SELECT 1
        FROM public.animales a
        JOIN public.zonas z
            ON z.id_zona = a.id_zona_habitual
        JOIN privado.geocercas_rf11 g
            ON g.id_zona = z.id_zona
        JOIN public.zonas padre
            ON padre.id_zona = z.id_zona_padre
        WHERE a.id_animal = p_id_animal
          AND a.activo IS TRUE
          AND a.eliminado IS FALSE
          AND z.activa IS TRUE
          AND padre.activa IS TRUE
          AND g.nivel = 'sector'
    );
$funcion$;

REVOKE ALL ON FUNCTION
    privado.tiene_zona_habitual_valida_animal(uuid)
FROM PUBLIC, anon, authenticated, service_role;


CREATE OR REPLACE FUNCTION privado.asignar_zona_habitual_rf11(
    p_id_animal uuid,
    p_id_zona uuid,
    p_zona_esperada uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
    v_usuario uuid := auth.uid();
    v_rol smallint;
    v_anterior uuid;
    v_revision_estado text;
    v_asignada_a uuid;
BEGIN
    v_rol := privado.exigir_rol_animal(v_usuario, ARRAY[2, 3]::smallint[]);

    SELECT a.id_zona_habitual,
           a.revision_administrativa,
           a.revision_asignada_a
      INTO v_anterior,
           v_revision_estado,
           v_asignada_a
      FROM public.animales a
     WHERE a.id_animal = p_id_animal
       AND a.activo IS TRUE
       AND a.eliminado IS FALSE
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Animal no disponible'
            USING ERRCODE = '22023';
    END IF;

    -- El personal autorizado solo puede asignar o corregir la zona habitual
    -- cuando es el responsable asignado en un ciclo activo de revision.
    IF v_rol = 2 THEN
        IF v_revision_estado NOT IN ('en_revision', 'devuelta')
           OR v_asignada_a IS DISTINCT FROM v_usuario THEN
            RAISE EXCEPTION
                'Solo el responsable asignado en revision puede asignar la zona habitual.'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    IF v_anterior IS DISTINCT FROM p_zona_esperada THEN
        RAISE EXCEPTION 'La zona cambio. Actualiza la ficha.'
            USING ERRCODE = 'PT409';
    END IF;

    IF p_id_zona IS NOT NULL AND NOT EXISTS (
        SELECT 1
          FROM public.zonas z
          JOIN privado.geocercas_rf11 g USING (id_zona)
          JOIN public.zonas padre ON padre.id_zona = z.id_zona_padre
         WHERE z.id_zona = p_id_zona
           AND z.activa IS TRUE
           AND padre.activa IS TRUE
           AND g.nivel = 'sector'
    ) THEN
        RAISE EXCEPTION 'Selecciona un sector activo'
            USING ERRCODE = '22023';
    END IF;

    IF v_anterior IS DISTINCT FROM p_id_zona THEN
        UPDATE public.animales
           SET id_zona_habitual = p_id_zona,
               zona_habitual_asignada_en = clock_timestamp(),
               zona_habitual_asignada_por = v_usuario
         WHERE id_animal = p_id_animal;
    END IF;

    RETURN privado.ficha_animal_json(p_id_animal);
END
$function$;

REVOKE ALL ON FUNCTION
    privado.asignar_zona_habitual_rf11(uuid, uuid, uuid)
FROM PUBLIC, anon, authenticated, service_role;


CREATE OR REPLACE FUNCTION privado.puede_recomendar_favorablemente_animal(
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
    IF privado.tiene_zona_habitual_valida_animal(p_id_animal) IS NOT TRUE THEN
        RETURN FALSE;
    END IF;

    v_continuidad :=
        privado.evaluar_continuidad_verificacion_animal(
            p_id_animal
        );

    IF (v_continuidad ->> 'vigente')::boolean IS DISTINCT FROM TRUE THEN
        RETURN FALSE;
    END IF;

    IF (v_continuidad ->> 'id_verificacion')::uuid IS DISTINCT FROM p_id_verificacion
       OR p_id_verificacion IS NULL THEN
        RETURN FALSE;
    END IF;

    IF (v_continuidad ->> 'animal_localizado')::boolean IS DISTINCT FROM TRUE THEN
        RETURN FALSE;
    END IF;

    IF v_continuidad ->> 'resultado_original' = 'verificada' THEN
        RETURN TRUE;
    END IF;

    IF v_continuidad ->> 'resultado_original' IS DISTINCT FROM 'con_observaciones' THEN
        RETURN FALSE;
    END IF;

    IF (v_continuidad ->> 'continuidad_por_correccion')::boolean IS DISTINCT FROM TRUE THEN
        RETURN FALSE;
    END IF;

    IF (v_continuidad ->> 'datos_pendientes')::boolean IS DISTINCT FROM FALSE
       OR (v_continuidad ->> 'fotografia_pendiente')::boolean IS DISTINCT FROM FALSE THEN
        RETURN FALSE;
    END IF;

    RETURN p_observaciones_confirmadas IS TRUE;
END;
$funcion$;

REVOKE ALL ON FUNCTION
    privado.puede_recomendar_favorablemente_animal(uuid, uuid, boolean)
FROM PUBLIC, anon, authenticated, service_role;


CREATE OR REPLACE FUNCTION public.emitir_recomendacion_revision_animal(
    p_id_animal uuid,
    p_version_esperada bigint,
    p_recomendacion text,
    p_motivo text,
    p_aspectos_pendientes text,
    p_observaciones_confirmadas boolean
)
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

    IF v_animal.revision_administrativa NOT IN ('en_revision', 'devuelta') THEN
        RAISE EXCEPTION 'La ficha no admite recomendaciones.'
            USING ERRCODE = '22023';
    END IF;

    IF v_animal.revision_asignada_a IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION 'Solo el responsable puede emitir la recomendacion.'
            USING ERRCODE = '42501';
    END IF;

    IF p_recomendacion IS NULL
       OR p_recomendacion NOT IN ('favorable', 'desfavorable')
       OR p_motivo IS NULL
       OR length(btrim(p_motivo)) NOT BETWEEN 1 AND 2000
       OR length(coalesce(p_aspectos_pendientes, '')) > 2000 THEN
        RAISE EXCEPTION 'Completa correctamente la recomendacion.'
            USING ERRCODE = '22023';
    END IF;

    IF p_recomendacion = 'desfavorable'
       AND nullif(btrim(p_aspectos_pendientes), '') IS NULL THEN
        RAISE EXCEPTION 'Especifica los aspectos que deben corregirse.'
            USING ERRCODE = '22023';
    END IF;

    v_verificacion := privado.ultima_verificacion_fisica_animal(p_id_animal);

    IF v_verificacion.id_verificacion IS NULL
       OR (
           privado.evaluar_continuidad_verificacion_animal(p_id_animal) ->> 'vigente'
       )::boolean IS DISTINCT FROM TRUE
       OR v_verificacion.ciclo_revision IS DISTINCT FROM v_animal.ciclo_revision THEN
        RAISE EXCEPTION 'Se requiere una verificacion fisica vigente.'
            USING ERRCODE = '22023';
    END IF;

    IF v_verificacion.realizado_por IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION 'El responsable actual debe realizar su verificacion.'
            USING ERRCODE = '22023';
    END IF;

    IF p_recomendacion = 'favorable'
       AND privado.tiene_zona_habitual_valida_animal(p_id_animal) IS NOT TRUE THEN
        RAISE EXCEPTION
            'Asigna una zona habitual valida antes de emitir una recomendacion favorable.'
            USING ERRCODE = '22023';
    END IF;

    IF p_recomendacion = 'favorable'
       AND NOT privado.puede_recomendar_favorablemente_animal(
           p_id_animal,
           v_verificacion.id_verificacion,
           p_observaciones_confirmadas
       ) THEN
        RAISE EXCEPTION 'La verificacion fisica debe ser favorable.'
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
    ) VALUES (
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
    RETURNING id_recomendacion INTO v_id_recomendacion;

    UPDATE public.animales
       SET revision_administrativa = 'pendiente_decision',
           revision_actualizada_en = clock_timestamp()
     WHERE id_animal = p_id_animal;

    RETURN v_id_recomendacion;
END;
$function$;

REVOKE ALL ON FUNCTION
    public.asignar_zona_habitual(uuid, uuid, uuid),
    public.emitir_recomendacion_revision_animal(uuid, bigint, text, text, text, boolean)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    public.asignar_zona_habitual(uuid, uuid, uuid),
    public.emitir_recomendacion_revision_animal(uuid, bigint, text, text, text, boolean)
TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
