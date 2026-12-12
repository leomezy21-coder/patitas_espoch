-- Patitas ESPOCH | NOT-07 / NOT-08
-- Auditoría de notificaciones: solo lectura, sin cambios de estructura ni datos.
-- Ejecutar en SQL Editor de Supabase. Devuelve una fila JSON de metadatos.
-- No consulta mensajes, correos, identificadores de usuarios ni tokens.
WITH tabla AS (
  SELECT c.oid, c.relrowsecurity, c.relforcerowsecurity, c.relreplident,
         pg_get_userbyid(c.relowner) AS propietario
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relname = 'notificaciones'
    AND c.relkind IN ('r', 'p')
), funciones AS (
  SELECT p.oid, n.nspname AS esquema, p.proname AS nombre,
         pg_get_function_identity_arguments(p.oid) AS argumentos,
         pg_get_function_result(p.oid) AS retorno,
         pg_get_userbyid(p.proowner) AS propietario,
         p.prosecdef AS security_definer, p.proconfig AS configuracion,
         p.proacl AS acl,
         has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_execute,
         has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_execute,
         CASE WHEN p.proname IN ('patitas_marcar_notificacion_leida', 'patitas_marcar_todas_leidas')
              THEN pg_get_functiondef(p.oid) END AS definicion_marcado
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.prokind IN ('f','p')
    AND (p.proname ILIKE '%notific%' OR p.proname ILIKE '%marcar%leida%'
         OR p.prosrc ILIKE '%notificaciones%'
         OR p.oid IN (SELECT t.tgfoid FROM pg_trigger t JOIN tabla b ON b.oid = t.tgrelid WHERE NOT t.tgisinternal))
)
SELECT jsonb_pretty(jsonb_build_object(
  'tabla', (SELECT to_jsonb(t) - 'oid' FROM tabla t),
  'columnas', COALESCE((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.ordinal_position)
    FROM (SELECT ordinal_position, column_name, data_type, udt_name, is_nullable,
                 column_default, is_identity, is_generated
          FROM information_schema.columns
          WHERE table_schema = 'public' AND table_name = 'notificaciones') c), '[]'::jsonb),
  'restricciones_y_referencias', COALESCE((SELECT jsonb_agg(jsonb_build_object(
      'tabla', c.conrelid::regclass::text, 'nombre', c.conname,
      'tipo', c.contype, 'definicion', pg_get_constraintdef(c.oid)) ORDER BY c.conname)
    FROM pg_constraint c WHERE c.conrelid IN (SELECT oid FROM tabla)
      OR (c.contype = 'f' AND c.confrelid IN (SELECT oid FROM tabla))), '[]'::jsonb),
  'indices', COALESCE((SELECT jsonb_agg(to_jsonb(i) ORDER BY i.indexname)
    FROM (SELECT indexname, indexdef FROM pg_indexes
          WHERE schemaname = 'public' AND tablename = 'notificaciones') i), '[]'::jsonb),
  'politicas_rls', COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.policyname)
    FROM (SELECT policyname, permissive, roles, cmd, qual, with_check FROM pg_policies
          WHERE schemaname = 'public' AND tablename = 'notificaciones') p), '[]'::jsonb),
  'permisos_efectivos_tabla', COALESCE((SELECT jsonb_agg(jsonb_build_object(
      'rol', r.rol, 'select', has_table_privilege(r.rol, t.oid, 'SELECT'),
      'insert', has_table_privilege(r.rol, t.oid, 'INSERT'),
      'update', has_table_privilege(r.rol, t.oid, 'UPDATE'),
      'delete', has_table_privilege(r.rol, t.oid, 'DELETE'),
      'truncate', has_table_privilege(r.rol, t.oid, 'TRUNCATE')))
    FROM tabla t CROSS JOIN (VALUES ('anon'), ('authenticated'), ('service_role')) r(rol)), '[]'::jsonb),
  'permisos_columna', COALESCE((SELECT jsonb_agg(to_jsonb(g) ORDER BY g.grantee, g.column_name, g.privilege_type)
    FROM (SELECT grantee, column_name, privilege_type FROM information_schema.column_privileges
          WHERE table_schema = 'public' AND table_name = 'notificaciones'
            AND grantee IN ('PUBLIC','anon','authenticated','service_role')) g), '[]'::jsonb),
  'funciones_relacionadas', COALESCE((SELECT jsonb_agg(to_jsonb(f) - 'oid' ORDER BY f.nombre, f.argumentos)
    FROM funciones f), '[]'::jsonb),
  'triggers', COALESCE((SELECT jsonb_agg(jsonb_build_object('nombre', g.tgname,
      'estado', g.tgenabled, 'funcion', g.tgfoid::regprocedure::text,
      'definicion', pg_get_triggerdef(g.oid)) ORDER BY g.tgname)
    FROM pg_trigger g JOIN tabla t ON t.oid = g.tgrelid WHERE NOT g.tgisinternal), '[]'::jsonb),
  'publicaciones_realtime', COALESCE((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.pubname)
    FROM pg_publication_tables p WHERE p.schemaname = 'public' AND p.tablename = 'notificaciones'), '[]'::jsonb)
)) AS auditoria_notificaciones;
