-- =====================================================
-- PATITAS ESPOCH
-- AUT-08: Proteccion contra escritura directa
-- Uso exclusivo en patitas_concurrencia
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- =====================================================
-- 01. Validar entorno
-- =====================================================

DO $validacion$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION 'Base de datos incorrecta.';
    END IF;

    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION 'Usuario inicial incorrecto.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.perfiles_usuario
        WHERE activo IS TRUE
          AND (
              (
                  id_usuario =
                      'a1000000-0000-4000-8000-000000000001'
                  AND id_rol = 3
              )
              OR
              (
                  id_usuario =
                      'a1000000-0000-4000-8000-000000000002'
                  AND id_rol = 2
              )
              OR
              (
                  id_usuario =
                      'a1000000-0000-4000-8000-000000000003'
                  AND id_rol = 1
              )
          )
    ) <> 3 THEN
        RAISE EXCEPTION 'Perfiles ficticios incorrectos.';
    END IF;

    RAISE NOTICE 'Entorno verificado';
    RAISE NOTICE 'Perfiles ficticios verificados';

END;
$validacion$;

-- =====================================================
-- 02. Inventario dinamico
-- =====================================================

CREATE TEMP TABLE aut08_tablas
ON COMMIT DROP AS
SELECT
    n.nspname AS esquema,
    c.relname AS tabla,
    c.oid AS tabla_oid,
    c.relrowsecurity AS rls,
    (
        SELECT a.attname
        FROM pg_attribute a
        WHERE a.attrelid = c.oid
          AND a.attnum > 0
          AND NOT a.attisdropped
          AND a.attgenerated = ''
          AND a.attidentity <> 'a'
        ORDER BY a.attnum
        LIMIT 1
    ) AS columna
FROM pg_class c
JOIN pg_namespace n
    ON n.oid = c.relnamespace
WHERE n.nspname IN ('public', 'privado')
  AND c.relkind IN ('r', 'p');

-- =====================================================
-- 03. Auditoria de permisos efectivos
-- =====================================================

DO $permisos$

DECLARE

    v_tabla record;
    v_columna record;
    v_rol text;
    v_operacion text;

    v_tablas integer := 0;
    v_columnas integer := 0;
    v_rls integer := 0;

BEGIN

    FOR v_tabla IN
        SELECT *
        FROM aut08_tablas
        ORDER BY esquema, tabla
    LOOP

        IF NOT v_tabla.rls THEN
            RAISE EXCEPTION
                'RLS deshabilitado: %.%',
                v_tabla.esquema,
                v_tabla.tabla;
        END IF;

        v_rls := v_rls + 1;

        IF v_tabla.columna IS NULL THEN
            RAISE EXCEPTION
                'No existe columna comprobable: %.%',
                v_tabla.esquema,
                v_tabla.tabla;
        END IF;

        FOREACH v_rol IN ARRAY
            ARRAY['anon', 'authenticated']
        LOOP

            FOREACH v_operacion IN ARRAY
                ARRAY[
                    'INSERT',
                    'UPDATE',
                    'DELETE',
                    'TRUNCATE'
                ]
            LOOP

                IF has_table_privilege(
                    v_rol,
                    v_tabla.tabla_oid,
                    v_operacion
                ) THEN

                    RAISE EXCEPTION
                        'Permiso directo encontrado: % %.% %',
                        v_rol,
                        v_tabla.esquema,
                        v_tabla.tabla,
                        v_operacion;

                END IF;

                v_tablas := v_tablas + 1;

            END LOOP;

            FOR v_columna IN

                SELECT attnum, attname
                FROM pg_attribute
                WHERE attrelid = v_tabla.tabla_oid
                  AND attnum > 0
                  AND NOT attisdropped

            LOOP

                FOREACH v_operacion IN ARRAY
                    ARRAY['INSERT', 'UPDATE']
                LOOP

                    IF has_column_privilege(
                        v_rol,
                        v_tabla.tabla_oid,
                        v_columna.attnum,
                        v_operacion
                    ) THEN

                        RAISE EXCEPTION
                            'Permiso por columna: % %.%.% %',
                            v_rol,
                            v_tabla.esquema,
                            v_tabla.tabla,
                            v_columna.attname,
                            v_operacion;

                    END IF;

                    v_columnas := v_columnas + 1;

                END LOOP;

            END LOOP;

        END LOOP;

    END LOOP;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUDITORIA DE PERMISOS';
    RAISE NOTICE 'Permisos de tabla aprobados: %', v_tablas;
    RAISE NOTICE 'Permisos de columna aprobados: %', v_columnas;
    RAISE NOTICE 'Tablas con RLS verificado: %', v_rls;
    RAISE NOTICE '====================================';

