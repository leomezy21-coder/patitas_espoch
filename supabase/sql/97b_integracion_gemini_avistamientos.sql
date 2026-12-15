-- 97B: disponibilidad de fichas para avistamientos e identificacion.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
CREATE OR REPLACE FUNCTION privado.exigir_animal_disponible_avistamiento(p_id_animal uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  PERFORM 1 FROM public.animales a
  WHERE a.id_animal = p_id_animal AND a.activo IS TRUE
    AND a.eliminado IS FALSE AND a.revision_administrativa = 'aprobada'
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'La ficha debe estar activa y aprobada.' USING ERRCODE = '22023';
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION privado.exigir_animal_disponible_avistamiento(uuid) FROM PUBLIC, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.preparar_avistamiento(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text)
  RETURNS uuid
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$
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
   SELECT * INTO v_anterior
   FROM public.avistamientos
   WHERE id_avistamiento = p_id_avistamiento
   FOR SHARE;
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
     PERFORM privado.proteger_avistamiento_escritura(
       p_id_avistamiento
     );

     RETURN p_id_avistamiento;
   END IF;

   -- Nuevos avistamientos requieren una ficha activa (bloqueo FOR SHARE contra archivo concurrente).
   PERFORM 1
     FROM public.animales a
     WHERE a.id_animal = p_id_animal
       AND a.activo IS TRUE
       AND a.eliminado IS FALSE
       AND a.revision_administrativa = 'aprobada'
     FOR SHARE;
   IF NOT FOUND THEN
     RAISE EXCEPTION 'No se puede registrar un avistamiento sobre una ficha archivada o no disponible.'
       USING ERRCODE = '22023';
   END IF;

   PERFORM privado.insertar_fila_avistamiento(p_id_avistamiento, p_id_animal, p_usuario,
     p_longitud, p_latitud, p_precision_gps_m, p_observaciones, p_fecha_avistamiento);
   RETURN p_id_avistamiento;
 END;
 $function$;

CREATE OR REPLACE FUNCTION public.registrar_avistamiento_con_foto(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text, p_url_fotografia text, p_public_id text)
  RETURNS uuid
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$
 BEGIN
   IF p_url_fotografia IS NULL
      OR p_url_fotografia !~ '^https://res\.cloudinary\.com/[A-Za-z0-9_-]+/image/upload/'
      OR p_public_id IS DISTINCT FROM ('patitas_espoch/avistamientos/' || p_usuario::text || '/' || p_id_avistamiento::text) THEN
     RAISE EXCEPTION 'Fotografia no valida.' USING ERRCODE = '22023';
   END IF;
   PERFORM public.preparar_avistamiento(p_usuario, p_id_avistamiento, p_id_animal,
     p_latitud, p_longitud, p_precision_gps_m, p_fecha_avistamiento, p_observaciones);
   IF EXISTS (SELECT 1 FROM public.fotografias WHERE id_avistamiento = p_id_avistamiento) THEN
     RETURN p_id_avistamiento;
   END IF;
   PERFORM privado.exigir_animal_disponible_avistamiento(p_id_animal);
   -- Esquema real verificado: id_animal es anulable. Asociar la foto al
   -- avistamiento mantiene separada la fotografia principal de la ficha.
   INSERT INTO public.fotografias (id_animal, id_avistamiento, url_fotografia, public_id_cloudinary, subida_por)
     VALUES (NULL, p_id_avistamiento, p_url_fotografia, p_public_id, p_usuario);
   RETURN p_id_avistamiento;
 END $function$;

CREATE OR REPLACE FUNCTION public.iniciar_identificacion_fotografica(p_id_avistamiento uuid, p_id_usuario uuid)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$
 DECLARE v_reporte public.avistamientos%ROWTYPE; v_log public.registros_interoperabilidad%ROWTYPE;
   v_foto text; v_candidatos jsonb; v_total integer; v_id uuid;
   v_dia timestamptz := date_trunc('day', now() AT TIME ZONE 'America/Los_Angeles') AT TIME ZONE 'America/Los_Angeles';
 BEGIN
   IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE insufficient_privilege; END IF;
   PERFORM privado.exigir_rol_animal(p_id_usuario, ARRAY[1,2,3]::smallint[]);
   SELECT * INTO v_reporte FROM public.avistamientos WHERE id_avistamiento=p_id_avistamiento FOR UPDATE;
   IF NOT FOUND OR v_reporte.id_usuario IS DISTINCT FROM p_id_usuario THEN RAISE insufficient_privilege; END IF;

   PERFORM privado.proteger_avistamiento_escritura(
       p_id_avistamiento
   );
   PERFORM privado.exigir_animal_disponible_avistamiento(v_reporte.id_animal);
   IF EXISTS (SELECT 1 FROM public.coincidencias_fotograficas WHERE id_avistamiento=p_id_avistamiento AND estado='confirmada') THEN
     RAISE EXCEPTION 'Identificacion ya confirmada.' USING ERRCODE='22023';
   END IF;
   SELECT url_fotografia INTO v_foto FROM public.fotografias
     WHERE id_avistamiento=p_id_avistamiento ORDER BY fecha_subida DESC,id_fotografia LIMIT 1;
   IF coalesce(v_foto,'')='' THEN RAISE EXCEPTION 'Completa primero la fotografia.' USING ERRCODE='22023'; END IF;
   PERFORM pg_catalog.pg_advisory_xact_lock(71313001);
   SELECT count(*) INTO v_total FROM public.animales a WHERE a.activo AND NOT a.eliminado AND a.revision_administrativa = 'aprobada'
     AND EXISTS (SELECT 1 FROM public.fotografias f WHERE f.id_animal=a.id_animal AND f.id_avistamiento IS NULL AND coalesce(f.url_fotografia,'')<>'');
   IF v_total=0 OR v_total>12 THEN
     RAISE EXCEPTION 'Esta etapa admite entre 1 y 12 fichas activas y aprobadas con foto; utiliza la identificacion manual.' USING ERRCODE='22023';
   END IF;
   -- Serializa reservas de todo el proyecto para limitar llamadas concurrentes.

   SELECT * INTO v_log FROM public.registros_interoperabilidad
     WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND id_entidad=p_id_avistamiento
     ORDER BY fecha_registro DESC,id_registro LIMIT 1;
   IF v_log.resultado='en_curso' AND v_log.fecha_registro>now()-interval '2 minutes' THEN
     RAISE EXCEPTION 'Analisis en curso. Espera antes de reintentar.' USING ERRCODE='P0001';
   END IF;
   IF (SELECT count(*) FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND fecha_registro>now()-interval '1 minute')>=10
     OR (SELECT count(*) FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND fecha_registro>=v_dia)>=400
     OR (SELECT count(*) FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND usuario_relacionado=p_id_usuario AND fecha_registro>now()-interval '1 minute')>=2
     OR (SELECT count(*) FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND usuario_relacionado=p_id_usuario AND fecha_registro>=v_dia)>=20 THEN
     RAISE EXCEPTION 'Limite de analisis alcanzado. Conserva el reporte y reintenta mas tarde.' USING ERRCODE='P0001';
   END IF;
   UPDATE public.registros_interoperabilidad SET resultado='error',detalle_error='tiempo_agotado'
     WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND id_entidad=p_id_avistamiento AND resultado='en_curso';
   SELECT jsonb_agg(jsonb_build_object('id_animal',a.id_animal,'nombre',a.nombre,
     'url_fotografia',(SELECT f.url_fotografia FROM public.fotografias f WHERE f.id_animal=a.id_animal
       AND f.id_avistamiento IS NULL AND coalesce(f.url_fotografia,'')<>'' ORDER BY f.fecha_subida DESC,f.id_fotografia LIMIT 1)) ORDER BY a.id_animal)
     INTO v_candidatos FROM public.animales a WHERE a.activo AND NOT a.eliminado AND a.revision_administrativa = 'aprobada' AND EXISTS (
       SELECT 1 FROM public.fotografias f WHERE f.id_animal=a.id_animal AND f.id_avistamiento IS NULL AND coalesce(f.url_fotografia,'')<>'');
   INSERT INTO public.registros_interoperabilidad(servicio,operacion,entidad_afectada,id_entidad,resultado,usuario_relacionado,fecha_registro)
     VALUES ('Gemini','identificar_fotografia','avistamientos',p_id_avistamiento,'en_curso',p_id_usuario,clock_timestamp()) RETURNING id_registro INTO v_id;
   RETURN jsonb_build_object('id_analisis',v_id,'url_fotografia',v_foto,'candidatos',v_candidatos);
 END $function$;

CREATE OR REPLACE FUNCTION public.finalizar_identificacion_fotografica(p_id_analisis uuid, p_id_usuario uuid, p_coincidencias jsonb, p_error text DEFAULT NULL::text)
  RETURNS boolean
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$
 DECLARE v_log public.registros_interoperabilidad%ROWTYPE; v_item jsonb; v_reporte public.avistamientos%ROWTYPE;
 BEGIN
   IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE insufficient_privilege; END IF;
   -- Mismo orden de bloqueos que iniciar/confirmar: reporte, despues registro.
   SELECT * INTO v_log FROM public.registros_interoperabilidad WHERE id_registro=p_id_analisis;
   IF NOT FOUND OR v_log.usuario_relacionado IS DISTINCT FROM p_id_usuario
      OR v_log.servicio<>'Gemini' OR v_log.operacion<>'identificar_fotografia' THEN RAISE insufficient_privilege; END IF;
   SELECT * INTO v_reporte FROM public.avistamientos WHERE id_avistamiento=v_log.id_entidad FOR UPDATE;
   IF NOT FOUND OR v_reporte.id_usuario IS DISTINCT FROM p_id_usuario THEN RAISE insufficient_privilege; END IF;
   SELECT * INTO v_log FROM public.registros_interoperabilidad WHERE id_registro=p_id_analisis FOR UPDATE;
   IF v_log.resultado<>'en_curso' THEN RETURN false; END IF;
   IF p_error IS NOT NULL THEN
     IF p_error NOT IN ('cuota_gemini','proveedor_no_disponible','respuesta_invalida','foto_no_disponible','cuenta_no_disponible') THEN
       RAISE EXCEPTION 'Codigo de error no permitido.';
     END IF;
     UPDATE public.registros_interoperabilidad SET resultado='error',detalle_error=p_error WHERE id_registro=p_id_analisis;
     RETURN true;
   END IF;
   PERFORM privado.exigir_rol_animal(p_id_usuario, ARRAY[1,2,3]::smallint[]);
   PERFORM privado.proteger_avistamiento_escritura(
       v_log.id_entidad
   );

   PERFORM privado.exigir_animal_disponible_avistamiento(v_reporte.id_animal);
   IF jsonb_typeof(p_coincidencias) IS DISTINCT FROM 'array' OR jsonb_array_length(p_coincidencias)>3 THEN RAISE EXCEPTION 'Respuesta invalida.'; END IF;
   IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_coincidencias) x GROUP BY x->>'id_animal' HAVING count(*)>1) THEN RAISE EXCEPTION 'Candidatos duplicados.'; END IF;
   FOR v_item IN SELECT * FROM jsonb_array_elements(p_coincidencias) LOOP
     IF jsonb_typeof(v_item->'id_animal') IS DISTINCT FROM 'string'
        OR jsonb_typeof(v_item->'explicacion') IS DISTINCT FROM 'string'
        OR length(btrim(v_item->>'explicacion')) NOT BETWEEN 1 AND 400
        OR NOT EXISTS (SELECT 1 FROM public.animales WHERE id_animal=(v_item->>'id_animal')::uuid AND activo AND NOT eliminado AND revision_administrativa = 'aprobada') THEN
       RAISE EXCEPTION 'Candidato invalido.';
     END IF;
     PERFORM privado.exigir_animal_disponible_avistamiento((v_item->>'id_animal')::uuid);
     INSERT INTO public.coincidencias_fotograficas(id_avistamiento,id_animal_candidato,explicacion,estado,fecha_analisis)
       VALUES(v_log.id_entidad,(v_item->>'id_animal')::uuid,btrim(v_item->>'explicacion'),'sugerida',v_log.fecha_registro);
   END LOOP;
   UPDATE public.registros_interoperabilidad SET resultado='exito',detalle_error=NULL WHERE id_registro=p_id_analisis;
   RETURN true;
 END $function$;

