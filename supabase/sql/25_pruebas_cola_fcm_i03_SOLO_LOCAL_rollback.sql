-- SOLO PARA POSTGRES LOCAL DE DOCKER. NO EJECUTAR EN PRODUCCION.
-- Usuarios ficticios y rollback obligatorio. Depende de SQL22 + SQL24.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
-- Descomentar UNICAMENTE en un entorno de pruebas aislado:
SET LOCAL patitas.entorno_pruebas_aislado = 'autorizado';

DO $$
DECLARE
  u_general      uuid := gen_random_uuid();
  u_personal     uuid := gen_random_uuid();
  u_admin        uuid := gen_random_uuid();
  u_inactivo     uuid := gen_random_uuid();
  id_animal_test uuid := gen_random_uuid();
  id_inc_test    uuid := gen_random_uuid();
  v_reclamadas_1 jsonb;
  v_reclamadas_2 jsonb;
BEGIN
  IF coalesce(current_setting('patitas.entorno_pruebas_aislado', true), '') <> 'autorizado' THEN
    RAISE EXCEPTION 'Guarda de seguridad activada: ejecutar solo en entorno de pruebas aislado.';
  END IF;

  PERFORM set_config('patitas_test_fcm.general',  u_general::text,      true);
  PERFORM set_config('patitas_test_fcm.personal', u_personal::text,     true);
  PERFORM set_config('patitas_test_fcm.admin',    u_admin::text,        true);
  PERFORM set_config('patitas_test_fcm.inactivo', u_inactivo::text,     true);
  PERFORM set_config('patitas_test_fcm.animal',   id_animal_test::text, true);
  PERFORM set_config('patitas_test_fcm.inc',      id_inc_test::text,    true);

  -- Datos maestros minimos del entorno aislado. Todos los INSERT se revierten
  -- con el ROLLBACK final; no ejecutar esta seccion en produccion.
  INSERT INTO public.roles (id_rol, nombre) VALUES
    (1, 'usuario_general'),
    (2, 'personal_autorizado'),
    (3, 'administrador')
  ON CONFLICT (id_rol) DO NOTHING;

  INSERT INTO auth.users(id, email)
  VALUES
    (u_general,  u_general::text  || '@espoch.edu.ec'),
    (u_personal, u_personal::text || '@espoch.edu.ec'),
    (u_admin,    u_admin::text    || '@espoch.edu.ec'),
    (u_inactivo, u_inactivo::text || '@espoch.edu.ec');

  -- El pg_dump --schema public,privado no incluye el trigger auth.users
  -- encargado de crear perfiles. Esta insercion sirve en ambos entornos:
  -- con trigger, ON CONFLICT evita duplicados; sin trigger, crea perfiles.
  INSERT INTO public.perfiles_usuario (id_usuario, id_rol, activo) VALUES
    (u_general, 1, true),
    (u_personal, 1, true),
    (u_admin, 1, true),
    (u_inactivo, 1, false)
  ON CONFLICT (id_usuario) DO NOTHING;

  -- P08: Preparar roles asignados.
  INSERT INTO public.usuario_roles
    (id_usuario,id_rol,asignado_por,activo)
  VALUES
    (u_personal,2,u_admin,true),
    (u_admin,3,u_admin,true)
  ON CONFLICT (id_usuario,id_rol)
  DO UPDATE SET activo=true;

  UPDATE public.perfiles_usuario SET id_rol = 1, activo = true  WHERE id_usuario = u_general;
  UPDATE public.perfiles_usuario SET id_rol = 2, activo = true  WHERE id_usuario = u_personal;
  UPDATE public.perfiles_usuario SET id_rol = 3, activo = true  WHERE id_usuario = u_admin;
  UPDATE public.perfiles_usuario SET id_rol = 1, activo = false WHERE id_usuario = u_inactivo;

  PERFORM set_config('request.jwt.claim.sub', u_personal::text, true);
  PERFORM public.registrar_animal_con_foto(
    u_personal,
    id_animal_test,
    'Canela Prueba FCM',
    'Perro',
    'Mestizo',
    'Hembra',
    'Pelaje color canela',
    'https://res.cloudinary.com/prueba/image/upload/canela_fcm.png',
    'patitas_espoch/animales/' || u_personal::text || '/' || id_animal_test::text
  );
