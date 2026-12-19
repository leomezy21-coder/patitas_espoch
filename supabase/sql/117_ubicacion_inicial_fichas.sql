-- Aplicar una vez después de 115. Solo incluye la referencia privada del registro.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- Las fichas se consultan por varios canales. Una relación privada 0..1 evita
-- que SELECT *, el catálogo o los JSON de la ficha expongan el punto inicial.
CREATE TABLE privado.ubicaciones_iniciales_animales (
    id_animal uuid PRIMARY KEY REFERENCES public.animales(id_animal) ON DELETE CASCADE,
    origen text NOT NULL CHECK (origen IN ('gps', 'manual')),
    observado_en timestamptz NOT NULL CHECK (isfinite(observado_en)),
    registrado_en timestamptz NOT NULL DEFAULT clock_timestamp(),
    punto extensions.geometry(Point,4326),
    precision_m numeric CHECK (precision_m >= 0 AND precision_m < 'Infinity'::numeric),
    id_campus uuid NOT NULL REFERENCES public.zonas(id_zona),
    id_sector uuid REFERENCES public.zonas(id_zona),
    referencia text NOT NULL CHECK (char_length(referencia) <= 300),
    CHECK ((origen='manual' AND punto IS NULL AND precision_m IS NULL
            AND id_sector IS NOT NULL AND char_length(btrim(referencia)) >= 5)
        OR (origen='gps' AND punto IS NOT NULL
            AND (id_sector IS NOT NULL OR char_length(btrim(referencia)) >= 5)))
);
ALTER TABLE privado.ubicaciones_iniciales_animales ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON privado.ubicaciones_iniciales_animales FROM PUBLIC, anon, authenticated, service_role;

-- La vista previa solo clasifica la posición aportada. El guardado vuelve a
-- calcular las geocercas. Nunca se aceptan etiquetas de sede enviadas por la app.
CREATE FUNCTION privado.normalizar_ubicacion_inicial(p jsonb, previa boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    modo text := p->>'origen';
    referencia text := btrim(coalesce(p->>'referencia',''));
    fecha timestamptz;
    campus uuid; sector uuid; sede_nombre text; sector_nombre text;
    lat double precision; lon double precision; metros numeric;
    clasificacion record;
BEGIN
    IF jsonb_typeof(p) IS DISTINCT FROM 'object' OR modo IS NULL OR modo NOT IN ('gps','manual')
        OR jsonb_typeof(p->'fecha') IS DISTINCT FROM 'string'
        OR (p ? 'referencia' AND jsonb_typeof(p->'referencia') IS DISTINCT FROM 'string')
        OR char_length(referencia)>300 OR referencia ~ '[[:cntrl:]]'
        OR (p->>'fecha') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]{1,6})?Z$'
    THEN RAISE EXCEPTION 'Referencia inicial inválida.' USING ERRCODE='22023'; END IF;
    fecha := (p->>'fecha')::timestamptz;
    IF NOT isfinite(fecha) OR fecha>clock_timestamp()+interval '5 minutes' THEN
        RAISE EXCEPTION 'Revisa la hora del dispositivo.' USING ERRCODE='22023';
    END IF;
    IF modo='gps' THEN
        IF p - ARRAY['origen','referencia','fecha','latitud','longitud','precision_m'] <> '{}'::jsonb
            OR jsonb_typeof(p->'latitud') IS DISTINCT FROM 'number'
            OR jsonb_typeof(p->'longitud') IS DISTINCT FROM 'number'
            OR (p ? 'precision_m' AND jsonb_typeof(p->'precision_m') IS DISTINCT FROM 'number')
        THEN RAISE EXCEPTION 'Coordenadas inválidas.' USING ERRCODE='22023'; END IF;
        lat := (p->>'latitud')::double precision;
        lon := (p->>'longitud')::double precision;
        metros := (p->>'precision_m')::numeric;
        IF lat NOT BETWEEN -90 AND 90 OR lon NOT BETWEEN -180 AND 180
           OR (lat=0 AND lon=0) OR metros<0 THEN
            RAISE EXCEPTION 'Coordenadas inválidas.' USING ERRCODE='22023';
        END IF;
        SELECT * INTO clasificacion FROM privado.clasificar_geocercas_rf11(
            extensions.ST_SetSRID(extensions.ST_MakePoint(lon,lat),4326));
        IF clasificacion.dentro IS FALSE THEN
            RAISE EXCEPTION 'Punto fuera del campus.' USING ERRCODE='22023';
        ELSIF clasificacion.dentro IS NULL THEN
            RAISE EXCEPTION 'Geocercas no disponibles.' USING ERRCODE='55000';
        END IF;
        campus := clasificacion.id_campus;
        sector := clasificacion.id_sector;
    ELSE
        IF p - ARRAY['origen','referencia','fecha','id_campus','id_sector'] <> '{}'::jsonb
           OR p->>'id_campus' IS NULL OR p->>'id_sector' IS NULL THEN
            RAISE EXCEPTION 'Faltan sede y sector.' USING ERRCODE='22023';
        END IF;
        campus := (p->>'id_campus')::uuid;
        sector := (p->>'id_sector')::uuid;
    END IF;
    SELECT z.nombre INTO sede_nombre FROM public.zonas z JOIN privado.geocercas_rf11 g USING(id_zona)
      WHERE z.id_zona=campus AND z.activa AND g.nivel='campus' FOR SHARE OF z,g;
    IF sector IS NOT NULL THEN
        SELECT z.nombre INTO sector_nombre FROM public.zonas z JOIN privado.geocercas_rf11 g USING(id_zona)
          WHERE z.id_zona=sector AND z.id_zona_padre=campus AND z.activa AND g.nivel='sector'
          FOR SHARE OF z,g;
    END IF;
    IF sede_nombre IS NULL OR (sector IS NOT NULL AND sector_nombre IS NULL)
       OR ((modo='manual' OR (sector IS NULL AND NOT previa)) AND char_length(referencia)<5) THEN
        RAISE EXCEPTION 'Comprueba sede, sector y referencia.' USING ERRCODE='22023';
    END IF;
    RETURN jsonb_strip_nulls(jsonb_build_object(
        'origen', modo, 'fecha', fecha, 'referencia', referencia, 'latitud',lat,
        'longitud',lon, 'precision_m',metros, 'id_campus',campus,'id_sector',sector,
        'sede',sede_nombre,'sector',sector_nombre));
