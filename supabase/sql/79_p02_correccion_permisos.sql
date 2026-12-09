BEGIN;

REVOKE TRUNCATE, TRIGGER, REFERENCES
ON ALL TABLES IN SCHEMA public
FROM anon, authenticated;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        CROSS JOIN (
            VALUES ('anon'), ('authenticated')
        ) AS r(rol)
        WHERE n.nspname = 'public'
        AND c.relkind IN ('r','p')
        AND (
            has_table_privilege(r.rol,c.oid,'TRUNCATE')
            OR has_table_privilege(r.rol,c.oid,'TRIGGER')
            OR has_any_column_privilege(r.rol,c.oid,'REFERENCES')
        )
    ) THEN
        RAISE EXCEPTION 'Todavia existen permisos excesivos';
    END IF;

    IF EXISTS (
        SELECT 1 FROM pg_tables
        WHERE schemaname = 'public'
        AND NOT rowsecurity
    ) THEN
        RAISE EXCEPTION 'Existen tablas sin RLS';
    END IF;

    RAISE NOTICE 'E30 | Permisos excesivos corregidos';
    RAISE NOTICE 'E30 | RLS conservado correctamente';
END;
$$;

COMMIT;
