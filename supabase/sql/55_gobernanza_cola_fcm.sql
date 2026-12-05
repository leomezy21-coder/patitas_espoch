-- R11: cola push administrativa, separada de incidencias. Solo servidor.
BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='30s';
DO $$ BEGIN
 IF to_regclass('public.dispositivos_fcm') IS NULL OR to_regclass('public.envios_gobernanza') IS NULL THEN
   RAISE EXCEPTION 'Faltan dispositivos FCM o cola de gobernanza.';
 END IF;
END $$;
CREATE OR REPLACE FUNCTION public.reclamar_push_gobernanza(p_limite integer DEFAULT 3)
RETURNS TABLE(id_envio uuid,intento integer,id_solicitud uuid,dispositivos text[])
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 5 THEN
   RAISE EXCEPTION 'Limite invalido.' USING ERRCODE='22023';
 END IF;
 -- Una ejecucion interrumpida puede haber enviado el mensaje: no duplicarla.
 UPDATE public.envios_gobernanza en SET estado='error',proximo_intento=NULL,
   ultimo_error='Resultado FCM incierto: requiere revision.'
 WHERE en.canal='push' AND en.estado='procesando' AND en.proximo_intento<=clock_timestamp();
 RETURN QUERY
 WITH elegibles AS (
   SELECT en.id_envio FROM public.envios_gobernanza en
   WHERE en.canal='push' AND en.estado IN ('pendiente','error') AND en.intentos<3
      AND en.proximo_intento<=clock_timestamp()
   ORDER BY en.fecha_creacion,en.id_envio LIMIT p_limite FOR UPDATE SKIP LOCKED
 ), reclamados AS (
   UPDATE public.envios_gobernanza en SET estado='procesando',intentos=en.intentos+1,
     fecha_ultimo_intento=clock_timestamp(),proximo_intento=clock_timestamp()+interval '5 minutes',ultimo_error=NULL
   FROM elegibles el WHERE en.id_envio=el.id_envio RETURNING en.*
 )
 SELECT r.id_envio,r.intentos,e.id_solicitud,
   CASE WHEN p.activo IS TRUE THEN ARRAY(
     SELECT DISTINCT btrim(d.token_fcm::text) FROM public.dispositivos_fcm d
     WHERE d.id_usuario=r.id_destinatario AND btrim(d.token_fcm::text) ~ '^[A-Za-z0-9_-]{22}$'
     ORDER BY btrim(d.token_fcm::text)
   ) ELSE ARRAY[]::text[] END
 FROM reclamados r JOIN public.eventos_gobernanza e ON e.id_evento=r.id_evento
 JOIN public.perfiles_usuario p ON p.id_usuario=r.id_destinatario;
END $$;
CREATE OR REPLACE FUNCTION public.finalizar_push_gobernanza(p_id uuid,p_intento integer,p_resultado text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF p_id IS NULL OR p_intento IS NULL OR p_intento NOT BETWEEN 1 AND 3 OR p_resultado IS NULL
    OR p_resultado NOT IN ('aceptado','sin_dispositivo','reintentar','incierto','rechazado') THEN
   RAISE EXCEPTION 'Resultado invalido.' USING ERRCODE='22023';
 END IF;
 UPDATE public.envios_gobernanza en SET
   estado=CASE p_resultado WHEN 'aceptado' THEN 'enviado' WHEN 'sin_dispositivo' THEN 'omitido' ELSE 'error' END,
   fecha_envio=CASE WHEN p_resultado='aceptado' THEN clock_timestamp() ELSE NULL END,
   referencia_externa=CASE WHEN p_resultado='aceptado' THEN 'FCM aceptado; envio='||p_id::text ELSE NULL END,
   proximo_intento=CASE WHEN p_resultado='reintentar' AND en.intentos<3 THEN clock_timestamp()+interval '5 minutes'*en.intentos ELSE NULL END,
   ultimo_error=CASE p_resultado WHEN 'aceptado' THEN NULL WHEN 'sin_dispositivo' THEN 'Sin dispositivo FCM vigente o cuenta inactiva.'
     WHEN 'reintentar' THEN 'Fallo temporal confirmado.' WHEN 'incierto' THEN 'Resultado FCM incierto: requiere revision.' ELSE 'Envio rechazado por FCM.' END
 WHERE en.id_envio=p_id AND en.canal='push' AND en.estado='procesando' AND en.intentos=p_intento;
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION public.reclamar_push_gobernanza(integer),public.finalizar_push_gobernanza(uuid,integer,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.reclamar_push_gobernanza(integer),public.finalizar_push_gobernanza(uuid,integer,text) TO service_role;
DO $$ BEGIN
 IF has_function_privilege('anon','public.reclamar_push_gobernanza(integer)','EXECUTE') OR has_function_privilege('authenticated','public.reclamar_push_gobernanza(integer)','EXECUTE')
 OR has_function_privilege('anon','public.finalizar_push_gobernanza(uuid,integer,text)','EXECUTE') OR has_function_privilege('authenticated','public.finalizar_push_gobernanza(uuid,integer,text)','EXECUTE')
 OR NOT has_function_privilege('service_role','public.reclamar_push_gobernanza(integer)','EXECUTE') OR NOT has_function_privilege('service_role','public.finalizar_push_gobernanza(uuid,integer,text)','EXECUTE') THEN
   RAISE EXCEPTION 'Permisos incorrectos.';
 END IF;
 RAISE NOTICE 'OK: cola FCM administrativa restringida al servidor.';
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
