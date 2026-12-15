-- 97C: disponibilidad de fichas para nuevas incidencias.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION public.registrar_incidencia(p_id_incidencia uuid, p_id_animal uuid, p_tipo text, p_descripcion text, p_latitud double precision DEFAULT NULL::double precision, p_longitud double precision DEFAULT NULL::double precision, p_id_avistamiento uuid DEFAULT NULL::uuid)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$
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
   WHERE id_incidencia = p_id_incidencia
   FOR SHARE;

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
     PERFORM privado.proteger_incidencia_escritura(
       p_id_incidencia
     );

     RETURN privado.incidencia_json(p_id_incidencia);
   END IF;

   PERFORM privado.exigir_animal_disponible_avistamiento(p_id_animal);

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
 $function$;

CREATE OR REPLACE FUNCTION privado.generar_incidencia_automatica_fuera_zona()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$

 DECLARE

     v_avistamiento public.avistamientos%ROWTYPE;

     v_id_incidencia uuid;

     v_zona_habitual text;

     v_zona_detectada text;

     v_nombre_animal text;

     v_descripcion text;

     v_fecha timestamptz;

 BEGIN

     -- Las fotografias de fichas no generan incidencias.

     IF NEW.id_avistamiento IS NULL THEN
         RETURN NEW;
     END IF;

     -- Esperar hasta que exista una fotografia registrada.

     IF nullif(btrim(NEW.url_fotografia), '') IS NULL THEN
         RETURN NEW;
     END IF;

     -- Consultar y bloquear el avistamiento.

     SELECT v.*

     INTO v_avistamiento

     FROM public.avistamientos v

     WHERE v.id_avistamiento = NEW.id_avistamiento

     FOR SHARE;

     IF NOT FOUND THEN
         RETURN NEW;
     END IF;

     -- Solo generar incidencias cuando la geocerca
     -- confirme que esta fuera de su zona habitual.

     IF v_avistamiento.fuera_zona_habitual
         IS DISTINCT FROM TRUE THEN

         RETURN NEW;

     END IF;

     IF v_avistamiento.id_zona_habitual_referencia IS NULL
         OR v_avistamiento.id_animal IS NULL
         OR v_avistamiento.ubicacion IS NULL THEN

         RETURN NEW;

     END IF;

     -- Evitar asociaciones inconsistentes entre la foto
     -- y el animal del avistamiento.

     IF NEW.id_animal IS NOT NULL
         AND NEW.id_animal IS DISTINCT FROM
             v_avistamiento.id_animal THEN

         RAISE EXCEPTION
             'La fotografia no corresponde al animal del avistamiento.'
             USING ERRCODE = '22023';

     END IF;

     -- Solo se generan incidencias para fichas activas
     -- y no eliminadas.

     SELECT a.nombre

     INTO v_nombre_animal

     FROM public.animales a

     WHERE a.id_animal = v_avistamiento.id_animal

       AND a.activo IS TRUE

       AND a.eliminado IS FALSE
       AND a.revision_administrativa = 'aprobada'

     FOR SHARE;

     IF NOT FOUND THEN
         RETURN NEW;
     END IF;

     -- Comprobar que el usuario reportante sigue activo.

     PERFORM 1

     FROM public.perfiles_usuario p

     WHERE p.id_usuario = v_avistamiento.id_usuario

       AND p.activo IS TRUE

       AND p.id_rol IN (1, 2, 3)

     FOR SHARE;

     IF NOT FOUND THEN
         RETURN NEW;
     END IF;

     -- Serializar la generacion automatica por animal.
     -- Evita duplicados entre reportes simultaneos.

     PERFORM pg_catalog.pg_advisory_xact_lock(
         pg_catalog.hashtextextended(
             'patitas:incidencia_fuera_zona:'
             || v_avistamiento.id_animal::text,
             0
         )
     );

     -- No volver a generar una incidencia para
     -- un avistamiento que ya origino un reporte
     -- de fuera de zona.

     IF EXISTS (

         SELECT 1

         FROM public.incidencias i

         WHERE i.id_avistamiento =
             v_avistamiento.id_avistamiento

           AND i.tipo = 'fuera_zona'

     ) THEN

         RETURN NEW;

     END IF;

     -- No crear otra incidencia automatica mientras
     -- exista una incidencia activa por fuera de zona,
     -- sea manual o automatica.

     IF EXISTS (

         SELECT 1

         FROM public.incidencias i

         WHERE i.id_animal = v_avistamiento.id_animal

           AND i.tipo = 'fuera_zona'

           AND i.estado IN (
               'reportada',
               'en_atencion'
           )

     ) THEN

         RETURN NEW;

     END IF;

     -- =================================================
     -- 4. CONSTRUIR LA DESCRIPCION
     -- =================================================

     SELECT z.nombre

     INTO v_zona_habitual

     FROM public.zonas z

     WHERE z.id_zona =
         v_avistamiento.id_zona_habitual_referencia;

     SELECT z.nombre

     INTO v_zona_detectada

     FROM public.zonas z

     WHERE z.id_zona = coalesce(
         v_avistamiento.id_zona_detectada,
         v_avistamiento.id_campus_detectado
     );

     v_descripcion :=
         'Incidencia generada automaticamente por geocerca. '
         || 'El animal '
         || coalesce(v_nombre_animal, 'comunitario')
         || ' fue reportado fuera de su zona habitual. '
         || 'Zona habitual de referencia: '
         || coalesce(v_zona_habitual, 'No disponible')
         || '. ';

     IF v_avistamiento.dentro_campus IS FALSE THEN

         v_descripcion := v_descripcion
             || 'El avistamiento se registro fuera del campus. ';

     ELSE

         v_descripcion := v_descripcion
             || 'Zona detectada: '
             || coalesce(
                 v_zona_detectada,
                 'Sin sector identificado'
             )
             || '. ';

     END IF;

     IF nullif(
         btrim(v_avistamiento.observaciones),
         ''
     ) IS NOT NULL THEN

         v_descripcion := v_descripcion
             || 'Observaciones del avistamiento: '
             || v_avistamiento.observaciones;

     END IF;

     v_descripcion := left(v_descripcion, 2000);

     -- =================================================
     -- 5. REGISTRAR LA INCIDENCIA
     -- =================================================

     v_id_incidencia := pg_catalog.gen_random_uuid();

     v_fecha := clock_timestamp();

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

         fecha_resolucion,

         generada_automaticamente

     )

     VALUES (

         v_id_incidencia,

         v_avistamiento.id_animal,

         v_avistamiento.id_avistamiento,

         v_avistamiento.id_usuario,

         NULL,

         coalesce(
             v_avistamiento.id_zona_detectada,
             v_avistamiento.id_campus_detectado
         ),

         'fuera_zona',

         v_descripcion,

         v_avistamiento.ubicacion,

         'reportada',

         v_fecha,

         v_fecha,

         NULL,

         true

     );

     -- =================================================
     -- 6. REGISTRAR EL ESTADO INICIAL EN EL HISTORIAL
     -- =================================================

     INSERT INTO public.historial_estados_incidencias (

         id_incidencia,

         estado_anterior,

         estado_nuevo,

         cambiado_por,

         fecha_cambio

     )

     VALUES (

         v_id_incidencia,

         NULL,

         'reportada',

         v_avistamiento.id_usuario,

         v_fecha

     );

     -- El trigger existente de incidencias generara
     -- las notificaciones internas correspondientes.

     RETURN NEW;

 END;

 $function$;

