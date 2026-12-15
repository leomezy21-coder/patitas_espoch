-- ============================================================
-- PATITAS ESPOCH
-- SQL 89: Permisos y visibilidad de fichas animales
-- Dependencia: SQL 88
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
        'public.historial_revision_animales'
    ) IS NULL THEN

        RAISE EXCEPTION
            'Debe instalar primero el SQL 88.';

    END IF;

END;
$$;

-- ============================================================
-- 02. Regla central de visibilidad de fichas
-- ============================================================

CREATE OR REPLACE FUNCTION
privado.puede_ver_ficha_animal(
    p_id_animal uuid
)

RETURNS boolean

LANGUAGE sql

STABLE

SECURITY DEFINER

SET search_path = ''

AS $funcion$

    SELECT EXISTS (

        SELECT 1

        FROM public.animales a

        JOIN public.perfiles_usuario p
            ON p.id_usuario = auth.uid()

        WHERE a.id_animal = p_id_animal

          AND a.eliminado IS FALSE

          AND p.activo IS TRUE

          AND p.id_rol IN (1, 2, 3)

          AND (

              p.id_rol IN (2, 3)

              OR a.registrado_por = p.id_usuario

              OR (

                  a.activo IS TRUE

                  AND a.revision_administrativa =
                      'aprobada'

              )

          )

    );

$funcion$;

REVOKE ALL

