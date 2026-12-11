-- SOLO DOCKER LOCAL. Pruebas del SQL 46 con cuentas ficticias y avisos simulados.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $$
DECLARE a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 d uuid:=gen_random_uuid(); u uuid; s uuid; t timestamptz; n bigint; v_resultado text;
BEGIN
  IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
    RAISE EXCEPTION 'Hay una solicitud abierta; no realizar esta prueba.';
  END IF;
  FOREACH u IN ARRAY ARRAY[a,b,c,d] LOOP
    INSERT INTO auth.users(id,email) VALUES(u,'gov-exec-'||u::text||'@espoch.edu.ec');
  END LOOP;
  INSERT INTO public.usuario_roles(id_usuario,id_rol,activo) VALUES(a,3,true),(b,3,true),(a,2,true),(d,2,true);
  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario IN(a,b);
  UPDATE public.perfiles_usuario SET id_rol=1 WHERE id_rol=3 AND id_usuario NOT IN(a,b);
  UPDATE public.usuario_roles SET activo=false WHERE id_rol=3 AND activo AND id_usuario NOT IN(a,b);
  IF cardinality(privado.gobernanza_administradores())<>2 THEN RAISE EXCEPTION 'Fixture no válida.'; END IF;
  IF EXISTS (SELECT 1 FROM unnest(ARRAY['anon','authenticated','service_role']) r
    WHERE has_function_privilege(r,'privado.gobernanza_ejecutar_colectiva(uuid)','EXECUTE')) THEN
    RAISE EXCEPTION 'FALLO: ejecutor expuesto.';
  END IF;
  RAISE NOTICE 'OK 1: acceso directo al ejecutor bloqueado.';

  s:=privado.gobernanza_crear_colectiva(a,b,'destitucion','Prueba de oposición');
  IF privado.gobernanza_ejecutar_colectiva(s) IS DISTINCT FROM 'pendiente' OR NOT (3::smallint=ANY(privado.gobernanza_roles(b))) THEN
    RAISE EXCEPTION 'FALLO: ejecución antes de aprobación.';
  END IF;
  RAISE NOTICE 'OK 2: solicitud pendiente no cambia roles.';
  PERFORM privado.gobernanza_oponerse(b,s);
  IF privado.gobernanza_ejecutar_colectiva(s) IS DISTINCT FROM 'rechazada' OR NOT (3::smallint=ANY(privado.gobernanza_roles(b))) THEN
    RAISE EXCEPTION 'FALLO: se ejecutó una decisión rechazada.';
  END IF;
  RAISE NOTICE 'OK 3: oposición protege rol administrativo.';

  s:=privado.gobernanza_crear_colectiva(b,a,'destitucion','Prueba de silencio');
  UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp()
    FROM public.eventos_gobernanza e WHERE en.id_evento=e.id_evento AND e.id_solicitud=s AND e.tipo_evento='creada' AND en.canal IN ('correo','aplicacion');
  IF privado.gobernanza_iniciar_plazo(s) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FALLO: no inició plazo.'; END IF;
  -- P08: Validar y simular inicio de votacion.
  IF EXISTS (
    SELECT 1 FROM public.solicitudes_administrativas
    WHERE id_solicitud=s AND mecanismo='votacion'
  ) THEN

    IF NOT EXISTS (
      SELECT 1 FROM public.solicitudes_administrativas
      WHERE id_solicitud=s
        AND fecha_inicio_plazo BETWEEN
            clock_timestamp()+interval '4 minutes'
            AND clock_timestamp()+interval '5 minutes'
        AND fecha_limite-fecha_inicio_plazo=interval '24 hours'
    ) THEN
      RAISE EXCEPTION 'Tiempos de votacion incorrectos';
    END IF;

    -- Un elector no puede votar antes del inicio.
    BEGIN
      PERFORM privado.gobernanza_votar(
        (SELECT id_usuario
         FROM public.electores_administrativos
         WHERE id_solicitud=s
         ORDER BY id_usuario LIMIT 1),
        s,'a_favor'
      );

      RAISE EXCEPTION 'Permitio votar antes del inicio';

    EXCEPTION WHEN invalid_parameter_value THEN
      IF SQLERRM NOT LIKE '%no ha iniciado%' THEN
        RAISE;
      END IF;
    END;

    -- Simular seis minutos transcurridos.
    UPDATE public.solicitudes_administrativas
    SET fecha_creacion=least(
          fecha_creacion,
          fecha_inicio_plazo-interval '6 minutes'
        ),
        fecha_inicio_plazo=fecha_inicio_plazo-interval '6 minutes',
        fecha_limite=fecha_limite-interval '6 minutes'
    WHERE id_solicitud=s;

    RAISE NOTICE 'Inicio de 5 minutos y duracion de 24 horas: OK';

  END IF;
  -- P08: Simular entrega de avisos antes del inicio.
  UPDATE public.envios_gobernanza en
  SET estado='enviado',
      fecha_envio=least(
        clock_timestamp(),
        sol.fecha_inicio_plazo-interval '1 second'
      )
  FROM public.eventos_gobernanza ev
  JOIN public.solicitudes_administrativas sol
    ON sol.id_solicitud=ev.id_solicitud
  WHERE en.id_evento=ev.id_evento
    AND ev.id_solicitud=s
    AND ev.tipo_evento='plazo_iniciado'
    AND en.canal IN ('correo','aplicacion');

  IF privado.gobernanza_aviso_plazo_confirmado(s)
     IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Avisos de plazo no confirmados';
  END IF;

  t:=clock_timestamp()-interval '13 hours';
  UPDATE public.solicitudes_administrativas SET fecha_creacion=t-interval '1 hour',fecha_inicio_plazo=t,fecha_limite=t+interval '12 hours' WHERE id_solicitud=s;
  -- P08: Simular entrega de avisos antes del inicio.
  UPDATE public.envios_gobernanza en
  SET estado='enviado',
      fecha_envio=least(
        clock_timestamp(),
        sol.fecha_inicio_plazo-interval '1 second'
      )
  FROM public.eventos_gobernanza ev
  JOIN public.solicitudes_administrativas sol
    ON sol.id_solicitud=ev.id_solicitud
  WHERE en.id_evento=ev.id_evento
    AND ev.id_solicitud=s
    AND ev.tipo_evento='plazo_iniciado'
    AND en.canal IN ('correo','aplicacion');

  IF privado.gobernanza_aviso_plazo_confirmado(s)
     IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Avisos de plazo no confirmados';
  END IF;

  IF privado.gobernanza_decidir_vencimiento(s) IS DISTINCT FROM 'aprobada' THEN RAISE EXCEPTION 'FALLO: no aprobó al vencer.'; END IF;
  v_resultado:=privado.gobernanza_ejecutar_colectiva(s);
  IF v_resultado IS DISTINCT FROM 'ejecutada'
     OR privado.gobernanza_roles(a) IS DISTINCT FROM ARRAY[1,2]::smallint[]
     OR (SELECT id_rol FROM public.perfiles_usuario WHERE id_usuario=a) IS DISTINCT FROM 1::smallint
     OR cardinality(privado.gobernanza_administradores())<>1 THEN RAISE EXCEPTION 'FALLO: retiro o roles conservados.'; END IF;
  RAISE NOTICE 'OK 4: destitución efectiva; conserva roles general y personal, restablece rol activo.';
  SELECT count(*) INTO n FROM public.bitacora_cambio_roles WHERE id_usuario_afectado=a AND accion='retiro' AND rol_anterior=3;
  IF n<>1 OR NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza ev USING(id_evento)
     WHERE ev.id_solicitud=s AND ev.tipo_evento='ejecutada' AND en.id_destinatario=a AND en.canal='correo' AND en.estado='pendiente') THEN
    RAISE EXCEPTION 'FALLO: auditoría o correo final pendiente.';
  END IF;
  v_resultado:=privado.gobernanza_ejecutar_colectiva(s);
  IF v_resultado IS DISTINCT FROM 'ejecutada'
     OR (SELECT count(*) FROM public.bitacora_cambio_roles WHERE id_usuario_afectado=a AND accion='retiro' AND rol_anterior=3)<>n
     OR (SELECT count(*) FROM public.eventos_gobernanza WHERE id_solicitud=s AND tipo_evento='ejecutada')<>1 THEN RAISE EXCEPTION 'FALLO: ejecución duplicada.'; END IF;
  RAISE NOTICE 'OK 5: auditoría, cola de correo e idempotencia.';
  BEGIN
    UPDATE public.usuario_roles SET activo=false WHERE id_usuario=b AND id_rol=3;
    RAISE EXCEPTION 'FALLO: retiro del último administrador.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  RAISE NOTICE 'OK 6: sigue protegido el último administrador.';

  -- Alta directa exclusivamente para preparar datos ficticios del test.
  INSERT INTO public.usuario_roles(id_usuario,id_rol,activo) VALUES(c,3,true);
  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=c;
  s:=privado.gobernanza_crear_colectiva(b,d,'nombramiento','Prueba nombramiento con dos administradores');
  UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp()
    FROM public.eventos_gobernanza e WHERE en.id_evento=e.id_evento AND e.id_solicitud=s AND e.tipo_evento='creada' AND en.canal IN ('correo','aplicacion');
  PERFORM privado.gobernanza_iniciar_plazo(s);
  -- P08: Validar y simular inicio de votacion.
  IF EXISTS (
    SELECT 1 FROM public.solicitudes_administrativas
    WHERE id_solicitud=s AND mecanismo='votacion'
  ) THEN

    IF NOT EXISTS (
      SELECT 1 FROM public.solicitudes_administrativas
      WHERE id_solicitud=s
        AND fecha_inicio_plazo BETWEEN
            clock_timestamp()+interval '4 minutes'
            AND clock_timestamp()+interval '5 minutes'
        AND fecha_limite-fecha_inicio_plazo=interval '24 hours'
    ) THEN
      RAISE EXCEPTION 'Tiempos de votacion incorrectos';
    END IF;

    -- Un elector no puede votar antes del inicio.
    BEGIN
      PERFORM privado.gobernanza_votar(
        (SELECT id_usuario
         FROM public.electores_administrativos
         WHERE id_solicitud=s
         ORDER BY id_usuario LIMIT 1),
        s,'a_favor'
      );

      RAISE EXCEPTION 'Permitio votar antes del inicio';

    EXCEPTION WHEN invalid_parameter_value THEN
      IF SQLERRM NOT LIKE '%no ha iniciado%' THEN
        RAISE;
      END IF;
    END;

    -- Simular seis minutos transcurridos.
    UPDATE public.solicitudes_administrativas
    SET fecha_creacion=least(
          fecha_creacion,
          fecha_inicio_plazo-interval '6 minutes'
        ),
        fecha_inicio_plazo=fecha_inicio_plazo-interval '6 minutes',
        fecha_limite=fecha_limite-interval '6 minutes'
    WHERE id_solicitud=s;

    RAISE NOTICE 'Inicio de 5 minutos y duracion de 24 horas: OK';

  END IF;
  -- P08: Simular entrega de avisos antes del inicio.
  UPDATE public.envios_gobernanza en
  SET estado='enviado',
      fecha_envio=least(
        clock_timestamp(),
        sol.fecha_inicio_plazo-interval '1 second'
      )
  FROM public.eventos_gobernanza ev
  JOIN public.solicitudes_administrativas sol
    ON sol.id_solicitud=ev.id_solicitud
  WHERE en.id_evento=ev.id_evento
    AND ev.id_solicitud=s
    AND ev.tipo_evento='plazo_iniciado'
    AND en.canal IN ('correo','aplicacion');

  IF privado.gobernanza_aviso_plazo_confirmado(s)
     IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Avisos de plazo no confirmados';
  END IF;

  IF privado.gobernanza_votar(b,s,'a_favor') IS DISTINCT FROM 'pendiente' THEN RAISE EXCEPTION 'FALLO: primer voto.'; END IF;
  IF privado.gobernanza_ejecutar_colectiva(s) IS DISTINCT FROM 'pendiente' THEN
    RAISE EXCEPTION 'FALLO: nombramiento sin unanimidad.';
  END IF;
  IF privado.gobernanza_votar(c,s,'a_favor') IS DISTINCT FROM 'aprobada' THEN RAISE EXCEPTION 'FALLO: unanimidad no alcanzada.'; END IF;
  v_resultado:=privado.gobernanza_ejecutar_colectiva(s);
  IF v_resultado IS DISTINCT FROM 'ejecutada'
     OR privado.gobernanza_roles(d) IS DISTINCT FROM ARRAY[1,2,3]::smallint[]
     OR (SELECT id_rol FROM public.perfiles_usuario WHERE id_usuario=d) IS DISTINCT FROM 1::smallint THEN
    RAISE EXCEPTION 'FALLO: nombramiento o conservación de rol seleccionado.';
  END IF;
  RAISE NOTICE 'OK 7: nombramiento unánime, conserva roles y selección anterior.';

  s:=privado.gobernanza_crear_colectiva(b,d,'destitucion','Prueba destitución por votos');
  UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp()
    FROM public.eventos_gobernanza e WHERE en.id_evento=e.id_evento AND e.id_solicitud=s AND e.tipo_evento='creada' AND en.canal IN ('correo','aplicacion');
  PERFORM privado.gobernanza_iniciar_plazo(s);
  -- P08: Validar y simular inicio de votacion.
  IF EXISTS (
    SELECT 1 FROM public.solicitudes_administrativas
    WHERE id_solicitud=s AND mecanismo='votacion'
  ) THEN

    IF NOT EXISTS (
      SELECT 1 FROM public.solicitudes_administrativas
      WHERE id_solicitud=s
        AND fecha_inicio_plazo BETWEEN
            clock_timestamp()+interval '4 minutes'
            AND clock_timestamp()+interval '5 minutes'
        AND fecha_limite-fecha_inicio_plazo=interval '24 hours'
    ) THEN
      RAISE EXCEPTION 'Tiempos de votacion incorrectos';
    END IF;

    -- Un elector no puede votar antes del inicio.
    BEGIN
      PERFORM privado.gobernanza_votar(
        (SELECT id_usuario
         FROM public.electores_administrativos
         WHERE id_solicitud=s
         ORDER BY id_usuario LIMIT 1),
        s,'a_favor'
      );

      RAISE EXCEPTION 'Permitio votar antes del inicio';

    EXCEPTION WHEN invalid_parameter_value THEN
      IF SQLERRM NOT LIKE '%no ha iniciado%' THEN
        RAISE;
      END IF;
    END;

    -- Simular seis minutos transcurridos.
    UPDATE public.solicitudes_administrativas
    SET fecha_creacion=least(
          fecha_creacion,
          fecha_inicio_plazo-interval '6 minutes'
        ),
        fecha_inicio_plazo=fecha_inicio_plazo-interval '6 minutes',
        fecha_limite=fecha_limite-interval '6 minutes'
    WHERE id_solicitud=s;

    RAISE NOTICE 'Inicio de 5 minutos y duracion de 24 horas: OK';

  END IF;
  -- P08: Simular entrega de avisos antes del inicio.
  UPDATE public.envios_gobernanza en
  SET estado='enviado',
      fecha_envio=least(
        clock_timestamp(),
        sol.fecha_inicio_plazo-interval '1 second'
      )
  FROM public.eventos_gobernanza ev
  JOIN public.solicitudes_administrativas sol
    ON sol.id_solicitud=ev.id_solicitud
  WHERE en.id_evento=ev.id_evento
    AND ev.id_solicitud=s
    AND ev.tipo_evento='plazo_iniciado'
    AND en.canal IN ('correo','aplicacion');

  IF privado.gobernanza_aviso_plazo_confirmado(s)
     IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Avisos de plazo no confirmados';
  END IF;

  IF privado.gobernanza_votar(b,s,'a_favor') IS DISTINCT FROM 'pendiente' THEN RAISE EXCEPTION 'FALLO: primer voto.'; END IF;
  IF privado.gobernanza_votar(c,s,'a_favor') IS DISTINCT FROM 'aprobada' THEN RAISE EXCEPTION 'FALLO: votación colectiva.'; END IF;
  v_resultado:=privado.gobernanza_ejecutar_colectiva(s);
  IF v_resultado IS DISTINCT FROM 'ejecutada' OR privado.gobernanza_roles(d) IS DISTINCT FROM ARRAY[1,2]::smallint[] THEN RAISE EXCEPTION 'FALLO: retiro por votación.'; END IF;
  RAISE NOTICE 'OK 8: destitución por votación ejecutada correctamente.';
END $$;
ROLLBACK;
SELECT count(*) AS solicitudes_existentes FROM public.solicitudes_administrativas;
