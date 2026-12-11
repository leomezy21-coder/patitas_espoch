-- Ejecutar como postgres DESPUES de 12_asignacion_roles.sql y 34_r03_bitacora_cambio_roles.sql.
-- Usuarios tecnicos temporales, sin contrasena. No modifica cuentas del equipo.
-- Finaliza con ROLLBACK: no deja usuarios, cambios de rol ni registros en bitacora.
BEGIN;

DO $$
DECLARE
  a uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  g uuid := gen_random_uuid();
  p uuid := gen_random_uuid();
  i uuid := gen_random_uuid();
BEGIN
  PERFORM set_config('r03_test.admin', a::text, true);
  PERFORM set_config('r03_test.otro_admin', b::text, true);
  PERFORM set_config('r03_test.general', g::text, true);
  PERFORM set_config('r03_test.personal', p::text, true);
  PERFORM set_config('r03_test.inactivo', i::text, true);

  INSERT INTO auth.users(id, email) VALUES
    (a, 'r03-prueba-' || a::text || '@espoch.edu.ec'),
    (b, 'r03-prueba-' || b::text || '@espoch.edu.ec'),
    (g, 'r03-prueba-' || g::text || '@espoch.edu.ec'),
    (p, 'r03-prueba-' || p::text || '@espoch.edu.ec'),
    (i, 'r03-prueba-' || i::text || '@espoch.edu.ec');

  -- Algunas copias locales del esquema no incluyen el trigger de auth.users.
  -- Crear o actualizar solo los perfiles temporales de esta transaccion.
  -- P08: Asignar roles antes de seleccionarlos.
  INSERT INTO public.usuario_roles
    (id_usuario,id_rol,asignado_por,activo)
  VALUES
    (a,3,a,true),
    (b,3,a,true),
    (p,2,a,true),
    (i,3,a,true)
  ON CONFLICT (id_usuario,id_rol)
  DO UPDATE SET activo=true;

  UPDATE public.perfiles_usuario SET id_rol=3, activo=true WHERE id_usuario IN (a,b);
  UPDATE public.perfiles_usuario SET id_rol=1, activo=true WHERE id_usuario=g;
  UPDATE public.perfiles_usuario SET id_rol=2, activo=true WHERE id_usuario=p;
  UPDATE public.perfiles_usuario SET id_rol=3, activo=false WHERE id_usuario=i;

  IF has_table_privilege('anon', 'public.bitacora_cambio_roles', 'SELECT') OR
     has_table_privilege('anon', 'public.bitacora_cambio_roles', 'INSERT') OR
     has_table_privilege('anon', 'public.bitacora_cambio_roles', 'UPDATE') OR
     has_table_privilege('anon', 'public.bitacora_cambio_roles', 'DELETE') THEN
    RAISE EXCEPTION 'La bitacora expone privilegios a anon';
  END IF;

  IF has_table_privilege('authenticated', 'public.bitacora_cambio_roles', 'INSERT') OR
     has_table_privilege('authenticated', 'public.bitacora_cambio_roles', 'UPDATE') OR
     has_table_privilege('authenticated', 'public.bitacora_cambio_roles', 'DELETE') THEN
    RAISE EXCEPTION 'La bitacora permite escritura directa a authenticated';
  END IF;
END $$;

SET LOCAL ROLE authenticated;

-- 1. Intentos rechazados por falta de permisos y escritura directa bloqueada no generan registros.
DO $$
DECLARE
  v_actor text;
  v_admin uuid := current_setting('r03_test.admin')::uuid;
  v_destino uuid := current_setting('r03_test.general')::uuid;
BEGIN
  FOREACH v_actor IN ARRAY ARRAY[
    current_setting('r03_test.general'),
    current_setting('r03_test.personal'),
    current_setting('r03_test.inactivo'),
    ''
  ] LOOP
    PERFORM set_config('request.jwt.claim.sub', v_actor, true);
    BEGIN
      PERFORM public.asignar_rol_usuario(v_destino, 2::smallint, 1::smallint);
      RAISE EXCEPTION 'Escritura sin autorizacion';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
  END LOOP;

  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  BEGIN
    INSERT INTO public.bitacora_cambio_roles (
      id_administrador, id_usuario_afectado, rol_anterior, rol_nuevo
    ) VALUES (v_admin, v_destino, 1, 2);
    RAISE EXCEPTION 'Permitiendo INSERT directo desde authenticated en la bitacora';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;

-- 2. Intentos invalidos del administrador no generan registros; promocion, revocacion y perdida de permiso si cumplen.
SELECT set_config('request.jwt.claim.sub', current_setting('r03_test.admin'), true);

