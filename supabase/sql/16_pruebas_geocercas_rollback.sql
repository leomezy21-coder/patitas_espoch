-- Ejecutar DESPUES del 15 como postgres en SQL Editor de patitas-espoch.
-- Todas las cuentas, animales y reportes de prueba se revierten con ROLLBACK.
BEGIN;
SET LOCAL statement_timeout='60s';
DO $$
DECLARE z record; c record; punto extensions.geometry; admin_id uuid:=gen_random_uuid();
 general_id uuid:=gen_random_uuid(); personal_id uuid:=gen_random_uuid(); animal_id uuid:=gen_random_uuid();
 animal_id_b uuid:=gen_random_uuid();
 v_version bigint;
 v_recomendacion uuid;
BEGIN
    PERFORM set_config(
        'patitas_test_aud07.animal_id_b',
        animal_id_b::text,
        true
    );
 IF (SELECT count(*) FROM privado.geocercas_rf11)<>19 THEN RAISE EXCEPTION 'No hay 19 geocercas'; END IF;
 FOR z IN SELECT zonas.*,g.nivel FROM public.zonas zonas JOIN privado.geocercas_rf11 g USING(id_zona) LOOP
  punto:=extensions.ST_PointOnSurface(z.geometria);
  SELECT * INTO c FROM privado.clasificar_geocercas_rf11(punto);
  IF c.dentro IS DISTINCT FROM true THEN RAISE EXCEPTION 'Punto interior no clasificado: %',z.nombre; END IF;
  IF z.nivel='sector' AND c.id_sector IS DISTINCT FROM z.id_zona THEN
   RAISE EXCEPTION 'Sector interior incorrecto: %',z.nombre; END IF;
 END LOOP;
 SELECT * INTO c FROM privado.clasificar_geocercas_rf11(extensions.ST_SetSRID(extensions.ST_MakePoint(0,0),4326));
 IF c.dentro IS DISTINCT FROM false OR c.id_sector IS NOT NULL OR c.id_campus IS NOT NULL THEN RAISE EXCEPTION 'Exterior incorrecto'; END IF;
 SELECT * INTO c FROM privado.clasificar_geocercas_rf11(NULL);
 IF c.dentro IS NOT NULL THEN RAISE EXCEPTION 'NULL interpretado como dentro/fuera'; END IF;
 -- Un vertice del perimetro Matriz pertenece a la sede.
 SELECT extensions.ST_PointN(extensions.ST_ExteriorRing(geometria),1) INTO punto FROM public.zonas
 WHERE id_zona='7a43d9a5-6861-4b12-833d-35023f502fae';
 SELECT * INTO c FROM privado.clasificar_geocercas_rf11(punto);
 IF c.dentro IS DISTINCT FROM true THEN RAISE EXCEPTION 'Borde exterior excluido'; END IF;
 -- Borde compartido: resultado estable y sin impedir la comparacion por ST_Covers.
 SELECT extensions.ST_PointOnSurface(extensions.ST_Intersection(a.geometria,b.geometria)) INTO punto
 FROM public.zonas a JOIN privado.geocercas_rf11 ga ON ga.id_zona=a.id_zona
 JOIN privado.geocercas_rf11 gb ON gb.sede=ga.sede AND gb.nivel='sector' AND gb.id_zona>ga.id_zona
 JOIN public.zonas b ON b.id_zona=gb.id_zona
 WHERE ga.nivel='sector' AND extensions.ST_Intersects(a.geometria,b.geometria)
 AND NOT extensions.ST_IsEmpty(extensions.ST_Intersection(a.geometria,b.geometria)) LIMIT 1;
 IF punto IS NULL THEN RAISE EXCEPTION 'No se encontro borde compartido de prueba'; END IF;
 SELECT * INTO c FROM privado.clasificar_geocercas_rf11(punto);
 IF c.id_sector IS NULL OR NOT EXISTS(SELECT 1 FROM public.zonas WHERE id_zona=c.id_sector
 AND extensions.ST_Covers(geometria,punto)) THEN RAISE EXCEPTION 'Borde compartido sin sector'; END IF;
 SELECT extensions.ST_PointOnSurface(extensions.ST_Difference(p.geometria,
 (SELECT extensions.ST_UnaryUnion(extensions.ST_Collect(s.geometria)) FROM public.zonas s
 JOIN privado.geocercas_rf11 g USING(id_zona) WHERE g.sede='tunshi' AND g.nivel='sector'))) INTO punto
 FROM public.zonas p JOIN privado.geocercas_rf11 g USING(id_zona) WHERE g.sede='tunshi' AND g.nivel='campus';
 SELECT * INTO c FROM privado.clasificar_geocercas_rf11(punto);
 IF c.dentro IS DISTINCT FROM true OR c.id_sector IS NOT NULL THEN RAISE EXCEPTION 'Hueco Tunshi no conservado'; END IF;
 INSERT INTO auth.users(id,email) VALUES(admin_id,'rf11-'||admin_id||'@espoch.edu.ec'),
 (general_id,'rf11-'||general_id||'@espoch.edu.ec'),(personal_id,'rf11-'||personal_id||'@espoch.edu.ec');
 -- Asignar roles antes de seleccionarlos.
 INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo)
 VALUES
   (admin_id, 2, admin_id, true),
    (admin_id, 3, admin_id, true),
   (personal_id, 2, admin_id, true)
 ON CONFLICT (id_usuario, id_rol)
 DO UPDATE SET activo = true;

 UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=admin_id;
 UPDATE public.perfiles_usuario SET id_rol=2 WHERE id_usuario=personal_id;
     PERFORM set_config('request.jwt.claim.sub', general_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', general_id,
            'role', 'service_role'
        )::text,
        true
    );

    SET LOCAL ROLE service_role;

    PERFORM public.registrar_animal_con_foto(
        general_id,
        animal_id,
        'Prueba temporal RF11',
        'Perro',
        '',
        'Macho',
        'Prueba que se revierte',
        'https://res.cloudinary.com/prueba/image/upload/rf11.png',
        'patitas_espoch/animales/'
            || general_id::text || '/'
            || animal_id::text
    );

    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', personal_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', personal_id,
            'role', 'authenticated'
        )::text,
        true
    );

    SELECT version_ficha INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = animal_id;

    SET LOCAL ROLE authenticated;

    PERFORM public.tomar_revision_animal(
        animal_id, v_version
    );

    RESET ROLE;

    SELECT version_ficha INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = animal_id;

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_verificacion_fisica_animal(
        animal_id,
        v_version,
        'verificada',
        true,
        true,
        true,
        'Verificacion temporal AUD07'
    );

    PERFORM public.emitir_recomendacion_revision_animal(
        animal_id,
        v_version,
        'favorable',
        'Recomendacion temporal AUD07',
        NULL
    );

    RESET ROLE;

    SELECT id_recomendacion INTO STRICT v_recomendacion
    FROM public.recomendaciones_revision_animales
    WHERE id_animal = animal_id;

    SELECT version_ficha INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = animal_id;

    PERFORM set_config('request.jwt.claim.sub', admin_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', admin_id,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.decidir_revision_animal(
        animal_id,
        v_version,
        v_recomendacion,
        'aprobada',
        'Aprobacion temporal AUD07',
        NULL,
        NULL
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = animal_id
          AND revision_administrativa = 'aprobada'
          AND activo IS TRUE
          AND eliminado IS FALSE
    ) THEN
        RAISE EXCEPTION 'AUD07: ficha temporal no aprobada';
    END IF;

    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.role', '', true);
    PERFORM set_config('request.jwt.claims', '{}', true);

