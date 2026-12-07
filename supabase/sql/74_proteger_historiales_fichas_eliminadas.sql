-- =====================================================
-- PATITAS ESPOCH
-- 74_proteger_historiales_fichas_eliminadas.sql
--
-- Proteccion de historiales, interoperabilidad,
-- consultas internas y reintentos de registro.
--
-- Requiere los scripts 66 al 73.
-- =====================================================

BEGIN;

-- =====================================================
-- PARTE A: PROTECCION DE HISTORIALES
-- =====================================================

-- 1. Verificar que las tablas tengan RLS habilitado.

DO $validacion$
DECLARE
    v_tabla text;
BEGIN
    FOREACH v_tabla IN ARRAY ARRAY[
        'historial_estados_incidencias',
        'historial_reevaluaciones_comportamiento',
        'reevaluaciones_comportamiento',
        'sincronizaciones_incidencias',
        'registros_interoperabilidad'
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
                'La tabla % debe tener RLS habilitado.',
                v_tabla;
        END IF;
    END LOOP;
END;
$validacion$;


-- =====================================================
-- 2. Comprobar referencias de reevaluaciones
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.referencia_reevaluacion_no_eliminada(
        p_id_reevaluacion uuid
    )
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$

    SELECT
        p_id_reevaluacion IS NULL

        OR EXISTS (
            SELECT 1
            FROM public.reevaluaciones_comportamiento r

            WHERE r.id_reevaluacion = p_id_reevaluacion

              AND privado.referencia_animal_no_eliminada(
                  r.id_animal
              )

              AND privado.notificacion_referencia_vigente(
                  r.id_incidencia,
                  NULL::uuid
              )
        );

$function$;

ALTER FUNCTION
    privado.referencia_reevaluacion_no_eliminada(uuid)
OWNER TO postgres;

REVOKE ALL
ON FUNCTION
    privado.referencia_reevaluacion_no_eliminada(uuid)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE
ON FUNCTION
    privado.referencia_reevaluacion_no_eliminada(uuid)
TO authenticated;


-- =====================================================
-- 3. Proteger historial de estados de incidencias
-- =====================================================

DROP POLICY IF EXISTS
    excluir_historial_incidencias_animales_eliminados
ON public.historial_estados_incidencias;

CREATE POLICY
    excluir_historial_incidencias_animales_eliminados
ON public.historial_estados_incidencias
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.notificacion_referencia_vigente(
        id_incidencia,
        NULL::uuid
    )
);


-- =====================================================
-- 4. Proteger referencias indirectas de reevaluaciones
-- =====================================================

DROP POLICY IF EXISTS
    excluir_reevaluaciones_incidencias_eliminadas
ON public.reevaluaciones_comportamiento;

CREATE POLICY
    excluir_reevaluaciones_incidencias_eliminadas
ON public.reevaluaciones_comportamiento
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.notificacion_referencia_vigente(
        id_incidencia,
        NULL::uuid
    )
);


-- =====================================================
-- 5. Proteger historial de reevaluaciones
-- =====================================================

DROP POLICY IF EXISTS
    excluir_historial_reevaluaciones_animales_eliminados
ON public.historial_reevaluaciones_comportamiento;

CREATE POLICY
    excluir_historial_reevaluaciones_animales_eliminados
ON public.historial_reevaluaciones_comportamiento
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.referencia_animal_no_eliminada(
        id_animal
    )

    AND privado.referencia_reevaluacion_no_eliminada(
        id_reevaluacion
    )
);


-- =====================================================
-- 6. Proteger consultas de sincronizaciones
--
-- Conserva los registros de Firebase y Telegram.
-- No bloquea la auditoria realizada por el servidor.
-- =====================================================

DROP POLICY IF EXISTS
    excluir_sincronizaciones_animales_eliminados
ON public.sincronizaciones_incidencias;

CREATE POLICY
    excluir_sincronizaciones_animales_eliminados
ON public.sincronizaciones_incidencias
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.notificacion_referencia_vigente(
        id_incidencia,
        NULL::uuid
    )
);


