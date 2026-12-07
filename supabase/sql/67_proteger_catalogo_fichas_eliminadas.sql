-- =====================================================
-- PATITAS ESPOCH
-- 67_proteger_catalogo_fichas_eliminadas.sql
--
-- Proteccion del catalogo, consulta, archivado
-- y desarchivado de fichas eliminadas.
--
-- Requiere los scripts 64 y 66.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. PROTEGER LA CONSULTA DIRECTA DE ANIMALES
-- =====================================================

-- La politica restrictiva se combina con las politicas
-- existentes sin ampliar sus permisos.

CREATE POLICY excluir_animales_eliminados
ON public.animales
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    eliminado IS FALSE
);

-- =====================================================
-- 2. PROTEGER LA CONSTRUCCION JSON DE LAS FICHAS
-- =====================================================

CREATE OR REPLACE FUNCTION privado.ficha_animal_json(
    p_id uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$

    SELECT jsonb_build_object(
        'id_animal', a.id_animal,
        'identificador', a.identificador,
        'nombre', a.nombre,
        'especie', a.especie,
        'raza', a.raza,
        'sexo', a.sexo,
        'caracteristicas_fisicas',
            a.caracteristicas_fisicas,
        'observaciones', a.observaciones,
        'id_zona_habitual', a.id_zona_habitual,
        'zona_habitual_asignada_en',
            a.zona_habitual_asignada_en,
        'zona_habitual', z.nombre,
        'registrado_por', a.registrado_por,
        'activo', a.activo,
        'revision_administrativa',
            a.revision_administrativa,
        'observacion_revision', a.observacion_revision,
        'revisado_por', a.revisado_por,
        'fecha_revision', a.fecha_revision,
        'estado_vacunacion', a.estado_vacunacion,
        'observacion_vacunacion', a.observacion_vacunacion,
        'vacunacion_validada_por',
            a.vacunacion_validada_por,
        'fecha_validacion_vacunacion',
            a.fecha_validacion_vacunacion,

        'estado_comportamiento',
            coalesce(c.estado_validacion, 'pendiente'),

        'comportamiento', c.descripcion,
        'recomendaciones', c.recomendaciones,
        'comportamiento_validado_por', c.actualizado_por,
        'fecha_validacion_comportamiento',
            c.fecha_actualizacion,

        'estado_general',
            privado.calcular_estado_animal(
                a.revision_administrativa,
                a.estado_vacunacion,
                coalesce(c.estado_validacion, 'pendiente')
            ),

        'url_fotografia', (
            SELECT f.url_fotografia
            FROM public.fotografias f
            WHERE f.id_animal = a.id_animal
              AND f.id_avistamiento IS NULL
            ORDER BY f.fecha_subida DESC, f.id_fotografia
            LIMIT 1
        ),

        'ultimo_avistamiento', (
            SELECT v.fecha_avistamiento::text
            FROM public.avistamientos v
            WHERE v.id_animal = a.id_animal
            ORDER BY v.fecha_avistamiento DESC
            LIMIT 1
        ),

        'vacunaciones', coalesce(
            (
                SELECT jsonb_agg(
                    jsonb_build_object(
                        'id_vacunacion', v.id_vacunacion,
                        'nombre', vc.nombre,
                        'fecha_aplicacion', v.fecha_aplicacion,
                        'proxima_dosis', v.proxima_dosis,
                        'modalidad',
                            CASE
                                WHEN v.fecha_aplicacion IS NULL
                                    THEN 'programada'
                                ELSE 'aplicada'
                            END,
                        'observaciones', v.observaciones,
                        'registrado_por', v.registrado_por,
                        'actualizado_por', v.actualizado_por,
                        'fecha_actualizacion',
                            v.fecha_actualizacion
                    )
                    ORDER BY
                        coalesce(
                            v.fecha_aplicacion,
                            v.proxima_dosis
                        ) DESC,
                        v.id_vacunacion
                )
                FROM public.vacunaciones v
                JOIN public.vacunas vc
                    ON vc.id_vacuna = v.id_vacuna
                WHERE v.id_animal = a.id_animal
            ),
            '[]'::jsonb
        )
    )

    FROM public.animales a

    LEFT JOIN public.zonas z
        ON z.id_zona = a.id_zona_habitual

    LEFT JOIN public.comportamientos c
        ON c.id_animal = a.id_animal

    WHERE a.id_animal = p_id
      AND a.eliminado IS FALSE;

$function$;

-- =====================================================
-- 3. PROTEGER EL LISTADO DE FICHAS
-- =====================================================

CREATE OR REPLACE FUNCTION public.listar_fichas_animales(
    p_solo_propios boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE
    v_usuario uuid := auth.uid();
    v_rol smallint;
    v_resultado jsonb;

BEGIN

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    SELECT coalesce(
        jsonb_agg(
            privado.ficha_animal_json(a.id_animal)
            ORDER BY a.fecha_registro DESC, a.id_animal
        ),
        '[]'::jsonb
    )
    INTO v_resultado

    FROM public.animales a

    WHERE a.eliminado IS FALSE

      AND (
          a.activo
          OR a.registrado_por = v_usuario
          OR v_rol IN (2,3)
      )

      AND (
          NOT coalesce(p_solo_propios, false)
          OR a.registrado_por = v_usuario
      );

    RETURN v_resultado;

END;

$function$;

-- =====================================================
-- 4. PROTEGER LA CONSULTA INDIVIDUAL Y QR
-- =====================================================

CREATE OR REPLACE FUNCTION public.obtener_ficha_animal(
    p_id_animal uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE
    v_usuario uuid := auth.uid();
    v_rol smallint;
    v_resultado jsonb;

BEGIN

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    SELECT privado.ficha_animal_json(a.id_animal)
    INTO v_resultado
    FROM public.animales a

    WHERE a.id_animal = p_id_animal
      AND a.eliminado IS FALSE
      AND (
          a.activo
          OR a.registrado_por = v_usuario
          OR v_rol IN (2,3)
      );

    IF v_resultado IS NULL THEN

        RAISE EXCEPTION
            'La ficha no esta disponible.'
            USING ERRCODE = '42501';

    END IF;

    RETURN v_resultado;

END;

$function$;

-- =====================================================
-- 5. PROTEGER EL ARCHIVADO DE FICHAS
-- =====================================================

CREATE OR REPLACE FUNCTION public.archivar_ficha_animal(
    p_id_animal uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE
    v_usuario uuid := auth.uid();
    v_activo boolean;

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

    -- No permitir operaciones sobre fichas eliminadas.

    SELECT a.activo
    INTO v_activo
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
      AND a.eliminado IS FALSE
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha no esta disponible o fue eliminada.'
            USING ERRCODE = '22023';

    END IF;

    IF v_activo IS TRUE THEN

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
            now()
        );

    END IF;

    RETURN privado.ficha_animal_json(p_id_animal);

END;

$function$;

-- =====================================================
-- 6. PROTEGER EL DESARCHIVADO DE FICHAS
-- =====================================================

CREATE OR REPLACE FUNCTION public.desarchivar_ficha_animal(
    p_id_animal uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE
    v_usuario uuid := auth.uid();
    v_activo boolean;
    v_archivo public.bitacora_archivo_animales%ROWTYPE;

BEGIN

    -- Solo administradores activos.

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[3]::smallint[]
    );

    IF p_id_animal IS NULL THEN

        RAISE EXCEPTION
            'Selecciona una ficha valida.'
            USING ERRCODE = '22023';

    END IF;

    -- Bloquear la ficha y excluir animales eliminados.

    SELECT a.activo
    INTO v_activo
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
      AND a.eliminado IS FALSE
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha no esta disponible o fue eliminada.'
            USING ERRCODE = '22023';

    END IF;

    -- Obtener el ultimo archivado.

    SELECT b.*
    INTO v_archivo
    FROM public.bitacora_archivo_animales b
    WHERE b.id_animal = p_id_animal
    ORDER BY b.id_registro DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha no tiene un registro de archivado.'
            USING ERRCODE = '22023';

    END IF;

    -- Restauracion repetida: conservar la auditoria.

    IF v_activo IS TRUE
        AND v_archivo.fecha_desarchivo IS NOT NULL THEN

        RETURN privado.ficha_animal_json(p_id_animal);

    END IF;

    IF v_activo IS DISTINCT FROM FALSE
        OR v_archivo.fecha_desarchivo IS NOT NULL THEN

        RAISE EXCEPTION
            'La ficha no tiene un archivado pendiente de restaurar.'
            USING ERRCODE = '22023';

    END IF;

    -- Restaurar la ficha.

    UPDATE public.animales
    SET activo = true
    WHERE id_animal = p_id_animal;

    -- Conservar el historial de restauracion.

    UPDATE public.bitacora_archivo_animales
    SET
        desarchivado_por = v_usuario,
        fecha_desarchivo = clock_timestamp()
    WHERE id_registro = v_archivo.id_registro;

    RETURN privado.ficha_animal_json(p_id_animal);

END;

$function$;

-- =====================================================
-- 7. MANTENER DESHABILITADA LA ELIMINACION
-- =====================================================

REVOKE ALL
ON FUNCTION public.eliminar_ficha_animal(uuid, text, text)
FROM PUBLIC, anon, authenticated, service_role;

-- =====================================================
-- 8. ACTUALIZAR CACHE DE POSTGREST
-- =====================================================

NOTIFY pgrst, 'reload schema';

COMMIT;