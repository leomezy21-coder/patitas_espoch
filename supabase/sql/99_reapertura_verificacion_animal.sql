-- PATITAS ESPOCH - SQL 99
-- Reapertura formal de la verificacion presencial (no de una ficha rechazada).
-- Dependencias: SQL 88, 90, 91, 92, 93, 96 y 98.
-- Validar en Supabase local antes de desplegar. No modifica fichas existentes.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- Conservar los tipos de evento existentes y distinguir ambas reaperturas.
ALTER TABLE public.historial_revision_animales
    DROP CONSTRAINT historial_revision_accion_check,
    ADD CONSTRAINT historial_revision_accion_check CHECK (accion IN (
        'migracion_inicial', 'registro', 'asignacion', 'reasignacion',
        'liberacion', 'inicio_revision', 'edicion', 'verificacion_fisica',
        'recomendacion', 'aprobacion', 'devolucion', 'rechazo',
        'reapertura', 'cambio_estado', 'reapertura_verificacion'
    ));

CREATE FUNCTION public.reabrir_verificacion_fisica_animal(
    p_id_animal uuid,
    p_version_esperada bigint,
    p_id_verificacion_esperada uuid,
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
    v_verificacion public.verificaciones_fisicas_animales%ROWTYPE;
    v_version_nueva bigint;
BEGIN
    -- El mismo bloqueo de fila que usan recomendacion y decision.
    -- Comprueba rol autorizado, ficha activa y version esperada.
    v_animal := privado.bloquear_ficha_revision(
        p_id_animal, p_version_esperada
    );

    -- Una recomendacion ya enviada debe seguir el flujo administrativo.
    -- No se reabren fichas aprobadas, rechazadas ni pendientes de decision.
    IF v_animal.revision_administrativa NOT IN ('en_revision', 'devuelta') THEN
        RAISE EXCEPTION 'El estado actual no permite reabrir la verificacion.'
            USING ERRCODE = '22023';
    END IF;

    IF v_usuario IS NULL OR v_animal.revision_asignada_a IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION 'Solo el responsable actual puede reabrir la verificacion.'
            USING ERRCODE = '42501';
    END IF;

    IF p_motivo IS NULL OR length(btrim(p_motivo)) NOT BETWEEN 1 AND 2000
        OR p_motivo !~ '[^[:space:]]' THEN
        RAISE EXCEPTION 'Indica un motivo de reapertura de 1 a 2000 caracteres.'
            USING ERRCODE = '22023';
    END IF;

    v_verificacion := privado.ultima_verificacion_fisica_animal(p_id_animal);

    -- La version sola no distingue dos verificaciones de una misma ficha.
    -- Exigir tambien el ID exacto que el usuario estaba consultando.
    IF p_id_verificacion_esperada IS NULL
        OR v_verificacion.id_verificacion IS NULL
        OR v_verificacion.id_verificacion IS DISTINCT FROM p_id_verificacion_esperada
        OR v_verificacion.ciclo_revision IS DISTINCT FROM v_animal.ciclo_revision
        OR v_verificacion.version_ficha IS DISTINCT FROM v_animal.version_ficha
        OR v_verificacion.realizado_por IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION 'La verificacion ya no esta vigente. Actualiza la ficha.'
            USING ERRCODE = '40001';
    END IF;

    -- La version es el mecanismo existente de control de concurrencia.
    -- Invalidar la evidencia inmediatamente, sin borrar historial ni cambiar
    -- datos del animal, fotografias, ciclo, responsable o estado.
    UPDATE public.animales
    SET version_ficha = version_ficha + 1,
        revision_actualizada_en = clock_timestamp()
    WHERE id_animal = p_id_animal
    RETURNING version_ficha INTO v_version_nueva;

    -- Motivo y detalle quedan en el historial inmutable de revision.
    -- El motivo sigue la politica de lectura del historial existente.
    INSERT INTO public.historial_revision_animales (
        id_animal, ciclo_revision, estado_anterior, estado_nuevo,
        accion, realizado_por, motivo, detalles, fecha_evento
    ) VALUES (
        p_id_animal, v_animal.ciclo_revision,
        v_animal.revision_administrativa, v_animal.revision_administrativa,
        'reapertura_verificacion', v_usuario, btrim(p_motivo),
        jsonb_build_object(
            'id_verificacion_invalidada', v_verificacion.id_verificacion,
            'resultado_anterior', v_verificacion.resultado,
            'version_anterior', v_animal.version_ficha,
            'version_nueva', v_version_nueva
        ),
        clock_timestamp()
    );

    RETURN jsonb_build_object(
        'id_animal', p_id_animal,
        'id_verificacion_invalidada', v_verificacion.id_verificacion,
        'ciclo_revision', v_animal.ciclo_revision,
        'version_actual', v_version_nueva,
        'vigente', false
    );
END;
$funcion$;

REVOKE ALL ON FUNCTION public.reabrir_verificacion_fisica_animal(uuid, bigint, uuid, text)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reabrir_verificacion_fisica_animal(uuid, bigint, uuid, text)
    TO authenticated;

COMMENT ON FUNCTION public.reabrir_verificacion_fisica_animal(uuid, bigint, uuid, text)
    IS 'Invalida de inmediato la verificacion vigente del responsable y registra el motivo; conserva ciclo y estado.';

COMMIT;
