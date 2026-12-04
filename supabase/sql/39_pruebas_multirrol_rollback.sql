-- Pruebas locales de Fase 1 (Backend Multirrol, Seguridad, FCM y Telegram I04).
-- Ejecutar como postgres DESPUES de 38_multirrol_backend.sql.
-- Finaliza con ROLLBACK: no deja usuarios, asignaciones, incidencias ni bitacora de prueba.
BEGIN;

-- 1. Verificar migracion sin concesion de roles superiores y privilegios de tablas/RPC
DO $$
DECLARE
  v_sin_general integer;
  v_sobre_privilegio integer;
BEGIN
  SELECT count(*)::integer INTO v_sin_general
  FROM public.perfiles_usuario p
  WHERE NOT EXISTS (
    SELECT 1 FROM public.usuario_roles ur
    WHERE ur.id_usuario = p.id_usuario AND ur.id_rol = 1 AND ur.activo IS TRUE
  );
  IF v_sin_general <> 0 THEN
    RAISE EXCEPTION 'Existen % usuarios sin rol general obligatorio tras migracion.', v_sin_general;
  END IF;

  SELECT count(*)::integer INTO v_sobre_privilegio
  FROM public.perfiles_usuario p
  JOIN public.usuario_roles ur ON ur.id_usuario = p.id_usuario AND ur.activo IS TRUE
  WHERE p.id_rol = 1 AND ur.id_rol > 1
    AND ur.asignado_por IS NULL;
  IF v_sobre_privilegio <> 0 THEN
    RAISE EXCEPTION 'Migracion concedio roles superiores adicionales a % cuentas generales.', v_sobre_privilegio;
  END IF;

  IF has_table_privilege('anon', 'public.perfiles_usuario', 'INSERT') OR
     has_table_privilege('anon', 'public.perfiles_usuario', 'UPDATE') OR
     has_table_privilege('authenticated', 'public.perfiles_usuario', 'INSERT') OR
     has_table_privilege('authenticated', 'public.perfiles_usuario', 'UPDATE') OR
     has_table_privilege('authenticated', 'public.perfiles_usuario', 'DELETE') OR
     has_table_privilege('anon', 'public.usuario_roles', 'SELECT') OR
     has_table_privilege('authenticated', 'public.usuario_roles', 'INSERT') OR
     has_table_privilege('authenticated', 'public.usuario_roles', 'UPDATE') OR
     has_table_privilege('authenticated', 'public.usuario_roles', 'DELETE') THEN
    RAISE EXCEPTION 'perfiles_usuario o usuario_roles expone escritura directa o acceso anon.';
  END IF;
END $$;

-- 2. Preparar usuarios temporales (y verificar alta automatica en usuario_roles sin roles superiores)
DO $$
DECLARE
  u_admin uuid := gen_random_uuid();
  u_personal uuid := gen_random_uuid();
  u_general uuid := gen_random_uuid();
  u_inactivo uuid := gen_random_uuid();
  v_roles_general integer;
BEGIN
  PERFORM set_config('mr_test.admin', u_admin::text, true);
  PERFORM set_config('mr_test.personal', u_personal::text, true);
  PERFORM set_config('mr_test.general', u_general::text, true);
  PERFORM set_config('mr_test.inactivo', u_inactivo::text, true);

  INSERT INTO auth.users (id, email) VALUES
    (u_admin, 'mr-' || u_admin::text || '@espoch.edu.ec'),
    (u_personal, 'mr-' || u_personal::text || '@espoch.edu.ec'),
    (u_general, 'mr-' || u_general::text || '@espoch.edu.ec'),
    (u_inactivo, 'mr-' || u_inactivo::text || '@espoch.edu.ec');

  SELECT count(*)::integer INTO v_roles_general
  FROM public.usuario_roles ur
  WHERE ur.id_usuario = u_general AND ur.activo IS TRUE;
  IF v_roles_general <> 1 THEN
    RAISE EXCEPTION 'El registro de nuevo usuario debio asignar solo rol 1 y asigno %.', v_roles_general;
  END IF;

  INSERT INTO public.usuario_roles (id_usuario, id_rol, activo) VALUES
    (u_admin, 3, true),
    (u_personal, 2, true),
    (u_inactivo, 2, true)
  ON CONFLICT (id_usuario, id_rol) DO UPDATE SET activo = true;

  UPDATE public.perfiles_usuario SET id_rol = 3, activo = true WHERE id_usuario = u_admin;
  UPDATE public.perfiles_usuario SET id_rol = 2, activo = true WHERE id_usuario = u_personal;
  UPDATE public.perfiles_usuario SET id_rol = 1, activo = true WHERE id_usuario = u_general;
  UPDATE public.perfiles_usuario SET id_rol = 2, activo = false WHERE id_usuario = u_inactivo;
END $$;

-- 3. Trigger de perfiles_usuario.id_rol impide seleccionar un rol no asignado incluso desde SQL interno
DO $$
DECLARE
  u_general uuid := current_setting('mr_test.general')::uuid;
