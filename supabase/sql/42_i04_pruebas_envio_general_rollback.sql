-- Ejecutar exclusivamente en la base de datos local de Patitas ESPOCH.
-- No llama a Telegram. Toda modificación se revierte al finalizar.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $$
DECLARE
  v_fecha timestamptz;
  v_primero record;
  v_segundo record;
  v_esperado uuid;
BEGIN
  IF has_function_privilege('anon', 'public.reclamar_aviso_telegram_general()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.reclamar_aviso_telegram_general()', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.reclamar_aviso_telegram_general()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Permisos incorrectos en RPC general';
  END IF;
  RAISE NOTICE 'OK 1: RPC restringida al servicio (roles API)';

  UPDATE privado.configuracion_envio_telegram SET habilitado = false, desde = NULL WHERE id = 1;
  IF EXISTS (SELECT 1 FROM public.reclamar_aviso_telegram_general()) THEN
    RAISE EXCEPTION 'El envío deshabilitado reclamó una incidencia';
  END IF;
  RAISE NOTICE 'OK 2: envío deshabilitado';

  UPDATE privado.configuracion_envio_telegram SET habilitado = true, desde = clock_timestamp() + interval '100 years' WHERE id = 1;
  IF EXISTS (SELECT 1 FROM public.reclamar_aviso_telegram_general()) THEN
    RAISE EXCEPTION 'Se reclamó una incidencia anterior al corte';
  END IF;
  RAISE NOTICE 'OK 3: exclusión por fecha de activación';

  -- P08: Generar una incidencia temporal independiente.
  DECLARE
    u uuid := gen_random_uuid();
    an uuid := gen_random_uuid();
  BEGIN
    v_esperado := gen_random_uuid();

    INSERT INTO auth.users(id,email)
    VALUES(u,'telegram-p08-'||u::text||'@espoch.edu.ec');

    PERFORM public.registrar_animal_con_foto(
      u,an,'Canela Telegram P08','Perro','Mestizo','Hembra',
      'Ficha temporal de prueba',
      'https://res.cloudinary.com/prueba/image/upload/telegram.png',
      'patitas_espoch/animales/'||u::text||'/'||an::text
    );

    PERFORM set_config('request.jwt.claim.sub',u::text,true);

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_incidencia(
      v_esperado,an,'herido',
      'Incidencia temporal para prueba Telegram',
      NULL,NULL,NULL
    );

    RESET ROLE;

    SELECT fecha_registro INTO STRICT v_fecha
    FROM public.incidencias
    WHERE id_incidencia=v_esperado;
  END;

  UPDATE privado.configuracion_envio_telegram SET habilitado = true, desde = v_fecha WHERE id = 1;
  SELECT * INTO v_primero FROM public.reclamar_aviso_telegram_general();
  IF NOT FOUND OR v_primero.id_incidencia IS DISTINCT FROM v_esperado THEN
    RAISE EXCEPTION 'No se reclamó la incidencia esperada';
  END IF;
  IF v_primero.animal IS NULL OR v_primero.tipo IS NULL OR v_primero.fecha_registro IS NULL THEN
    RAISE EXCEPTION 'Datos incompletos del aviso';
  END IF;
  IF v_primero.descripcion IS DISTINCT FROM (SELECT descripcion FROM public.incidencias WHERE id_incidencia = v_esperado) THEN
    RAISE EXCEPTION 'Descripción diferente a la registrada';
  END IF;
  RAISE NOTICE 'OK 4: reclamación y datos reales de incidencia local';

  SELECT * INTO v_segundo FROM public.reclamar_aviso_telegram_general();
  IF FOUND AND v_segundo.id_incidencia = v_primero.id_incidencia THEN
    RAISE EXCEPTION 'Reclamación duplicada';
  END IF;
  RAISE NOTICE 'OK 5: no se vuelve a reclamar la misma incidencia';

  IF NOT coalesce(public.finalizar_aviso_telegram_piloto(v_primero.id_sincronizacion, 987654321::bigint, NULL), false) THEN
    RAISE EXCEPTION 'El finalizador histórico no acepta la nueva modalidad';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.sincronizaciones_incidencias s
      WHERE s.id_sincronizacion = v_primero.id_sincronizacion AND s.estado = 'enviado'
      AND s.respuesta = 'id_mensaje=987654321'
      AND s.datos_enviados ->> 'modalidad' = 'general') THEN
    RAISE EXCEPTION 'Resultado de sincronización incorrecto';
  END IF;
  RAISE NOTICE 'OK 6: finalizador compatible (mensaje simulado, no enviado)';
END $$;

ROLLBACK;
SELECT id, habilitado, desde FROM privado.configuracion_envio_telegram;
