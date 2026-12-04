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

  -- Usa una incidencia local real existente, sin modificar su descripción ni autor.
  SELECT i.id_incidencia, i.fecha_registro INTO v_esperado, v_fecha
  FROM public.incidencias i
  JOIN public.perfiles_usuario p ON p.id_usuario = i.id_usuario_reporta
  WHERE p.activo AND i.estado = 'reportada'
    AND NOT EXISTS (SELECT 1 FROM public.sincronizaciones_incidencias s
      WHERE s.id_incidencia = i.id_incidencia AND s.servicio = 'telegram'
        AND s.datos_enviados ->> 'operacion' = 'aviso_prueba_i04')
  ORDER BY i.fecha_registro DESC, i.id_incidencia
  LIMIT 1;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No hay incidencia local reportada sin envío previo. Crear una de prueba en el entorno local.';
  END IF;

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