DO $$
DECLARE
  a uuid := current_setting('r03_test.admin')::uuid;
  b uuid := current_setting('r03_test.otro_admin')::uuid;
  g uuid := current_setting('r03_test.general')::uuid;
  i uuid := current_setting('r03_test.inactivo')::uuid;
  v_total integer;
  v_reg record;
BEGIN
  -- Intentos rechazados por reglas de negocio
  BEGIN
    PERFORM public.asignar_rol_usuario(a, 1::smallint, 3::smallint);
    RAISE EXCEPTION 'Permitio cambiar rol propio';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  BEGIN
    PERFORM public.asignar_rol_usuario(i, 2::smallint, 1::smallint);
    RAISE EXCEPTION 'Permitio modificar cuenta inactiva';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  BEGIN
    PERFORM public.asignar_rol_usuario(g, 9::smallint, 1::smallint);
    RAISE EXCEPTION 'Permitio rol inventado';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  BEGIN
    PERFORM public.asignar_rol_usuario(g, 2::smallint, 2::smallint);
    RAISE EXCEPTION 'No detecto rol obsoleto';
  EXCEPTION WHEN serialization_failure THEN NULL;
  END;

  SELECT count(*) INTO v_total
    FROM public.bitacora_cambio_roles
    WHERE id_usuario_afectado IN (a, b, g, i);
  IF v_total <> 0 THEN
    RAISE EXCEPTION 'Los intentos rechazados generaron % registros en bitacora', v_total;
  END IF;

  -- Promocion: usuario_general (1) -> personal_autorizado (2)
  PERFORM public.asignar_rol_usuario(g, 2::smallint, 1::smallint);

  SELECT count(*) INTO v_total
    FROM public.bitacora_cambio_roles
    WHERE id_usuario_afectado = g;
  IF v_total <> 1 THEN
    RAISE EXCEPTION 'La promocion no genero exactamente 1 registro en bitacora';
  END IF;

  SELECT * INTO v_reg
    FROM public.bitacora_cambio_roles
    WHERE id_usuario_afectado = g
    ORDER BY id_registro DESC
    LIMIT 1;
  IF v_reg.id_administrador <> a OR
     v_reg.rol_anterior <> 1 OR
     v_reg.rol_nuevo <> 2 OR
     v_reg.fecha_cambio IS NULL THEN
    RAISE EXCEPTION 'Datos incorrectos en bitacora tras promocion';
  END IF;

  -- Impedir destitucion directa sin gobernanza.
  BEGIN
    PERFORM public.asignar_rol_usuario(b,1::smallint,3::smallint);
    RAISE EXCEPTION 'Permitio destitucion sin gobernanza';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  -- El usuario selecciona el rol personal asignado.
  PERFORM set_config('request.jwt.claim.sub',g::text,true);
  PERFORM public.seleccionar_rol_activo(2::smallint);

  -- Retiro autorizado del rol personal.
  PERFORM set_config('request.jwt.claim.sub',a::text,true);
  PERFORM public.asignar_rol_usuario(g,1::smallint,2::smallint);

  SELECT * INTO v_reg
  FROM public.bitacora_cambio_roles
  WHERE id_usuario_afectado=g
    AND accion='retiro'
  ORDER BY id_registro DESC
  LIMIT 1;

  IF NOT FOUND
     OR v_reg.id_administrador IS DISTINCT FROM a
     OR v_reg.rol_anterior IS DISTINCT FROM 2
     OR v_reg.rol_nuevo IS DISTINCT FROM 1
     OR v_reg.fecha_cambio IS NULL THEN
    RAISE EXCEPTION 'Datos incorrectos en bitacora tras retiro';
  END IF;

  -- Verificar revocacion efectiva del rol personal.
  PERFORM set_config('request.jwt.claim.sub',g::text,true);

  BEGIN
    PERFORM public.seleccionar_rol_activo(2::smallint);
    RAISE EXCEPTION 'Permitio seleccionar rol retirado';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  RAISE NOTICE 'Bitacora de asignacion y retiro: OK';

  PERFORM set_config('request.jwt.claim.sub', a::text, true);
  SELECT count(*) INTO v_total
    FROM public.bitacora_cambio_roles
    WHERE id_usuario_afectado IN (a, b, g, i);
  IF v_total <> 2 THEN
    RAISE EXCEPTION 'Se esperaba 2 registros totales en bitacora y hubo %', v_total;
  END IF;
END $$;

RESET ROLE;
SELECT 'Pruebas de bitacora R03 aprobadas; se revierten todos los datos de prueba.' AS resultado;
ROLLBACK;