END $$;

-- 1. Vincular y desvincular dispositivo como usuario activo
SELECT set_config('request.jwt.claim.sub', current_setting('patitas_test_fcm.personal'), true);
SET LOCAL ROLE authenticated;

DO $$
DECLARE
  v_reg jsonb;
  v_id_inicial text;
  v_desv boolean;
BEGIN
  v_reg := public.registrar_dispositivo_fcm('fid_instalacion_prueba_001', 'android');
  IF coalesce((v_reg->>'vinculado')::boolean, false) IS NOT TRUE THEN
    RAISE EXCEPTION 'No se vinculo el FID para usuario activo.';
  END IF;

  -- Comprobacion de idempotencia por id retornado: no depende de SELECT
  -- directo sobre dispositivos_fcm, donde RLS puede ocultar filas.
  v_id_inicial := v_reg->>'id_dispositivo';
  v_reg := public.registrar_dispositivo_fcm('fid_instalacion_prueba_001', 'android');
  IF v_id_inicial IS NULL
     OR v_id_inicial = ''
     OR v_id_inicial IS DISTINCT FROM v_reg->>'id_dispositivo' THEN
    RAISE EXCEPTION 'El registro FCM no fue idempotente.';
  END IF;

  v_desv := public.desvincular_dispositivo_fcm('fid_instalacion_prueba_001');
  IF v_desv IS NOT TRUE THEN
    RAISE EXCEPTION 'No se desvinculo el FID al cerrar sesion.';
  END IF;
END $$;

RESET ROLE;

-- 2. Cuenta inactiva no puede registrar dispositivo
SELECT set_config('request.jwt.claim.sub', current_setting('patitas_test_fcm.inactivo'), true);
SET LOCAL ROLE authenticated;

DO $$
BEGIN
  BEGIN
    PERFORM public.registrar_dispositivo_fcm('fid_inactivo_001', 'android');
    RAISE EXCEPTION 'Permitio registrar dispositivo a cuenta inactiva.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

RESET ROLE;

-- 3. Al registrar incidencia como usuario_general, el trigger crea notificaciones
--    para personal_autorizado y administrador activos (nunca para usuario_general ni inactivos)
SELECT set_config('request.jwt.claim.sub', current_setting('patitas_test_fcm.general'), true);
SET LOCAL ROLE authenticated;

DO $$
BEGIN
  PERFORM public.registrar_incidencia(
    current_setting('patitas_test_fcm.inc')::uuid,
    current_setting('patitas_test_fcm.animal')::uuid,
    'herido',
    'Cojera en la pata delantera derecha.',
    NULL,
    NULL,
    NULL
  );
END $$;

RESET ROLE;

DO $$
DECLARE
  v_inc uuid := current_setting('patitas_test_fcm.inc')::uuid;
  v_general uuid := current_setting('patitas_test_fcm.general')::uuid;
  v_personal uuid := current_setting('patitas_test_fcm.personal')::uuid;
  v_admin uuid := current_setting('patitas_test_fcm.admin')::uuid;
  v_reclamo_1 jsonb;
  v_reclamo_2 jsonb;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.notificaciones
    WHERE id_incidencia = v_inc AND id_usuario = v_personal AND estado_envio = 'pendiente'
  ) OR NOT EXISTS (
    SELECT 1 FROM public.notificaciones
    WHERE id_incidencia = v_inc AND id_usuario = v_admin AND estado_envio = 'pendiente'
  ) THEN
    RAISE EXCEPTION 'El trigger de nueva incidencia no creo las notificaciones para personal_autorizado y administrador.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.notificaciones
    WHERE id_incidencia = v_inc AND id_usuario = v_general
  ) THEN
    RAISE EXCEPTION 'El trigger creo notificacion duplicada para el propio autor del reporte.';
  END IF;

  -- Reclamo atomico para despacho FCM: la primera llamada reclama las pendientes, la segunda recibe []
  -- P08: Utilizar la RPC V2 con el rol real del servidor.
  SET LOCAL ROLE service_role;
  v_reclamo_1 := public.reclamar_notificaciones_fcm_v2(v_inc);
  v_reclamo_2 := public.reclamar_notificaciones_fcm_v2(v_inc);
  RESET ROLE;
  IF jsonb_array_length(v_reclamo_1) < 2 OR jsonb_array_length(v_reclamo_2) <> 0 THEN
    RAISE EXCEPTION 'El reclamo atomico de notificaciones pendientes no evito duplicados.';
  END IF;
