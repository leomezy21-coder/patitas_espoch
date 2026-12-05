-- R11: reclamar y finalizar correo de gobernanza. Solo servidor.
-- No activa cron ni envia mensajes. No modifica el esquema de tablas.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
CREATE OR REPLACE FUNCTION public.reclamar_correos_gobernanza(p_limite integer DEFAULT 3)
RETURNS TABLE(id_envio uuid,intento integer,correo text,id_solicitud uuid,tipo text,evento text,fecha_limite timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 5 THEN RAISE EXCEPTION 'Limite invalido.' USING ERRCODE='22023'; END IF;
  -- Si un trabajador desaparece durante SMTP no sabemos si el proveedor acepto.
  -- No reenviar automaticamente una entrega incierta.
  UPDATE public.envios_gobernanza en SET estado='error',proximo_intento=NULL,
    ultimo_error='Resultado SMTP incierto: requiere revision.'
    WHERE en.canal='correo' AND en.estado='procesando' AND en.proximo_intento<=clock_timestamp();
  RETURN QUERY
  WITH elegibles AS (
    SELECT en.id_envio FROM public.envios_gobernanza en
    WHERE en.canal='correo' AND en.estado IN ('pendiente','error') AND en.intentos<3
      AND en.proximo_intento<=clock_timestamp()
    ORDER BY en.fecha_creacion,en.id_envio LIMIT p_limite FOR UPDATE SKIP LOCKED
  ), reclamados AS (
    UPDATE public.envios_gobernanza en SET estado='procesando',intentos=en.intentos+1,
      fecha_ultimo_intento=clock_timestamp(),proximo_intento=clock_timestamp()+interval '5 minutes',ultimo_error=NULL
    FROM elegibles el WHERE en.id_envio=el.id_envio RETURNING en.*
  )
  SELECT r.id_envio,r.intentos,CASE WHEN p.activo IS TRUE AND u.email_confirmed_at IS NOT NULL
    AND lower(u.email) ~ '^[a-z0-9._+\-]+@espoch\.edu\.ec$' THEN lower(u.email)::text ELSE NULL::text END,
    s.id_solicitud,s.tipo,e.tipo_evento,s.fecha_limite
  FROM reclamados r JOIN public.eventos_gobernanza e ON e.id_evento=r.id_evento
    JOIN public.solicitudes_administrativas s ON s.id_solicitud=e.id_solicitud
    JOIN public.perfiles_usuario p ON p.id_usuario=r.id_destinatario
    LEFT JOIN auth.users u ON u.id=p.id_usuario;
END $$;
CREATE OR REPLACE FUNCTION public.finalizar_correo_gobernanza(p_id uuid,p_intento integer,p_resultado text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  IF p_id IS NULL OR p_intento IS NULL OR p_intento NOT BETWEEN 1 AND 3 OR p_resultado IS NULL
    OR p_resultado NOT IN ('aceptado','reintentar','incierto','rechazado','sin_destinatario') THEN
    RAISE EXCEPTION 'Resultado invalido.' USING ERRCODE='22023'; END IF;
  UPDATE public.envios_gobernanza en SET
    estado=CASE p_resultado WHEN 'aceptado' THEN 'enviado' WHEN 'sin_destinatario' THEN 'omitido' ELSE 'error' END,
    fecha_envio=CASE WHEN p_resultado='aceptado' THEN clock_timestamp() ELSE NULL END,
    referencia_externa=CASE WHEN p_resultado='aceptado' THEN 'SMTP 250; mensaje='||p_id::text ELSE NULL END,
    proximo_intento=CASE WHEN p_resultado='reintentar' AND en.intentos<3 THEN clock_timestamp()+interval '5 minutes' * en.intentos ELSE NULL END,
    ultimo_error=CASE p_resultado WHEN 'aceptado' THEN NULL WHEN 'sin_destinatario' THEN 'Cuenta inactiva o correo institucional no verificado.'
      WHEN 'reintentar' THEN 'Fallo temporal confirmado.' WHEN 'incierto' THEN 'Resultado SMTP incierto: requiere revision.' ELSE 'Correo rechazado.' END
    WHERE en.id_envio=p_id AND en.canal='correo' AND en.estado='procesando' AND en.intentos=p_intento;
  RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION public.reclamar_correos_gobernanza(integer), public.finalizar_correo_gobernanza(uuid,integer,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.reclamar_correos_gobernanza(integer), public.finalizar_correo_gobernanza(uuid,integer,text) TO service_role;
DO $$ BEGIN
 IF has_function_privilege('authenticated','public.reclamar_correos_gobernanza(integer)','EXECUTE') OR has_function_privilege('anon','public.finalizar_correo_gobernanza(uuid,integer,text)','EXECUTE') OR NOT has_function_privilege('service_role','public.finalizar_correo_gobernanza(uuid,integer,text)','EXECUTE') THEN RAISE EXCEPTION 'Permisos incorrectos.'; END IF;
 RAISE NOTICE 'OK: cola SMTP restringida al servidor.';
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
