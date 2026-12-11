-- Ejecutar como postgres DESPUES de 12_asignacion_roles.sql.
-- Usuarios tecnicos temporales, sin contrasena. No modifica cuentas del equipo.
-- Finaliza con ROLLBACK: no deja usuarios ni cambios de rol.
BEGIN;
DO $$
DECLARE a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
  g uuid:=gen_random_uuid(); p uuid:=gen_random_uuid(); i uuid:=gen_random_uuid();
BEGIN
  PERFORM set_config('roles_test.admin',a::text,true);
  PERFORM set_config('roles_test.otro_admin',b::text,true);
  PERFORM set_config('roles_test.general',g::text,true);
  PERFORM set_config('roles_test.personal',p::text,true);
  PERFORM set_config('roles_test.inactivo',i::text,true);
  INSERT INTO auth.users(id,email) VALUES
    (a,'roles-prueba-'||a::text||'@espoch.edu.ec'),
    (b,'roles-prueba-'||b::text||'@espoch.edu.ec'),
    (g,'roles-prueba-'||g::text||'@espoch.edu.ec'),
    (p,'roles-prueba-'||p::text||'@espoch.edu.ec'),
    (i,'roles-prueba-'||i::text||'@espoch.edu.ec');
  -- Asignar roles antes de seleccionarlos.
  INSERT INTO public.usuario_roles
    (id_usuario,id_rol,asignado_por,activo)
  VALUES
    (a,3,a,true),
    (b,3,a,true),
    (p,2,a,true),
    (i,3,a,true)
  ON CONFLICT (id_usuario,id_rol)
  DO UPDATE SET activo=true;

  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario IN (a,b);
  UPDATE public.perfiles_usuario SET id_rol=2 WHERE id_usuario=p;
  UPDATE public.perfiles_usuario SET activo=false,id_rol=3 WHERE id_usuario=i;
  IF has_function_privilege('anon','public.listar_usuarios_administracion(text,integer,integer)','EXECUTE') OR
     has_function_privilege('anon','public.asignar_rol_usuario(uuid,smallint,smallint)','EXECUTE') OR
     has_function_privilege('anon','privado.asignar_rol_usuario(uuid,smallint,smallint)','EXECUTE') THEN
    RAISE EXCEPTION 'Funciones accesibles a anon';
  END IF;
END $$;

SET LOCAL ROLE authenticated;
DO $$
DECLARE v_actor text; v_destino uuid:=current_setting('roles_test.general')::uuid;
BEGIN
  FOREACH v_actor IN ARRAY ARRAY[current_setting('roles_test.general'),current_setting('roles_test.personal'),current_setting('roles_test.inactivo'),''] LOOP
    PERFORM set_config('request.jwt.claim.sub',v_actor,true);
    BEGIN
      PERFORM public.listar_usuarios_administracion();
      RAISE EXCEPTION 'Consulta sin autorizacion';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
    BEGIN
      PERFORM public.asignar_rol_usuario(v_destino,2::smallint,1::smallint);
      RAISE EXCEPTION 'Escritura sin autorizacion';
    EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  END LOOP;
END $$;

SELECT set_config('request.jwt.claim.sub',current_setting('roles_test.admin'),true);
DO $$
DECLARE a uuid:=current_setting('roles_test.admin')::uuid;
  g uuid:=current_setting('roles_test.general')::uuid;
  b uuid:=current_setting('roles_test.otro_admin')::uuid;
  i uuid:=current_setting('roles_test.inactivo')::uuid;
  datos jsonb; fila jsonb; r smallint;
