-- PATITAS ESPOCH: archivar ficha de animal (R04).
-- Ejecutar como postgres en SQL Editor DESPUES de 02_registro_revision_animales.sql,
-- 04_registro_consulta_avistamientos.sql y 18_incidencias_rf15_rf16.sql.
--
-- Incluye:
--   1. Tabla de auditoria public.bitacora_archivo_animales protegida contra escritura directa.
--   2. RPC public.archivar_ficha_animal(uuid) exclusiva para administrador activo (rol 3),
--      idempotente en auditoria si la ficha ya estaba archivada.
--   3. Bloqueo en servidor de nuevos avistamientos e incidencias sobre fichas archivadas,
--      conservando los reintentos idempotentes de reportes ya guardados y las consultas historicas.
BEGIN;

CREATE TABLE IF NOT EXISTS public.bitacora_archivo_animales (
  id_registro bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  id_animal uuid NOT NULL REFERENCES public.animales(id_animal),
  archivado_por uuid NOT NULL REFERENCES public.perfiles_usuario(id_usuario),
  fecha_archivo timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_bitacora_archivo_animales_animal_fecha
  ON public.bitacora_archivo_animales (id_animal, fecha_archivo DESC);

ALTER TABLE public.bitacora_archivo_animales ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.bitacora_archivo_animales FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.bitacora_archivo_animales TO authenticated;

DROP POLICY IF EXISTS consultar_bitacora_archivo_animales_admin
  ON public.bitacora_archivo_animales;

CREATE POLICY consultar_bitacora_archivo_animales_admin
  ON public.bitacora_archivo_animales
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.perfiles_usuario p
      WHERE p.id_usuario = auth.uid()
        AND p.id_rol = 3::smallint
        AND p.activo IS TRUE
    )
  );

-- Archiva una ficha de animal (activo = false) solo para un administrador activo.
-- Reutiliza privado.exigir_rol_animal y evita duplicar auditoria si ya estaba archivada.
CREATE OR REPLACE FUNCTION public.archivar_ficha_animal(p_id_animal uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_usuario uuid := auth.uid();
  v_activo boolean;
BEGIN
  PERFORM privado.exigir_rol_animal(v_usuario, ARRAY[3]::smallint[]);

  IF p_id_animal IS NULL THEN
    RAISE EXCEPTION 'Selecciona una ficha valida.' USING ERRCODE = '22023';
  END IF;

  SELECT a.activo
    INTO v_activo
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
    FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado.' USING ERRCODE = '22023';
  END IF;

  IF v_activo IS TRUE THEN
    UPDATE public.animales
      SET activo = false
      WHERE id_animal = p_id_animal;

    INSERT INTO public.bitacora_archivo_animales (
      id_animal,
      archivado_por,
      fecha_archivo
    ) VALUES (
      p_id_animal,
      v_usuario,
      now()
    );
  END IF;

  RETURN privado.ficha_animal_json(p_id_animal);
END;
$$;

-- Impide crear nuevos avistamientos sobre fichas archivadas, manteniendo reintentos
-- idempotentes de avistamientos ya guardados previamente.
CREATE OR REPLACE FUNCTION public.preparar_avistamiento(
  p_usuario uuid,
  p_id_avistamiento uuid,
  p_id_animal uuid,
  p_latitud double precision,
  p_longitud double precision,
  p_precision_gps_m numeric,
  p_fecha_avistamiento timestamptz,
  p_observaciones text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_rol smallint;
  v_anterior public.avistamientos%ROWTYPE;
BEGIN
  v_rol := privado.exigir_rol_animal(p_usuario, ARRAY[1,2,3]::smallint[]);
  IF p_id_avistamiento IS NULL OR p_id_animal IS NULL
     OR p_latitud IS NULL OR p_latitud::text IN ('NaN', 'Infinity', '-Infinity')
     OR p_latitud NOT BETWEEN -90.0 AND 90.0
     OR p_longitud IS NULL OR p_longitud::text IN ('NaN', 'Infinity', '-Infinity')
     OR p_longitud NOT BETWEEN -180.0 AND 180.0
     OR (p_precision_gps_m IS NOT NULL AND (p_precision_gps_m::text IN ('NaN', 'Infinity', '-Infinity') OR p_precision_gps_m < 0 OR p_precision_gps_m > 100000))
     OR p_fecha_avistamiento IS NULL OR NOT pg_catalog.isfinite(p_fecha_avistamiento)
     OR p_fecha_avistamiento > now() + interval '5 minutes'
     OR length(coalesce(p_observaciones, '')) > 2000
  THEN
    RAISE EXCEPTION 'Revisa los datos del avistamiento.' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_id_avistamiento::text, 0));
  SELECT * INTO v_anterior FROM public.avistamientos WHERE id_avistamiento = p_id_avistamiento;
  IF FOUND THEN
    IF v_anterior.id_usuario IS DISTINCT FROM p_usuario THEN
      RAISE EXCEPTION 'Identificador ajeno.' USING ERRCODE = '42501';
    END IF;
    IF v_anterior.id_animal IS DISTINCT FROM p_id_animal
       OR privado.latitud_avistamiento(p_id_avistamiento) IS DISTINCT FROM p_latitud
       OR privado.longitud_avistamiento(p_id_avistamiento) IS DISTINCT FROM p_longitud
       OR v_anterior.precision_gps_m IS DISTINCT FROM p_precision_gps_m
       OR v_anterior.fecha_avistamiento IS DISTINCT FROM p_fecha_avistamiento
       OR coalesce(v_anterior.observaciones, '') IS DISTINCT FROM btrim(coalesce(p_observaciones, '')) THEN
      RAISE EXCEPTION 'Identificador asociado a otros datos.' USING ERRCODE = '22023';
    END IF;
    RETURN p_id_avistamiento;
  END IF;

  -- Nuevos avistamientos requieren una ficha activa (bloqueo FOR SHARE contra archivo concurrente).
  PERFORM 1
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
      AND a.activo IS TRUE
    FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No se puede registrar un avistamiento sobre una ficha archivada o no disponible.'
      USING ERRCODE = '22023';
  END IF;

  PERFORM privado.insertar_fila_avistamiento(p_id_avistamiento, p_id_animal, p_usuario,
    p_longitud, p_latitud, p_precision_gps_m, p_observaciones, p_fecha_avistamiento);
  RETURN p_id_avistamiento;