BEGIN
  BEGIN
    UPDATE public.perfiles_usuario SET id_rol = 2 WHERE id_usuario = u_general;
    RAISE EXCEPTION 'Trigger permitio seleccionar rol 2 no asignado en perfiles_usuario.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

SET LOCAL ROLE authenticated;

-- 4. Impedir autoasignacion y cambios sin rol de administrador activo
DO $$
DECLARE
  u_general uuid := current_setting('mr_test.general')::uuid;
  u_personal uuid := current_setting('mr_test.personal')::uuid;
  u_inactivo uuid := current_setting('mr_test.inactivo')::uuid;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', u_general::text, true);
  BEGIN
    PERFORM public.seleccionar_rol_activo(2::smallint);
    RAISE EXCEPTION 'Permitio autoasignar rol 2.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  BEGIN
    PERFORM public.agregar_rol_usuario(u_personal, 2::smallint);
    RAISE EXCEPTION 'Usuario general pudo agregar roles.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub', u_inactivo::text, true);
  BEGIN
    PERFORM public.seleccionar_rol_activo(2::smallint);
    RAISE EXCEPTION 'Cuenta inactiva pudo cambiar rol activo.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

-- 5. Flujo multirrol, RPC heredada asignar_rol_usuario, bitacora R03 y revocacion efectiva
SELECT set_config('request.jwt.claim.sub', current_setting('mr_test.admin'), true);
DO $$
DECLARE
  u_admin uuid := current_setting('mr_test.admin')::uuid;
  u_general uuid := current_setting('mr_test.general')::uuid;
  v_res jsonb;
  v_bitacora_count integer;
BEGIN
  -- Agregar rol 2 via RPC heredada asignar_rol_usuario: agrega rol 2 SIN cambiar id_rol seleccionado de u_general
  v_res := public.asignar_rol_usuario(u_general, 2::smallint, 1::smallint);
  IF (v_res ->> 'id_rol')::smallint <> 1 OR jsonb_array_length(v_res -> 'roles_asignados') <> 2 THEN
    RAISE EXCEPTION 'asignar_rol_usuario debio agregar rol 2 sin forzar id_rol seleccionado: %', v_res;
  END IF;

  -- Bloqueo temporal de nombramiento y retiro ordinario de rol administrador (3)
  BEGIN
    PERFORM public.agregar_rol_usuario(u_general, 3::smallint);
    RAISE EXCEPTION 'Permitio asignar rol administrador sin gobernanza.';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  BEGIN
    PERFORM public.retirar_rol_usuario(u_general, 1::smallint);
    RAISE EXCEPTION 'Permitio retirar el rol obligatorio usuario general.';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  -- u_general selecciona su rol 2 asignado
  PERFORM set_config('request.jwt.claim.sub', u_general::text, true);
  v_res := public.seleccionar_rol_activo(2::smallint);
  IF (v_res ->> 'id_rol')::smallint <> 2 THEN
    RAISE EXCEPTION 'u_general no pudo seleccionar rol 2.';
  END IF;

  -- Admin retira rol 2 -> restablece id_rol = 1 y revoca permisos de rol 2
  PERFORM set_config('request.jwt.claim.sub', u_admin::text, true);
  v_res := public.retirar_rol_usuario(u_general, 2::smallint);
  IF (v_res ->> 'id_rol')::smallint <> 1 OR jsonb_array_length(v_res -> 'roles_asignados') <> 1 THEN
    RAISE EXCEPTION 'Al retirar rol 2 no restablecio rol 1: %', v_res;
  END IF;

  PERFORM set_config('request.jwt.claim.sub', u_general::text, true);
  BEGIN
    PERFORM public.seleccionar_rol_activo(2::smallint);
    RAISE EXCEPTION 'u_general pudo seleccionar un rol retirado.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Bitacora R03 (1 asignacion + 1 retiro)
  PERFORM set_config('request.jwt.claim.sub', u_admin::text, true);
  SELECT count(*)::integer INTO v_bitacora_count
  FROM public.bitacora_cambio_roles
  WHERE id_usuario_afectado = u_general;
  IF v_bitacora_count <> 2 THEN
    RAISE EXCEPTION 'Se esperaban 2 registros en bitacora_cambio_roles y hubo %.', v_bitacora_count;
  END IF;
END $$;

-- 6. Proteccion obligatoria del ultimo administrador (sin condiciones que la omitan), FCM y Telegram I04
RESET ROLE;
DO $$
DECLARE
  u_admin uuid := current_setting('mr_test.admin')::uuid;
  u_personal uuid := current_setting('mr_test.personal')::uuid;
  u_general uuid := current_setting('mr_test.general')::uuid;
  v_admins integer;
  v_id_animal uuid := gen_random_uuid();
  v_id_inc uuid := gen_random_uuid();
  v_notis integer;
  v_tg_personal bigint := 900000101;
  v_tg_general bigint := 900000102;
  v_estado text;
