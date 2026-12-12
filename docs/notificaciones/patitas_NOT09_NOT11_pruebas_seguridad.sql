-- Patitas ESPOCH | NOT-09/11 | Prueba funcional de las RPC.
-- Ejecutar el archivo completo SOLO en un entorno de pruebas, desde SQL Editor
-- como postgres. Usar dos perfiles ACTIVOS dedicados a pruebas, distintos,
-- sin notificaciones previas. No usar cuentas de usuarios reales.
-- Sustituir los dos NULL::uuid del bloque DECLARE por los UUID entre comillas.
-- No se crean cuentas ni se envian notificaciones push: los avisos simulados
-- no tienen incidencia/avistamiento y su estado de envio es NULL.
-- Todas las escrituras se revierten incluso cuando las pruebas pasan.
-- No hay COMMIT. Si se produce un error, ejecutar ROLLBACK si procede.

DO $pruebas$
DECLARE
  usuario_a uuid := NULL::uuid; -- 'UUID_DEL_PERFIL_DE_PRUEBA_A'::uuid
  usuario_b uuid := NULL::uuid; -- 'UUID_DEL_PERFIL_DE_PRUEBA_B'::uuid
  leida_a1 uuid := pg_catalog.gen_random_uuid();
  leida_a2 uuid := pg_catalog.gen_random_uuid();
  pendiente_a uuid := pg_catalog.gen_random_uuid();
  leida_b uuid := pg_catalog.gen_random_uuid();
  inexistente uuid := pg_catalog.gen_random_uuid();
  restriccion text;