ON FUNCTION privado.puede_ver_ficha_animal(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE

ON FUNCTION privado.puede_ver_ficha_animal(uuid)

TO authenticated;

-- ============================================================
-- 03. Visibilidad de avistamientos mediante RPC
-- ============================================================

CREATE OR REPLACE FUNCTION
privado.puede_ver_avistamiento(
    p_id_avistamiento uuid
)

RETURNS boolean

LANGUAGE sql

STABLE

SECURITY DEFINER

SET search_path = ''

AS $funcion$

    SELECT EXISTS (

        SELECT 1

        FROM public.avistamientos v

        WHERE v.id_avistamiento = p_id_avistamiento

          AND privado.puede_ver_ficha_animal(
              v.id_animal
          )

    );

$funcion$;

REVOKE ALL

ON FUNCTION privado.puede_ver_avistamiento(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE

ON FUNCTION privado.puede_ver_avistamiento(uuid)

TO authenticated;

-- ============================================================
-- 04. Politica de animales
-- ============================================================

DROP POLICY IF EXISTS consultar_animales

ON public.animales;

CREATE POLICY consultar_animales

ON public.animales

FOR SELECT

TO authenticated

USING (

    privado.puede_ver_ficha_animal(id_animal)

);

-- ============================================================
-- 05. Politica de comportamiento
-- ============================================================

DROP POLICY IF EXISTS consultar_comportamientos

ON public.comportamientos;

CREATE POLICY consultar_comportamientos

ON public.comportamientos

FOR SELECT

TO authenticated

USING (

    privado.puede_ver_ficha_animal(id_animal)

);

-- ============================================================
-- 06. Politica de vacunaciones
-- ============================================================

DROP POLICY IF EXISTS consultar_vacunaciones

ON public.vacunaciones;

CREATE POLICY consultar_vacunaciones

ON public.vacunaciones

FOR SELECT

TO authenticated

USING (

    privado.puede_ver_ficha_animal(id_animal)

);

-- ============================================================
-- 07. Politica de avistamientos
-- ============================================================

DROP POLICY IF EXISTS
consultar_avistamientos_propios_o_staff

ON public.avistamientos;

CREATE POLICY consultar_avistamientos_propios_o_staff

ON public.avistamientos

FOR SELECT

TO authenticated

USING (

    privado.es_usuario_activo()

    AND (

        id_usuario = auth.uid()

        OR privado.es_personal_autorizado()

    )

    AND (

        id_animal IS NULL

        OR privado.puede_ver_ficha_animal(id_animal)

    )

);

-- ============================================================
-- 08. Politica de fotografias
-- ============================================================

DROP POLICY IF EXISTS
consultar_fotografias_aprobadas_o_staff

ON public.fotografias;

CREATE POLICY consultar_fotografias_aprobadas_o_staff

ON public.fotografias

FOR SELECT

TO authenticated

USING (

    privado.es_usuario_activo()

    AND (

        (

            id_avistamiento IS NULL

            AND privado.puede_ver_ficha_animal(
                id_animal
            )

        )

        OR

        (

            id_avistamiento IS NOT NULL

            AND privado.es_personal_autorizado()

            AND EXISTS (

                SELECT 1

                FROM public.avistamientos v

                WHERE v.id_avistamiento =
                    fotografias.id_avistamiento

            )

        )

    )

);

-- Las politicas restrictivas existentes contra eliminados
-- se conservan sin modificaciones.

-- ============================================================
-- 09. RPC: Listado de fichas
-- ============================================================

CREATE OR REPLACE FUNCTION
public.listar_fichas_animales(
    p_solo_propios boolean DEFAULT false
)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_usuario uuid := auth.uid();

    v_resultado jsonb;

BEGIN

    PERFORM privado.exigir_rol_animal(

        v_usuario,

        ARRAY[1, 2, 3]::smallint[]

    );

    SELECT coalesce(

        jsonb_agg(

            privado.ficha_animal_json(a.id_animal)

            ORDER BY
                a.fecha_registro DESC,
                a.id_animal

        ),

        '[]'::jsonb

    )

    INTO v_resultado

    FROM public.animales a

    WHERE privado.puede_ver_ficha_animal(
        a.id_animal
    )

    AND (

        NOT coalesce(p_solo_propios, false)

        OR a.registrado_por = v_usuario

    );

    RETURN v_resultado;

END;

$funcion$;

-- ============================================================
-- 10. RPC: Detalle de ficha
-- ============================================================

CREATE OR REPLACE FUNCTION
public.obtener_ficha_animal(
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

        ARRAY[1, 2, 3]::smallint[]

    );

    IF NOT privado.puede_ver_ficha_animal(
        p_id_animal
    ) THEN

        RAISE EXCEPTION

            'La ficha no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    v_resultado :=

        privado.ficha_animal_json(
            p_id_animal
        );

    IF v_resultado IS NULL THEN

        RAISE EXCEPTION

            'La ficha no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    RETURN v_resultado;

END;

$funcion$;

-- ============================================================
-- 11. RPC: Listado de avistamientos
-- ============================================================

CREATE OR REPLACE FUNCTION
public.listar_avistamientos_recientes(

    p_id_animal uuid DEFAULT NULL,

    p_limite integer DEFAULT 50

)

RETURNS jsonb

LANGUAGE plpgsql

SECURITY DEFINER

SET search_path = ''

AS $funcion$

DECLARE

    v_limite integer :=

        LEAST(

            GREATEST(
                coalesce(p_limite, 50),
                1
            ),

            100

        );

    v_resultado jsonb;

BEGIN

    PERFORM privado.exigir_rol_animal(

        auth.uid(),

        ARRAY[1, 2, 3]::smallint[]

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

        WHERE privado.puede_ver_ficha_animal(
            v.id_animal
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

$funcion$;

-- ============================================================
-- 12. RPC: Detalle de avistamiento
-- ============================================================

CREATE OR REPLACE FUNCTION
public.obtener_avistamiento(
    p_id_avistamiento uuid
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

        ARRAY[1, 2, 3]::smallint[]

    );

    IF NOT privado.puede_ver_avistamiento(
        p_id_avistamiento
    ) THEN

        RAISE EXCEPTION

            'El avistamiento no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    v_resultado :=

        privado.avistamiento_json(
            p_id_avistamiento
        );

    IF v_resultado IS NULL THEN

        RAISE EXCEPTION

            'El avistamiento no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    RETURN v_resultado;

END;

$funcion$;

-- ============================================================
-- 13. Incorporar nuevos campos al JSON de las fichas
-- ============================================================

-- Se conserva el constructor original para mantener
-- todos los campos utilizados actualmente por Flutter.

ALTER FUNCTION privado.ficha_animal_json(uuid)

RENAME TO ficha_animal_json_base_89;

CREATE FUNCTION privado.ficha_animal_json(
    p_id uuid
)

RETURNS jsonb

LANGUAGE sql

STABLE

SECURITY DEFINER

SET search_path = ''

AS $funcion$

    SELECT

        privado.ficha_animal_json_base_89(
            a.id_animal
        )

        ||

        jsonb_build_object(

            'ciclo_revision',

                a.ciclo_revision,

            'version_ficha',

                a.version_ficha,

            'revision_asignada_a',

                CASE

                    WHEN privado.es_personal_autorizado()

                    THEN a.revision_asignada_a

                    ELSE NULL

                END,

            'revision_asignada_en',

                a.revision_asignada_en,

            'revision_iniciada_en',

                a.revision_iniciada_en,

            'revision_actualizada_en',

                a.revision_actualizada_en

        )

    FROM public.animales a

    WHERE a.id_animal = p_id

      AND privado.puede_ver_ficha_animal(
          a.id_animal
      );

$funcion$;

REVOKE ALL

ON FUNCTION privado.ficha_animal_json_base_89(uuid)

FROM PUBLIC, anon, authenticated, service_role;

REVOKE ALL

ON FUNCTION privado.ficha_animal_json(uuid)

FROM PUBLIC, anon, authenticated, service_role;

-- ============================================================
-- 14. RPC: Historial de revision
-- ============================================================

CREATE OR REPLACE FUNCTION
public.obtener_historial_revision_animal(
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

    IF NOT privado.puede_ver_ficha_animal(
        p_id_animal
    ) THEN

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

    ) THEN

        RAISE EXCEPTION

            'No tienes permiso para consultar el historial.'

            USING ERRCODE = '42501';

    END IF;

    SELECT coalesce(

        jsonb_agg(

            jsonb_build_object(

                'id_historial',
                    h.id_historial,

                'id_animal',
                    h.id_animal,

                'ciclo_revision',
                    h.ciclo_revision,

                'estado_anterior',
                    h.estado_anterior,

                'estado_nuevo',
                    h.estado_nuevo,

                'accion',
                    h.accion,

                'realizado_por',

                    CASE

                        WHEN v_rol IN (2, 3)

                        OR h.realizado_por = v_usuario

                        THEN h.realizado_por

                        ELSE NULL

                    END,

                'motivo',
                    h.motivo,

                'detalles',

                    CASE

                        WHEN v_rol IN (2, 3)

                        THEN h.detalles

                        ELSE '{}'::jsonb

                    END,

                'fecha_evento',
                    h.fecha_evento

            )

            ORDER BY

                h.fecha_evento DESC,

                h.id_historial DESC

        ),

        '[]'::jsonb

    )

    INTO v_resultado

    FROM public.historial_revision_animales h

    WHERE h.id_animal = p_id_animal;

    RETURN v_resultado;

END;

$funcion$;

-- ============================================================
-- 15. Permisos de ejecucion RPC
-- ============================================================

REVOKE ALL ON FUNCTION

    public.listar_fichas_animales(boolean),

    public.obtener_ficha_animal(uuid),

    public.listar_avistamientos_recientes(uuid, integer),

    public.obtener_avistamiento(uuid),

    public.obtener_historial_revision_animal(uuid)

FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION

    public.listar_fichas_animales(boolean),

    public.obtener_ficha_animal(uuid),

    public.listar_avistamientos_recientes(uuid, integer),

    public.obtener_avistamiento(uuid),

    public.obtener_historial_revision_animal(uuid)

TO authenticated;

-- ============================================================
-- 16. Documentacion
-- ============================================================

COMMENT ON FUNCTION
privado.puede_ver_ficha_animal(uuid)

IS

'Regla central de visibilidad de fichas no eliminadas.';

COMMENT ON FUNCTION
privado.puede_ver_avistamiento(uuid)

IS

'Determina la visibilidad de un avistamiento mediante su ficha.';

COMMENT ON FUNCTION
public.obtener_historial_revision_animal(uuid)

IS

'Consulta controlada del historial por registrante o personal competente.';

COMMIT;

-- ============================================================
-- FIN SQL 89
-- ============================================================