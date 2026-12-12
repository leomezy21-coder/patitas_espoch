-- Patitas ESPOCH | NOT-09 a NOT-11
-- Ejecutar como postgres en SQL Editor, preferiblemente en una copia de pruebas.
-- Una sola transaccion: si falla una comprobacion, no se confirma la migracion.
-- No se eliminan filas ni se alteran las politicas RLS o el despacho FCM.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $pre$
BEGIN
  IF current_user <> 'postgres' THEN
    RAISE EXCEPTION 'Ejecutar la migracion como postgres.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_class
    WHERE oid = 'public.notificaciones'::regclass AND relrowsecurity
  ) THEN
    RAISE EXCEPTION 'La tabla no tiene RLS activa; revisar antes de continuar.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_trigger
    WHERE tgrelid = 'public.notificaciones'::regclass
      AND tgname = 'trg_proteger_actualizacion_notificacion'
      AND tgfoid = 'privado.proteger_actualizacion_notificacion()'::regprocedure
      AND tgenabled = 'O'
  ) THEN
    RAISE EXCEPTION 'No coincide el trigger de proteccion auditado.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc
    WHERE oid = 'privado.proteger_actualizacion_notificacion()'::regprocedure
      AND NOT prosecdef
      AND regexp_replace(btrim(prosrc), '[[:space:]]+', ' ', 'g') =
          regexp_replace(btrim($original$
BEGIN
  IF current_user = 'authenticated' THEN
    IF OLD.id_usuario IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION 'Solo puedes actualizar tus propias notificaciones.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.id_notificacion IS DISTINCT FROM OLD.id_notificacion
       OR NEW.id_usuario IS DISTINCT FROM OLD.id_usuario
       OR NEW.id_incidencia IS DISTINCT FROM OLD.id_incidencia
       OR NEW.id_avistamiento IS DISTINCT FROM OLD.id_avistamiento
       OR NEW.titulo IS DISTINCT FROM OLD.titulo
       OR NEW.mensaje IS DISTINCT FROM OLD.mensaje
       OR NEW.estado_envio IS DISTINCT FROM OLD.estado_envio
       OR NEW.fecha_envio IS DISTINCT FROM OLD.fecha_envio THEN
      RAISE EXCEPTION 'Solo se permite actualizar el estado de lectura (leida) de la notificacion.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END $original$), '[[:space:]]+', ' ', 'g')
  ) THEN
    RAISE EXCEPTION 'El codigo del trigger cambio desde la auditoria; no se reemplaza.';
  END IF;
  IF pg_catalog.has_table_privilege('authenticated', 'public.notificaciones', 'UPDATE')
     OR pg_catalog.has_any_column_privilege('authenticated', 'public.notificaciones', 'UPDATE')
     OR pg_catalog.has_table_privilege('authenticated', 'public.notificaciones', 'DELETE') THEN
    RAISE EXCEPTION 'Existen permisos de escritura no previstos; revisar.';
  END IF;
END;
$pre$;

-- No usar IF NOT EXISTS: una aplicacion parcial o previa debe revisarse.
ALTER TABLE public.notificaciones
  ADD COLUMN eliminada_en timestamptz,
  ADD CONSTRAINT notificaciones_eliminada_solo_leida
    CHECK (eliminada_en IS NULL OR leida IS TRUE);

COMMENT ON COLUMN public.notificaciones.eliminada_en IS
  'Fecha de retiro logico del centro personal. NULL = no retirada. No controla el envio FCM.';

-- Conservar la proteccion original e incorporar el campo nuevo.
CREATE OR REPLACE FUNCTION privado.proteger_actualizacion_notificacion()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path TO ''
AS $function$
BEGIN
  IF current_user = 'authenticated' THEN
    IF OLD.id_usuario IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION 'Solo puedes actualizar tus propias notificaciones.'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.id_notificacion IS DISTINCT FROM OLD.id_notificacion
       OR NEW.id_usuario IS DISTINCT FROM OLD.id_usuario
       OR NEW.id_incidencia IS DISTINCT FROM OLD.id_incidencia
       OR NEW.id_avistamiento IS DISTINCT FROM OLD.id_avistamiento
       OR NEW.titulo IS DISTINCT FROM OLD.titulo
       OR NEW.mensaje IS DISTINCT FROM OLD.mensaje
       OR NEW.estado_envio IS DISTINCT FROM OLD.estado_envio
       OR NEW.fecha_envio IS DISTINCT FROM OLD.fecha_envio
       OR NEW.eliminada_en IS DISTINCT FROM OLD.eliminada_en THEN
      RAISE EXCEPTION 'Solo se permite actualizar el estado de lectura (leida) de la notificacion.'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE FUNCTION public.patitas_eliminar_notificacion_leida(p_id_notificacion uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_usuario uuid := auth.uid();
  v_filas integer;
BEGIN
  IF v_usuario IS NULL OR NOT COALESCE(privado.es_usuario_activo(), false) THEN
    RETURN false;
  END IF;
  UPDATE public.notificaciones AS n
  SET eliminada_en = statement_timestamp()
  WHERE n.id_notificacion = p_id_notificacion
    AND n.id_usuario = v_usuario
    AND n.leida IS TRUE
    AND n.eliminada_en IS NULL
    AND privado.notificacion_referencia_vigente(n.id_incidencia, n.id_avistamiento);
  GET DIAGNOSTICS v_filas = ROW_COUNT;
  RETURN v_filas > 0;
END;
$function$;

CREATE FUNCTION public.patitas_eliminar_notificaciones_leidas()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_usuario uuid := auth.uid();
  v_filas integer;
BEGIN
  IF v_usuario IS NULL OR NOT COALESCE(privado.es_usuario_activo(), false) THEN
    RETURN 0;
  END IF;
  UPDATE public.notificaciones AS n
  SET eliminada_en = statement_timestamp()
  WHERE n.id_usuario = v_usuario
    AND n.leida IS TRUE
    AND n.eliminada_en IS NULL
    AND privado.notificacion_referencia_vigente(n.id_incidencia, n.id_avistamiento);
  GET DIAGNOSTICS v_filas = ROW_COUNT;
  RETURN v_filas;
END;
$function$;

REVOKE ALL ON FUNCTION public.patitas_eliminar_notificacion_leida(uuid)
  FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.patitas_eliminar_notificaciones_leidas()
  FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.patitas_eliminar_notificacion_leida(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.patitas_eliminar_notificaciones_leidas() TO authenticated;

-- La consulta Realtime existente recibe filas propias, incluso retiradas.
-- El cliente nuevo las filtrara. No cambiar la publicacion a ciegas:
-- si usa lista explicita de columnas y falta la nueva, abortar.
DO $post$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public' AND tablename = 'notificaciones'
      AND 'eliminada_en' = ANY(attnames)
      AND rowfilter IS NULL
  ) THEN
    RAISE EXCEPTION 'Realtime no incluye eliminada_en o tiene un filtro. Revisar la publicacion.';
  END IF;
  IF NOT pg_catalog.has_column_privilege('authenticated', 'public.notificaciones', 'eliminada_en', 'SELECT') THEN
    RAISE EXCEPTION 'El cliente autenticado no puede leer eliminada_en.';
  END IF;
  IF pg_catalog.has_column_privilege('authenticated', 'public.notificaciones', 'eliminada_en', 'UPDATE') THEN
    RAISE EXCEPTION 'No debe existir permiso directo de UPDATE.';
  END IF;
  IF NOT pg_catalog.has_function_privilege('authenticated', 'public.patitas_eliminar_notificacion_leida(uuid)', 'EXECUTE')
     OR NOT pg_catalog.has_function_privilege('authenticated', 'public.patitas_eliminar_notificaciones_leidas()', 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', 'public.patitas_eliminar_notificacion_leida(uuid)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', 'public.patitas_eliminar_notificaciones_leidas()', 'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role', 'public.patitas_eliminar_notificacion_leida(uuid)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('service_role', 'public.patitas_eliminar_notificaciones_leidas()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Los permisos efectivos de las nuevas RPC no coinciden.';
  END IF;
END;
$post$;

NOTIFY pgrst, 'reload schema';
COMMIT;