PERFORM set_config('request.jwt.claim.sub', general_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'service_role', true);
    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', general_id,
            'role', 'service_role'
        )::text,
        true
    );

    SET LOCAL ROLE service_role;

    PERFORM public.registrar_animal_con_foto(
        general_id,
        animal_id_b,
        'Prueba temporal RF13',
        'Perro',
        '',
        'Macho',
        'Prueba que se revierte',
        'https://res.cloudinary.com/prueba/image/upload/rf13.png',
        'patitas_espoch/animales/'
            || general_id::text || '/'
            || animal_id_b::text
    );

    RESET ROLE;
    PERFORM set_config('request.jwt.claim.sub', personal_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', personal_id,
            'role', 'authenticated'
        )::text,
        true
    );

    SELECT version_ficha INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = animal_id_b;

    SET LOCAL ROLE authenticated;

    PERFORM public.tomar_revision_animal(
        animal_id_b, v_version
    );

    RESET ROLE;

    SELECT version_ficha INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = animal_id_b;

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_verificacion_fisica_animal(
        animal_id_b,
        v_version,
        'verificada',
        true,
        true,
        true,
        'Verificacion temporal AUD07'
    );

    PERFORM public.emitir_recomendacion_revision_animal(
        animal_id_b,
        v_version,
        'favorable',
        'Recomendacion temporal AUD07',
        NULL
    );

    RESET ROLE;

    SELECT id_recomendacion INTO STRICT v_recomendacion
    FROM public.recomendaciones_revision_animales
    WHERE id_animal = animal_id_b;

    SELECT version_ficha INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = animal_id_b;

    PERFORM set_config('request.jwt.claim.sub', admin_id::text, true);
    PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', admin_id,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.decidir_revision_animal(
        animal_id_b,
        v_version,
        v_recomendacion,
        'aprobada',
        'Aprobacion temporal AUD07',
        NULL,
        NULL
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = animal_id_b
          AND revision_administrativa = 'aprobada'
          AND activo IS TRUE
          AND eliminado IS FALSE
    ) THEN
        RAISE EXCEPTION 'AUD07: ficha temporal no aprobada';
    END IF;

    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claim.role', '', true);
    PERFORM set_config('request.jwt.claims', '{}', true);
 PERFORM set_config('rf11.admin',admin_id::text,true);
 PERFORM set_config('rf11.general',general_id::text,true);
 PERFORM set_config('rf11.personal',personal_id::text,true);
 PERFORM set_config('rf11.animal',animal_id::text,true);