EXCEPTION WHEN invalid_text_representation OR invalid_datetime_format OR datetime_field_overflow OR numeric_value_out_of_range THEN
    RAISE EXCEPTION 'Formato de ubicación inválido.' USING ERRCODE='22023';
END $$;
REVOKE ALL ON FUNCTION privado.normalizar_ubicacion_inicial(jsonb,boolean)
FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION public.validar_ubicacion_inicial(p_ubicacion jsonb, p_previa boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
    PERFORM privado.exigir_rol_animal(auth.uid(),ARRAY[1,2,3]::smallint[]);
    RETURN privado.normalizar_ubicacion_inicial(p_ubicacion,coalesce(p_previa,false));
END $$;
REVOKE ALL ON FUNCTION public.validar_ubicacion_inicial(jsonb,boolean)
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.validar_ubicacion_inicial(jsonb,boolean) TO authenticated;

-- Solo la Edge Function con identidad validada puede crear ficha, foto y referencia.
-- El bloqueo coincide con la RPC original. Un reintento no cambia los datos.
CREATE FUNCTION public.registrar_animal_con_ubicacion(
    p_usuario uuid, p_id_animal uuid, p_nombre text, p_especie text,
    p_raza text, p_sexo text, p_descripcion text, p_url_fotografia text,
    p_public_id text, p_ubicacion jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    u jsonb; nuevo uuid; existe boolean;
BEGIN
    PERFORM privado.exigir_rol_animal(p_usuario,ARRAY[1,2,3]::smallint[]);
    IF p_id_animal IS NULL THEN RAISE EXCEPTION 'Falta el identificador.' USING ERRCODE='22023'; END IF;
    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_id_animal::text,0));
    existe := EXISTS (SELECT 1 FROM public.animales WHERE id_animal=p_id_animal);
    IF NOT existe THEN u := privado.normalizar_ubicacion_inicial(p_ubicacion,false); END IF;
    nuevo := public.registrar_animal_con_foto(p_usuario,p_id_animal,p_nombre,p_especie,
        p_raza,p_sexo,p_descripcion,p_url_fotografia,p_public_id);
    IF nuevo IS DISTINCT FROM p_id_animal THEN
        RAISE EXCEPTION 'No se confirmó la ficha.';
    END IF;
    IF NOT existe THEN
        INSERT INTO privado.ubicaciones_iniciales_animales
            (id_animal,origen,observado_en,punto,precision_m,id_campus,id_sector,referencia)
        VALUES (nuevo,u->>'origen',(u->>'fecha')::timestamptz,
            CASE WHEN u->>'origen'='gps' THEN extensions.ST_SetSRID(extensions.ST_MakePoint(
                (u->>'longitud')::double precision,(u->>'latitud')::double precision),4326) END,
            (u->>'precision_m')::numeric,(u->>'id_campus')::uuid,(u->>'id_sector')::uuid,u->>'referencia');
    END IF;
    RETURN nuevo;
END $$;
REVOKE ALL ON FUNCTION public.registrar_animal_con_ubicacion(uuid,uuid,text,text,text,text,text,text,text,jsonb)
FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.registrar_animal_con_ubicacion(uuid,uuid,text,text,text,text,text,text,text,jsonb)
TO service_role;

CREATE FUNCTION public.consultar_ubicacion_inicial(p_id_animal uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    actor uuid := auth.uid(); resultado jsonb;
BEGIN
    PERFORM privado.exigir_rol_animal(actor,ARRAY[2]::smallint[]);
    PERFORM 1 FROM public.animales a
      WHERE a.id_animal=p_id_animal AND a.activo AND a.eliminado IS FALSE
        AND a.revision_asignada_a=actor AND a.revision_administrativa IN ('en_revision','devuelta')
      FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Revisión no disponible.' USING ERRCODE='42501'; END IF;
    SELECT jsonb_strip_nulls(jsonb_build_object('origen',u.origen,'fecha',u.observado_en,
        'sede',c.nombre,'sector',s.nombre,'referencia',u.referencia,
        'latitud',extensions.ST_Y(u.punto),'longitud',extensions.ST_X(u.punto),'precision_m',u.precision_m))
    INTO resultado FROM privado.ubicaciones_iniciales_animales u
      JOIN public.zonas c ON c.id_zona=u.id_campus
      LEFT JOIN public.zonas s ON s.id_zona=u.id_sector WHERE u.id_animal=p_id_animal;
    RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION public.consultar_ubicacion_inicial(uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.consultar_ubicacion_inicial(uuid) TO authenticated;
DO $$
BEGIN
    IF has_function_privilege('authenticated','public.registrar_animal_con_foto(uuid,uuid,text,text,text,text,text,text,text)','EXECUTE')
        OR has_function_privilege('anon','public.registrar_animal_con_foto(uuid,uuid,text,text,text,text,text,text,text)','EXECUTE')
    THEN RAISE EXCEPTION 'Revisar permisos de la RPC anterior antes de continuar.'; END IF;
END $$;
COMMIT;
