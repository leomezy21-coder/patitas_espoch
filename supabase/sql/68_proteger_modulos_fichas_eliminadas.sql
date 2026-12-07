-- =====================================================
-- PATITAS ESPOCH
-- 68_proteger_modulos_fichas_eliminadas.sql
--
-- Proteccion de consultas directas y RPC de lectura
-- relacionadas con fichas eliminadas.
--
-- Requiere los scripts 66 y 67.
-- La eliminacion permanece deshabilitada.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. FUNCION CENTRALIZADA PARA VALIDAR ANIMALES
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.referencia_animal_no_eliminada(
        p_id_animal uuid
    )
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$

    SELECT
        p_id_animal IS NULL
        OR EXISTS (
            SELECT 1
            FROM public.animales a
            WHERE a.id_animal = p_id_animal
              AND a.eliminado IS FALSE
        );

$function$;

ALTER FUNCTION
    privado.referencia_animal_no_eliminada(uuid)
OWNER TO postgres;

REVOKE ALL
ON FUNCTION privado.referencia_animal_no_eliminada(uuid)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE
ON FUNCTION privado.referencia_animal_no_eliminada(uuid)
TO authenticated;

-- =====================================================
-- 2. FUNCION PARA VALIDAR AVISTAMIENTOS RELACIONADOS
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.referencia_avistamiento_no_eliminada(
        p_id_avistamiento uuid
    )
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$

    SELECT
        p_id_avistamiento IS NULL
        OR EXISTS (
            SELECT 1
            FROM public.avistamientos v
            WHERE v.id_avistamiento = p_id_avistamiento
              AND privado.referencia_animal_no_eliminada(
                  v.id_animal
              )
        );

$function$;

ALTER FUNCTION
    privado.referencia_avistamiento_no_eliminada(uuid)
OWNER TO postgres;

REVOKE ALL
ON FUNCTION privado.referencia_avistamiento_no_eliminada(uuid)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE
ON FUNCTION privado.referencia_avistamiento_no_eliminada(uuid)
TO authenticated;

-- =====================================================
-- 3. COMPROBAR QUE LAS TABLAS UTILIZAN RLS
-- =====================================================

DO $$
DECLARE
    v_tabla text;
BEGIN

    FOREACH v_tabla IN ARRAY ARRAY[
        'avistamientos',
        'incidencias',
        'comportamientos',
        'vacunaciones',
        'fotografias',
        'coincidencias_fotograficas',
        'reevaluaciones_comportamiento'
    ]
    LOOP

        IF NOT EXISTS (
            SELECT 1
            FROM pg_class c
            JOIN pg_namespace n
                ON n.oid = c.relnamespace
            WHERE n.nspname = 'public'
              AND c.relname = v_tabla
              AND c.relrowsecurity IS TRUE
        ) THEN

            RAISE EXCEPTION
                'La tabla % no existe o no tiene RLS habilitado.',
                v_tabla;

        END IF;

    END LOOP;

END;
$$;

-- =====================================================
-- 4. PROTEGER CONSULTAS DIRECTAS DE AVISTAMIENTOS
-- =====================================================

CREATE POLICY excluir_avistamientos_animales_eliminados
ON public.avistamientos
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.referencia_animal_no_eliminada(id_animal)
);

-- =====================================================
-- 5. PROTEGER CONSULTAS DIRECTAS DE INCIDENCIAS
-- =====================================================

CREATE POLICY excluir_incidencias_animales_eliminados
ON public.incidencias
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.referencia_animal_no_eliminada(id_animal)
    AND
    privado.referencia_avistamiento_no_eliminada(
        id_avistamiento
    )
);

-- =====================================================
-- 6. PROTEGER COMPORTAMIENTOS
-- =====================================================

CREATE POLICY excluir_comportamientos_animales_eliminados
ON public.comportamientos
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.referencia_animal_no_eliminada(id_animal)
);

-- =====================================================
-- 7. PROTEGER VACUNACIONES
-- =====================================================

CREATE POLICY excluir_vacunaciones_animales_eliminados
ON public.vacunaciones
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.referencia_animal_no_eliminada(id_animal)
);

-- =====================================================
-- 8. PROTEGER FOTOGRAFIAS
-- =====================================================

-- Una fotografia puede estar asociada directamente
-- a un animal o indirectamente a un avistamiento.

CREATE POLICY excluir_fotografias_animales_eliminados
ON public.fotografias
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.referencia_animal_no_eliminada(id_animal)
    AND
    privado.referencia_avistamiento_no_eliminada(
        id_avistamiento
    )
);

-- =====================================================
-- 9. PROTEGER COINCIDENCIAS FOTOGRAFICAS
-- =====================================================

CREATE POLICY excluir_coincidencias_animales_eliminados
ON public.coincidencias_fotograficas
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.referencia_animal_no_eliminada(
        id_animal_candidato
    )
    AND
    privado.referencia_avistamiento_no_eliminada(
        id_avistamiento
    )
);

-- =====================================================
-- 10. PROTEGER REEVALUACIONES
-- =====================================================

