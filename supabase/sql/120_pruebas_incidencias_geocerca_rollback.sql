-- Solo en la BD local de pruebas. No se ejecuta ningún envío externo.
-- Cada escenario se revierte y después se deshace también la transacción.
BEGIN;
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '60s';
DO $$
DECLARE
    v_visto uuid; actor uuid := gen_random_uuid(); otro uuid := gen_random_uuid();
    admin_id uuid := gen_random_uuid(); animal uuid := gen_random_uuid();
    recomendacion uuid; sector uuid; contorno extensions.geometry;
    interior extensions.geometry; borde extensions.geometry; exterior extensions.geometry;
    punto extensions.geometry; caso text; categoria text; se_espera boolean;
    reporte uuid; alerta uuid; reintento uuid; aviso record; destino uuid;
    n_avisos bigint; n_vistos bigint; inicio timestamptz; casos int := 0;
BEGIN
    -- Perfiles propios del ensayo, alta institucional igual a 116.
    INSERT INTO auth.users(id,email,raw_user_meta_data) VALUES
      (actor,'qa120-'||actor||'@espoch.edu.ec','{"nombre_completo":"QA General"}'::jsonb),
      (otro,'qa120-'||otro||'@espoch.edu.ec','{"nombre_completo":"QA Responsable"}'::jsonb),
      (admin_id,'qa120-'||admin_id||'@espoch.edu.ec','{"nombre_completo":"QA Administrador"}'::jsonb);
    INSERT INTO public.usuario_roles(id_usuario,id_rol,asignado_por,activo) VALUES
      (otro,2,admin_id,true),(admin_id,3,admin_id,true)
      ON CONFLICT(id_usuario,id_rol) DO UPDATE SET activo=true;
    UPDATE public.perfiles_usuario SET id_rol=2 WHERE id_usuario=otro;
    UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=admin_id;
    PERFORM set_config('request.jwt.claim.role','authenticated',true);
    IF (SELECT count(*) FROM public.perfiles_usuario WHERE activo AND
      ((id_usuario=actor AND id_rol=1) OR (id_usuario=otro AND id_rol=2)
        OR (id_usuario=admin_id AND id_rol=3)))<>3 THEN
      RAISE EXCEPTION '120: no se crearon los tres perfiles de prueba.';
    END IF;
    SELECT z.id_zona,z.geometria INTO sector,contorno FROM public.zonas z
      JOIN privado.geocercas_rf11 g USING(id_zona) JOIN public.zonas padre ON padre.id_zona=z.id_zona_padre
      WHERE z.activa AND padre.activa AND g.nivel='sector'
        AND extensions.ST_IsValid(z.geometria) AND extensions.ST_IsValid(padre.geometria)
        AND extensions.ST_GeometryType(z.geometria)='ST_Polygon'
        AND extensions.ST_Covers(padre.geometria,extensions.ST_PointOnSurface(z.geometria))
      ORDER BY g.sede,g.codigo LIMIT 1;
    IF num_nonnulls(sector,contorno)<>2 THEN
        RAISE EXCEPTION '120: faltan sectores activos con polígonos válidos en el campus.';
    END IF;
    interior := extensions.ST_PointOnSurface(contorno);
    borde := extensions.ST_PointN(extensions.ST_ExteriorRing(contorno),1);
    SELECT extensions.ST_PointOnSurface(z.geometria) INTO exterior FROM public.zonas z
      JOIN privado.geocercas_rf11 g USING(id_zona)
      CROSS JOIN LATERAL privado.clasificar_geocercas_rf11(extensions.ST_PointOnSurface(z.geometria)) clas
      WHERE z.activa AND g.nivel='sector' AND z.id_zona<>sector AND clas.dentro
        AND NOT extensions.ST_Covers(contorno,extensions.ST_PointOnSurface(z.geometria))
      ORDER BY g.sede,g.codigo LIMIT 1;
    IF exterior IS NULL THEN RAISE EXCEPTION 'Falta el segundo sector local'; END IF;
    -- Preparar una ficha pendiente y aprobarla mediante las RPC reales de 116.
    PERFORM set_config('request.jwt.claim.sub',actor::text,true);
    PERFORM public.registrar_animal_con_foto(actor,animal,'Prueba incidencias','Perro','','Macho','',
        'https://res.cloudinary.com/pruebas/image/upload/'||animal||'.jpg',
        'patitas_espoch/animales/'||actor||'/'||animal);
    PERFORM set_config('request.jwt.claim.sub',admin_id::text,true);
    PERFORM public.asignar_revision_animal(animal,1,otro,'Asignación QA incidencias');
    PERFORM set_config('request.jwt.claim.sub',otro::text,true);
    PERFORM public.registrar_verificacion_fisica_animal(animal,1,'verificada',true,true,true,'Verificación QA');
    PERFORM public.asignar_zona_habitual(animal,sector,NULL);
    recomendacion := public.emitir_recomendacion_revision_animal(
      animal,1,'favorable','Ficha QA con verificación y sector',NULL,false);
    PERFORM set_config('request.jwt.claim.sub',admin_id::text,true);
    PERFORM public.decidir_revision_animal(animal,1,recomendacion,'aprobada','Aprobación QA',NULL,NULL);
    IF NOT EXISTS(SELECT 1 FROM public.animales WHERE id_animal=animal
      AND activo AND NOT eliminado AND revision_administrativa='aprobada' AND id_zona_habitual=sector)
    THEN RAISE EXCEPTION '120: la ficha sintética no quedó aprobada con su sector.'; END IF;
    PERFORM set_config('request.jwt.claim.sub',actor::text,true);
    SELECT count(*) INTO n_vistos FROM public.avistamientos WHERE id_animal=animal;
    -- Ajuste transitorio de la ficha de prueba. No se cambian las geocercas.
    UPDATE public.animales SET id_zona_habitual=sector,
        zona_habitual_asignada_en=clock_timestamp()-interval '1 minute',zona_habitual_asignada_por=otro
        WHERE id_animal=animal;
    FOREACH caso IN ARRAY ARRAY['interior','borde','sin_punto','sin_zona','posterior','directo',
              'ya_activa','herido','desorientado','atencion','comportamiento','fuera_campus'] LOOP
      BEGIN
        inicio:=clock_timestamp();
        reporte:=gen_random_uuid();
        categoria:=CASE WHEN caso IN ('desorientado','atencion','comportamiento') THEN caso
                        WHEN caso='directo' THEN 'fuera_zona' ELSE 'herido' END;
        punto:=CASE WHEN caso='interior' THEN interior WHEN caso='borde' THEN borde
              WHEN caso='sin_punto' THEN NULL WHEN caso='fuera_campus'
              THEN extensions.ST_SetSRID(extensions.ST_MakePoint(-78.5,-1.5),4326) ELSE exterior END;
        se_espera:=caso IN ('herido','desorientado','atencion','comportamiento','fuera_campus');
        IF caso='sin_zona' THEN
            UPDATE public.animales SET id_zona_habitual=NULL,zona_habitual_asignada_en=NULL,
                zona_habitual_asignada_por=NULL WHERE id_animal=animal;
        ELSIF caso='posterior' THEN
            UPDATE public.animales SET zona_habitual_asignada_en=clock_timestamp()+interval '1 hour' WHERE id_animal=animal;
        ELSIF caso='ya_activa' THEN
            PERFORM public.registrar_incidencia(gen_random_uuid(),animal,'fuera_zona','Aviso directo previo',
                extensions.ST_Y(exterior),extensions.ST_X(exterior),NULL);
        END IF;
        PERFORM public.registrar_incidencia(reporte,animal,categoria,'Registro de prueba geográfica',
              extensions.ST_Y(punto),extensions.ST_X(punto),NULL);
        IF NOT EXISTS(SELECT 1 FROM public.incidencias WHERE id_incidencia=reporte AND NOT generada_automaticamente AND tipo=categoria)
           OR NOT EXISTS (SELECT 1 FROM public.notificaciones WHERE id_incidencia=reporte)
        THEN RAISE EXCEPTION 'Falta reporte o aviso normal en %',caso; END IF;
        SELECT id_incidencia INTO alerta FROM public.incidencias WHERE id_incidencia_origen=reporte;
        IF (alerta IS NOT NULL) IS DISTINCT FROM se_espera OR
           (SELECT count(*) FROM public.incidencias i WHERE i.id_animal=animal AND i.tipo='fuera_zona'
              AND i.estado IN ('reportada','en_atencion')) <> (CASE WHEN se_espera OR caso IN ('directo','ya_activa') THEN 1 ELSE 0 END)
        THEN RAISE EXCEPTION 'Número de alertas incorrecto en %',caso; END IF;
        IF se_espera THEN
          IF public.alerta_de_mi_incidencia(reporte) IS DISTINCT FROM alerta
             OR NOT EXISTS(SELECT 1 FROM public.incidencias i WHERE i.id_incidencia=alerta
                  AND i.id_avistamiento IS NULL AND i.generada_automaticamente AND i.tipo='fuera_zona'
                  AND extensions.ST_Equals(punto,i.ubicacion) AND i.descripcion LIKE 'Alerta automática%')
             OR (SELECT count(*) FROM public.historial_estados_incidencias WHERE id_incidencia=alerta)<>1
             OR NOT EXISTS(SELECT 1 FROM public.notificaciones WHERE id_incidencia=alerta AND estado_envio='pendiente')
             OR public.incidencia_fcm_disponible(alerta,NULL) IS NOT TRUE
          THEN RAISE EXCEPTION 'Origen, historial o aviso FCM incorrecto en %',caso; END IF;
          PERFORM set_config('request.jwt.claim.sub',otro::text,true);
          IF public.alerta_de_mi_incidencia(reporte) IS NOT NULL THEN RAISE EXCEPTION 'Acceso cruzado a la alerta'; END IF;
          PERFORM set_config('request.jwt.claim.sub',actor::text,true);
        END IF;
        SELECT count(*) INTO n_avisos FROM public.notificaciones WHERE id_incidencia IN (reporte,alerta);
        PERFORM public.registrar_incidencia(reporte,animal,categoria,'Registro de prueba geográfica',
              extensions.ST_Y(punto),extensions.ST_X(punto),NULL);
        IF n_avisos<>(SELECT count(*) FROM public.notificaciones WHERE id_incidencia IN (reporte,alerta))
           OR public.alerta_de_mi_incidencia(reporte) IS DISTINCT FROM alerta
           OR n_vistos<>(SELECT count(*) FROM public.avistamientos WHERE id_animal=animal)
        THEN RAISE EXCEPTION 'Reintento no idempotente o avistamiento artificial en %',caso; END IF;
        IF caso='herido' THEN
          -- Solo reclamar en esta transacción, sin invocar al bot. La ventana
          -- excluye incidencias previas y ningún proceso ve la configuración.
          INSERT INTO privado.configuracion_envio_telegram(id,habilitado,desde) VALUES(1,true,inicio)
            ON CONFLICT(id) DO UPDATE SET habilitado=true,desde=excluded.desde;
          FOR intentos IN 1..2 LOOP
            SELECT * INTO aviso FROM public.reclamar_aviso_telegram_general();
            destino:=CASE WHEN intentos=1 THEN reporte ELSE alerta END;
            IF aviso.id_incidencia IS DISTINCT FROM destino
               OR public.aviso_telegram_disponible(aviso.id_sincronizacion,destino) IS NOT TRUE
            THEN RAISE EXCEPTION 'Falló la reclamación de Telegram %',intentos; END IF;
          END LOOP;
          IF EXISTS(SELECT 1 FROM public.reclamar_aviso_telegram_general()) THEN
            RAISE EXCEPTION 'Reclamación duplicada de Telegram';
          END IF;
          reintento:=gen_random_uuid();
          PERFORM public.registrar_incidencia(reintento,animal,'atencion','Otro reporte fuera de zona',
            extensions.ST_Y(punto),extensions.ST_X(punto),NULL);
          IF public.alerta_de_mi_incidencia(reintento) IS NOT NULL THEN RAISE EXCEPTION 'Automática duplicada'; END IF;
        END IF;
        casos:=casos+1;
        RAISE EXCEPTION USING ERRCODE='ZX120',MESSAGE='Revertir el escenario de prueba';
      EXCEPTION WHEN SQLSTATE 'ZX120' THEN NULL; END;
    END LOOP;
    BEGIN
      PERFORM public.registrar_incidencia(gen_random_uuid(),animal,'herido','Prueba de coordenada inválida',91,0,NULL);
      RAISE EXCEPTION 'Se aceptó una latitud inválida';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
    IF casos<>12 THEN RAISE EXCEPTION 'Pruebas incompletas'; END IF;
    -- Regresión del flujo original de avistamientos con fotografía.
    FOREACH caso IN ARRAY ARRAY['interior','exterior'] LOOP
       v_visto:=gen_random_uuid();
       punto:=CASE WHEN caso='interior' THEN interior ELSE exterior END;
       INSERT INTO public.avistamientos(id_avistamiento,id_animal,id_usuario,fecha_avistamiento,ubicacion)
       VALUES (v_visto,animal,actor,clock_timestamp(),punto);
       IF EXISTS (SELECT 1 FROM public.incidencias WHERE id_avistamiento=v_visto) THEN
           RAISE EXCEPTION 'Alerta prematura antes de la foto';
       END IF;
       INSERT INTO public.fotografias(id_avistamiento,url_fotografia,public_id_cloudinary,subida_por)
       VALUES (v_visto,'https://res.cloudinary.com/pruebas/image/upload/'||v_visto||'.jpg',
               'patitas_espoch/avistamientos/'||actor||'/'||v_visto,actor);
       IF (SELECT count(*) FROM public.incidencias WHERE id_avistamiento=v_visto
            AND tipo='fuera_zona' AND generada_automaticamente AND id_incidencia_origen IS NULL)
            <> (CASE WHEN caso='interior' THEN 0 ELSE 1 END)
       THEN RAISE EXCEPTION 'Regresión en avistamiento con foto %',caso; END IF;
    END LOOP;
    RAISE NOTICE '120 OK | % escenarios, coordenada inválida, reintentos, colas y dos avistamientos con foto. Sin entregas externas.',casos;
END $$;
SET CONSTRAINTS ALL IMMEDIATE;
ROLLBACK;
