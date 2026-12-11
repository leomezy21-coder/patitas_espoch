-- Ejecutar como postgres DESPUES de 02, 04, 18 y 36_r04_archivar_ficha_animal.sql.
-- Usuarios tecnicos temporales, sin contrasena. No modifica cuentas del equipo.
-- Finaliza con ROLLBACK: no deja usuarios, fichas, reportes ni auditoria.
BEGIN;

DO $$
DECLARE
  u_admin uuid := gen_random_uuid();
  u_personal uuid := gen_random_uuid();
  u_general uuid := gen_random_uuid();
  u_otro_general uuid := gen_random_uuid();
  u_inactivo uuid := gen_random_uuid();
  id_animal uuid := gen_random_uuid();
  id_av_prev uuid := gen_random_uuid();
  id_inc_prev uuid := gen_random_uuid();
  ts_prev timestamptz := now() - interval '10 minutes';
BEGIN
  PERFORM set_config('r04_test.admin', u_admin::text, true);
  PERFORM set_config('r04_test.personal', u_personal::text, true);
  PERFORM set_config('r04_test.general', u_general::text, true);
  PERFORM set_config('r04_test.otro_general', u_otro_general::text, true);
  PERFORM set_config('r04_test.inactivo', u_inactivo::text, true);
  PERFORM set_config('r04_test.animal', id_animal::text, true);
  PERFORM set_config('r04_test.av_prev', id_av_prev::text, true);
  PERFORM set_config('r04_test.inc_prev', id_inc_prev::text, true);
  PERFORM set_config('r04_test.ts_prev', ts_prev::text, true);

  INSERT INTO auth.users (id, email) VALUES
    (u_admin, 'r04-prueba-' || u_admin::text || '@espoch.edu.ec'),
    (u_personal, 'r04-prueba-' || u_personal::text || '@espoch.edu.ec'),
    (u_general, 'r04-prueba-' || u_general::text || '@espoch.edu.ec'),
    (u_otro_general, 'r04-prueba-' || u_otro_general::text || '@espoch.edu.ec'),
    (u_inactivo, 'r04-prueba-' || u_inactivo::text || '@espoch.edu.ec');

  -- Preparacion explicita de los perfiles temporales, sus roles y estado activo/inactivo.
  -- P08: Asignar roles antes de seleccionarlos.
  INSERT INTO public.usuario_roles
    (id_usuario,id_rol,asignado_por,activo)
  VALUES
    (u_admin,3,u_admin,true),
    (u_personal,2,u_admin,true),
    (u_inactivo,3,u_admin,true)
  ON CONFLICT (id_usuario,id_rol)
  DO UPDATE SET activo=true;

  UPDATE public.perfiles_usuario SET id_rol=3, activo=true WHERE id_usuario=u_admin;
  UPDATE public.perfiles_usuario SET id_rol=2, activo=true WHERE id_usuario=u_personal;
  UPDATE public.perfiles_usuario SET id_rol=1, activo=true WHERE id_usuario IN (u_general,u_otro_general);
  UPDATE public.perfiles_usuario SET id_rol=3, activo=false WHERE id_usuario=u_inactivo;

  -- Verifica privilegios base sobre la RPC y la tabla de bitacora.
  IF has_function_privilege('anon', 'public.archivar_ficha_animal(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'archivar_ficha_animal accesible a anon';
  END IF;
  IF has_table_privilege('anon', 'public.bitacora_archivo_animales', 'SELECT') OR
     has_table_privilege('anon', 'public.bitacora_archivo_animales', 'INSERT') OR
     has_table_privilege('authenticated', 'public.bitacora_archivo_animales', 'INSERT') OR
     has_table_privilege('authenticated', 'public.bitacora_archivo_animales', 'UPDATE') OR
     has_table_privilege('authenticated', 'public.bitacora_archivo_animales', 'DELETE') THEN
    RAISE EXCEPTION 'La bitacora de archivo expone escritura o acceso anonimo';
  END IF;

  -- Crea una ficha activa (por u_general) y un avistamiento previo mientras esta activa.
  PERFORM public.registrar_animal_con_foto(
    u_general,
    id_animal,
    'Canela R04',
    'Perro',
    'Mestizo',
    'Hembra',
    'Ficha temporal para pruebas R04',
    'https://res.cloudinary.com/prueba/image/upload/v1/foto.png',
    'patitas_espoch/animales/' || u_general::text || '/' || id_animal::text
  );

  PERFORM public.preparar_avistamiento(
    u_general,
    id_av_prev,
    id_animal,
    -1.65440,
    -78.67990,
    8.5,
    ts_prev,
    'Avistamiento previo al archivo'
  );
END $$;

-- Crea una incidencia previa mientras la ficha esta activa (como u_general).
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', current_setting('r04_test.general'), true);
SELECT public.registrar_incidencia(
  current_setting('r04_test.inc_prev')::uuid,
  current_setting('r04_test.animal')::uuid,
  'atencion',
  'Incidencia previa al archivo de ficha',
  NULL,
  NULL,
  NULL
);

-- Prueba de incidencia de comportamiento antes del archivo.
DO $$
DECLARE
  v_id uuid := gen_random_uuid();
  v_resultado jsonb;
BEGIN
  PERFORM set_config(
    'request.jwt.claim.sub',
    current_setting('r04_test.general'), true
  );

  v_resultado := public.registrar_incidencia(
    v_id,
    current_setting('r04_test.animal')::uuid,
    'comportamiento',
    'Incidencia de comportamiento de prueba',
    NULL, NULL, NULL
  );

  IF (v_resultado ->> 'tipo') IS DISTINCT FROM 'comportamiento'
     OR (v_resultado ->> 'id_incidencia')::uuid IS DISTINCT FROM v_id THEN
    RAISE EXCEPTION 'No se registro la incidencia de comportamiento';
  END IF;
END $$;
-- 1. Roles sin permiso o cuenta inactiva no pueden archivar la ficha ni escribir en bitacora.
DO $$
DECLARE
  v_actor text;
  id_animal uuid := current_setting('r04_test.animal')::uuid;
BEGIN
  FOREACH v_actor IN ARRAY ARRAY[
    current_setting('r04_test.general'),
    current_setting('r04_test.personal'),
    current_setting('r04_test.inactivo'),
    ''
  ] LOOP
    PERFORM set_config('request.jwt.claim.sub', v_actor, true);
    BEGIN
      PERFORM public.archivar_ficha_animal(id_animal);
      RAISE EXCEPTION 'Rol sin permiso pudo archivar la ficha';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
  END LOOP;
END $$;

-- 2. Administrador activo archiva la ficha; repetir la operacion no duplica la auditoria.
SELECT set_config('request.jwt.claim.sub', current_setting('r04_test.admin'), true);
DO $$
DECLARE
  u_admin uuid := current_setting('r04_test.admin')::uuid;
  v_id_animal uuid := current_setting('r04_test.animal')::uuid;
  v_ficha jsonb;
  v_total integer;
  v_reg record;
BEGIN
  v_ficha := public.archivar_ficha_animal(v_id_animal);
  IF (v_ficha ->> 'activo')::boolean IS DISTINCT FROM false THEN
    RAISE EXCEPTION 'La ficha no quedo archivada (activo = false)';
  END IF;

  -- Repetir el archivo sobre la misma ficha ya archivada no debe duplicar la bitacora.
  PERFORM public.archivar_ficha_animal(v_id_animal);

  SELECT count(*) INTO v_total
    FROM public.bitacora_archivo_animales b
    WHERE b.id_animal = v_id_animal;
  IF v_total <> 1 THEN
    RAISE EXCEPTION 'Se esperaba exactamente 1 registro de auditoria y hubo %', v_total;
  END IF;

  SELECT * INTO v_reg
    FROM public.bitacora_archivo_animales b
    WHERE b.id_animal = v_id_animal;
  IF v_reg.archivado_por <> u_admin OR v_reg.fecha_archivo IS NULL THEN
    RAISE EXCEPTION 'Datos incorrectos en bitacora_archivo_animales';
  END IF;
END $$;

-- 3. Conservacion de consultas historicas y QR segun rol.
DO $$
DECLARE
  id_animal uuid := current_setting('r04_test.animal')::uuid;
  id_av_prev uuid := current_setting('r04_test.av_prev')::uuid;
  v_actor text;
BEGIN
  -- Otro usuario_general (no autor) no puede abrir por QR ni consultar avistamientos de la ficha archivada.
  PERFORM set_config('request.jwt.claim.sub', current_setting('r04_test.otro_general'), true);
  BEGIN
    PERFORM public.obtener_ficha_animal(id_animal);
    RAISE EXCEPTION 'Otro usuario_general pudo abrir por QR una ficha archivada';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  BEGIN
    PERFORM public.obtener_avistamiento(id_av_prev);
    RAISE EXCEPTION 'Otro usuario_general pudo consultar avistamiento de ficha archivada';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Autor (u_general), personal_autorizado y administrador conservan el acceso historico y QR.
  FOREACH v_actor IN ARRAY ARRAY[
    current_setting('r04_test.general'),
    current_setting('r04_test.personal'),
    current_setting('r04_test.admin')
  ] LOOP
    PERFORM set_config('request.jwt.claim.sub', v_actor, true);
    IF (public.obtener_ficha_animal(id_animal) ->> 'id_animal')::uuid <> id_animal THEN
      RAISE EXCEPTION 'Se perdio el acceso historico QR para el rol autorizado';
    END IF;
    IF (public.obtener_avistamiento(id_av_prev) ->> 'id_avistamiento')::uuid <> id_av_prev THEN
      RAISE EXCEPTION 'Se perdio el acceso historico de avistamientos';
    END IF;
  END LOOP;
END $$;

-- 4. Rechazo de nuevas incidencias sobre ficha archivada y conservacion de reintento previo.
DO $$
DECLARE
  id_animal uuid := current_setting('r04_test.animal')::uuid;
  id_inc_prev uuid := current_setting('r04_test.inc_prev')::uuid;
  v_actor text;
BEGIN
  FOREACH v_actor IN ARRAY ARRAY[
    current_setting('r04_test.general'),
    current_setting('r04_test.personal'),
    current_setting('r04_test.admin')
  ] LOOP
    PERFORM set_config('request.jwt.claim.sub', v_actor, true);
    BEGIN
      PERFORM public.registrar_incidencia(
        gen_random_uuid(),
        id_animal,
        'herido',
        'Intento de nueva incidencia tras archivo',
        NULL,
        NULL,
        NULL
      );
      RAISE EXCEPTION 'Permitio crear nueva incidencia sobre ficha archivada';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
  END LOOP;

  -- Reintento idempotente de la incidencia ya guardada antes del archivo debe conservarse.
  PERFORM set_config('request.jwt.claim.sub', current_setting('r04_test.general'), true);
  IF (public.registrar_incidencia(
    id_inc_prev,
    id_animal,
    'atencion',
    'Incidencia previa al archivo de ficha',
    NULL,
    NULL,
    NULL
  ) ->> 'id_incidencia')::uuid <> id_inc_prev THEN
    RAISE EXCEPTION 'Fallo el reintento idempotente de incidencia previa';
  END IF;
END $$;

-- Bloqueo de incidencias de comportamiento tras el archivo.
DO $$
DECLARE
  v_actor text;
BEGIN
  FOREACH v_actor IN ARRAY ARRAY[
    current_setting('r04_test.general'),
    current_setting('r04_test.personal'),
    current_setting('r04_test.admin')
  ] LOOP
    PERFORM set_config('request.jwt.claim.sub', v_actor, true);

    BEGIN
      PERFORM public.registrar_incidencia(
        gen_random_uuid(),
        current_setting('r04_test.animal')::uuid,
        'comportamiento',
        'Incidencia posterior al archivo',
        NULL, NULL, NULL
      );
      RAISE EXCEPTION 'Permitio reportar comportamiento tras archivo';
    EXCEPTION
      WHEN invalid_parameter_value THEN
        IF SQLERRM NOT LIKE '%ficha archivada%' THEN
          RAISE;
        END IF;
    END;
  END LOOP;
END $$;
-- 5. Rechazo de nuevos avistamientos sobre ficha archivada y conservacion de reintento previo (como postgres/service_role).
RESET ROLE;
DO $$
DECLARE
  id_animal uuid := current_setting('r04_test.animal')::uuid;
  id_av_prev uuid := current_setting('r04_test.av_prev')::uuid;
  ts_prev timestamptz := current_setting('r04_test.ts_prev')::timestamptz;
  v_usuario uuid;
BEGIN
  FOREACH v_usuario IN ARRAY ARRAY[
    current_setting('r04_test.general')::uuid,
    current_setting('r04_test.personal')::uuid,
    current_setting('r04_test.admin')::uuid
  ] LOOP
    BEGIN
      PERFORM public.preparar_avistamiento(
        v_usuario,
        gen_random_uuid(),
        id_animal,
        -1.65440,
        -78.67990,
        8.5,
        now(),
        'Intento de nuevo avistamiento tras archivo'
      );
      RAISE EXCEPTION 'Permitio crear nuevo avistamiento sobre ficha archivada';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
  END LOOP;

  -- Reintento idempotente del avistamiento ya guardado antes del archivo debe conservarse.
  IF public.preparar_avistamiento(
    current_setting('r04_test.general')::uuid,
    id_av_prev,
    id_animal,
    -1.65440,
    -78.67990,
    8.5,
    ts_prev,
    'Avistamiento previo al archivo'
  ) <> id_av_prev THEN
    RAISE EXCEPTION 'Fallo el reintento idempotente de avistamiento previo';
  END IF;
END $$;

SELECT 'Pruebas de archivo R04 aprobadas; se revierten todos los datos de prueba.' AS resultado;
ROLLBACK;