END $$;

-- 4. Al cambiar estado a en_atencion como personal_autorizado, el trigger notifica al usuario reportante
SELECT set_config('request.jwt.claim.sub', current_setting('patitas_test_fcm.personal'), true);
SET LOCAL ROLE authenticated;

DO $$
BEGIN
  PERFORM public.actualizar_estado_incidencia(
    current_setting('patitas_test_fcm.inc')::uuid,
    'reportada',
    'en_atencion'
  );
END $$;

RESET ROLE;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.notificaciones
    WHERE id_incidencia = current_setting('patitas_test_fcm.inc')::uuid
      AND id_usuario = current_setting('patitas_test_fcm.general')::uuid
      AND estado_envio = 'pendiente'
  ) THEN
    RAISE EXCEPTION 'El trigger de cambio de estado no notifico al usuario reportante.';
  END IF;
END $$;

-- 5. P08: Reintentos y recuperacion FCM V2.
DO $$
DECLARE
    v_inc uuid := current_setting('patitas_test_fcm.inc')::uuid;
    v_usuario uuid := current_setting('patitas_test_fcm.general')::uuid;
    v_notificacion uuid;
    v_reclamadas jsonb;
    v_reclamo uuid;
    v_intento integer;
BEGIN
    SELECT id_notificacion INTO STRICT v_notificacion
    FROM public.notificaciones
    WHERE id_incidencia=v_inc
      AND id_usuario=v_usuario;

    IF NOT EXISTS (
        SELECT 1
        FROM public.listar_incidencias_fcm_elegibles(10,3,600) q
        WHERE q.id_incidencia=v_inc
    ) THEN
        RAISE EXCEPTION 'Incidencia pendiente no elegible';
    END IF;

    -- Rechazar configuraciones antiguas.
    BEGIN
        PERFORM public.listar_incidencias_fcm_elegibles(3,3,300);
        RAISE EXCEPTION 'Permitio configuracion obsoleta';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;

    -- Simular tres intentos mediante la RPC protegida.
    FOR v_intento IN 1..3 LOOP

        SET LOCAL ROLE service_role;

        v_reclamadas :=
            public.reclamar_notificaciones_fcm_v2(v_inc);

        SELECT (x->>'id_reclamo')::uuid
        INTO v_reclamo
        FROM jsonb_array_elements(v_reclamadas) x
        WHERE x->>'id_notificacion'=v_notificacion::text
          AND (x->>'intento')::integer=v_intento;

        IF v_reclamo IS NULL THEN
            RAISE EXCEPTION 'No se genero intento %',v_intento;
        END IF;

        IF public.finalizar_notificacion_fcm(
            v_notificacion,v_reclamo,'error'
        ) IS DISTINCT FROM true THEN
            RAISE EXCEPTION 'No se pudo finalizar el intento';
        END IF;

        RESET ROLE;

        RAISE NOTICE 'Intento FCM %: OK',v_intento;
    END LOOP;

    -- Recuperacion independiente: cerrar intentos agotados.
    PERFORM privado.recuperar_reclamaciones_fcm();

    IF NOT EXISTS (
        SELECT 1 FROM public.notificaciones
        WHERE id_notificacion=v_notificacion
          AND estado_envio='error_final'
    ) THEN
        RAISE EXCEPTION 'No se cerro el aviso agotado';
    END IF;

    IF (
        SELECT count(*)
        FROM public.sincronizaciones_incidencias
        WHERE id_incidencia=v_inc
          AND servicio='fcm'
          AND estado='reclamado'
          AND datos_enviados->>'id_notificacion'=v_notificacion::text
    ) <> 3 THEN
        RAISE EXCEPTION 'Cantidad de intentos incorrecta';
    END IF;

    -- No permitir un cuarto intento.
    SET LOCAL ROLE service_role;

    v_reclamadas :=
        public.reclamar_notificaciones_fcm_v2(v_inc);

    IF EXISTS (
        SELECT 1 FROM jsonb_array_elements(v_reclamadas) x
        WHERE x->>'id_notificacion'=v_notificacion::text
    ) THEN
        RAISE EXCEPTION 'Permitio cuarto intento';
    END IF;

    RESET ROLE;

    RAISE NOTICE 'Limite de tres intentos: OK';

    -- Simular una reclamacion abandonada hace 11 minutos.
    SELECT id_notificacion INTO STRICT v_notificacion
    FROM public.notificaciones
    WHERE id_incidencia=v_inc
      AND id_usuario=current_setting('patitas_test_fcm.personal')::uuid
      AND estado_envio='procesando';

    SELECT id_sincronizacion INTO STRICT v_reclamo
    FROM public.sincronizaciones_incidencias
    WHERE id_incidencia=v_inc
      AND servicio='fcm'
      AND estado='reclamado'
      AND datos_enviados->>'id_notificacion'=v_notificacion::text;

    UPDATE public.sincronizaciones_incidencias
    SET fecha_envio=clock_timestamp()-interval '11 minutes'
    WHERE id_sincronizacion=v_reclamo;

    PERFORM privado.recuperar_reclamaciones_fcm();

    IF NOT EXISTS (
        SELECT 1 FROM public.notificaciones
        WHERE id_notificacion=v_notificacion
          AND estado_envio='error'
    ) THEN
        RAISE EXCEPTION 'No recupero la reclamacion vencida';
    END IF;

    SET LOCAL ROLE service_role;

    IF public.finalizar_notificacion_fcm(
        v_notificacion,v_reclamo,'enviado'
    ) IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Permitio finalizacion tardia';
    END IF;

    v_reclamadas :=
        public.reclamar_notificaciones_fcm_v2(v_inc);

    IF NOT EXISTS (
        SELECT 1 FROM jsonb_array_elements(v_reclamadas) x
        WHERE x->>'id_notificacion'=v_notificacion::text
          AND (x->>'intento')::integer=2
          AND (x->>'id_reclamo')::uuid<>v_reclamo
    ) THEN
        RAISE EXCEPTION 'No genero una nueva reclamacion';
    END IF;

    RESET ROLE;

    RAISE NOTICE 'Recuperacion y rechazo de finalizacion tardia: OK';