-- =====================================================
-- 7. Comprobar referencias de interoperabilidad
--
-- Solo se filtran entidades animales conocidas.
-- Se conservan otras clases de registros.
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.interoperabilidad_referencia_vigente(
        p_entidad text,
        p_id_entidad uuid
    )
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$

    SELECT CASE

        WHEN p_id_entidad IS NULL THEN
            true

        WHEN lower(btrim(p_entidad)) = 'animales' THEN
            privado.referencia_animal_no_eliminada(
                p_id_entidad
            )

        WHEN lower(btrim(p_entidad)) = 'avistamientos' THEN
            privado.referencia_avistamiento_no_eliminada(
                p_id_entidad
            )

        WHEN lower(btrim(p_entidad)) = 'incidencias' THEN
            privado.notificacion_referencia_vigente(
                p_id_entidad,
                NULL::uuid
            )

        WHEN lower(btrim(p_entidad)) =
             'reevaluaciones_comportamiento' THEN

            privado.referencia_reevaluacion_no_eliminada(
                p_id_entidad
            )

        ELSE
            true

    END;

$function$;

ALTER FUNCTION
    privado.interoperabilidad_referencia_vigente(text, uuid)
OWNER TO postgres;

REVOKE ALL
ON FUNCTION
    privado.interoperabilidad_referencia_vigente(text, uuid)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE
ON FUNCTION
    privado.interoperabilidad_referencia_vigente(text, uuid)
TO authenticated;


DROP POLICY IF EXISTS
    excluir_interoperabilidad_animales_eliminados
ON public.registros_interoperabilidad;

CREATE POLICY
    excluir_interoperabilidad_animales_eliminados
ON public.registros_interoperabilidad
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.interoperabilidad_referencia_vigente(
        entidad_afectada,
        id_entidad
    )
);


-- =====================================================
-- PARTE B: PROTEGER FUNCIONES INTERNAS Y REINTENTOS
--
-- Se conserva el codigo existente.
-- Solo se incorporan las validaciones necesarias.
--
-- La comparacion admite diferencias de espacios,
-- tabulaciones y saltos de linea.
-- =====================================================

DO $patch$

DECLARE
    r record;
    v_oid regprocedure;
    v_definicion text;
    v_patron text;
    v_coincidencias integer;