CREATE POLICY excluir_reevaluaciones_animales_eliminados
ON public.reevaluaciones_comportamiento
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.referencia_animal_no_eliminada(id_animal)
);

-- =====================================================
-- 11. PROTEGER EL LISTADO DE AVISTAMIENTOS
-- =====================================================

CREATE OR REPLACE FUNCTION
    public.listar_avistamientos_recientes(
        p_id_animal uuid DEFAULT NULL::uuid,
        p_limite integer DEFAULT 50
    )
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_usuario uuid := auth.uid();
    v_rol smallint;

    v_limite integer :=
        LEAST(
            GREATEST(coalesce(p_limite, 50), 1),
            100
        );

    v_resultado jsonb;

BEGIN

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    SELECT coalesce(
        jsonb_agg(
            privado.avistamiento_json(
                sub.id_avistamiento
            )
            ORDER BY
                sub.fecha_avistamiento DESC,
                sub.id_avistamiento
        ),
        '[]'::jsonb
    )
    INTO v_resultado

    FROM (
        SELECT
            v.id_avistamiento,
            v.fecha_avistamiento

        FROM public.avistamientos v

        JOIN public.animales a
            ON a.id_animal = v.id_animal

        WHERE a.eliminado IS FALSE

          AND (
              a.activo
              OR a.registrado_por = v_usuario
              OR v_rol IN (2,3)
          )

          AND (
              p_id_animal IS NULL
              OR v.id_animal = p_id_animal
          )

        ORDER BY
            v.fecha_avistamiento DESC,
            v.id_avistamiento

        LIMIT v_limite

    ) sub;

    RETURN v_resultado;

END;

$function$;

-- =====================================================
-- 12. PROTEGER LA CONSULTA INDIVIDUAL DE AVISTAMIENTOS
-- =====================================================

