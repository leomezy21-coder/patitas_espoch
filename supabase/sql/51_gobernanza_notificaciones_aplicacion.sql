-- R11: publicar avisos internos de gobernanza en la tabla existente.
-- No envía SMTP/FCM ni cambia roles/plazos. Instalar primero en Docker.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $$ BEGIN
  IF to_regclass('public.envios_gobernanza') IS NULL OR to_regclass('public.notificaciones') IS NULL
  OR to_regprocedure('privado.gobernanza_evento(uuid,uuid,text,jsonb,uuid[])') IS NULL THEN
    RAISE EXCEPTION 'Faltan estructuras de gobernanza o notificaciones.';
  END IF;
END $$;
CREATE OR REPLACE FUNCTION privado.gobernanza_publicar_aviso_aplicacion(p_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE
  en public.envios_gobernanza%ROWTYPE;
  ev public.eventos_gobernanza%ROWTYPE;
  s public.solicitudes_administrativas%ROWTYPE;
  v_titulo text; v_mensaje text; v_tipo text;
BEGIN
  SELECT * INTO en FROM public.envios_gobernanza WHERE id_envio=p_id FOR UPDATE;
  IF NOT FOUND OR en.canal<>'aplicacion' THEN RETURN false; END IF;
  IF en.estado='enviado' THEN RETURN true; END IF;
  IF en.estado NOT IN ('pendiente','error') THEN RETURN false; END IF;
  SELECT * INTO STRICT ev FROM public.eventos_gobernanza WHERE id_evento=en.id_evento;
  SELECT * INTO STRICT s FROM public.solicitudes_administrativas WHERE id_solicitud=ev.id_solicitud;
  IF NOT EXISTS (SELECT 1 FROM public.perfiles_usuario WHERE id_usuario=en.id_destinatario AND activo IS TRUE) THEN
    UPDATE public.envios_gobernanza SET estado='omitido',intentos=intentos+1,
      fecha_ultimo_intento=clock_timestamp(),proximo_intento=NULL,ultimo_error='Cuenta inactiva.' WHERE id_envio=p_id;
    RETURN false;
  END IF;
  v_tipo:=CASE s.tipo WHEN 'destitucion' THEN 'Retiro administrativo' WHEN 'nombramiento' THEN 'Nombramiento administrativo' ELSE 'Renuncia administrativa' END;
  v_titulo:=v_tipo||' - '||CASE ev.tipo_evento
    WHEN 'creada' THEN 'Nueva solicitud' WHEN 'plazo_iniciado' THEN 'Plazo iniciado'
    WHEN 'ejecutada' THEN 'Operación ejecutada' WHEN 'rechazada' THEN 'Solicitud rechazada'
    WHEN 'cancelada' THEN 'Solicitud cancelada' WHEN 'expirada' THEN 'Solicitud expirada'
    WHEN 'aprobada' THEN 'Solicitud aprobada' ELSE 'Actualización' END;
  v_mensaje:=CASE ev.tipo_evento
    WHEN 'creada' THEN 'Se registró una solicitud administrativa. El plazo se iniciará después de los avisos obligatorios. Los permisos actuales se conservan.'
    WHEN 'plazo_iniciado' THEN 'El plazo administrativo ha iniciado. Consulte la solicitud y su fecha límite.'
    WHEN 'ejecutada' THEN 'Se ejecutó una decisión administrativa. La cuenta no ha sido eliminada; los demás roles se conservan.'
    WHEN 'rechazada' THEN 'La solicitud fue rechazada. No se modificaron los permisos por esta solicitud.'
    WHEN 'cancelada' THEN 'La solicitud fue cancelada.'
    WHEN 'expirada' THEN 'La solicitud terminó sin alcanzar la aprobación necesaria.'
    ELSE 'Consulte el estado de la solicitud administrativa.' END;
  v_mensaje:=v_mensaje||' Referencia: '||s.id_solicitud::text;
  -- UUID del envío como ID estable: una fila de cola = una notificación interna.
  -- No se reutiliza el canal FCM de incidencias ni se inventa una incidencia.
  INSERT INTO public.notificaciones(id_notificacion,id_usuario,id_incidencia,id_avistamiento,titulo,mensaje,leida,estado_envio,fecha_envio)
    VALUES(en.id_envio,en.id_destinatario,NULL,NULL,left(v_titulo,150),v_mensaje,false,'enviado',clock_timestamp());
  UPDATE public.envios_gobernanza SET estado='enviado',intentos=intentos+1,
    fecha_ultimo_intento=clock_timestamp(),fecha_envio=clock_timestamp(),proximo_intento=NULL,
    referencia_externa=en.id_envio::text,ultimo_error=NULL WHERE id_envio=p_id;
  RETURN true;
END $$;
REVOKE ALL ON FUNCTION privado.gobernanza_publicar_aviso_aplicacion(uuid) FROM PUBLIC,anon,authenticated,service_role;
-- RPC de lote exclusiva del servidor. No acepta destinatarios ni mensajes.
CREATE OR REPLACE FUNCTION public.procesar_avisos_gobernanza_aplicacion(p_limite integer DEFAULT 10)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r record; v_ok integer:=0; v_omitidos integer:=0; v_error integer:=0;
BEGIN
  IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 30 THEN RAISE EXCEPTION 'Límite inválido.' USING ERRCODE='22023'; END IF;
  FOR r IN SELECT id_envio FROM public.envios_gobernanza
    WHERE canal='aplicacion' AND estado IN ('pendiente','error') AND intentos<3
      AND proximo_intento<=clock_timestamp()
    ORDER BY fecha_creacion,id_envio LIMIT p_limite FOR UPDATE SKIP LOCKED
  LOOP
    BEGIN
      IF privado.gobernanza_publicar_aviso_aplicacion(r.id_envio) THEN v_ok:=v_ok+1;
      ELSE v_omitidos:=v_omitidos+1; END IF;
    EXCEPTION WHEN OTHERS THEN
      UPDATE public.envios_gobernanza SET estado='error',intentos=intentos+1,
        fecha_ultimo_intento=clock_timestamp(),proximo_intento=clock_timestamp()+interval '5 minutes',
        ultimo_error='Error de publicación interna ('||SQLSTATE||').' WHERE id_envio=r.id_envio;
      v_error:=v_error+1;
    END;
  END LOOP;
  RETURN jsonb_build_object('publicadas',v_ok,'omitidas',v_omitidos,'errores',v_error);
END $$;
REVOKE ALL ON FUNCTION public.procesar_avisos_gobernanza_aplicacion(integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.procesar_avisos_gobernanza_aplicacion(integer) TO service_role;
DO $$ BEGIN
  IF has_function_privilege('anon','public.procesar_avisos_gobernanza_aplicacion(integer)','EXECUTE')
  OR has_function_privilege('authenticated','public.procesar_avisos_gobernanza_aplicacion(integer)','EXECUTE')
  OR NOT has_function_privilege('service_role','public.procesar_avisos_gobernanza_aplicacion(integer)','EXECUTE')
  OR has_function_privilege('service_role','privado.gobernanza_publicar_aviso_aplicacion(uuid)','EXECUTE') THEN
    RAISE EXCEPTION 'Privilegios inesperados.';
  END IF;
  RAISE NOTICE 'OK: publicación interna restringida al servidor.';
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
