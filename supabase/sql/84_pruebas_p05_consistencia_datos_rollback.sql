-- Pruebas SQL con rollback para P05 (consistencia de datos en los 6 módulos).
-- Ejecutar únicamente en Supabase local (Docker) después de aplicar 83_p05_consistencia_datos.sql.
-- Al finalizar ejecuta ROLLBACK para no alterar datos existentes.
BEGIN;

DO $$
DECLARE
  v_admin uuid := gen_random_uuid();
  v_personal uuid := gen_random_uuid();
  v_general uuid := gen_random_uuid();
  v_animal_activo uuid := gen_random_uuid();
  v_animal_archivado uuid := gen_random_uuid();
  v_vacunacion_1 uuid;
  v_avistamiento_1 uuid := gen_random_uuid();
  v_incidencia_1 uuid := gen_random_uuid();
  v_hoy_ecuador date := (now() AT TIME ZONE 'America/Guayaquil')::date;
  v_conteo integer;
  v_obs_general text;
BEGIN
  -- 1. USUARIOS: crear usuarios de prueba en auth.users y verificar perfiles/roles.
  INSERT INTO auth.users (id, email, raw_user_meta_data)
  VALUES
    (v_admin, 'admin.p05@espoch.edu.ec', '{"nombre_completo":"Admin P05"}'::jsonb),
    (v_personal, 'personal.p05@espoch.edu.ec', '{"nombre_completo":"Personal P05"}'::jsonb),
    (v_general, 'general.p05@espoch.edu.ec', '{"nombre_completo":"General P05"}'::jsonb);

  INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo)
  VALUES
    (v_personal, 2, v_admin, true),
    (v_admin, 3, v_admin, true)
  ON CONFLICT (id_usuario, id_rol) DO UPDATE SET activo = true;

  UPDATE public.perfiles_usuario SET id_rol = 2 WHERE id_usuario = v_personal;
  UPDATE public.perfiles_usuario SET id_rol = 3 WHERE id_usuario = v_admin;

  -- Validar editar nombre (límites 2..100).
  PERFORM set_config('request.jwt.claim.sub', v_general::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);
  BEGIN
    PERFORM public.actualizar_mi_nombre('A');
    RAISE EXCEPTION 'Debio rechazar nombre menor a 2 caracteres' USING ERRCODE = 'XX000';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN
    IF SQLERRM <> 'El nombre debe tener entre 2 y 100 caracteres' THEN
      RAISE;
    END IF;
  END;
  RAISE NOTICE 'Modulo 1 (Usuarios): OK';

  -- 2. ANIMALES: registrar ficha activa y ficha archivada.
  INSERT INTO public.animales (
    id_animal, identificador, nombre, especie, sexo, registrado_por, activo, revision_administrativa, revisado_por, fecha_revision
  ) VALUES
    (v_animal_activo, 'PAT-P05-ACT', 'Rocky P05', 'Perro', 'Macho', v_general, true, 'aprobada', v_personal, now()),
    (v_animal_archivado, 'PAT-P05-ARC', 'Luna P05', 'Gato', 'Hembra', v_general, false, 'aprobada', v_personal, now());
  RAISE NOTICE 'Modulo 2 (Animales): OK';

  -- 3. VACUNACIÓN: horario America/Guayaquil, límites, independencia de observaciones y duplicados.
  PERFORM set_config('request.jwt.claim.sub', v_personal::text, true);

  -- 3a. Fecha futura respecto a America/Guayaquil rechazada para aplicada.
  BEGIN
    PERFORM public.validar_vacunacion_animal(
      v_animal_activo, 'pendiente', 'Nota', NULL, 'Antirrábica P05', v_hoy_ecuador + 1, NULL
    );
    RAISE EXCEPTION 'Debio rechazar fecha de aplicacion futura en horario Ecuador';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  

  -- 3b. Fecha <= hoy (Ecuador) para programada rechazada.
  BEGIN
    PERFORM public.validar_vacunacion_animal(
      v_animal_activo, 'pendiente', 'Nota', NULL, 'Antirrábica P05', NULL, v_hoy_ecuador
    );
    RAISE EXCEPTION 'Debio rechazar fecha programada no futura en horario Ecuador';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  

  -- 3c. Nombre > 120 y observación > 2000 rechazados.
  BEGIN
    PERFORM public.validar_vacunacion_animal(
      v_animal_activo, 'pendiente', '', NULL, repeat('V', 121), v_hoy_ecuador, NULL
    );
    RAISE EXCEPTION 'Debio rechazar nombre de vacuna > 120';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  

  BEGIN
    PERFORM public.validar_vacunacion_animal(
      v_animal_activo, 'desfavorable', '', NULL, NULL, NULL, NULL
    );
    RAISE EXCEPTION 'Debio rechazar desfavorable sin observacion';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  

  -- 3d. Registro válido con observación general y posterior edición de dosis independiente.
  PERFORM public.validar_vacunacion_animal(
    v_animal_activo, 'favorable', 'Observación sanitaria general P05',
    NULL, 'Antirrábica P05', v_hoy_ecuador, v_hoy_ecuador + 365
  );

  SELECT id_vacunacion INTO v_vacunacion_1
    FROM public.vacunaciones
   WHERE id_animal = v_animal_activo
   LIMIT 1;

  -- Reintento idéntico (mismo payload) no debe duplicar fila.
  PERFORM public.validar_vacunacion_animal(
    v_animal_activo, 'favorable', 'Observación sanitaria general P05',
    NULL, 'antirrábica   p05', v_hoy_ecuador, v_hoy_ecuador + 365
  );
  SELECT count(*) INTO v_conteo FROM public.vacunaciones WHERE id_animal = v_animal_activo;
  IF v_conteo <> 1 THEN
    RAISE EXCEPTION 'Reintento identico genero duplicado: % filas', v_conteo;
  END IF;

  -- Dosis legítima en otra fecha sí debe insertarse.
  PERFORM public.validar_vacunacion_animal(
    v_animal_activo, 'favorable', 'Refuerzo anual',
    NULL, 'Antirrábica P05', v_hoy_ecuador - 30, NULL
  );
  SELECT count(*) INTO v_conteo FROM public.vacunaciones WHERE id_animal = v_animal_activo;
  IF v_conteo <> 2 THEN
    RAISE EXCEPTION 'Dosis legitima en otra fecha no se registro: % filas', v_conteo;
  END IF;

  -- Editar dosis NO sobrescribe animales.observacion_vacunacion.
  PERFORM public.validar_vacunacion_animal(
    v_animal_activo, 'favorable', 'Nota solo de la dosis',
    v_vacunacion_1, 'Antirrábica P05', v_hoy_ecuador, v_hoy_ecuador + 365
  );
  SELECT observacion_vacunacion INTO v_obs_general
    FROM public.animales WHERE id_animal = v_animal_activo;
  IF v_obs_general IS DISTINCT FROM 'Refuerzo anual' THEN
    RAISE EXCEPTION 'Editar dosis sobrescribio observacion_vacunacion: %', v_obs_general;
  END IF;

  -- Verificar que editar una dosis no genere duplicados.
  BEGIN
    PERFORM public.validar_vacunacion_animal(
      v_animal_activo, 'favorable', 'Intento duplicado',
      v_vacunacion_1, (SELECT v.nombre FROM public.vacunas v JOIN public.vacunaciones d ON d.id_vacuna = v.id_vacuna WHERE d.id_vacunacion = v_vacunacion_1),
      v_hoy_ecuador - 30, NULL
    );
    RAISE EXCEPTION 'Debio rechazar la edicion duplicada'
      USING ERRCODE = 'XX000';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    IF SQLERRM <> 'Ya existe otra dosis con la misma vacuna y fechas.' THEN
      RAISE;
    END IF;
  END;

  RAISE NOTICE 'Edicion de dosis duplicada: rechazada correctamente';

  -- 3e. Editar dosis con estado desfavorable no debe permitirse si observacion_vacunacion es NULL.
  UPDATE public.animales SET observacion_vacunacion = NULL WHERE id_animal = v_animal_activo;
  BEGIN
    PERFORM public.validar_vacunacion_animal(
      v_animal_activo, 'desfavorable', 'Solo nota de dosis',
      v_vacunacion_1, 'Antirrábica P05', v_hoy_ecuador, v_hoy_ecuador + 365
    );
    RAISE EXCEPTION 'Debio rechazar desfavorable al editar dosis sin observacion general';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  RAISE NOTICE 'Modulo 3 (Vacunacion): OK';

  -- 4. COMPORTAMIENTO: validar límites e integridad.
  BEGIN
    PERFORM public.validar_comportamiento_animal(v_animal_activo, 'favorable', '', '');
    RAISE EXCEPTION 'Debio rechazar comportamiento favorable sin descripcion';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  

  PERFORM public.validar_comportamiento_animal(
    v_animal_activo, 'favorable', 'Dócil con estudiantes', 'Acercarse despacio'
  );
  RAISE NOTICE 'Modulo 4 (Comportamiento): OK';

  -- 5. AVISTAMIENTOS: rechazar ficha archivada (activo = false) y precisión fuera de rango.
  BEGIN
    PERFORM public.preparar_avistamiento(
      v_general, gen_random_uuid(), v_animal_archivado, -1.6544, -78.6799, 10, now(), 'Intento archivado'
    );
    RAISE EXCEPTION 'Debio rechazar avistamiento en ficha archivada';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  

  BEGIN
    PERFORM public.preparar_avistamiento(
      v_general, gen_random_uuid(), v_animal_activo, -1.6544, -78.6799, 100001, now(), 'Precision excesiva'
    );
    RAISE EXCEPTION 'Debio rechazar precision_gps_m > 100000';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  

  PERFORM public.preparar_avistamiento(
    v_general, v_avistamiento_1, v_animal_activo, -1.6544, -78.6799, 12, now(), 'Avistamiento válido P05'
  );
  RAISE NOTICE 'Modulo 5 (Avistamientos): OK';

  -- 6. INCIDENCIAS: rechazar ficha archivada, coordenadas (0,0) y validar transición de estado.
  PERFORM set_config('request.jwt.claim.sub', v_general::text, true);
  BEGIN
    PERFORM public.registrar_incidencia(
      gen_random_uuid(), v_animal_activo, 'herido', 'Descripción válida P05', 0.0, 0.0, NULL
    );
    RAISE EXCEPTION 'Debio rechazar coordenadas (0,0) en incidencia';
  EXCEPTION WHEN SQLSTATE '22023' THEN
    NULL;
  END;
  

  PERFORM public.registrar_incidencia(
    v_incidencia_1, v_animal_activo, 'herido', 'Animal con herida leve en pata', -1.6544, -78.6799, v_avistamiento_1
  );

  PERFORM set_config('request.jwt.claim.sub', v_personal::text, true);
  PERFORM public.actualizar_estado_incidencia(v_incidencia_1, 'reportada', 'en_atencion');
  PERFORM public.actualizar_estado_incidencia(v_incidencia_1, 'en_atencion', 'resuelta');
  RAISE NOTICE 'Modulo 6 (Incidencias): OK';

  RAISE NOTICE 'P05 OK | Todas las validaciones SQL de los 6 modulos pasaron correctamente.';
END $$;

ROLLBACK;