CREATE OR REPLACE FUNCTION privado.validar_disponibilidad_incidencia_97c()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_animal uuid;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.id_animal IS NOT DISTINCT FROM OLD.id_animal AND NEW.id_avistamiento IS NOT DISTINCT FROM OLD.id_avistamiento THEN
      RETURN NEW;
    END IF;
  END IF;
  IF NEW.id_avistamiento IS NOT NULL THEN
    SELECT v.id_animal INTO v_animal FROM public.avistamientos v
    WHERE v.id_avistamiento = NEW.id_avistamiento FOR SHARE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Avistamiento no disponible.' USING ERRCODE = '22023';
    END IF;
    IF NEW.id_animal IS NOT NULL AND NEW.id_animal IS DISTINCT FROM v_animal THEN
      RAISE EXCEPTION 'La incidencia y el avistamiento corresponden a animales distintos.' USING ERRCODE = '22023';
    END IF;
  END IF;
  IF coalesce(NEW.id_animal, v_animal) IS NOT NULL THEN
    PERFORM privado.exigir_animal_disponible_avistamiento(coalesce(NEW.id_animal, v_animal));
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION privado.validar_disponibilidad_incidencia_97c() FROM PUBLIC, anon, authenticated, service_role;
DROP TRIGGER IF EXISTS trg_disponibilidad_incidencia_97c ON public.incidencias;
CREATE TRIGGER trg_disponibilidad_incidencia_97c BEFORE INSERT OR UPDATE OF id_animal, id_avistamiento ON public.incidencias FOR EACH ROW EXECUTE FUNCTION privado.validar_disponibilidad_incidencia_97c();

COMMIT;