END $$;
SET LOCAL ROLE authenticated;
DO $$
DECLARE actor text; sector uuid; sede uuid; animal_id uuid:=current_setting('rf11.animal')::uuid; datos jsonb;
BEGIN
 PERFORM set_config('request.jwt.claim.sub',current_setting('rf11.general'),true);
 datos:=public.listar_geocercas();
 IF jsonb_array_length(datos)<>19 THEN RAISE EXCEPTION 'Catalogo incompleto'; END IF;
 SELECT (x->>'id_zona')::uuid INTO sector FROM jsonb_array_elements(datos) x WHERE x->>'nivel'='sector' AND x->>'sede'='matriz' LIMIT 1;
 SELECT (x->>'id_zona')::uuid INTO sede FROM jsonb_array_elements(datos) x WHERE x->>'nivel'='campus' LIMIT 1;
 PERFORM set_config('rf11.sector',sector::text,true);
 FOREACH actor IN ARRAY ARRAY[current_setting('rf11.general'),current_setting('rf11.personal'),''] LOOP
  PERFORM set_config('request.jwt.claim.sub',actor,true);
  BEGIN
   PERFORM public.asignar_zona_habitual(animal_id,sector,NULL);
   RAISE EXCEPTION 'Permiso de escritura indebidamente concedido';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 PERFORM set_config('request.jwt.claim.sub',current_setting('rf11.admin'),true);
 datos:=public.asignar_zona_habitual(animal_id,sector,NULL);
 IF datos->>'id_zona_habitual' IS DISTINCT FROM sector::text THEN RAISE EXCEPTION 'No asigno zona'; END IF;
 BEGIN
  PERFORM public.asignar_zona_habitual(animal_id,sede,sector);
  RAISE EXCEPTION 'Permitio asignar un perimetro como sector';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN
  PERFORM public.asignar_zona_habitual(animal_id,NULL,NULL);
  RAISE EXCEPTION 'No detecto zona obsoleta';
 EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
END $$;
RESET ROLE;
DO $$
DECLARE
    animal_id_b uuid :=
        current_setting(
            'patitas_test_aud07.animal_id_b'
        )::uuid; animal_id uuid:=current_setting('rf11.animal')::uuid; sector uuid:=current_setting('rf11.sector')::uuid;
 usuario uuid:=current_setting('rf11.general')::uuid; av uuid; otro uuid; punto extensions.geometry; r record;
