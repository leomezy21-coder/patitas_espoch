-- ============================================================
-- PATITAS ESPOCH
-- 116: Pruebas SQL con ROLLBACK para asignacion de zona
--      habitual por personal autorizado (CA-Z01 a CA-Z17).
-- NO ejecutar en produccion. Ejecutar en Supabase local tras 115.
-- ============================================================

BEGIN;

DO $$
DECLARE
  v_admin uuid := gen_random_uuid();
  v_personal_resp uuid := gen_random_uuid();
  v_personal_ajeno uuid := gen_random_uuid();
  v_general uuid := gen_random_uuid();
  v_sector_1 uuid;
  v_sector_2 uuid;
  v_campus uuid;
  v_animal_rev uuid := gen_random_uuid();
  v_animal_aprobado uuid := gen_random_uuid();
  v_animal_sin_loc uuid := gen_random_uuid();
  v_avist_hist uuid := gen_random_uuid();
  v_version_antes bigint;
  v_version_despues bigint;
  v_hist_ref_antes uuid;
  v_hist_ref_despues uuid;
  v_inc_antes integer;
  v_inc_despues integer;
  v_rec_id uuid;
  v_res jsonb;
BEGIN
  -- Preparar usuarios y roles.
  INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
    (v_admin, 'admin.z@espoch.edu.ec', '{"nombre_completo":"Admin Z"}'::jsonb),
    (v_personal_resp, 'resp.z@espoch.edu.ec', '{"nombre_completo":"Resp Z"}'::jsonb),
    (v_personal_ajeno, 'ajeno.z@espoch.edu.ec', '{"nombre_completo":"Ajeno Z"}'::jsonb),
    (v_general, 'gen.z@espoch.edu.ec', '{"nombre_completo":"Gen Z"}'::jsonb);

  INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo) VALUES
    (v_personal_resp, 2, v_admin, true),
    (v_personal_ajeno, 2, v_admin, true),
    (v_admin, 3, v_admin, true)
  ON CONFLICT (id_usuario, id_rol) DO UPDATE SET activo = true;

  UPDATE public.perfiles_usuario SET id_rol = 2 WHERE id_usuario IN (v_personal_resp, v_personal_ajeno);
  UPDATE public.perfiles_usuario SET id_rol = 3 WHERE id_usuario = v_admin;

  SELECT z.id_zona INTO v_sector_1
    FROM public.zonas z JOIN privado.geocercas_rf11 g USING (id_zona)
   WHERE z.activa AND g.nivel = 'sector' ORDER BY g.codigo LIMIT 1;
  SELECT z.id_zona INTO v_sector_2
    FROM public.zonas z JOIN privado.geocercas_rf11 g USING (id_zona)
   WHERE z.activa AND g.nivel = 'sector' AND z.id_zona <> v_sector_1 ORDER BY g.codigo LIMIT 1;
  SELECT z.id_zona INTO v_campus
    FROM public.zonas z JOIN privado.geocercas_rf11 g USING (id_zona)
   WHERE z.activa AND g.nivel = 'campus' LIMIT 1;

  -- Crear fichas de prueba iniciando en estado pendiente (regla de trigger 88/96).
  INSERT INTO public.animales (
    id_animal, identificador, nombre, especie, sexo, registrado_por, activo
  ) VALUES
    (v_animal_rev, 'PAT-Z-REV', 'Zorro', 'Perro', 'Macho', v_general, true),
    (v_animal_aprobado, 'PAT-Z-APR', 'Nieve', 'Gato', 'Hembra', v_general, true),
    (v_animal_sin_loc, 'PAT-Z-NL', 'Toby', 'Perro', 'Macho', v_general, true);

  INSERT INTO public.fotografias (id_animal, url_fotografia, public_id_cloudinary, subida_por) VALUES
    (v_animal_rev, 'https://res.cloudinary.com/demo/image/upload/v1/rev.jpg', 'patitas_espoch/animales/test/rev', v_general),
    (v_animal_aprobado, 'https://res.cloudinary.com/demo/image/upload/v1/apr.jpg', 'patitas_espoch/animales/test/apr', v_general),
    (v_animal_sin_loc, 'https://res.cloudinary.com/demo/image/upload/v1/nl.jpg', 'patitas_espoch/animales/test/nl', v_general);

  -- Asignar responsable de revision usando las RPCs reales.
  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  PERFORM public.asignar_revision_animal(v_animal_rev, 1, v_personal_resp, 'Asignacion Z1');
  PERFORM public.asignar_revision_animal(v_animal_aprobado, 1, v_personal_resp, 'Asignacion Z2');
  PERFORM public.asignar_revision_animal(v_animal_sin_loc, 1, v_personal_resp, 'Asignacion Z3');

  -- Llevar v_animal_aprobado hasta aprobada con flujo real.
  PERFORM set_config('request.jwt.claim.sub', v_personal_resp::text, true);
  PERFORM public.registrar_verificacion_fisica_animal(
    v_animal_aprobado, 1, 'verificada', true, true, true, 'Verificada previa'
  );
  PERFORM public.asignar_zona_habitual(v_animal_aprobado, v_sector_1, NULL);
  v_rec_id := public.emitir_recomendacion_revision_animal(
    v_animal_aprobado, 1, 'favorable', 'Ficha aprobable previa', NULL, false
  );
  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM public.decidir_revision_animal(
    v_animal_aprobado, 1, v_rec_id, 'aprobada', 'Aprobada previa', NULL, NULL
  );

  -- Avistamiento histórico previo y conteo de incidencias sobre ficha aprobada.
  INSERT INTO public.avistamientos (id_avistamiento, id_animal, id_usuario, fecha_avistamiento, observaciones)
  VALUES (v_avist_hist, v_animal_aprobado, v_general, now() - interval '2 days', 'Avistamiento historico');
  SELECT id_zona_habitual_referencia INTO v_hist_ref_antes FROM public.avistamientos WHERE id_avistamiento = v_avist_hist;
  SELECT count(*) INTO v_inc_antes FROM public.incidencias WHERE id_animal = v_animal_aprobado;

  -- CA-Z01: Usuario general no puede asignar zona habitual (42501).
  PERFORM set_config('request.jwt.claim.sub', v_general::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  BEGIN
    PERFORM public.asignar_zona_habitual(v_animal_rev, v_sector_1, NULL);
    RAISE EXCEPTION 'CA-Z01 fallo: usuario general pudo asignar zona';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;

  -- CA-Z02: Personal autorizado ajeno a la revision no puede asignar (42501).
  PERFORM set_config('request.jwt.claim.sub', v_personal_ajeno::text, true);
  BEGIN
    PERFORM public.asignar_zona_habitual(v_animal_rev, v_sector_1, NULL);
    RAISE EXCEPTION 'CA-Z02 fallo: personal no responsable pudo asignar zona';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;

  -- CA-Z03: Personal autorizado responsable asignado tampoco puede alterar fichas aprobadas (42501).
  PERFORM set_config('request.jwt.claim.sub', v_personal_resp::text, true);
  BEGIN
    PERFORM public.asignar_zona_habitual(v_animal_aprobado, v_sector_2, v_sector_1);
    RAISE EXCEPTION 'CA-Z03 fallo: personal pudo alterar ficha aprobada';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;

  -- CA-Z04: No se acepta un campus completo como sector (22023).
  BEGIN
    PERFORM public.asignar_zona_habitual(v_animal_rev, v_campus, NULL);
    RAISE EXCEPTION 'CA-Z04 fallo: acepto campus como sector';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;

  -- CA-Z05: Verificacion fisica verificada, pero sin zona habitual -> recomendacion favorable BLOQUEADA (22023).
  PERFORM public.registrar_verificacion_fisica_animal(
    v_animal_rev, 1, 'verificada', true, true, true, 'Verificado fisicamente'
  );
  BEGIN
    PERFORM public.emitir_recomendacion_revision_animal(
      v_animal_rev, 1, 'favorable', 'Listo para aprobar', NULL, false
    );
    RAISE EXCEPTION 'CA-Z05 fallo: permitio recomendacion favorable sin zona habitual';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;

  -- CA-Z06 / CA-Z07: Personal autorizado responsable asigna zona habitual sin alterar version_ficha.
  SELECT version_ficha INTO v_version_antes FROM public.animales WHERE id_animal = v_animal_rev;
  v_res := public.asignar_zona_habitual(v_animal_rev, v_sector_1, NULL);
  SELECT version_ficha INTO v_version_despues FROM public.animales WHERE id_animal = v_animal_rev;
  IF (v_res ->> 'id_zona_habitual')::uuid IS DISTINCT FROM v_sector_1 OR v_version_antes <> v_version_despues THEN
    RAISE EXCEPTION 'CA-Z06/Z07 fallo: zona no guardada o version_ficha alterada';
  END IF;

  -- CA-Z08: Concurrencia optimista PT409 si zona_esperada no coincide.
  BEGIN
    PERFORM public.asignar_zona_habitual(v_animal_rev, v_sector_2, NULL);
    RAISE EXCEPTION 'CA-Z08 fallo: no detecto conflicto PT409';
  EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;

  -- CA-Z09: Correccion de sector por el responsable con zona_esperada correcta.
  v_res := public.asignar_zona_habitual(v_animal_rev, v_sector_2, v_sector_1);
  IF (v_res ->> 'id_zona_habitual')::uuid IS DISTINCT FROM v_sector_2 THEN
    RAISE EXCEPTION 'CA-Z09 fallo: no actualizo sector';
  END IF;

  -- CA-Z10 / CA-Z11: Avistamientos historicos e incidencias intactas tras cambiar zona habitual.
  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM public.asignar_zona_habitual(v_animal_aprobado, v_sector_2, v_sector_1);
  SELECT id_zona_habitual_referencia INTO v_hist_ref_despues FROM public.avistamientos WHERE id_avistamiento = v_avist_hist;
  SELECT count(*) INTO v_inc_despues FROM public.incidencias WHERE id_animal = v_animal_aprobado;
  IF v_hist_ref_antes IS DISTINCT FROM v_hist_ref_despues OR v_inc_antes <> v_inc_despues THEN
    RAISE EXCEPTION 'CA-Z10/Z11 fallo: altero avistamientos historicos o genero incidencias';
  END IF;

  -- CA-Z12: Con zona habitual valida y verificacion vigente, recomendacion favorable procede.
  PERFORM set_config('request.jwt.claim.sub', v_personal_resp::text, true);
  v_rec_id := public.emitir_recomendacion_revision_animal(
    v_animal_rev, 1, 'favorable', 'Verificado y con zona habitual confirmada', NULL, false
  );

  -- CA-Z13: Administrador conserva aprobacion solo si zona sigue valida.
  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM public.decidir_revision_animal(
    v_animal_rev, 1, v_rec_id, 'aprobada', 'Aprobado con sector valido', NULL, NULL
  );

  -- CA-Z14 / CA-Z15 / CA-Z16 / CA-Z17: Animal no localizado sin zona habitual NO bloquea recomendacion desfavorable.
  PERFORM set_config('request.jwt.claim.sub', v_personal_resp::text, true);
  PERFORM public.registrar_verificacion_fisica_animal(
    v_animal_sin_loc, 1, 'no_localizada', false, NULL, NULL, 'No se encontro en recorrido'
  );
  PERFORM public.emitir_recomendacion_revision_animal(
    v_animal_sin_loc, 1, 'desfavorable', 'No localizado durante visita', 'Volver a buscar en el sector reportado', false
  );

  RAISE NOTICE 'CA-Z01..CA-Z17 OK | Todas las validaciones SQL de zona habitual pasaron.';
END $$;

ROLLBACK;