BEGIN
  IF current_user <> 'postgres' OR session_user <> 'postgres' THEN
    RAISE EXCEPTION 'Ejecutar como postgres en SQL Editor.';
  END IF;
  IF usuario_a IS NULL OR usuario_b IS NULL OR usuario_a = usuario_b THEN
    RAISE EXCEPTION 'Configura dos UUID distintos de perfiles de prueba activos.';
  END IF;
  IF (SELECT count(*) FROM public.perfiles_usuario
      WHERE id_usuario IN (usuario_a, usuario_b) AND activo IS TRUE) <> 2 THEN
    RAISE EXCEPTION 'Ambos perfiles de prueba deben existir y estar activos.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.notificaciones WHERE id_usuario IN (usuario_a, usuario_b)) THEN
    RAISE EXCEPTION 'Usa perfiles de prueba sin notificaciones previas. No se modifico nada.';
  END IF;
  IF pg_catalog.has_function_privilege('anon', 'public.patitas_eliminar_notificacion_leida(uuid)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', 'public.patitas_eliminar_notificaciones_leidas()', 'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role', 'public.patitas_eliminar_notificacion_leida(uuid)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role', 'public.patitas_eliminar_notificaciones_leidas()', 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated', 'public.patitas_eliminar_notificacion_leida(uuid)', 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated', 'public.patitas_eliminar_notificaciones_leidas()', 'EXECUTE')
     OR pg_catalog.has_any_column_privilege('authenticated', 'public.notificaciones', 'UPDATE')
     OR pg_catalog.has_table_privilege('authenticated', 'public.notificaciones', 'DELETE') THEN
    RAISE EXCEPTION 'Permisos efectivos inesperados.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_constraint
      WHERE conrelid = 'public.notificaciones'::regclass
        AND conname = 'notificaciones_eliminada_solo_leida' AND convalidated) THEN
    RAISE EXCEPTION 'Falta la restriccion validada.';
  END IF;
  IF pg_catalog.strpos(pg_catalog.pg_get_functiondef('privado.proteger_actualizacion_notificacion()'::regprocedure),
      'NEW.eliminada_en IS DISTINCT FROM OLD.eliminada_en') = 0 THEN
    RAISE EXCEPTION 'No se encontro la proteccion esperada del nuevo campo.';
  END IF;
  IF privado.notificacion_referencia_vigente(NULL::uuid, NULL::uuid) IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'No se pueden usar avisos simulados sin referencias.';
  END IF;

  -- Subtransaccion: toda la prueba se revierte al lanzar PZ001 al final.
  BEGIN
    INSERT INTO public.notificaciones
      (id_notificacion, id_usuario, titulo, mensaje, leida, fecha_envio)
    VALUES
      (leida_a1, usuario_a, 'NOT prueba temporal A1', 'Prueba SQL', true, statement_timestamp()),
      (leida_a2, usuario_a, 'NOT prueba temporal A2', 'Prueba SQL', true, statement_timestamp()),
      (pendiente_a, usuario_a, 'NOT prueba temporal A3', 'Prueba SQL', false, statement_timestamp()),
      (leida_b, usuario_b, 'NOT prueba temporal B1', 'Prueba SQL', true, statement_timestamp());

    -- Comprobar la restriccion fisica con el rol propietario.
    BEGIN
      UPDATE public.notificaciones SET eliminada_en = statement_timestamp()
      WHERE id_notificacion = pendiente_a;
      RAISE EXCEPTION 'La restriccion permitio retirar un aviso no leido.';
    EXCEPTION WHEN check_violation THEN
      GET STACKED DIAGNOSTICS restriccion = CONSTRAINT_NAME;
      IF restriccion IS DISTINCT FROM 'notificaciones_eliminada_solo_leida' THEN
        RAISE EXCEPTION 'Fallo una restriccion distinta: %', restriccion;
      END IF;
    END;

    PERFORM set_config('request.jwt.claim.sub', usuario_a::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',usuario_a::text,'role','authenticated')::text, true);
    EXECUTE 'SET LOCAL ROLE authenticated';
    IF current_user <> 'authenticated' OR auth.uid() IS DISTINCT FROM usuario_a THEN
      RAISE EXCEPTION 'No se pudo simular la sesion de A.';
    END IF;
    IF (SELECT count(*) FROM public.notificaciones WHERE id_notificacion IN (leida_a1,leida_a2,pendiente_a,leida_b)) <> 3
       OR EXISTS (SELECT 1 FROM public.notificaciones WHERE id_notificacion = leida_b) THEN
      RAISE EXCEPTION 'RLS no aisla correctamente las notificaciones de A y B.';
    END IF;
    IF public.patitas_eliminar_notificacion_leida(pendiente_a) IS DISTINCT FROM false
       OR public.patitas_eliminar_notificacion_leida(leida_b) IS DISTINCT FROM false
       OR public.patitas_eliminar_notificacion_leida(inexistente) IS DISTINCT FROM false THEN
      RAISE EXCEPTION 'La RPC individual permitio una eliminacion no autorizada.';
    END IF;
    IF public.patitas_eliminar_notificacion_leida(leida_a1) IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'La eliminacion individual propia fallo.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.notificaciones WHERE id_notificacion = leida_a1 AND eliminada_en IS NOT NULL AND leida IS TRUE) THEN
      RAISE EXCEPTION 'No se guardo la eliminacion logica individual.';
    END IF;
    IF public.patitas_eliminar_notificacion_leida(leida_a1) IS DISTINCT FROM false THEN
      RAISE EXCEPTION 'La eliminacion individual repetida debe devolver false.';
    END IF;
    IF public.patitas_eliminar_notificaciones_leidas() IS DISTINCT FROM 1 THEN
      RAISE EXCEPTION 'La limpieza masiva debia retirar exactamente A2.';
    END IF;
    IF public.patitas_eliminar_notificaciones_leidas() IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'Una segunda limpieza masiva debia devolver cero.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.notificaciones WHERE id_notificacion = pendiente_a AND eliminada_en IS NULL AND leida IS FALSE) THEN
      RAISE EXCEPTION 'La limpieza masiva afecto un aviso no leido.';
    END IF;
    BEGIN
      UPDATE public.notificaciones SET eliminada_en = statement_timestamp() WHERE id_notificacion = pendiente_a;
      RAISE EXCEPTION 'Se permitio UPDATE directo.';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
      DELETE FROM public.notificaciones WHERE id_notificacion = leida_a1;
      RAISE EXCEPTION 'Se permitio DELETE directo.';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;

    -- Cambiar identidad, sin cambiar el rol de API.
    PERFORM set_config('request.jwt.claim.sub', usuario_b::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub',usuario_b::text,'role','authenticated')::text, true);
    IF auth.uid() IS DISTINCT FROM usuario_b THEN
      RAISE EXCEPTION 'No se pudo simular la sesion de B.';
    END IF;
    IF (SELECT count(*) FROM public.notificaciones WHERE id_notificacion IN (leida_a1,leida_a2,pendiente_a,leida_b)) <> 1
       OR NOT EXISTS (SELECT 1 FROM public.notificaciones WHERE id_notificacion = leida_b AND eliminada_en IS NULL AND leida IS TRUE) THEN
      RAISE EXCEPTION 'La limpieza de A afecto o expuso los avisos de B.';
    END IF;

    -- Simular identidad ausente (no equivale a una llamada HTTP anonima).
    PERFORM set_config('request.jwt.claim.sub', '', true);
    PERFORM set_config('request.jwt.claims', '{}', true);
    IF auth.uid() IS NOT NULL THEN RAISE EXCEPTION 'No se pudo limpiar la identidad.'; END IF;
    IF public.patitas_eliminar_notificacion_leida(leida_b) IS DISTINCT FROM false
       OR public.patitas_eliminar_notificaciones_leidas() IS DISTINCT FROM 0 THEN
      RAISE EXCEPTION 'Las RPC permitieron escritura sin identidad.';
    END IF;

    EXECUTE 'SET LOCAL ROLE NONE';
    IF (SELECT count(*) FROM public.notificaciones WHERE id_notificacion IN (leida_a1,leida_a2,pendiente_a,leida_b)) <> 4
       OR (SELECT count(*) FROM public.notificaciones WHERE id_notificacion IN (leida_a1,leida_a2) AND eliminada_en IS NOT NULL AND leida IS TRUE) <> 2
       OR (SELECT count(*) FROM public.notificaciones WHERE id_notificacion IN (pendiente_a,leida_b) AND eliminada_en IS NULL) <> 2 THEN
      RAISE EXCEPTION 'Estado final inesperado o eliminacion fisica.';
    END IF;
    RAISE SQLSTATE 'PZ001' USING MESSAGE = 'Revertir pruebas completadas';
  EXCEPTION WHEN SQLSTATE 'PZ001' THEN
    NULL; -- El subbloque ya fue revertido por PostgreSQL.
  END;

  IF EXISTS (SELECT 1 FROM public.notificaciones WHERE id_notificacion IN (leida_a1,leida_a2,pendiente_a,leida_b)) THEN
    RAISE EXCEPTION 'No se pudo comprobar la reversion de los registros de prueba.';
  END IF;
  RAISE NOTICE 'NOT-09/11: pruebas superadas y registros de prueba revertidos.';
END;
$pruebas$;