END $$;

-- 6. Verificar permisos de los mecanismos FCM.
DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM unnest(ARRAY[
            'public.reclamar_notificaciones_fcm_pendientes(uuid,integer,integer)',
            'privado.reclamar_notificaciones_fcm_pendientes(uuid,integer,integer)'
        ]) AS funcion
        CROSS JOIN unnest(ARRAY[
            'anon','authenticated','service_role'
        ]) AS rol
        WHERE has_function_privilege(rol,funcion,'EXECUTE')
    ) THEN
        RAISE EXCEPTION 'Mecanismo antiguo disponible';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM unnest(ARRAY[
            'public.reclamar_notificaciones_fcm_v2(uuid)',
            'public.finalizar_notificacion_fcm(uuid,uuid,text)',
            'public.reclamo_fcm_vigente(uuid,uuid,uuid)',
            'public.listar_incidencias_fcm_elegibles(integer,integer,integer)'
        ]) AS funcion
        WHERE has_function_privilege('anon',funcion,'EXECUTE')
           OR has_function_privilege('authenticated',funcion,'EXECUTE')
           OR NOT has_function_privilege('service_role',funcion,'EXECUTE')
    ) THEN
        RAISE EXCEPTION 'Permisos FCM V2 incorrectos';
    END IF;

    IF has_column_privilege(
        'service_role','public.notificaciones','estado_envio','UPDATE'
    ) THEN
        RAISE EXCEPTION 'Escritura directa FCM disponible';
    END IF;

    RAISE NOTICE 'Seguridad FCM V2: OK';
END $$;

SELECT 'Pruebas FCM V2 aprobadas; se revierten los datos temporales.' AS resultado;

ROLLBACK;
