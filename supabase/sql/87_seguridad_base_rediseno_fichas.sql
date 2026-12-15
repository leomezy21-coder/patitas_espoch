-- =====================================================
-- PATITAS ESPOCH
-- 87_seguridad_base_rediseno_fichas.sql
--
-- Refuerzo de permisos previo al rediseno funcional.
-- No modifica ni elimina registros existentes.
-- Validar inicialmente en Supabase local.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- =====================================================
-- 1. REVOCAR ESCRITURA DIRECTA SOBRE TABLAS
-- =====================================================

REVOKE INSERT, UPDATE, DELETE, TRUNCATE
ON TABLE
    public.historial_estados_incidencias,
    public.incidencias,
    public.registros_interoperabilidad,
    public.roles,
    public.sincronizaciones_incidencias,
    public.vinculaciones_telegram,
    public.zonas
FROM PUBLIC, anon, authenticated;

-- =====================================================
-- 2. REVOCAR ESCRITURA DIRECTA POR COLUMNA
-- =====================================================

DO $columnas$
DECLARE
    v_tabla record;
BEGIN
    FOR v_tabla IN
        SELECT
            table_name,
            string_agg(
                quote_ident(column_name),
                ', ' ORDER BY ordinal_position
            ) AS columnas
        FROM information_schema.columns
        WHERE table_schema = 'public'
          AND table_name IN (
              'historial_estados_incidencias',
              'incidencias',
              'registros_interoperabilidad',
              'roles',
              'sincronizaciones_incidencias',
              'vinculaciones_telegram',
              'zonas'
          )
        GROUP BY table_name
    LOOP
        EXECUTE format(
            'REVOKE INSERT (%s), UPDATE (%s)
             ON TABLE public.%I
             FROM PUBLIC, anon, authenticated',
            v_tabla.columnas,
            v_tabla.columnas,
            v_tabla.table_name
        );
    END LOOP;
END;
$columnas$;

-- =====================================================
-- 3. RESTRINGIR RPC DE FICHAS DE ANIMALES
-- =====================================================

REVOKE ALL
ON FUNCTION
    public.listar_fichas_animales(boolean),
    public.obtener_ficha_animal(uuid),
    public.revisar_registro_animal(uuid,text,text),
    public.validar_comportamiento_animal(uuid,text,text,text)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE
ON FUNCTION
    public.listar_fichas_animales(boolean),
    public.obtener_ficha_animal(uuid),
    public.revisar_registro_animal(uuid,text,text),
    public.validar_comportamiento_animal(uuid,text,text,text)
TO authenticated;

-- =====================================================
-- 4. VERIFICAR PERMISOS EFECTIVOS DE ESCRITURA
-- =====================================================

DO $escritura$
DECLARE
    v_objeto record;
BEGIN
    FOR v_objeto IN
        SELECT
            c.oid AS id_tabla,
            c.relname AS tabla,
            r.oid AS id_rol,
            r.rolname AS rol
        FROM pg_class c
        JOIN pg_namespace n
            ON n.oid = c.relnamespace
        CROSS JOIN pg_roles r
        WHERE n.nspname = 'public'
          AND c.relkind IN ('r', 'p')
          AND r.rolname IN ('anon', 'authenticated')
    LOOP
        IF
            has_table_privilege(
                v_objeto.id_rol,
                v_objeto.id_tabla,
                'INSERT'
            )
            OR has_table_privilege(
                v_objeto.id_rol,
                v_objeto.id_tabla,
                'UPDATE'
            )
            OR has_table_privilege(
                v_objeto.id_rol,
                v_objeto.id_tabla,
                'DELETE'
            )
            OR has_table_privilege(
                v_objeto.id_rol,
                v_objeto.id_tabla,
                'TRUNCATE'
            )
            OR has_any_column_privilege(
                v_objeto.id_rol,
                v_objeto.id_tabla,
                'INSERT'
            )
            OR has_any_column_privilege(
                v_objeto.id_rol,
                v_objeto.id_tabla,
                'UPDATE'
            )
        THEN
            RAISE EXCEPTION
                'Permiso de escritura excesivo: tabla %, rol %',
                v_objeto.tabla,
                v_objeto.rol;
        END IF;
    END LOOP;

    RAISE NOTICE
        'S87 | Escritura directa restringida correctamente';
END;
$escritura$;

-- =====================================================
-- 5. VERIFICAR SEGURIDAD DE LAS RPC
-- =====================================================

DO $funciones$
DECLARE
    v_funcion regprocedure;
BEGIN
    FOREACH v_funcion IN ARRAY ARRAY[
        'public.listar_fichas_animales(boolean)'::regprocedure,
        'public.obtener_ficha_animal(uuid)'::regprocedure,
        'public.revisar_registro_animal(uuid,text,text)'::regprocedure,
        'public.validar_comportamiento_animal(uuid,text,text,text)'::regprocedure,
        'public.archivar_ficha_animal(uuid)'::regprocedure,
        'public.desarchivar_ficha_animal(uuid)'::regprocedure,
        'public.eliminar_ficha_animal(uuid,text,text)'::regprocedure,
        'public.validar_vacunacion_animal(uuid,text,text,uuid,text,date,date)'::regprocedure
    ]
    LOOP
        IF has_function_privilege(
            'anon', v_funcion, 'EXECUTE'
        )
        OR has_function_privilege(
            'service_role', v_funcion, 'EXECUTE'
        )
        OR NOT has_function_privilege(
            'authenticated', v_funcion, 'EXECUTE'
        )
        THEN
            RAISE EXCEPTION
                'Permisos incorrectos en RPC: %',
                v_funcion;
        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM pg_proc
            WHERE oid = v_funcion
              AND prosecdef IS TRUE
        ) THEN
            RAISE EXCEPTION
                'RPC sin SECURITY DEFINER: %',
                v_funcion;
        END IF;
    END LOOP;

    RAISE NOTICE
        'S87 | RPC de fichas protegidas correctamente';
END;
$funciones$;

-- =====================================================
-- 6. VERIFICAR RPC DE REGISTRO CON FOTOGRAFIA
-- =====================================================

DO $registro$
DECLARE
    v_funcion regprocedure :=
        'public.registrar_animal_con_foto(uuid,uuid,text,text,text,text,text,text,text)'
        ::regprocedure;
BEGIN
    IF has_function_privilege(
        'anon', v_funcion, 'EXECUTE'
    )
    OR has_function_privilege(
        'authenticated', v_funcion, 'EXECUTE'
    )
    OR NOT has_function_privilege(
        'service_role', v_funcion, 'EXECUTE'
    )
    THEN
        RAISE EXCEPTION
            'Permisos incorrectos en el registro de animales';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_proc
        WHERE oid = v_funcion
          AND prosecdef IS TRUE
    ) THEN
        RAISE EXCEPTION
            'RPC de registro sin SECURITY DEFINER';
    END IF;

    RAISE NOTICE
        'S87 | Registro reservado al servicio interno';
END;
$registro$;

-- =====================================================
-- 7. VERIFICAR CONSERVACION DE RLS
-- =====================================================

DO $rls$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM pg_tables
        WHERE schemaname IN ('public', 'privado')
          AND rowsecurity IS FALSE
    ) THEN
        RAISE EXCEPTION
            'Se encontraron tablas sin RLS';
    END IF;

    RAISE NOTICE
        'S87 | RLS conservado correctamente';
END;
$rls$;

-- =====================================================
-- 8. RESULTADO
-- =====================================================

SELECT
    'S87 | SEGURIDAD BASE COMPLETADA' AS resultado;

COMMIT;