CREATE OR REPLACE FUNCTION public.confirmar_identificacion_fotografica(p_id_avistamiento uuid, p_id_coincidencia uuid)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$
 DECLARE v_usuario uuid:=auth.uid(); v_c public.coincidencias_fotograficas%ROWTYPE; v_fecha timestamptz;
 BEGIN
   PERFORM privado.exigir_rol_animal(v_usuario,ARRAY[1,2,3]::smallint[]);
   PERFORM 1 FROM public.avistamientos WHERE id_avistamiento=p_id_avistamiento AND id_usuario=v_usuario FOR UPDATE;
   IF NOT FOUND THEN RAISE insufficient_privilege; END IF;

   PERFORM privado.proteger_avistamiento_escritura(
       p_id_avistamiento
   );
   SELECT fecha_registro INTO v_fecha FROM public.registros_interoperabilidad WHERE servicio='Gemini'
     AND operacion='identificar_fotografia' AND id_entidad=p_id_avistamiento AND resultado='exito'
     ORDER BY fecha_registro DESC,id_registro LIMIT 1;
   IF EXISTS (SELECT 1 FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia'
     AND id_entidad=p_id_avistamiento AND (v_fecha IS NULL OR fecha_registro>v_fecha)) THEN RAISE EXCEPTION 'Consulta el ultimo analisis.'; END IF;
   SELECT * INTO v_c FROM public.coincidencias_fotograficas WHERE id_coincidencia=p_id_coincidencia
     AND id_avistamiento=p_id_avistamiento AND fecha_analisis=v_fecha FOR UPDATE;
   IF NOT FOUND OR coalesce(v_c.estado,'') NOT IN ('sugerida','confirmada') THEN RAISE EXCEPTION 'Candidato no disponible.' USING ERRCODE='22023'; END IF;
   PERFORM privado.proteger_animal_escritura(
       v_c.id_animal_candidato,
       false
   );

   IF v_c.estado='confirmada' THEN RETURN privado.avistamiento_json(p_id_avistamiento); END IF;
   PERFORM privado.exigir_animal_disponible_avistamiento(v_c.id_animal_candidato);
   PERFORM privado.exigir_animal_disponible_avistamiento((SELECT id_animal FROM public.avistamientos WHERE id_avistamiento=p_id_avistamiento));
   UPDATE public.coincidencias_fotograficas SET estado=CASE WHEN id_coincidencia=p_id_coincidencia THEN 'confirmada' ELSE 'descartada' END,
     confirmado_por=CASE WHEN id_coincidencia=p_id_coincidencia THEN v_usuario ELSE NULL END
     WHERE id_avistamiento=p_id_avistamiento
       AND fecha_analisis=v_fecha
       AND privado.referencia_animal_no_eliminada(
           id_animal_candidato
       );
   -- Ubicacion, fecha, observaciones, dentro_campus y zona detectada se conservan.
   UPDATE public.avistamientos SET fuera_zona_habitual=CASE WHEN id_animal IS DISTINCT FROM v_c.id_animal_candidato THEN NULL ELSE fuera_zona_habitual END,
     id_animal=v_c.id_animal_candidato WHERE id_avistamiento=p_id_avistamiento;
   UPDATE public.fotografias SET id_animal=v_c.id_animal_candidato WHERE id_avistamiento=p_id_avistamiento;
   INSERT INTO public.registros_interoperabilidad(servicio,operacion,entidad_afectada,id_entidad,resultado,usuario_relacionado)
     VALUES('Gemini','confirmar_identificacion','avistamientos',p_id_avistamiento,'exito',v_usuario);
   RETURN privado.avistamiento_json(p_id_avistamiento);
 END $function$;

CREATE OR REPLACE FUNCTION public.consultar_identificacion_fotografica(p_id_avistamiento uuid)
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

       AND a.eliminado IS FALSE
       AND (c.estado = 'confirmada' OR (a.activo IS TRUE AND a.revision_administrativa = 'aprobada'));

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

CREATE OR REPLACE FUNCTION privado.validar_disponibilidad_avistamiento_97b()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM privado.exigir_animal_disponible_avistamiento(NEW.id_animal);
  ELSIF NEW.id_animal IS DISTINCT FROM OLD.id_animal THEN
    PERFORM privado.exigir_animal_disponible_avistamiento(NEW.id_animal);
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION privado.validar_disponibilidad_avistamiento_97b() FROM PUBLIC, anon, authenticated, service_role;
DROP TRIGGER IF EXISTS trg_disponibilidad_avistamiento_97b ON public.avistamientos;
CREATE TRIGGER trg_disponibilidad_avistamiento_97b BEFORE INSERT OR UPDATE OF id_animal ON public.avistamientos FOR EACH ROW EXECUTE FUNCTION privado.validar_disponibilidad_avistamiento_97b();

COMMIT;
