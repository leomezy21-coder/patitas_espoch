BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- ============================================================
-- 98. Identificacion de responsables del historial animal
-- ============================================================

CREATE OR REPLACE FUNCTION public.obtener_responsables_historial_animal(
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

    -- 01. Comprobar identidad y rol activo.

    PERFORM privado.exigir_rol_animal(
        auth.uid(),
        ARRAY[2, 3]::smallint[]
    );

    -- 02. Comprobar acceso a la ficha.

    IF NOT privado.puede_ver_ficha_animal(
        p_id_animal
    ) THEN

        RAISE EXCEPTION
            'El historial de responsables no esta disponible.'
            USING ERRCODE = '42501';

    END IF;

    -- 03. Obtener solamente usuarios relacionados
    -- con el historial del animal.

    WITH responsables AS (

        SELECT a.revision_asignada_a AS id_usuario

        FROM public.animales a

        WHERE a.id_animal = p_id_animal

        UNION

        SELECT h.realizado_por

        FROM public.historial_revision_animales h

        WHERE h.id_animal = p_id_animal

        UNION

        SELECT h.realizado_por

        FROM public.historial_edicion_animales h

        WHERE h.id_animal = p_id_animal

        UNION

        SELECT f.subida_por

        FROM public.fotografias f

        WHERE f.id_animal = p_id_animal

          AND f.id_avistamiento IS NULL

        UNION

        SELECT v.realizado_por

        FROM public.verificaciones_fisicas_animales v

        WHERE v.id_animal = p_id_animal

        UNION

        SELECT r.realizado_por

        FROM public.recomendaciones_revision_animales r

        WHERE r.id_animal = p_id_animal

        UNION

        SELECT d.realizado_por

        FROM public.decisiones_revision_animales d

        WHERE d.id_animal = p_id_animal

        UNION

        SELECT r.realizado_por

        FROM public.reaperturas_revision_animales r

        WHERE r.id_animal = p_id_animal

    )

    SELECT coalesce(

        jsonb_object_agg(

            r.id_usuario::text,

            coalesce(

                nullif(
                    btrim(p.nombre_completo),
                    ''
                ),

                'Usuario sin nombre registrado'

            )

        ),

        '{}'::jsonb

    )

    INTO v_resultado

    FROM responsables r

    INNER JOIN public.perfiles_usuario p

        ON p.id_usuario = r.id_usuario

    WHERE r.id_usuario IS NOT NULL;

    RETURN v_resultado;

END;

$funcion$;

-- ============================================================
-- 04. Permisos de ejecucion
-- ============================================================

REVOKE ALL

ON FUNCTION public.obtener_responsables_historial_animal(uuid)

FROM PUBLIC, anon, authenticated, service_role;


GRANT EXECUTE

ON FUNCTION public.obtener_responsables_historial_animal(uuid)

TO authenticated;


-- ============================================================
-- 05. Verificacion de permisos
-- ============================================================

DO $verificacion$

BEGIN

    IF has_function_privilege(

        'anon',

        'public.obtener_responsables_historial_animal(uuid)',

        'EXECUTE'

    ) THEN

        RAISE EXCEPTION
            'ERROR: anon tiene acceso al historial de responsables.';

    END IF;


    IF NOT has_function_privilege(

        'authenticated',

        'public.obtener_responsables_historial_animal(uuid)',

        'EXECUTE'

    ) THEN

        RAISE EXCEPTION
            'ERROR: authenticated no tiene permiso de ejecucion.';

    END IF;


    IF has_function_privilege(

        'service_role',

        'public.obtener_responsables_historial_animal(uuid)',

        'EXECUTE'

    ) THEN

        RAISE EXCEPTION
            'ERROR: service_role tiene acceso innecesario.';

    END IF;


    RAISE NOTICE
        'RPC de responsables creada correctamente.';

    RAISE NOTICE
        'Permisos de ejecucion verificados.';

END;

$verificacion$;

COMMIT;