-- Solo lectura. Ejecutar despues de la migracion.
SELECT jsonb_build_object(
  'columna', (
    SELECT to_jsonb(c) FROM (
      SELECT column_name, data_type, is_nullable, column_default
      FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'notificaciones'
        AND column_name = 'eliminada_en'
    ) c
  ),
  'restriccion', (
    SELECT pg_get_constraintdef(oid) FROM pg_constraint
    WHERE conrelid = 'public.notificaciones'::regclass
      AND conname = 'notificaciones_eliminada_solo_leida'
  ),
  'rls_activa', (
    SELECT relrowsecurity FROM pg_class WHERE oid = 'public.notificaciones'::regclass
  ),
  'politicas', (
    SELECT jsonb_agg(to_jsonb(p) ORDER BY p.policyname) FROM pg_policies p
    WHERE schemaname = 'public' AND tablename = 'notificaciones'
  ),
  'rpc', (
    SELECT jsonb_agg(jsonb_build_object(
      'nombre', p.proname,
      'argumentos', pg_get_function_identity_arguments(p.oid),
      'propietario', pg_get_userbyid(p.proowner),
      'security_definer', p.prosecdef,
      'configuracion', p.proconfig,
      'anon_execute', has_function_privilege('anon', p.oid, 'EXECUTE'),
      'authenticated_execute', has_function_privilege('authenticated', p.oid, 'EXECUTE'),
      'service_role_execute', has_function_privilege('service_role', p.oid, 'EXECUTE')
    ) ORDER BY p.proname) FROM pg_proc p
    JOIN pg_namespace ns ON ns.oid = p.pronamespace
    WHERE ns.nspname = 'public' AND p.proname IN (
      'patitas_eliminar_notificacion_leida', 'patitas_eliminar_notificaciones_leidas',
      'patitas_marcar_notificacion_leida', 'patitas_marcar_todas_leidas'
    )
  ),
  'permisos_authenticated', jsonb_build_object(
    'select_eliminada_en', has_column_privilege('authenticated', 'public.notificaciones', 'eliminada_en', 'SELECT'),
    'update_directo', has_any_column_privilege('authenticated', 'public.notificaciones', 'UPDATE'),
    'delete_directo', has_table_privilege('authenticated', 'public.notificaciones', 'DELETE')
  ),
  'triggers', (
    SELECT jsonb_agg(jsonb_build_object('nombre',tgname,'estado',tgenabled) ORDER BY tgname)
    FROM pg_trigger WHERE tgrelid = 'public.notificaciones'::regclass AND NOT tgisinternal
  ),
  'realtime', (
    SELECT to_jsonb(p) FROM pg_publication_tables p
    WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'notificaciones'
  ),
  'conteos', (
    SELECT jsonb_build_object(
      'total', count(*),
      'no_leidas', count(*) FILTER (WHERE NOT leida AND eliminada_en IS NULL),
      'leidas_visibles', count(*) FILTER (WHERE leida AND eliminada_en IS NULL),
      'retiradas', count(*) FILTER (WHERE eliminada_en IS NOT NULL)
    ) FROM public.notificaciones
  )
) AS verificacion_notificaciones;