BEGIN

    FOR r IN

        SELECT *
        FROM (
            VALUES

            -- =========================================
            -- B1. Ocultar avistamientos eliminados
            -- =========================================

            (
                1,

                'privado.avistamiento_json(uuid)',

$old$WHERE v.id_avistamiento = p_id_avistamiento;$old$,

$new$WHERE v.id_avistamiento = p_id_avistamiento
    AND a.eliminado IS FALSE;$new$
            ),

            -- Proteger tambien las fotografias devueltas.

            (
                2,

                'privado.avistamiento_json(uuid)',

$old$WHERE f.id_avistamiento = v.id_avistamiento
      ORDER BY$old$,

$new$WHERE f.id_avistamiento = v.id_avistamiento
        AND privado.referencia_animal_no_eliminada(
            f.id_animal
        )
      ORDER BY$new$
            ),

            -- =========================================
            -- B2. Proteger JSON de incidencias
            -- =========================================

            (
                3,

                'privado.incidencia_json(uuid)',

$old$WHERE i.id_incidencia = p_id_incidencia;$old$,

$new$WHERE i.id_incidencia = p_id_incidencia
      AND privado.notificacion_referencia_vigente(
          i.id_incidencia,
          i.id_avistamiento
      );$new$
            ),

            -- =========================================
            -- B3. Proteger reintento de registro animal
            -- =========================================

            (
                4,

                'public.registrar_animal_con_foto(uuid,uuid,text,text,text,text,text,text,text)',

$old$RETURN p_id_animal;
  END IF;$old$,

$new$PERFORM privado.proteger_animal_escritura(
      p_id_animal,
      false
    );

    RETURN p_id_animal;
  END IF;$new$
            ),

            -- =========================================
            -- B4. Bloquear reporte durante reintento
            -- =========================================

            (
                5,

                'public.preparar_avistamiento(uuid,uuid,uuid,double precision,double precision,numeric,timestamp with time zone,text)',

$old$SELECT * INTO v_anterior FROM public.avistamientos WHERE id_avistamiento = p_id_avistamiento;$old$,

$new$SELECT * INTO v_anterior
  FROM public.avistamientos
  WHERE id_avistamiento = p_id_avistamiento
  FOR SHARE;$new$
            ),

            -- =========================================
            -- B5. Proteger reintento de avistamiento
            -- =========================================

            (
                6,

                'public.preparar_avistamiento(uuid,uuid,uuid,double precision,double precision,numeric,timestamp with time zone,text)',

$old$RETURN p_id_avistamiento;
  END IF;$old$,

$new$PERFORM privado.proteger_avistamiento_escritura(
      p_id_avistamiento
    );

    RETURN p_id_avistamiento;
  END IF;$new$
            ),

            -- =========================================
            -- B6. Bloquear incidencia durante reintento
            -- =========================================

            (
                7,

                'public.registrar_incidencia(uuid,uuid,text,text,double precision,double precision,uuid)',

$old$WHERE id_incidencia = p_id_incidencia;

  IF FOUND THEN$old$,

$new$WHERE id_incidencia = p_id_incidencia
  FOR SHARE;

  IF FOUND THEN$new$
            ),

            -- =========================================
            -- B7. Proteger reintento de incidencia
            -- =========================================

            (
                8,

                'public.registrar_incidencia(uuid,uuid,text,text,double precision,double precision,uuid)',

$old$RETURN privado.incidencia_json(p_id_incidencia);
  END IF;$old$,

$new$PERFORM privado.proteger_incidencia_escritura(
      p_id_incidencia
    );

    RETURN privado.incidencia_json(p_id_incidencia);
  END IF;$new$
            ),

            -- =========================================
            -- B8. Proteger confirmacion fotografica
            -- =========================================

            (
                9,

                'public.confirmar_identificacion_fotografica(uuid,uuid)',

$old$IF NOT FOUND THEN RAISE insufficient_privilege; END IF;$old$,

$new$IF NOT FOUND THEN RAISE insufficient_privilege; END IF;

  PERFORM privado.proteger_avistamiento_escritura(
      p_id_avistamiento
  );$new$
            ),

            -- Verificar candidato antes del retorno
            -- idempotente de una confirmacion anterior.

            (
                10,

                'public.confirmar_identificacion_fotografica(uuid,uuid)',

$old$IF v_c.estado='confirmada' THEN RETURN privado.avistamiento_json(p_id_avistamiento); END IF;$old$,

$new$PERFORM privado.proteger_animal_escritura(
      v_c.id_animal_candidato,
      false
  );

  IF v_c.estado='confirmada' THEN RETURN privado.avistamiento_json(p_id_avistamiento); END IF;$new$
            ),

            -- No modificar candidatos ya eliminados
            -- al actualizar las coincidencias restantes.

            (
                11,

                'public.confirmar_identificacion_fotografica(uuid,uuid)',

$old$WHERE id_avistamiento=p_id_avistamiento AND fecha_analisis=v_fecha;$old$,

$new$WHERE id_avistamiento=p_id_avistamiento
      AND fecha_analisis=v_fecha
      AND privado.referencia_animal_no_eliminada(
          id_animal_candidato
      );$new$
            ),

            -- =========================================
            -- B9. Proteger descarte fotografico
            -- =========================================

            (
                12,

                'public.descartar_identificacion_fotografica(uuid)',

$old$IF NOT FOUND THEN RAISE insufficient_privilege; END IF;$old$,

$new$IF NOT FOUND THEN RAISE insufficient_privilege; END IF;

  PERFORM privado.proteger_avistamiento_escritura(
      p_id_avistamiento
  );$new$
            ),

            (
                13,

                'public.descartar_identificacion_fotografica(uuid)',

$old$WHERE id_avistamiento=p_id_avistamiento AND fecha_analisis=v_fecha AND estado='sugerida';$old$,

$new$WHERE id_avistamiento=p_id_avistamiento
      AND fecha_analisis=v_fecha
      AND estado='sugerida'
      AND privado.referencia_animal_no_eliminada(
          id_animal_candidato
      );$new$
            ),

            -- =========================================
            -- B10. Proteger inicio de analisis Gemini
            -- =========================================

            (
                14,

                'public.iniciar_identificacion_fotografica(uuid,uuid)',

$old$IF NOT FOUND OR v_reporte.id_usuario IS DISTINCT FROM p_id_usuario THEN RAISE insufficient_privilege; END IF;$old$,

$new$IF NOT FOUND OR v_reporte.id_usuario IS DISTINCT FROM p_id_usuario THEN RAISE insufficient_privilege; END IF;

  PERFORM privado.proteger_avistamiento_escritura(
      p_id_avistamiento
  );$new$
            ),

            -- =========================================
            -- B11. Proteger finalizacion exitosa Gemini
            --
            -- Se conserva la posibilidad de registrar
            -- errores de analisis anteriores.
            -- =========================================

            (
                15,

                'public.finalizar_identificacion_fotografica(uuid,uuid,jsonb,text)',

$old$IF jsonb_typeof(p_coincidencias) IS DISTINCT FROM 'array'$old$,

$new$PERFORM privado.proteger_avistamiento_escritura(
      v_log.id_entidad
  );

  IF jsonb_typeof(p_coincidencias) IS DISTINCT FROM 'array'$new$
            )

        ) AS cambios(
            orden,
            firma,
            anterior,
            nuevo
        )

        ORDER BY orden

    LOOP

        v_oid := to_regprocedure(r.firma);

        IF v_oid IS NULL THEN
            RAISE EXCEPTION
                'Funcion requerida no encontrada: %',
                r.firma;
        END IF;

        v_definicion := replace(
            pg_get_functiondef(v_oid),
            chr(13),
            ''
        );

        -- Detectar protecciones instaladas previamente.

        IF strpos(
            regexp_replace(
                v_definicion,
                '[[:space:]]+',
                ' ',
                'g'
            ),
            regexp_replace(
                r.nuevo,
                '[[:space:]]+',
                ' ',
                'g'
            )
        ) > 0 THEN

            RAISE NOTICE
                'Proteccion ya aplicada: % - %',
                r.orden,
                r.firma;

            CONTINUE;

        END IF;

        -- Escapar caracteres especiales de los
        -- fragmentos utilizados en este script.

        v_patron := replace(
            replace(
                replace(
                    replace(
                        r.anterior,
                        '.',
                        '[.]'
                    ),
                    '(',
                    '[(]'
                ),
                ')',
                '[)]'
            ),
            '*',
            '[*]'
        );

        -- Admitir diferencias de formato.

        v_patron := regexp_replace(
            v_patron,
            '[[:space:]]+',
            '[[:space:]]+',
            'g'
        );

        SELECT count(*)::integer

        INTO v_coincidencias

        FROM regexp_matches(
            v_definicion,
            v_patron,
            'g'
        );

        IF v_coincidencias <> 1 THEN

            RAISE EXCEPTION
                'Definicion inesperada. Cambio %, funcion %, coincidencias %',
                r.orden,
                r.firma,
                v_coincidencias;

        END IF;

        v_definicion := regexp_replace(
            v_definicion,
            v_patron,
            r.nuevo
        );

        EXECUTE v_definicion;

        RAISE NOTICE
            'Proteccion aplicada: % - %',
            r.orden,
            r.firma;

    END LOOP;

END;

$patch$;


-- =====================================================
-- PARTE C: MANTENER DESHABILITADA LA ELIMINACION
-- =====================================================

REVOKE ALL
ON FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)
FROM PUBLIC, anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;