CREATE OR REPLACE FUNCTION public.obtener_avistamiento(
    p_id_avistamiento uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_usuario uuid := auth.uid();
    v_rol smallint;

BEGIN

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    IF NOT EXISTS (

        SELECT 1

        FROM public.avistamientos v

        JOIN public.animales a
            ON a.id_animal = v.id_animal

        WHERE v.id_avistamiento = p_id_avistamiento

          AND a.eliminado IS FALSE

          AND (
              a.activo
              OR a.registrado_por = v_usuario
              OR v_rol IN (2,3)
          )

    ) THEN

        RAISE EXCEPTION
            'El avistamiento no esta disponible.'
            USING ERRCODE = '42501';

    END IF;

    RETURN privado.avistamiento_json(
        p_id_avistamiento
    );

END;

$function$;

-- =====================================================
-- 13. PROTEGER EL LISTADO DE INCIDENCIAS
-- =====================================================

CREATE OR REPLACE FUNCTION public.listar_incidencias(
    p_estado text DEFAULT NULL::text,
    p_id_animal uuid DEFAULT NULL::uuid,
    p_limite integer DEFAULT 50
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_usuario uuid := auth.uid();
    v_rol smallint;

    v_estado text :=
        nullif(
            lower(btrim(coalesce(p_estado, ''))),
            ''
        );

    v_limite integer :=
        LEAST(
            GREATEST(coalesce(p_limite, 50), 1),
            100
        );

    v_resultado jsonb;

BEGIN

    IF v_usuario IS NULL THEN

        RAISE EXCEPTION
            'Debes iniciar sesion para consultar incidencias.'
            USING ERRCODE = '42501';

    END IF;

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    IF v_estado IS NOT NULL
        AND v_estado NOT IN (
            'reportada',
            'en_atencion',
            'resuelta',
            'activas'
        ) THEN

        RAISE EXCEPTION
            'El filtro de estado de incidencia no es valido.'
            USING ERRCODE = '22023';

    END IF;

    SELECT coalesce(
        jsonb_agg(
            privado.incidencia_json(sub.id_incidencia)
            ORDER BY
                sub.fecha_registro DESC,
                sub.id_incidencia
        ),
        '[]'::jsonb
    )
    INTO v_resultado

    FROM (

        SELECT
            i.id_incidencia,
            i.fecha_registro

        FROM public.incidencias i

        WHERE privado.referencia_animal_no_eliminada(
            i.id_animal
        )

          AND privado.referencia_avistamiento_no_eliminada(
              i.id_avistamiento
          )

          AND (
              v_rol IN (2,3)
              OR i.id_usuario_reporta = v_usuario
          )

          AND (
              p_id_animal IS NULL
              OR i.id_animal = p_id_animal
          )

          AND (
              v_estado IS NULL
              OR (
                  v_estado = 'activas'
                  AND i.estado IN (
                      'reportada',
                      'en_atencion'
                  )
              )
              OR (
                  v_estado <> 'activas'
                  AND i.estado = v_estado
              )
          )

        ORDER BY
            i.fecha_registro DESC,
            i.id_incidencia

        LIMIT v_limite

    ) sub;

    RETURN v_resultado;

END;

$function$;

-- =====================================================
-- 14. PROTEGER EL DETALLE DE INCIDENCIAS
-- =====================================================

CREATE OR REPLACE FUNCTION
    public.obtener_detalle_incidencia(
        p_id_incidencia uuid
    )
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_usuario uuid := auth.uid();
    v_rol smallint;

BEGIN

    IF v_usuario IS NULL THEN

        RAISE EXCEPTION
            'Debes iniciar sesion para consultar el detalle de la incidencia.'
            USING ERRCODE = '42501';

    END IF;

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    IF p_id_incidencia IS NULL THEN

        RAISE EXCEPTION
            'Identificador de incidencia obligatorio.'
            USING ERRCODE = '22023';

    END IF;

    IF NOT EXISTS (

        SELECT 1

        FROM public.incidencias i

        WHERE i.id_incidencia = p_id_incidencia

          AND privado.referencia_animal_no_eliminada(
              i.id_animal
          )

          AND privado.referencia_avistamiento_no_eliminada(
              i.id_avistamiento
          )

          AND (
              v_rol IN (2,3)
              OR i.id_usuario_reporta = v_usuario
          )

    ) THEN

        RAISE EXCEPTION
            'La incidencia solicitada no esta disponible para tu cuenta.'
            USING ERRCODE = '42501';

    END IF;

    RETURN privado.incidencia_json(
        p_id_incidencia
    );

END;

$function$;

-- =====================================================
-- 15. PROTEGER CONSULTAS DE IDENTIFICACION FOTOGRAFICA
-- =====================================================

CREATE OR REPLACE FUNCTION
    public.consultar_identificacion_fotografica(
        p_id_avistamiento uuid
    )
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_usuario uuid := auth.uid();

    v_log public.registros_interoperabilidad%ROWTYPE;

    v_estado text;
    v_lista jsonb;

BEGIN

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    -- Verificar propiedad y disponibilidad del reporte.

    IF NOT EXISTS (

        SELECT 1

        FROM public.avistamientos v

        WHERE v.id_avistamiento = p_id_avistamiento

          AND v.id_usuario = v_usuario

          AND privado.referencia_animal_no_eliminada(
              v.id_animal
          )

    ) THEN

        RAISE insufficient_privilege;

    END IF;

    SELECT *
    INTO v_log

    FROM public.registros_interoperabilidad

    WHERE servicio = 'Gemini'

      AND operacion = 'identificar_fotografia'

      AND id_entidad = p_id_avistamiento

    ORDER BY
        fecha_registro DESC,
        id_registro

    LIMIT 1;

    IF NOT FOUND THEN

        RETURN jsonb_build_object(
            'estado', 'sin_analisis',
            'candidatos', '[]'::jsonb
        );

    END IF;

    SELECT coalesce(

        jsonb_agg(

            jsonb_build_object(

                'id_coincidencia', c.id_coincidencia,

                'id_animal', c.id_animal_candidato,

                'nombre',
                    coalesce(a.nombre, a.identificador),

                'explicacion', c.explicacion,

                'estado', c.estado,

                'url_fotografia', (

                    SELECT f.url_fotografia

                    FROM public.fotografias f

                    WHERE f.id_animal = a.id_animal

                      AND f.id_avistamiento IS NULL

                    ORDER BY
                        f.fecha_subida DESC,
                        f.id_fotografia

                    LIMIT 1

                )

            )

            ORDER BY c.id_coincidencia

        ),

        '[]'::jsonb

    )
    INTO v_lista

    FROM public.coincidencias_fotograficas c

    JOIN public.animales a
        ON a.id_animal = c.id_animal_candidato

    WHERE c.id_avistamiento = p_id_avistamiento

      AND c.fecha_analisis = v_log.fecha_registro

      AND a.eliminado IS FALSE;

    v_estado := CASE

        WHEN v_log.resultado = 'en_curso' THEN

            CASE
                WHEN v_log.fecha_registro >
                    now() - interval '2 minutes'
                    THEN 'en_curso'
                ELSE 'error'
            END

        WHEN v_log.resultado = 'error'
            THEN 'error'

        WHEN EXISTS (
            SELECT 1
            FROM jsonb_array_elements(v_lista) x
            WHERE x->>'estado' = 'confirmada'
        )
            THEN 'confirmada'

        WHEN jsonb_array_length(v_lista) = 0
            THEN 'sin_coincidencias'

        WHEN NOT EXISTS (
            SELECT 1
            FROM jsonb_array_elements(v_lista) x
            WHERE x->>'estado' = 'sugerida'
        )
            THEN 'descartada'

        ELSE 'pendiente'

    END;

    RETURN jsonb_build_object(
        'estado', v_estado,
        'candidatos', v_lista
    );

END;

$function$;

-- =====================================================
-- 16. MANTENER DESHABILITADA LA ELIMINACION
-- =====================================================

REVOKE ALL
ON FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)
FROM PUBLIC, anon, authenticated, service_role;

-- =====================================================
-- 17. ACTUALIZAR CACHE DE POSTGREST
-- =====================================================

NOTIFY pgrst, 'reload schema';

COMMIT;