BEGIN
  -- Conteo incluye a u_admin aun con rol activo 1
  UPDATE public.perfiles_usuario SET id_rol = 1 WHERE id_usuario = u_admin;
  v_admins := privado.contar_administradores_asignados();
  IF v_admins < 1 THEN
    RAISE EXCEPTION 'contar_administradores_asignados no contabilizo al admin con rol activo 1.';
  END IF;

  -- Desactivar temporalmente (dentro de ROLLBACK) otros admins preexistentes para probar SIEMPRE el caso de ultimo admin
  UPDATE public.usuario_roles
     SET activo = false
   WHERE id_rol = 3 AND activo IS TRUE AND id_usuario <> u_admin;

  BEGIN
    UPDATE public.usuario_roles SET activo = false WHERE id_usuario = u_admin AND id_rol = 3;
    RAISE EXCEPTION 'Permitio retirar al ultimo administrador en usuario_roles.';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  BEGIN
    UPDATE public.perfiles_usuario SET activo = false WHERE id_usuario = u_admin;
    RAISE EXCEPTION 'Permitio desactivar al ultimo administrador en perfiles_usuario.';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  -- Restaurar rol activo 3 de u_admin y probar FCM + Telegram I04 con rol 2 asignado y rol 1 seleccionado
  UPDATE public.perfiles_usuario SET id_rol = 3 WHERE id_usuario = u_admin;
  UPDATE public.perfiles_usuario SET id_rol = 1 WHERE id_usuario = u_personal;

  INSERT INTO public.animales (id_animal, identificador, nombre, especie, sexo, registrado_por)
  VALUES (v_id_animal, 'PAT-' || v_id_animal::text, 'Luna Test MR', 'Perro', 'Hembra', u_general);

  INSERT INTO public.incidencias (id_incidencia, id_animal, id_usuario_reporta, tipo, descripcion, estado)
  VALUES (v_id_inc, v_id_animal, u_general, 'atencion', 'Incidencia prueba multirrol FCM y Telegram', 'reportada');

  SELECT count(*)::integer INTO v_notis
  FROM public.notificaciones
  WHERE id_incidencia = v_id_inc AND id_usuario = u_personal;
  IF v_notis <> 1 THEN
    RAISE EXCEPTION 'FCM no genero notificacion para personal_autorizado con rol activo 1.';
  END IF;

  -- Simular aviso Telegram enviado y vinculaciones para u_personal (rol 2 asignado, rol 1 activo) y u_general (solo rol 1)
  INSERT INTO public.sincronizaciones_incidencias (id_incidencia, servicio, estado, datos_enviados, respuesta)
  VALUES (v_id_inc, 'telegram', 'enviado', '{"operacion":"aviso_prueba_i04"}'::jsonb, 'id_mensaje=777001');

  INSERT INTO public.vinculaciones_telegram (id_usuario, telegram_user_id, activo) VALUES
    (u_personal, v_tg_personal, true),
    (u_general, v_tg_general, true);

  -- Usuario no autorizado (solo rol 1) es rechazado por Telegram
  BEGIN
    PERFORM public.actualizar_incidencia_desde_telegram(v_id_inc, 777001, v_tg_general, 'reportada', 'en_atencion');
    RAISE EXCEPTION 'Telegram permitio operar a usuario general sin rol 2.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Personal autorizado con rol 2 asignado y rol 1 seleccionado SI puede avanzar reportada -> en_atencion
  v_estado := public.actualizar_incidencia_desde_telegram(v_id_inc, 777001, v_tg_personal, 'reportada', 'en_atencion');
  IF v_estado <> 'en_atencion' THEN
    RAISE EXCEPTION 'Telegram no avanzo a en_atencion con rol 2 asignado y rol 1 seleccionado.';
  END IF;

  -- Accion duplicada de Telegram conserva idempotencia
  v_estado := public.actualizar_incidencia_desde_telegram(v_id_inc, 777001, v_tg_personal, 'reportada', 'en_atencion');
  IF v_estado <> 'en_atencion' THEN
    RAISE EXCEPTION 'Accion duplicada de Telegram devolvio estado inesperado: %', v_estado;
  END IF;

  -- Si se retira el rol 2 a u_personal, Telegram rechaza la siguiente transicion
  SET LOCAL ROLE authenticated;
  PERFORM set_config('request.jwt.claim.sub', u_admin::text, true);
  PERFORM public.retirar_rol_usuario(u_personal, 2::smallint);
  RESET ROLE;

  BEGIN
    PERFORM public.actualizar_incidencia_desde_telegram(v_id_inc, 777001, v_tg_personal, 'en_atencion', 'resuelta');
    RAISE EXCEPTION 'Telegram permitio operar tras retirar rol 2.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

SELECT 'Pruebas Fase 1 multirrol (seguridad, ultimo admin, FCM y Telegram) aprobadas; ROLLBACK.' AS resultado;
ROLLBACK;
