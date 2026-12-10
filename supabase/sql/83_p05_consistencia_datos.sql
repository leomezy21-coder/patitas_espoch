-- P05: Consistencia de datos en vacunación (horario America/Guayaquil,
-- independencia entre observación sanitaria general y observación de dosis,
-- y prevención de duplicados/reintentos sin alterar datos históricos).
BEGIN;

CREATE OR REPLACE FUNCTION public.validar_vacunacion_animal(
  p_id_animal uuid,
  p_estado text,
  p_observaciones text DEFAULT '',
  p_id_vacunacion uuid DEFAULT NULL,
  p_nombre_vacuna text DEFAULT NULL,
  p_fecha date DEFAULT NULL,
  p_proxima_dosis date DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_id_vacuna smallint;
  v_nombre_vacuna text;
  v_obs_limpia text;
  v_obs_general_actual text;
  v_hoy_ecuador date;
  v_obs_existente text;
  v_encontrada boolean := false;
BEGIN
  -- Exclusivo para personal_autorizado (rol 2 activo)
  PERFORM privado.exigir_rol_animal(auth.uid(), ARRAY[2]::smallint[]);

  v_obs_limpia := nullif(btrim(coalesce(p_observaciones, '')), '');

  IF p_estado IS NULL
     OR p_estado NOT IN ('pendiente', 'favorable', 'desfavorable')
     OR length(coalesce(p_observaciones, '')) > 2000 THEN
    RAISE EXCEPTION 'Revisa la evaluacion de vacunacion.'
      USING ERRCODE = '22023';
  END IF;

  SELECT observacion_vacunacion
    INTO v_obs_general_actual
    FROM public.animales
   WHERE id_animal = p_id_animal
     FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado.'
      USING ERRCODE = '22023';
  END IF;

  -- En evaluación desfavorable:
  -- - Sin id_vacunacion: exige observación general en p_observaciones.
  -- - Editando una dosis: exige que el animal ya tenga observación sanitaria general.
  IF p_estado = 'desfavorable' THEN
    IF p_id_vacunacion IS NULL AND v_obs_limpia IS NULL THEN
      RAISE EXCEPTION 'Revisa la evaluacion de vacunacion.'
        USING ERRCODE = '22023';
    END IF;
    IF p_id_vacunacion IS NOT NULL
       AND nullif(btrim(coalesce(v_obs_general_actual, '')), '') IS NULL THEN
      RAISE EXCEPTION 'Registra primero una observacion sanitaria general antes de marcar como desfavorable.'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  IF nullif(btrim(p_nombre_vacuna), '') IS NOT NULL
     OR p_id_vacunacion IS NOT NULL
     OR p_fecha IS NOT NULL
     OR p_proxima_dosis IS NOT NULL THEN

    v_nombre_vacuna := regexp_replace(btrim(coalesce(p_nombre_vacuna, '')), '\s+', ' ', 'g');

    IF length(v_nombre_vacuna) NOT BETWEEN 1 AND 120 THEN
      RAISE EXCEPTION 'Indica el nombre de la vacuna.'
        USING ERRCODE = '22023';
    END IF;

    IF p_fecha IS NULL AND p_proxima_dosis IS NULL THEN
      RAISE EXCEPTION 'Indica la fecha de aplicacion o la fecha programada de la vacuna.'
        USING ERRCODE = '22023';
    END IF;

    -- Fecha de referencia en horario oficial de Ecuador (UTC-5).
    v_hoy_ecuador := (now() AT TIME ZONE 'America/Guayaquil')::date;

    -- Modalidad A: Vacuna aplicada (p_fecha NOT NULL)
    IF p_fecha IS NOT NULL THEN
      IF p_fecha > v_hoy_ecuador THEN
        RAISE EXCEPTION 'Indica una fecha de aplicacion valida, sin usar fechas futuras.'
          USING ERRCODE = '22023';
      END IF;

      IF p_proxima_dosis IS NOT NULL AND p_proxima_dosis <= p_fecha THEN
        RAISE EXCEPTION 'La fecha de la proxima dosis debe ser posterior a la fecha de aplicacion.'
          USING ERRCODE = '22023';
      END IF;
    ELSE
      -- Modalidad B: Programar vacuna (p_fecha IS NULL y p_proxima_dosis NOT NULL)
      IF p_proxima_dosis <= v_hoy_ecuador THEN
        RAISE EXCEPTION 'La fecha para programar una vacuna debe ser futura.'
          USING ERRCODE = '22023';
      END IF;
    END IF;

    -- Prevención segura ante concurrencia de duplicados en catálogo vacunas.
    PERFORM pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('vacunas:' || lower(v_nombre_vacuna), 0)
    );

    SELECT id_vacuna
      INTO v_id_vacuna
      FROM public.vacunas
     WHERE lower(btrim(nombre)) = lower(v_nombre_vacuna)
     ORDER BY id_vacuna ASC
     LIMIT 1;

    IF v_id_vacuna IS NULL THEN
      INSERT INTO public.vacunas(nombre)
      VALUES (v_nombre_vacuna)
      ON CONFLICT (nombre) DO NOTHING;

      SELECT id_vacuna
        INTO v_id_vacuna
        FROM public.vacunas
       WHERE lower(btrim(nombre)) = lower(v_nombre_vacuna)
       ORDER BY id_vacuna ASC
       LIMIT 1;
    END IF;

    IF p_id_vacunacion IS NULL THEN
      -- Distinguir reintentos idempotentes de dosis legítimas (mismo animal, vacuna y fechas).
      SELECT true, coalesce(observaciones, '')
        INTO v_encontrada, v_obs_existente
        FROM public.vacunaciones
       WHERE id_animal = p_id_animal
         AND id_vacuna = v_id_vacuna
         AND fecha_aplicacion IS NOT DISTINCT FROM p_fecha
         AND proxima_dosis IS NOT DISTINCT FROM p_proxima_dosis
       ORDER BY fecha_registro DESC
       LIMIT 1;

      IF v_encontrada THEN
        IF v_obs_existente IS DISTINCT FROM coalesce(v_obs_limpia, '') THEN
          RAISE EXCEPTION 'Ya existe una dosis registrada para esta vacuna en la fecha indicada.'
            USING ERRCODE = '22023';
        END IF;
        -- Reintento idéntico: no inserta una segunda fila.
      ELSE
        INSERT INTO public.vacunaciones(
          id_animal,
          id_vacuna,
          fecha_aplicacion,
          proxima_dosis,
          observaciones,
          registrado_por
        ) VALUES (
          p_id_animal,
          v_id_vacuna,
          p_fecha,
          p_proxima_dosis,
          v_obs_limpia,
          auth.uid()
        );
      END IF;
    ELSE
      IF EXISTS (
        SELECT 1
        FROM public.vacunaciones
        WHERE id_animal = p_id_animal
          AND id_vacuna = v_id_vacuna
          AND id_vacunacion <> p_id_vacunacion
          AND fecha_aplicacion IS NOT DISTINCT FROM p_fecha
          AND proxima_dosis IS NOT DISTINCT FROM p_proxima_dosis
      ) THEN
        RAISE EXCEPTION 'Ya existe otra dosis con la misma vacuna y fechas.'
          USING ERRCODE = '22023';
      END IF;

      UPDATE public.vacunaciones
         SET id_vacuna = v_id_vacuna,
             fecha_aplicacion = p_fecha,
             proxima_dosis = p_proxima_dosis,
             observaciones = v_obs_limpia,
             actualizado_por = auth.uid(),
             fecha_actualizacion = now()
       WHERE id_vacunacion = p_id_vacunacion
         AND id_animal = p_id_animal;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'La vacunacion no pertenece a esta ficha.'
          USING ERRCODE = '22023';
      END IF;
    END IF;
  END IF;

  -- Solo las vacunas realmente aplicadas (fecha_aplicacion IS NOT NULL) permiten validar como favorable.
  IF p_estado = 'favorable'
     AND NOT EXISTS (
       SELECT 1
       FROM public.vacunaciones
       WHERE id_animal = p_id_animal
         AND fecha_aplicacion IS NOT NULL
     ) THEN
    RAISE EXCEPTION 'Registra o verifica al menos una vacuna aplicada antes de validar.'
      USING ERRCODE = '22023';
  END IF;

  -- Al editar una dosis existente (p_id_vacunacion NOT NULL), se conserva la observación
  -- sanitaria general del animal sin sobrescribirla.
  UPDATE public.animales
     SET estado_vacunacion = p_estado,
         vacunacion_validada_por = CASE WHEN p_estado = 'pendiente' THEN NULL ELSE auth.uid() END,
         fecha_validacion_vacunacion = CASE WHEN p_estado = 'pendiente' THEN NULL ELSE now() END,
         observacion_vacunacion = CASE
           WHEN p_id_vacunacion IS NOT NULL THEN observacion_vacunacion
           ELSE v_obs_limpia
         END
   WHERE id_animal = p_id_animal;
END $$;

ALTER FUNCTION public.validar_vacunacion_animal(uuid, text, text, uuid, text, date, date) OWNER TO postgres;

REVOKE ALL ON FUNCTION
  public.validar_vacunacion_animal(uuid, text, text, uuid, text, date, date)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
  public.validar_vacunacion_animal(uuid, text, text, uuid, text, date, date)
TO authenticated;

DO $$
BEGIN
  IF (
    SELECT count(*)
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname = 'validar_vacunacion_animal'
  ) <> 1 THEN
    RAISE EXCEPTION 'Existe mas de una sobrecarga de public.validar_vacunacion_animal; riesgo de ambiguedad en PostgREST.';
  END IF;

  IF NOT has_function_privilege('authenticated', 'public.validar_vacunacion_animal(uuid,text,text,uuid,text,date,date)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.validar_vacunacion_animal(uuid,text,text,uuid,text,date,date)', 'EXECUTE')
     OR has_function_privilege('service_role', 'public.validar_vacunacion_animal(uuid,text,text,uuid,text,date,date)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Permisos incorrectos detectados en 83_p05_consistencia_datos.sql.';
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';

COMMIT;
