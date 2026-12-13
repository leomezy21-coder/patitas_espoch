-- Verificacion estructural de solo lectura. No consulta URLs ni datos personales.
SELECT
    p.proname AS funcion,
    pg_get_function_identity_arguments(p.oid) AS argumentos,
    p.prosecdef AS security_definer,
    CASE p.provolatile WHEN 'v' THEN 'VOLATILE' WHEN 's' THEN 'STABLE' WHEN 'i' THEN 'IMMUTABLE' END AS volatilidad,
    p.proconfig AS configuracion,
    has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_ejecuta,
    has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_ejecuta,
    (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.fotografias'::regclass) AS rls_fotografias,
    (SELECT count(*) FROM pg_policies WHERE schemaname = 'public' AND tablename = 'fotografias') AS politicas_fotografias,
    pg_get_functiondef(p.oid) AS definicion
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.oid = to_regprocedure('public.patitas_fotos_mis_avistamientos(uuid[])');
