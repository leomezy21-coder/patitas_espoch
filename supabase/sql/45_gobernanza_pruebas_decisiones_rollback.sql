-- R09/R10: pruebas del núcleo privado instalado por SQL 44.
-- SOLO Docker local. Cuentas ficticias y cambios de prueba dentro de ROLLBACK.
-- No invoca servicios externos ni expone RPC. No prueba ejecución final de roles.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
DECLARE
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid();
  c uuid := gen_random_uuid(); d uuid := gen_random_uuid();
  e uuid := gen_random_uuid(); candidato uuid := gen_random_uuid();
  u uuid; s uuid; v_estado text; v_inicio timestamptz; v_limite timestamptz;
BEGIN
  IF to_regprocedure('privado.gobernanza_crear_colectiva(uuid,uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'Falta SQL 44.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
    RAISE EXCEPTION 'Hay solicitudes abiertas. No ejecutar esta prueba sobre datos en uso.';
  END IF;
  FOREACH u IN ARRAY ARRAY[a,b,c,d,e,candidato] LOOP
    INSERT INTO auth.users(id,email) VALUES(u,'gov-test-'||u::text||'@espoch.edu.ec');
  END LOOP;
  INSERT INTO public.usuario_roles(id_usuario,id_rol,activo) VALUES(a,3,true);
  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=a;
  -- Aísla el número de administradores en esta transacción local, sin borrar cuentas.
  UPDATE public.perfiles_usuario p SET id_rol=1
    WHERE p.id_usuario<>a AND p.id_rol=3;
  UPDATE public.usuario_roles SET activo=false
    WHERE id_rol=3 AND activo IS TRUE AND id_usuario<>a;
  IF cardinality(privado.gobernanza_administradores())<>1 THEN RAISE EXCEPTION 'Fixture: se esperaba un administrador.'; END IF;
  BEGIN
    UPDATE public.usuario_roles SET activo=false WHERE id_usuario=a AND id_rol=3;
    RAISE EXCEPTION 'FALLO: se permitió retirar al último administrador.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  RAISE NOTICE 'OK 1: protección del último administrador (retiro directo bloqueado).';

  INSERT INTO public.usuario_roles(id_usuario,id_rol,activo) VALUES(b,3,true);
  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario=b;
  BEGIN
    PERFORM privado.gobernanza_crear_colectiva(candidato,b,'destitucion','Prueba');
    RAISE EXCEPTION 'FALLO: usuario general creó una solicitud.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM privado.gobernanza_crear_colectiva(a,b,'destitucion','  ');
    RAISE EXCEPTION 'FALLO: se aceptó un motivo vacío.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  RAISE NOTICE 'OK 2: acceso administrativo y motivo obligatorio.';

  s:=privado.gobernanza_crear_colectiva(a,b,'destitucion','Prueba oposición de 12 horas');
  IF NOT EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE id_solicitud=s
      AND estado='pendiente' AND mecanismo='oposicion_12h' AND fecha_limite IS NULL) THEN
    RAISE EXCEPTION 'FALLO: mecanismo de dos administradores.';
  END IF;
  IF NOT (3::smallint=ANY(privado.gobernanza_roles(b))) THEN RAISE EXCEPTION 'FALLO: afectado perdió permisos.'; END IF;
  IF (SELECT count(*) FROM public.envios_gobernanza en JOIN public.eventos_gobernanza ev USING(id_evento)
      WHERE ev.id_solicitud=s AND ev.tipo_evento='creada' AND en.id_destinatario=b)<>3 THEN
    RAISE EXCEPTION 'FALLO: no se registraron los tres canales de aviso.';
  END IF;
  RAISE NOTICE 'OK 3: solicitud de oposición, conservación de roles y cola de avisos.';
  BEGIN
    PERFORM privado.gobernanza_crear_colectiva(b,a,'destitucion','Solicitud simultánea');
    RAISE EXCEPTION 'FALLO: se permitió otra solicitud abierta.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  BEGIN
    INSERT INTO public.usuario_roles(id_usuario,id_rol,activo) VALUES(c,3,true);
    RAISE EXCEPTION 'FALLO: se permitió incorporar otro administrador.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    UPDATE public.perfiles_usuario SET activo=false WHERE id_usuario=b;
    RAISE EXCEPTION 'FALLO: se permitió desactivar al administrador afectado.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'OK 4: solicitud única y congelación de composición.';

  IF privado.gobernanza_iniciar_plazo(s) IS DISTINCT FROM false THEN RAISE EXCEPTION 'FALLO: plazo sin avisos.'; END IF;
  -- Simula la confirmación de entrega de R11. No se envían correos ni push.
  UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp()
    FROM public.eventos_gobernanza ev WHERE ev.id_evento=en.id_evento AND ev.id_solicitud=s
      AND ev.tipo_evento='creada' AND en.canal IN ('correo','aplicacion');
  IF privado.gobernanza_iniciar_plazo(s) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FALLO: no abrió el plazo.'; END IF;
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

  SELECT fecha_inicio_plazo,fecha_limite INTO v_inicio,v_limite FROM public.solicitudes_administrativas WHERE id_solicitud=s;
  IF v_limite-v_inicio IS DISTINCT FROM interval '12 hours' THEN RAISE EXCEPTION 'FALLO: plazo distinto de 12 horas.'; END IF;
  IF privado.gobernanza_decidir_vencimiento(s) IS DISTINCT FROM 'pendiente' THEN RAISE EXCEPTION 'FALLO: decisión anticipada.'; END IF;
  RAISE NOTICE 'OK 5: plazo de servidor, condicionado a avisos simulados, sin decisión anticipada.';
  BEGIN
    PERFORM privado.gobernanza_oponerse(a,s);
    RAISE EXCEPTION 'FALLO: solicitante pudo oponerse como afectado.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF privado.gobernanza_oponerse(b,s) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FALLO: oposición rechazada.'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE id_solicitud=s AND estado='rechazada')
    OR NOT (3::smallint=ANY(privado.gobernanza_roles(b))) THEN RAISE EXCEPTION 'FALLO: resultado de oposición.'; END IF;
  BEGIN
    PERFORM privado.gobernanza_crear_colectiva(a,b,'destitucion','Repetición antes de 24 horas');
    RAISE EXCEPTION 'FALLO: no se respetó el bloqueo de 24 horas.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  RAISE NOTICE 'OK 6: oposición exclusiva del afectado, conservación del rol y bloqueo de 24 horas.';

  s:=privado.gobernanza_crear_colectiva(b,a,'destitucion','Prueba vencimiento');
  UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp()
    FROM public.eventos_gobernanza ev WHERE ev.id_evento=en.id_evento AND ev.id_solicitud=s AND ev.tipo_evento='creada' AND en.canal IN ('correo','aplicacion');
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

  -- Simula avance del reloj solo en esta fila de prueba.
  v_inicio:=clock_timestamp()-interval '13 hours';
  UPDATE public.solicitudes_administrativas SET fecha_creacion=v_inicio-interval '1 hour',
    fecha_inicio_plazo=v_inicio, fecha_limite=v_inicio+interval '12 hours'
    WHERE id_solicitud=s;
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

  IF privado.gobernanza_decidir_vencimiento(s) IS DISTINCT FROM 'aprobada' THEN RAISE EXCEPTION 'FALLO: decisión al vencer.'; END IF;
  IF privado.gobernanza_decidir_vencimiento(s) IS DISTINCT FROM 'aprobada' THEN RAISE EXCEPTION 'FALLO: decisión repetida.'; END IF;
  IF NOT (3::smallint=ANY(privado.gobernanza_roles(a))) THEN RAISE EXCEPTION 'FALLO: la decisión ejecutó el retiro prematuramente.'; END IF;
  PERFORM privado.gobernanza_cerrar_sin_cambio(s,NULL,'cancelada','Fin del escenario de prueba');
  RAISE NOTICE 'OK 7: silencio al vencer aprueba una sola vez, sin retirar roles.';

  INSERT INTO public.usuario_roles(id_usuario,id_rol,activo) VALUES(c,3,true),(d,3,true),(e,3,true);
  UPDATE public.perfiles_usuario SET id_rol=3 WHERE id_usuario IN(c,d,e);
  s:=privado.gobernanza_crear_colectiva(a,e,'destitucion','Prueba 75 por ciento');
  IF NOT EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE id_solicitud=s AND total_electores=4 AND votos_requeridos=3)
    OR EXISTS (SELECT 1 FROM public.electores_administrativos WHERE id_solicitud=s AND id_usuario=e) THEN
    RAISE EXCEPTION 'FALLO: electorado o umbral.';
  END IF;
  UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp()
    FROM public.eventos_gobernanza ev WHERE ev.id_evento=en.id_evento AND ev.id_solicitud=s AND ev.tipo_evento='creada' AND en.canal IN ('correo','aplicacion');
  IF privado.gobernanza_iniciar_plazo(s) IS DISTINCT FROM true THEN RAISE EXCEPTION 'FALLO: votación no abierta.'; END IF;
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

  BEGIN
    PERFORM privado.gobernanza_votar(e,s,'a_favor');
    RAISE EXCEPTION 'FALLO: el afectado pudo votar.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF privado.gobernanza_votar(a,s,'a_favor') IS DISTINCT FROM 'pendiente' THEN RAISE EXCEPTION 'FALLO: primer voto.'; END IF;
  BEGIN
    PERFORM privado.gobernanza_votar(a,s,'en_contra');
    RAISE EXCEPTION 'FALLO: voto repetido.';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
  IF privado.gobernanza_votar(b,s,'a_favor') IS DISTINCT FROM 'pendiente' THEN RAISE EXCEPTION 'FALLO: umbral prematuro.'; END IF;
  IF privado.gobernanza_votar(c,s,'a_favor') IS DISTINCT FROM 'aprobada' THEN RAISE EXCEPTION 'FALLO: umbral no alcanzado.'; END IF;
  IF NOT (3::smallint=ANY(privado.gobernanza_roles(e))) THEN RAISE EXCEPTION 'FALLO: ejecución prematura.'; END IF;
  PERFORM privado.gobernanza_cerrar_sin_cambio(s,NULL,'cancelada','Fin del escenario de prueba');
  RAISE NOTICE 'OK 8: electores excluyen al afectado; 3/4 votos, voto irrevocable y aprobación.';

  s:=privado.gobernanza_crear_colectiva(a,candidato,'nombramiento','Prueba nombramiento colectivo');
  IF NOT EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE id_solicitud=s AND total_electores=5 AND votos_requeridos=4)
    OR EXISTS (SELECT 1 FROM public.electores_administrativos WHERE id_solicitud=s AND id_usuario=candidato) THEN
    RAISE EXCEPTION 'FALLO: umbral o candidato habilitado.';
  END IF;
  UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp()
    FROM public.eventos_gobernanza ev WHERE ev.id_evento=en.id_evento AND ev.id_solicitud=s AND ev.tipo_evento='creada' AND en.canal IN ('correo','aplicacion');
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

  IF privado.gobernanza_votar(a,s,'en_contra') IS DISTINCT FROM 'pendiente' THEN RAISE EXCEPTION 'FALLO: rechazo prematuro.'; END IF;
  IF privado.gobernanza_votar(b,s,'en_contra') IS DISTINCT FROM 'rechazada' THEN RAISE EXCEPTION 'FALLO: rechazo por umbral inalcanzable.'; END IF;
  IF 3::smallint=ANY(privado.gobernanza_roles(candidato)) THEN RAISE EXCEPTION 'FALLO: candidato recibió privilegios.'; END IF;
  RAISE NOTICE 'OK 9: nombramiento colectivo, candidato excluido y rechazo seguro.';

  s:=privado.gobernanza_crear_colectiva(a,candidato,'nombramiento','Prueba expiración de votación');
  UPDATE public.envios_gobernanza en SET estado='enviado',fecha_envio=clock_timestamp()
    FROM public.eventos_gobernanza ev WHERE ev.id_evento=en.id_evento AND ev.id_solicitud=s AND ev.tipo_evento='creada' AND en.canal IN ('correo','aplicacion');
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

  v_inicio:=clock_timestamp()-interval '25 hours';
  UPDATE public.solicitudes_administrativas SET fecha_creacion=v_inicio-interval '1 hour',fecha_inicio_plazo=v_inicio,
    fecha_limite=v_inicio+interval '24 hours' WHERE id_solicitud=s;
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

  IF privado.gobernanza_decidir_vencimiento(s) IS DISTINCT FROM 'expirada' THEN RAISE EXCEPTION 'FALLO: expiración.'; END IF;
  IF 3::smallint=ANY(privado.gobernanza_roles(candidato)) THEN RAISE EXCEPTION 'FALLO: candidato recibió privilegios.'; END IF;
  RAISE NOTICE 'OK 10: expiración sin umbral, sin asignación administrativa.';
END $$;
ROLLBACK;

SELECT count(*) AS solicitudes_existentes FROM public.solicitudes_administrativas;