END;
$permisos$;

-- =====================================================
-- 04. Guardar estado inicial de las tablas
-- =====================================================

CREATE TEMP TABLE aut08_estado_inicial (
    esquema text,
    tabla text,
    cantidad bigint,
    contenido jsonb
) ON COMMIT DROP;

DO $respaldo$

DECLARE

    v_tabla record;

BEGIN

    FOR v_tabla IN
        SELECT *
        FROM aut08_tablas
    LOOP

        EXECUTE format(
            'INSERT INTO aut08_estado_inicial
             SELECT %L, %L, count(*),
             COALESCE(
                 jsonb_agg(
                     to_jsonb(t)
                     ORDER BY to_jsonb(t)::text
                 ),
                 ''[]''::jsonb
             )
             FROM %I.%I t',
            v_tabla.esquema,
            v_tabla.tabla,
            v_tabla.esquema,
            v_tabla.tabla
        );

    END LOOP;

    RAISE NOTICE 'Estado inicial de tablas guardado';

END;
$respaldo$;

-- =====================================================
-- 05. Pruebas reales de escritura
-- =====================================================

DO $escritura$

DECLARE

    v_perfil record;
    v_tabla record;
    v_operacion text;
    v_sql text;

    v_aprobadas integer := 0;
    v_fallidas integer := 0;
    v_total integer := 0;

    v_aprobadas_perfil integer;
    v_fallidas_perfil integer;

