-- ============================================================
-- PATITAS ESPOCH
-- 114b: Evaluacion de continuidad de verificacion presencial
-- ============================================================

BEGIN;

CREATE OR REPLACE FUNCTION
    privado.evaluar_continuidad_verificacion_animal(
        p_id_animal uuid
    )
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $funcion$
DECLARE
    v_animal public.animales%ROWTYPE;
    v_verificacion public.verificaciones_fisicas_animales%ROWTYPE;
    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

    v_version bigint;
    v_cantidad bigint;
    v_correcciones integer := 0;
    v_incremento_esperado bigint;

    v_datos_corregidos boolean := FALSE;
    v_fotografia_corregida boolean := FALSE;
BEGIN
    -- Obtener la ficha actual.

    SELECT *
    INTO v_animal
    FROM public.animales
    WHERE id_animal = p_id_animal;

    IF NOT FOUND THEN
        RETURN jsonb_build_object(
            'vigente', FALSE,
            'motivo', 'animal_no_encontrado'
        );
    END IF;

    IF v_animal.eliminado IS TRUE
       OR v_animal.activo IS DISTINCT FROM TRUE THEN

        RETURN jsonb_build_object(
            'vigente', FALSE,
            'motivo', 'animal_no_disponible'
        );
    END IF;

    -- Evaluar solamente fichas dentro del flujo de revision.

    IF v_animal.revision_administrativa NOT IN (
        'en_revision',
        'devuelta',
        'pendiente_decision'
    ) THEN

        RETURN jsonb_build_object(
            'vigente', FALSE,
            'motivo', 'estado_no_compatible'
        );
    END IF;

    -- Recuperar la ultima verificacion del ciclo actual.

    SELECT *
    INTO v_verificacion
    FROM privado.ultima_verificacion_fisica_animal(
        p_id_animal
    );

    IF v_verificacion.id_verificacion IS NULL THEN
        RETURN jsonb_build_object(
            'vigente', FALSE,
            'motivo', 'sin_verificacion'
        );
    END IF;

    -- Comprobar el responsable.

    IF v_verificacion.realizado_por
       IS DISTINCT FROM v_animal.revision_asignada_a THEN

        RETURN jsonb_build_object(
            'vigente', FALSE,
            'motivo', 'responsable_modificado'
        );
    END IF;

    -- Comprobar el ciclo.

    IF v_verificacion.ciclo_revision
       IS DISTINCT FROM v_animal.ciclo_revision THEN

        RETURN jsonb_build_object(
            'vigente', FALSE,
            'motivo', 'ciclo_modificado'
        );
    END IF;

    v_version := v_verificacion.version_ficha;

    -- Impedir versiones inconsistentes.

    IF v_version > v_animal.version_ficha THEN
        RETURN jsonb_build_object(
            'vigente', FALSE,
            'motivo', 'version_inconsistente'
        );
    END IF;

    -- Si existen cambios de version, comprobar que todos
    -- procedan de correcciones autorizadas.

    WHILE v_version < v_animal.version_ficha LOOP

        IF v_verificacion.resultado <> 'con_observaciones'
           OR v_verificacion.animal_localizado
              IS DISTINCT FROM TRUE THEN

            RETURN jsonb_build_object(
                'vigente', FALSE,
                'motivo', 'verificacion_no_autoriza_correccion'
            );
        END IF;

        SELECT COUNT(*)
        INTO v_cantidad
        FROM privado.solicitudes_correccion_animal s
        WHERE s.id_animal = p_id_animal
          AND s.id_verificacion =
              v_verificacion.id_verificacion
          AND s.id_usuario =
              v_verificacion.realizado_por
          AND s.ciclo_revision =
              v_animal.ciclo_revision
          AND s.version_esperada = v_version
          AND s.estado = 'completada';

        -- Debe existir una unica correccion para continuar.

        IF v_cantidad <> 1 THEN
            RETURN jsonb_build_object(
                'vigente', FALSE,
                'motivo', 'cadena_correcciones_interrumpida',
                'version_alcanzada', v_version,
                'version_actual', v_animal.version_ficha
            );
        END IF;

        SELECT *
        INTO v_solicitud
        FROM privado.solicitudes_correccion_animal s
        WHERE s.id_animal = p_id_animal
          AND s.id_verificacion =
              v_verificacion.id_verificacion
          AND s.id_usuario =
              v_verificacion.realizado_por
          AND s.ciclo_revision =
              v_animal.ciclo_revision
          AND s.version_esperada = v_version
          AND s.estado = 'completada';

        -- Validar la evidencia persistida.

        IF v_solicitud.resultado IS NULL
           OR v_solicitud.contenido_solicitud IS NULL
           OR v_solicitud.version_resultante IS NULL
           OR v_solicitud.version_resultante <= v_version
           OR v_solicitud.version_resultante >
              v_animal.version_ficha THEN

            RETURN jsonb_build_object(
                'vigente', FALSE,
                'motivo', 'correccion_inconsistente'
            );
        END IF;
        -- Validar el incremento exacto de versiones.

        IF v_solicitud.corregir_datos IS NULL
           OR v_solicitud.corregir_fotografia IS NULL
           OR (
               NOT v_solicitud.corregir_datos
               AND NOT v_solicitud.corregir_fotografia
           ) THEN

            RETURN jsonb_build_object(
                'vigente', FALSE,
                'motivo', 'tipo_correccion_invalido'
            );
        END IF;

       v_incremento_esperado := 0;