BEGIN
 SELECT extensions.ST_PointOnSurface(geometria) INTO punto FROM public.zonas WHERE id_zona=sector;
 INSERT INTO public.avistamientos(id_animal,id_usuario,ubicacion,fecha_avistamiento)
 VALUES(animal_id,usuario,punto,clock_timestamp()) RETURNING id_avistamiento INTO av;
 SELECT * INTO r FROM public.avistamientos WHERE id_avistamiento=av;
 IF r.id_zona_habitual_referencia IS DISTINCT FROM sector OR r.fuera_zona_habitual IS DISTINCT FROM false
 THEN RAISE EXCEPTION 'Fallo comparacion interior'; END IF;
 UPDATE public.avistamientos SET ubicacion=extensions.ST_SetSRID(extensions.ST_MakePoint(0,0),4326) WHERE id_avistamiento=av;
 IF NOT (SELECT fuera_zona_habitual FROM public.avistamientos WHERE id_avistamiento=av) THEN RAISE EXCEPTION 'Fallo comparacion exterior'; END IF;
 -- Una nueva asignacion no debe reescribir las comparaciones ya guardadas.
 UPDATE public.animales SET id_zona_habitual=NULL WHERE id_animal=animal_id;
 IF (SELECT id_zona_habitual_referencia FROM public.avistamientos WHERE id_avistamiento=av) IS DISTINCT FROM sector
 THEN RAISE EXCEPTION 'Se modifico la referencia historica'; END IF;
 UPDATE public.animales SET id_zona_habitual=sector WHERE id_animal=animal_id;
 INSERT INTO public.avistamientos(id_animal,id_usuario,ubicacion,fecha_avistamiento)
 VALUES(animal_id,usuario,punto,clock_timestamp()-interval '1 day') RETURNING id_avistamiento INTO otro;
 IF (SELECT fuera_zona_habitual IS NOT NULL FROM public.avistamientos WHERE id_avistamiento=otro)
 THEN RAISE EXCEPTION 'Asignacion futura usada en reporte pasado'; END IF;
 -- Correccion de identidad por RF-13: la referencia anterior se borra, no se hereda.
 -- RF13: la desvinculacion nula no esta permitida
-- por el contrato actual de disponibilidad.

BEGIN
    UPDATE public.avistamientos
    SET id_animal = NULL
    WHERE id_avistamiento = av;

    RAISE EXCEPTION
        'AUD07-RF13-01: se permitio una identidad nula';

EXCEPTION
    WHEN SQLSTATE '22023' THEN
        IF SQLERRM IS DISTINCT FROM
            'La ficha debe estar activa y aprobada.'
        THEN
            RAISE;
        END IF;
END;

IF NOT EXISTS (
    SELECT 1
    FROM public.avistamientos
    WHERE id_avistamiento = av
      AND id_animal = animal_id
) THEN
    RAISE EXCEPTION
        'AUD07-RF13-01: cambio residual tras rechazo';
END IF;

RAISE NOTICE 'AUD07-RF13-01: OK';

-- RF13: reasignar a otra ficha aprobada.
-- La nueva ficha no debe tener zona habitual.

IF NOT EXISTS (
    SELECT 1
    FROM public.animales
    WHERE id_animal = animal_id_b
      AND activo IS TRUE
      AND eliminado IS FALSE
      AND revision_administrativa = 'aprobada'
      AND id_zona_habitual IS NULL
) THEN
    RAISE EXCEPTION
        'AUD07-RF13-02: segunda ficha incorrecta';
END IF;

UPDATE public.avistamientos
SET id_animal = animal_id_b
WHERE id_avistamiento = av;

IF NOT EXISTS (
    SELECT 1
    FROM public.avistamientos
    WHERE id_avistamiento = av
      AND id_animal = animal_id_b
) THEN
    RAISE EXCEPTION
        'AUD07-RF13-02: identidad no reasignada';
END IF;

RAISE NOTICE 'AUD07-RF13-02: OK';
 SELECT * INTO r FROM public.avistamientos WHERE id_avistamiento=av;
 IF r.id_zona_habitual_referencia IS NOT NULL OR r.fuera_zona_habitual IS NOT NULL OR r.dentro_campus IS DISTINCT FROM false
 THEN RAISE EXCEPTION 'Correccion de identidad conserva referencia incorrecta'; END IF;

RAISE NOTICE 'AUD07-RF13-03: OK';
 IF has_function_privilege('anon','public.listar_geocercas()','EXECUTE') OR
 has_function_privilege('anon','public.asignar_zona_habitual(uuid,uuid,uuid)','EXECUTE') OR
 has_table_privilege('authenticated','privado.geocercas_rf11','INSERT,UPDATE,DELETE') THEN RAISE EXCEPTION 'Permisos incorrectos'; END IF;
END $$;
SELECT 'Pruebas RF10/RF11 aprobadas; se revierten todos los datos de prueba.' AS resultado;
ROLLBACK;
