-- R08/R10. Frontera de servidor para operaciones individuales.
-- SOLO DOCKER por ahora. No habilita un cliente Flutter ni verifica contrasenas.
-- La Edge Function futura debe validar el JWT actual, verificar la contrasena
-- con Auth y pasar el session_id de la nueva sesion obtenida en el servidor.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
DO $$ BEGIN
  IF to_regprocedure('privado.gobernanza_ejecutar_individual_verificada(uuid,uuid,uuid,text,text)') IS NULL
     OR to_regclass('auth.sessions') IS NULL THEN
    RAISE EXCEPTION 'Faltan SQL 48 o sesiones de Supabase Auth.';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.ejecutar_gobernanza_identidad_servidor(
  p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text,
  p_sesion_actual uuid, p_sesion_verificada uuid
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_operacion uuid;
  v_usada uuid;
BEGIN
  IF p_id IS NULL OR p_actor IS NULL OR p_afectado IS NULL
     OR p_sesion_actual IS NULL OR p_sesion_verificada IS NULL
     OR p_sesion_actual = p_sesion_verificada THEN
    RAISE EXCEPTION 'Se requiere una verificacion de identidad nueva.' USING ERRCODE='42501';
  END IF;
  -- Mismo bloqueo de todas las decisiones para serializar consumo y ejecucion.
  PERFORM privado.bloquear_administradores_activos(NULL);
  -- Las dos sesiones deben existir y pertenecer al mismo usuario. La nueva
  -- sesion no se acepta si ha transcurrido mas de 120 s desde su creacion.
  IF NOT EXISTS (SELECT 1 FROM auth.sessions s
      WHERE s.id=p_sesion_actual AND s.user_id=p_actor
        AND (s.not_after IS NULL OR s.not_after > clock_timestamp()))
     OR NOT EXISTS (SELECT 1 FROM auth.sessions s
      WHERE s.id=p_sesion_verificada AND s.user_id=p_actor
        AND s.created_at BETWEEN clock_timestamp()-interval '120 seconds' AND clock_timestamp()
        AND (s.not_after IS NULL OR s.not_after > clock_timestamp()))
     OR NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id=p_actor
        AND u.email_confirmed_at IS NOT NULL AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$') THEN
    RAISE EXCEPTION 'La sesion de verificacion no es valida o ha caducado.' USING ERRCODE='42501';
  END IF;
  SELECT e.id_solicitud INTO v_usada FROM public.eventos_gobernanza e
  WHERE e.tipo_evento='sesion_verificacion_consumida'
    AND e.detalles->>'id_sesion'=p_sesion_verificada::text LIMIT 1;
  IF v_usada IS NOT NULL AND v_usada IS DISTINCT FROM p_id THEN
    RAISE EXCEPTION 'La verificacion ya fue utilizada.' USING ERRCODE='42501';
  END IF;
  v_operacion:=privado.gobernanza_ejecutar_individual_verificada(p_id,p_actor,p_afectado,p_tipo,p_motivo);
  IF v_usada IS NULL THEN
    PERFORM privado.gobernanza_evento(v_operacion,p_actor,'sesion_verificacion_consumida',
      jsonb_build_object('id_sesion',p_sesion_verificada));
  END IF;
  RETURN v_operacion;
END $$;

ALTER FUNCTION public.ejecutar_gobernanza_identidad_servidor(uuid,uuid,uuid,text,text,uuid,uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public.ejecutar_gobernanza_identidad_servidor(uuid,uuid,uuid,text,text,uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.ejecutar_gobernanza_identidad_servidor(uuid,uuid,uuid,text,text,uuid,uuid) TO service_role;

DO $$
DECLARE f text:='public.ejecutar_gobernanza_identidad_servidor(uuid,uuid,uuid,text,text,uuid,uuid)';
  r text; a uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
BEGIN
  FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP
    IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'FALLO: acceso desde %',r; END IF;
  END LOOP;
  IF NOT has_function_privilege('service_role',f,'EXECUTE') THEN RAISE EXCEPTION 'FALLO: frontera de servidor cerrada.'; END IF;
  RAISE NOTICE 'OK 1: solo service_role puede invocar la frontera desde la API.';
  BEGIN
    PERFORM public.ejecutar_gobernanza_identidad_servidor(gen_random_uuid(),a,a,'renuncia','Prueba',s,s);
    RAISE EXCEPTION 'FALLO: se acepto la misma sesion.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'OK 2: la sesion original no sirve como reautenticacion.';
  BEGIN
    PERFORM public.ejecutar_gobernanza_identidad_servidor(gen_random_uuid(),a,a,'renuncia','Prueba',s,gen_random_uuid());
    RAISE EXCEPTION 'FALLO: se aceptaron sesiones ficticias.';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  RAISE NOTICE 'OK 3: sesiones inexistentes rechazadas.';
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