IF v_solicitud.corregir_datos IS TRUE THEN
    v_incremento_esperado :=
        v_incremento_esperado + 1;
END IF;

IF v_solicitud.corregir_fotografia IS TRUE THEN
    v_incremento_esperado :=
        v_incremento_esperado + 1;
END IF;

IF v_solicitud.version_resultante <>
    (v_solicitud.version_esperada + v_incremento_esperado)
THEN

            RETURN jsonb_build_object(
                'vigente', FALSE,
                'motivo', 'incremento_version_inconsistente',
                'version_esperada',
                    v_solicitud.version_esperada,
                'version_resultante',
                    v_solicitud.version_resultante
            );
        END IF;
        -- Comprobar que la correccion corresponde
        -- a las observaciones originales.

        IF v_solicitud.corregir_datos IS TRUE
           AND v_verificacion.coincide_caracteristicas
               IS DISTINCT FROM FALSE THEN

            RETURN jsonb_build_object(
                'vigente', FALSE,
                'motivo', 'correccion_datos_no_autorizada'
            );
        END IF;

        IF v_solicitud.corregir_fotografia IS TRUE
           AND v_verificacion.coincide_fotografia
               IS DISTINCT FROM FALSE THEN

            RETURN jsonb_build_object(
                'vigente', FALSE,
                'motivo', 'correccion_fotografia_no_autorizada'
            );
        END IF;

        v_datos_corregidos :=
            v_datos_corregidos
            OR v_solicitud.corregir_datos;

        v_fotografia_corregida :=
            v_fotografia_corregida
            OR v_solicitud.corregir_fotografia;

        v_version := v_solicitud.version_resultante;

        v_correcciones := v_correcciones + 1;

    END LOOP;

    -- La continuidad no equivale a una nueva visita
    -- ni a una recomendacion favorable automatica.

    RETURN jsonb_build_object(
        'vigente', TRUE,

        'id_verificacion',
            v_verificacion.id_verificacion,

        'resultado_original',
            v_verificacion.resultado,

        'animal_localizado',
            v_verificacion.animal_localizado,

        'version_verificacion',
            v_verificacion.version_ficha,

        'version_actual',
            v_animal.version_ficha,

        'ciclo_revision',
            v_animal.ciclo_revision,

        'continuidad_por_correccion',
            v_correcciones > 0,

        'cantidad_correcciones',
            v_correcciones,

        'datos_corregidos',
            v_datos_corregidos,

        'fotografia_corregida',
            v_fotografia_corregida,

        'datos_pendientes',
            v_verificacion.coincide_caracteristicas IS FALSE
            AND NOT v_datos_corregidos,

        'fotografia_pendiente',
            v_verificacion.coincide_fotografia IS FALSE
            AND NOT v_fotografia_corregida,

        'requiere_confirmacion_observaciones',
            v_correcciones > 0
    );

END;
$funcion$;

REVOKE ALL ON FUNCTION
    privado.evaluar_continuidad_verificacion_animal(uuid)
FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