BEGIN
  datos:=public.listar_usuarios_administracion('roles-prueba-'||g::text,25,0);
  IF jsonb_array_length(datos)<>1 THEN RAISE EXCEPTION 'Busqueda incorrecta'; END IF;
  fila:=datos->0;
  IF fila->>'correo'<>('roles-prueba-'||g::text||'@espoch.edu.ec') OR
     fila->>'rol'<>'usuario_general' OR (SELECT count(*) FROM jsonb_object_keys(fila))<>7 THEN
    RAISE EXCEPTION 'Contrato expone datos incorrectos';
  END IF;
  IF jsonb_array_length(public.listar_usuarios_administracion('%',25,0))<>0 THEN RAISE EXCEPTION 'Busqueda interpreta comodines'; END IF;
  IF jsonb_array_length(public.listar_usuarios_administracion('roles-prueba-'||g::text,25,1))<>0 THEN RAISE EXCEPTION 'Paginacion incorrecta'; END IF;
  BEGIN
    PERFORM public.listar_usuarios_administracion('',51,0);
    RAISE EXCEPTION 'Limite sin validar';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN
    PERFORM public.asignar_rol_usuario(a,1::smallint,3::smallint);
    RAISE EXCEPTION 'Permitio cambiar rol propio';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN
    PERFORM public.asignar_rol_usuario(i,2::smallint,1::smallint);
    RAISE EXCEPTION 'Permitio modificar cuenta inactiva';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN
    PERFORM public.asignar_rol_usuario(gen_random_uuid(),2::smallint,1::smallint);
    RAISE EXCEPTION 'Permitio destino inexistente';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN
    PERFORM public.asignar_rol_usuario(g,9::smallint,1::smallint);
    RAISE EXCEPTION 'Permitio rol inventado';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN
    PERFORM public.asignar_rol_usuario(g,2::smallint,2::smallint);
    RAISE EXCEPTION 'No detecto rol obsoleto';
  EXCEPTION WHEN serialization_failure THEN NULL; END;
  -- Asignacion de personal sin cambiar el rol seleccionado.
  fila:=public.asignar_rol_usuario(g,2::smallint,1::smallint);

  IF (fila->>'id_rol')::smallint IS DISTINCT FROM 1
     OR jsonb_array_length(fila->'roles_asignados') IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'Asignacion multirrol incorrecta';
  END IF;

  -- Nombramiento administrativo directo prohibido.
  BEGIN
    PERFORM public.asignar_rol_usuario(g,3::smallint,1::smallint);
    RAISE EXCEPTION 'Permitio nombramiento sin gobernanza';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  -- Destitucion administrativa directa prohibida.
  BEGIN
    PERFORM public.asignar_rol_usuario(b,1::smallint,3::smallint);
    RAISE EXCEPTION 'Permitio destitucion sin gobernanza';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  -- El usuario selecciona el rol personal autorizado.
  PERFORM set_config('request.jwt.claim.sub',g::text,true);
  fila:=public.seleccionar_rol_activo(2::smallint);

  IF (fila->>'id_rol')::smallint IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'No pudo seleccionar el rol asignado';
  END IF;

  -- El administrador retira el rol personal autorizado.
  PERFORM set_config('request.jwt.claim.sub',a::text,true);
  fila:=public.asignar_rol_usuario(g,1::smallint,2::smallint);

  IF (fila->>'id_rol')::smallint IS DISTINCT FROM 1
     OR jsonb_array_length(fila->'roles_asignados') IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'Retiro de rol incorrecto';
  END IF;

  -- El usuario no puede seleccionar un rol retirado.
  PERFORM set_config('request.jwt.claim.sub',g::text,true);
  BEGIN
    PERFORM public.seleccionar_rol_activo(2::smallint);
    RAISE EXCEPTION 'Permitio seleccionar un rol retirado';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  -- Un administrador con rol general seleccionado
  -- no puede gestionar roles hasta seleccionar el administrativo.
  PERFORM set_config('request.jwt.claim.sub',b::text,true);
  PERFORM public.seleccionar_rol_activo(1::smallint);

  BEGIN
    PERFORM public.asignar_rol_usuario(g,2::smallint,1::smallint);
    RAISE EXCEPTION 'Permitio gestionar roles desde el rol general';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  RAISE NOTICE 'Roles, multirrol y restricciones de gobernanza: OK';
END $$;
RESET ROLE;
SELECT 'Pruebas de roles aprobadas; se revierten todos los datos de prueba.' AS resultado;
ROLLBACK;
