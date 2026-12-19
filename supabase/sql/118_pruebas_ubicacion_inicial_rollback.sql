-- Solo en una base local de pruebas. Crea perfiles propios y revierte todos los datos.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '45s';
DO $$
DECLARE
    autor uuid := gen_random_uuid(); responsable uuid := gen_random_uuid(); admin_id uuid := gen_random_uuid();
    ficha uuid := gen_random_uuid(); manual uuid := gen_random_uuid();
    antigua uuid := gen_random_uuid(); invalida uuid := gen_random_uuid();
    campus uuid; sector uuid; v_punto extensions.geometry; gps jsonb; texto jsonb;
    respuesta jsonb; entrada jsonb; fecha text := to_char(clock_timestamp() AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"');
    id uuid;
BEGIN
    -- Perfiles propios del ensayo, alta institucional igual a 116.
    INSERT INTO auth.users(id,email,raw_user_meta_data) VALUES
      (autor,'qa118-'||autor||'@espoch.edu.ec','{"nombre_completo":"QA General"}'::jsonb),
      (responsable,'qa118-'||responsable||'@espoch.edu.ec','{"nombre_completo":"QA Responsable"}'::jsonb),
      (admin_id,'qa118-'||admin_id||'@espoch.edu.ec','{"nombre_completo":"QA Administrador"}'::jsonb);
    INSERT INTO public.usuario_roles(id_usuario,id_rol,asignado_por,activo) VALUES
      (responsable,2,admin_id,true),(admin_id,3,admin_id,true)
      ON CONFLICT(id_usuario,id_rol) DO UPDATE SET activo=true;
    UPDATE public.perfiles_usuario SET id_rol=2 WHERE id_usuario=responsable;
    UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=admin_id;
    PERFORM set_config('request.jwt.claim.role','authenticated',true);
    IF (SELECT count(*) FROM public.perfiles_usuario WHERE activo AND
      ((id_usuario=autor AND id_rol=1) OR (id_usuario=responsable AND id_rol=2)
        OR (id_usuario=admin_id AND id_rol=3)))<>3 THEN
      RAISE EXCEPTION '118: no se crearon los tres perfiles de prueba.';
    END IF;
    SELECT z.id_zona_padre,z.id_zona,extensions.ST_PointOnSurface(z.geometria)
      INTO campus,sector,v_punto FROM public.zonas z JOIN privado.geocercas_rf11 g USING(id_zona)
      JOIN public.zonas padre ON padre.id_zona=z.id_zona_padre
      WHERE z.activa AND g.nivel='sector' AND padre.activa
        AND extensions.ST_IsValid(z.geometria) AND extensions.ST_IsValid(padre.geometria)
        AND extensions.ST_Covers(padre.geometria,extensions.ST_PointOnSurface(z.geometria))
      ORDER BY g.sede,g.codigo LIMIT 1;
    IF num_nonnulls(campus,sector,v_punto)<>3 THEN
        RAISE EXCEPTION '118: faltan geocercas activas de campus y sector.';
    END IF;
    IF has_table_privilege('authenticated','privado.ubicaciones_iniciales_animales','SELECT')
       OR has_function_privilege('anon','public.consultar_ubicacion_inicial(uuid)','EXECUTE')
       OR has_function_privilege('authenticated','public.registrar_animal_con_ubicacion(uuid,uuid,text,text,text,text,text,text,text,jsonb)','EXECUTE')
    THEN RAISE EXCEPTION 'Permisos excesivos'; END IF;
    PERFORM set_config('request.jwt.claim.sub',autor::text,true);
    gps := jsonb_build_object('origen','gps','latitud',extensions.ST_Y(v_punto),'longitud',extensions.ST_X(v_punto),
      'fecha',fecha,'precision_m',4.5,'referencia','Junto al acceso principal');
    texto := jsonb_build_object('origen','manual','id_campus',campus,'id_sector',sector,
      'fecha',fecha,'referencia','Junto al comedor');
    respuesta := public.validar_ubicacion_inicial(gps,true);
    IF respuesta->>'id_campus' IS DISTINCT FROM campus::text THEN RAISE EXCEPTION 'Sede GPS incorrecta'; END IF;
    FOREACH entrada IN ARRAY ARRAY[NULL::jsonb, '{}'::jsonb, texto-'id_sector', texto||'{"referencia":"  "}'::jsonb,
        texto||'{"latitud":1}'::jsonb, texto||jsonb_build_object('id_sector',campus),
        gps-'longitud',gps||'{"latitud":100}'::jsonb,gps||'{"latitud":1,"longitud":1}'::jsonb,
        gps||'{"precision_m":-1}'::jsonb,gps||jsonb_build_object('id_zona_habitual',sector)] LOOP
        BEGIN
            PERFORM public.registrar_animal_con_ubicacion(autor,invalida,'Test','Gato','','Hembra','',
              'https://res.cloudinary.com/pruebas/image/upload/test.jpg',
              'patitas_espoch/animales/'||autor||'/'||invalida,entrada);
            RAISE EXCEPTION 'Se aceptó una referencia inválida';
        EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
    END LOOP;
    IF EXISTS(SELECT 1 FROM public.animales WHERE id_animal=invalida) THEN RAISE EXCEPTION 'Alta parcial'; END IF;
    FOREACH id IN ARRAY ARRAY[ficha,manual] LOOP
        PERFORM public.registrar_animal_con_ubicacion(autor,id,'Prueba de referencia','Gato','','Hembra','',
            'https://res.cloudinary.com/pruebas/image/upload/'||id||'.jpg',
            'patitas_espoch/animales/'||autor||'/'||id,CASE WHEN id=ficha THEN gps ELSE texto END);
    END LOOP;
    PERFORM public.registrar_animal_con_ubicacion(autor,ficha,'Prueba de referencia','Gato','','Hembra','',
        'https://res.cloudinary.com/pruebas/image/upload/'||ficha||'.jpg',
        'patitas_espoch/animales/'||autor||'/'||ficha,texto);
    -- Comprobar el punto transmitido, no la representación binaria original.
    -- JSON puede redondear los últimos decimales según extra_float_digits.
    -- El límite de 0.000000001 grados es inferior a 0,12 mm en cada eje.
    IF NOT EXISTS(SELECT 1 FROM privado.ubicaciones_iniciales_animales u WHERE u.id_animal=ficha
        AND u.origen='gps' AND u.precision_m=4.5
        AND u.id_campus=campus AND u.referencia='Junto al acceso principal'
        AND extensions.ST_DWithin(v_punto,u.punto,0.000000001)
        AND extensions.ST_DWithin(u.punto,extensions.ST_SetSRID(extensions.ST_MakePoint(
          (gps->>'longitud')::double precision,(gps->>'latitud')::double precision),4326),0.000000001))
    THEN RAISE EXCEPTION '118: referencia GPS o reintento incorrectos'; END IF;
    IF NOT EXISTS(SELECT 1 FROM privado.ubicaciones_iniciales_animales u WHERE u.id_animal=manual
        AND u.origen='manual' AND u.punto IS NULL AND u.id_sector=sector
        AND u.id_campus=campus AND u.referencia='Junto al comedor')
    THEN RAISE EXCEPTION '118: referencia manual incorrecta'; END IF;
    IF (SELECT count(*) FROM public.fotografias WHERE id_animal IN (ficha,manual))<>2
    THEN RAISE EXCEPTION '118: cantidad de fotografías incorrecta'; END IF;
    IF EXISTS(SELECT 1 FROM public.animales WHERE id_animal IN (ficha,manual) AND id_zona_habitual IS NOT NULL)
    THEN RAISE EXCEPTION '118: la referencia alteró la zona habitual'; END IF;
    IF EXISTS(SELECT 1 FROM public.avistamientos WHERE id_animal IN (ficha,manual))
    THEN RAISE EXCEPTION '118: se creó un avistamiento no solicitado'; END IF;
    IF EXISTS(SELECT 1 FROM public.incidencias WHERE id_animal IN (ficha,manual))
    THEN RAISE EXCEPTION '118: se creó una incidencia no solicitada'; END IF;

    -- Simular una ficha heredada mediante la RPC original de servidor.
    PERFORM public.registrar_animal_con_foto(autor,antigua,'Prueba anterior','Perro','','Macho','',
        'https://res.cloudinary.com/pruebas/image/upload/'||antigua||'.jpg',
        'patitas_espoch/animales/'||autor||'/'||antigua);
    PERFORM set_config('request.jwt.claim.sub',responsable::text,true);
    BEGIN
        PERFORM public.consultar_ubicacion_inicial(ficha);
        RAISE EXCEPTION 'Acceso de personal no asignado';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
    PERFORM set_config('request.jwt.claim.sub',admin_id::text,true);
    FOREACH id IN ARRAY ARRAY[ficha,manual,antigua] LOOP
        PERFORM public.asignar_revision_animal(p_id_animal=>id,p_version_esperada=>1,
            p_responsable=>responsable,p_motivo=>'Prueba de referencia inicial');
    END LOOP;
    PERFORM set_config('request.jwt.claim.sub',autor::text,true);
    BEGIN
        PERFORM public.consultar_ubicacion_inicial(ficha);
        RAISE EXCEPTION 'Un usuario general obtuvo las coordenadas';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
    PERFORM set_config('request.jwt.claim.sub',responsable::text,true);
    respuesta := public.consultar_ubicacion_inicial(ficha);
    IF respuesta->>'origen' IS DISTINCT FROM 'gps' OR respuesta->>'latitud' IS NULL OR respuesta->>'longitud' IS NULL
       OR public.consultar_ubicacion_inicial(antigua) IS NOT NULL
       OR public.consultar_ubicacion_inicial(manual)->>'referencia' IS DISTINCT FROM 'Junto al comedor'
       OR public.consultar_ubicacion_inicial(manual) ? 'latitud' THEN RAISE EXCEPTION 'Consulta incorrecta'; END IF;
    RAISE NOTICE '118 OK | GPS, referencia manual, rechazo, reintentos, acceso e independencia.';
END $$;
SET CONSTRAINTS ALL IMMEDIATE;
ROLLBACK;