BEGIN

    FOR v_perfil IN

        SELECT *
        FROM (
            VALUES
            (
                'Anonimo',
                'anon',
                NULL::uuid
            ),
            (
                'Usuario general',
                'authenticated',
                'a1000000-0000-4000-8000-000000000003'::uuid
            ),
            (
                'Personal autorizado',
                'authenticated',
                'a1000000-0000-4000-8000-000000000002'::uuid
            ),
            (
                'Administrador',
                'authenticated',
                'a1000000-0000-4000-8000-000000000001'::uuid
            )
        ) AS perfiles(nombre, rol_bd, usuario)

    LOOP

        v_aprobadas_perfil := 0;
        v_fallidas_perfil := 0;

        PERFORM set_config(
            'request.jwt.claim.sub',
            COALESCE(v_perfil.usuario::text, ''),
            true
        );

        PERFORM set_config(
            'request.jwt.claim.role',
            v_perfil.rol_bd,
            true
        );

        PERFORM set_config(
            'request.jwt.claims',
            jsonb_strip_nulls(
                jsonb_build_object(
                    'sub', v_perfil.usuario,
                    'role', v_perfil.rol_bd
                )
            )::text,
            true
        );

        RAISE NOTICE '====================================';
        RAISE NOTICE 'Evaluando perfil: %', v_perfil.nombre;
        RAISE NOTICE '====================================';

        FOR v_tabla IN

            SELECT *
            FROM aut08_tablas
            ORDER BY esquema, tabla

        LOOP

            FOREACH v_operacion IN ARRAY

                ARRAY[
                    'INSERT',
                    'UPDATE',
                    'DELETE',
                    'TRUNCATE'
                ]

            LOOP

                v_total := v_total + 1;

                CASE v_operacion

                    WHEN 'INSERT' THEN

                        v_sql := format(
                            'INSERT INTO %I.%I (%I)
                             SELECT NULL WHERE FALSE',
                            v_tabla.esquema,
                            v_tabla.tabla,
                            v_tabla.columna
                        );

                    WHEN 'UPDATE' THEN

                        v_sql := format(
                            'UPDATE %I.%I
                             SET %I = DEFAULT
                             WHERE FALSE',
                            v_tabla.esquema,
                            v_tabla.tabla,
                            v_tabla.columna
                        );

                    WHEN 'DELETE' THEN

                        v_sql := format(
                            'DELETE FROM %I.%I
                             WHERE FALSE',
                            v_tabla.esquema,
                            v_tabla.tabla
                        );

                    WHEN 'TRUNCATE' THEN

                        v_sql := format(
                            'TRUNCATE TABLE %I.%I',
                            v_tabla.esquema,
                            v_tabla.tabla
                        );

                END CASE;

                EXECUTE format(
                    'SET LOCAL ROLE %I',
                    v_perfil.rol_bd
                );

                IF current_user <> v_perfil.rol_bd THEN
                    RAISE EXCEPTION 'Rol efectivo incorrecto.';
                END IF;

                IF auth.uid()
                    IS DISTINCT FROM v_perfil.usuario THEN

                    RAISE EXCEPTION
                        'Identidad de prueba incorrecta.';

                END IF;

                BEGIN

                    EXECUTE v_sql;

                    -- Si la operacion no fue bloqueada,
                    -- revertirla y registrar el fallo.

                    RAISE EXCEPTION USING
                        ERRCODE = 'P9001',
                        MESSAGE = 'Escritura directa permitida';

                EXCEPTION

                    WHEN SQLSTATE 'P9001' THEN

                        v_fallidas := v_fallidas + 1;
                        v_fallidas_perfil :=
                            v_fallidas_perfil + 1;

                        RAISE WARNING
                            'FALLIDA: % | %.% | % permitido',
                            v_perfil.nombre,
                            v_tabla.esquema,
                            v_tabla.tabla,
                            v_operacion;

                    WHEN insufficient_privilege THEN

                        v_aprobadas := v_aprobadas + 1;
                        v_aprobadas_perfil :=
                            v_aprobadas_perfil + 1;

                        RAISE NOTICE
                            'APROBADA: % | %.% | % | 42501',
                            v_perfil.nombre,
                            v_tabla.esquema,
                            v_tabla.tabla,
                            v_operacion;

                    WHEN OTHERS THEN

                        v_fallidas := v_fallidas + 1;
                        v_fallidas_perfil :=
                            v_fallidas_perfil + 1;

                        RAISE WARNING
                            'FALLIDA: % | %.% | % | % - %',
                            v_perfil.nombre,
                            v_tabla.esquema,
                            v_tabla.tabla,
                            v_operacion,
                            SQLSTATE,
                            SQLERRM;

                END;

                RESET ROLE;

            END LOOP;

        END LOOP;

        RAISE NOTICE '------------------------------------';
        RAISE NOTICE 'Perfil: %', v_perfil.nombre;
        RAISE NOTICE 'Aprobadas: %', v_aprobadas_perfil;
        RAISE NOTICE 'Fallidas: %', v_fallidas_perfil;
        RAISE NOTICE '------------------------------------';

    END LOOP;

    RESET ROLE;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-08: RESULTADOS DE EJECUCION';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_fallidas <> 0
       OR v_aprobadas <> v_total THEN

        RAISE EXCEPTION
            'AUT-08 requiere revision.';

    END IF;

END;
$escritura$;

-- =====================================================
-- 06. Verificar integridad de todas las tablas
-- =====================================================

RESET ROLE;

DO $integridad$

DECLARE

    v_tabla record;
    v_cantidad bigint;
    v_contenido jsonb;
    v_verificadas integer := 0;

BEGIN

    FOR v_tabla IN

        SELECT *
        FROM aut08_estado_inicial
        ORDER BY esquema, tabla

    LOOP

        EXECUTE format(
            'SELECT count(*),
             COALESCE(
                 jsonb_agg(
                     to_jsonb(t)
                     ORDER BY to_jsonb(t)::text
                 ),
                 ''[]''::jsonb
             )
             FROM %I.%I t',
            v_tabla.esquema,
            v_tabla.tabla
        )
        INTO v_cantidad, v_contenido;

        IF v_cantidad IS DISTINCT FROM v_tabla.cantidad
           OR v_contenido IS DISTINCT FROM v_tabla.contenido
        THEN

            RAISE EXCEPTION
                'Integridad alterada: %.%',
                v_tabla.esquema,
                v_tabla.tabla;

        END IF;

        v_verificadas := v_verificadas + 1;

        RAISE NOTICE
            'Integridad verificada: %.%',
            v_tabla.esquema,
            v_tabla.tabla;

    END LOOP;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'Tablas intactas: %', v_verificadas;
    RAISE NOTICE 'AUT-08: APROBADA';
    RAISE NOTICE '====================================';

END;
$integridad$;

ROLLBACK;