END;
$$;

-- Impide crear nuevas incidencias sobre fichas archivadas, manteniendo reintentos
-- idempotentes de incidencias ya guardadas previamente.
CREATE OR REPLACE FUNCTION public.registrar_incidencia(
  p_id_incidencia uuid,
  p_id_animal uuid,
  p_tipo text,
  p_descripcion text,
  p_latitud double precision DEFAULT NULL,
  p_longitud double precision DEFAULT NULL,
  p_id_avistamiento uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_usuario uuid := auth.uid();
  v_rol smallint;
  v_tipo text := lower(btrim(coalesce(p_tipo, '')));
  v_descripcion text := btrim(coalesce(p_descripcion, ''));
  v_ubicacion extensions.geometry := NULL;
  v_id_zona uuid := NULL;
  v_ahora timestamptz := clock_timestamp();
  v_existente public.incidencias%ROWTYPE;
  v_lat_existente double precision;
  v_lon_existente double precision;
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Debes iniciar sesion para reportar una incidencia.'
      USING ERRCODE = '42501';
  END IF;

  -- Comprueba cuenta activa y rol oficial (1, 2 o 3) con bloqueo FOR SHARE.
  v_rol := privado.exigir_rol_animal(v_usuario, ARRAY[1, 2, 3]::smallint[]);

  IF p_id_incidencia IS NULL OR p_id_animal IS NULL THEN
    RAISE EXCEPTION 'Selecciona el animal relacionado con la incidencia.'
      USING ERRCODE = '22023';
  END IF;

  IF v_tipo NOT IN ('herido', 'desorientado', 'fuera_zona', 'atencion', 'comportamiento') THEN
    RAISE EXCEPTION 'Selecciona un tipo de incidencia valido.'
      USING ERRCODE = '22023';
  END IF;

  IF char_length(v_descripcion) NOT BETWEEN 5 AND 2000 THEN
    RAISE EXCEPTION 'Describe la incidencia usando entre 5 y 2000 caracteres.'
      USING ERRCODE = '22023';
  END IF;

  IF (p_latitud IS NULL) <> (p_longitud IS NULL) THEN
    RAISE EXCEPTION 'Las coordenadas de ubicacion estan incompletas.'
      USING ERRCODE = '22023';
  END IF;

  IF p_latitud IS NOT NULL AND p_longitud IS NOT NULL THEN
    IF p_latitud::text IN ('NaN', 'Infinity', '-Infinity')
       OR p_longitud::text IN ('NaN', 'Infinity', '-Infinity')
       OR p_latitud NOT BETWEEN -90.0 AND 90.0
       OR p_longitud NOT BETWEEN -180.0 AND 180.0
       OR (p_latitud = 0.0 AND p_longitud = 0.0) THEN
      RAISE EXCEPTION 'Las coordenadas de la incidencia no son validas.'
        USING ERRCODE = '22023';
    END IF;
    v_ubicacion := extensions.ST_SetSRID(
      extensions.ST_MakePoint(p_longitud, p_latitud),
      4326
    );
  END IF;

  -- Serializa por UUID de incidencia para garantizar idempotencia ante reintentos.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_id_incidencia::text, 0)
  );

  SELECT * INTO v_existente
  FROM public.incidencias
  WHERE id_incidencia = p_id_incidencia;

  IF FOUND THEN
    IF v_existente.id_usuario_reporta IS DISTINCT FROM v_usuario THEN
      RAISE EXCEPTION 'El identificador de la incidencia no esta disponible.'
        USING ERRCODE = '42501';
    END IF;

    v_lat_existente := CASE
      WHEN v_existente.ubicacion IS NULL THEN NULL
      ELSE extensions.ST_Y(v_existente.ubicacion::extensions.geometry)::double precision
    END;
    v_lon_existente := CASE
      WHEN v_existente.ubicacion IS NULL THEN NULL
      ELSE extensions.ST_X(v_existente.ubicacion::extensions.geometry)::double precision
    END;

    IF v_existente.id_animal IS DISTINCT FROM p_id_animal
       OR v_existente.tipo IS DISTINCT FROM v_tipo
       OR v_existente.descripcion IS DISTINCT FROM v_descripcion
       OR v_existente.id_avistamiento IS DISTINCT FROM p_id_avistamiento
       OR v_lat_existente IS DISTINCT FROM p_latitud
       OR v_lon_existente IS DISTINCT FROM p_longitud THEN
      RAISE EXCEPTION 'El identificador ya corresponde a otra incidencia.'
        USING ERRCODE = '22023';
    END IF;
    RETURN privado.incidencia_json(p_id_incidencia);
  END IF;

  -- Nuevas incidencias requieren una ficha activa (bloqueo FOR SHARE contra archivo concurrente).
  PERFORM 1
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
      AND a.activo IS TRUE
    FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No se puede registrar una incidencia sobre una ficha archivada o no disponible.'
      USING ERRCODE = '22023';
  END IF;

  IF p_id_avistamiento IS NOT NULL THEN
    SELECT v.id_zona_detectada INTO v_id_zona
    FROM public.avistamientos v
    JOIN public.animales a ON a.id_animal = v.id_animal
    WHERE v.id_avistamiento = p_id_avistamiento
      AND v.id_animal = p_id_animal
      AND a.activo IS TRUE
      AND (v.id_usuario = v_usuario OR v_rol IN (2, 3));
    IF NOT FOUND THEN
      RAISE EXCEPTION 'El avistamiento asociado no esta disponible o no corresponde al animal seleccionado.'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  IF v_ubicacion IS NOT NULL
     AND to_regprocedure('privado.clasificar_geocercas_rf11(extensions.geometry)') IS NOT NULL THEN
    SELECT coalesce(c.id_sector, c.id_campus)
      INTO v_id_zona
      FROM privado.clasificar_geocercas_rf11(v_ubicacion) c;
  END IF;

  INSERT INTO public.incidencias (
    id_incidencia,
    id_animal,
    id_avistamiento,
    id_usuario_reporta,
    id_usuario_responsable,
    id_zona,
    tipo,
    descripcion,
    ubicacion,
    estado,
    fecha_registro,
    fecha_actualizacion,
    fecha_resolucion
  ) VALUES (
    p_id_incidencia,
    p_id_animal,
    p_id_avistamiento,
    v_usuario,
    NULL,
    v_id_zona,
    v_tipo,
    v_descripcion,
    v_ubicacion,
    'reportada',
    v_ahora,
    v_ahora,
    NULL
  );

  INSERT INTO public.historial_estados_incidencias (
    id_incidencia,
    estado_anterior,
    estado_nuevo,
    cambiado_por,
    fecha_cambio
  ) VALUES (
    p_id_incidencia,
    NULL,
    'reportada',
    v_usuario,
    v_ahora
  );

  RETURN privado.incidencia_json(p_id_incidencia);
END;
$$;

ALTER FUNCTION public.archivar_ficha_animal(uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.archivar_ficha_animal(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.archivar_ficha_animal(uuid) TO authenticated;

ALTER FUNCTION public.preparar_avistamiento(uuid, uuid, uuid, double precision, double precision, numeric, timestamptz, text) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.preparar_avistamiento(uuid, uuid, uuid, double precision, double precision, numeric, timestamptz, text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.preparar_avistamiento(uuid, uuid, uuid, double precision, double precision, numeric, timestamptz, text) TO service_role;

ALTER FUNCTION public.registrar_incidencia(uuid, uuid, text, text, double precision, double precision, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.registrar_incidencia(uuid, uuid, text, text, double precision, double precision, uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.registrar_incidencia(uuid, uuid, text, text, double precision, double precision, uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
COMMIT;
