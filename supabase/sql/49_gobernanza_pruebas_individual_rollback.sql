-- SOLO DOCKER. La identidad se SIMULA invocando el núcleo como postgres.
-- No prueba reautenticación real, Edge Function ni entrega de correo.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $$
DECLARE a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
  u uuid; s uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); q uuid; n integer;
  v_resultado uuid; v_roles smallint[]; v_rol_activo smallint; v_total_admins integer;
BEGIN
  IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
    RAISE EXCEPTION 'Existe solicitud abierta; no ejecutar prueba.';
  END IF;
  FOREACH u IN ARRAY ARRAY[a,b,c] LOOP
    INSERT INTO auth.users(id,email) VALUES(u,'gov-ind-'||u::text||'@espoch.edu.ec');
  END LOOP;
  INSERT INTO public.usuario_roles(id_usuario,id_rol,activo) VALUES(a,3,true),(b,2,true),(c,2,true);
  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=a;
  UPDATE public.perfiles_usuario SET id_rol=1 WHERE id_rol=3 AND id_usuario<>a;
  UPDATE public.usuario_roles SET activo=false WHERE id_rol=3 AND activo AND id_usuario<>a;
  IF cardinality(privado.gobernanza_administradores())<>1 THEN RAISE EXCEPTION 'Fixture inválida.'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) r
      WHERE has_function_privilege(r,'privado.gobernanza_ejecutar_individual_verificada(uuid,uuid,uuid,text,text)','EXECUTE')) THEN
    RAISE EXCEPTION 'FALLO: acceso directo.'; END IF;
  RAISE NOTICE 'OK 1: núcleo individual cerrado a roles API.';
  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),a,a,'renuncia','Prueba último administrador');
    RAISE EXCEPTION 'FALLO: renuncia del último administrador.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  RAISE NOTICE 'OK 2: último administrador no puede renunciar.';
  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),b,c,'nombramiento','Prueba sin permiso');
    RAISE EXCEPTION 'FALLO: usuario no administrador pudo nombrar.';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),a,b,'nombramiento',' ');
    RAISE EXCEPTION 'FALLO: motivo vacío.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  RAISE NOTICE 'OK 3: rol administrativo activo y motivo obligatorios.';
  v_resultado:=privado.gobernanza_ejecutar_individual_verificada(s,a,b,'nombramiento','Nombramiento ficticio');
  v_roles:=privado.gobernanza_roles(b);
  SELECT id_rol INTO v_rol_activo FROM public.perfiles_usuario WHERE id_usuario=b;
  v_total_admins:=cardinality(privado.gobernanza_administradores());
  IF v_resultado IS DISTINCT FROM s OR v_roles IS DISTINCT FROM ARRAY[1,2,3]::smallint[]
    OR v_rol_activo IS DISTINCT FROM 1::smallint OR v_total_admins IS DISTINCT FROM 2 THEN
    RAISE EXCEPTION 'FALLO: nombramiento único. ID correcto: %, roles: %, rol activo: %, administradores: %',
      v_resultado IS NOT DISTINCT FROM s,v_roles,v_rol_activo,v_total_admins;
  END IF;
  RAISE NOTICE 'OK 4: nombramiento excepcional simulado conserva roles y selección.';
  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),a,c,'nombramiento','Prueba colectiva obligatoria');
    RAISE EXCEPTION 'FALLO: nombramiento directo con dos administradores.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  RAISE NOTICE 'OK 5: con dos administradores se exige aprobación colectiva.';
  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=b;
  q:=privado.gobernanza_crear_colectiva(a,b,'destitucion','Bloqueo temporal ficticio');
  BEGIN
    PERFORM privado.gobernanza_ejecutar_individual_verificada(gen_random_uuid(),b,b,'renuncia','Prueba congelación');
    RAISE EXCEPTION 'FALLO: renuncia durante procedimiento abierto.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM privado.gobernanza_oponerse(b,q);
  RAISE NOTICE 'OK 6: se conserva composición mientras existe solicitud abierta.';
  -- Primero ejecutar la operación; después observar el estado en sentencias separadas.
  v_resultado:=privado.gobernanza_ejecutar_individual_verificada(t,b,b,'renuncia','Renuncia ficticia');
  v_roles:=privado.gobernanza_roles(b);
  SELECT id_rol INTO v_rol_activo FROM public.perfiles_usuario WHERE id_usuario=b;
  v_total_admins:=cardinality(privado.gobernanza_administradores());
  RAISE NOTICE 'Diagnóstico renuncia: ID correcto=%, roles=%, rol activo=%, administradores=%',
    v_resultado IS NOT DISTINCT FROM t,v_roles,v_rol_activo,v_total_admins;
  IF v_resultado IS DISTINCT FROM t OR v_roles IS DISTINCT FROM ARRAY[1,2]::smallint[]
    OR v_rol_activo IS DISTINCT FROM 1::smallint OR v_total_admins IS DISTINCT FROM 1 THEN
    RAISE EXCEPTION 'FALLO: renuncia. ID correcto: %, roles: %, rol activo: %, administradores: %',
      v_resultado IS NOT DISTINCT FROM t,v_roles,v_rol_activo,v_total_admins;
  END IF;
  RAISE NOTICE 'OK 7: renuncia simulada conserva general y personal; rol activo vuelve a general.';
  IF privado.gobernanza_ejecutar_individual_verificada(t,b,b,'renuncia','Renuncia ficticia') IS DISTINCT FROM t THEN
    RAISE EXCEPTION 'FALLO: reintento.'; END IF;
  SELECT count(*) INTO n FROM public.eventos_gobernanza WHERE id_solicitud=t AND tipo_evento='ejecutada';
  IF n<>1 OR (SELECT count(*) FROM public.bitacora_cambio_roles WHERE id_usuario_afectado=b AND accion='retiro' AND rol_anterior=3)<>1
    OR NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza ev USING(id_evento)
       WHERE ev.id_solicitud=t AND ev.tipo_evento='ejecutada' AND en.id_destinatario=b AND en.canal='correo' AND en.estado='pendiente')
    OR NOT EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE id_solicitud=t AND fecha_verificacion_identidad IS NOT NULL AND estado='ejecutada') THEN
    RAISE EXCEPTION 'FALLO: auditoría, idempotencia o aviso.'; END IF;
  RAISE NOTICE 'OK 8: auditoría, idempotencia y cola de correo (simulados).';
END $$;
ROLLBACK;
SELECT count(*) AS solicitudes_existentes FROM public.solicitudes_administrativas;
