-- =====================================================
-- PATITAS ESPOCH
-- AUT-09E: Visibilidad de datos relacionados
-- Uso exclusivo en patitas_concurrencia
-- =====================================================

RESET ROLE;

-- 01. Validar entorno.

DO $validacion$
DECLARE
    v_tabla text;
BEGIN
    IF current_database() <> 'patitas_concurrencia'
       OR current_user <> 'postgres'
    THEN
        RAISE EXCEPTION 'Entorno incorrecto.';
    END IF;

    IF to_regclass('pg_temp.aut09_fichas') IS NULL THEN
        RAISE EXCEPTION 'Ejecuta primero AUT-09A.';
    END IF;

    IF (SELECT count(*) FROM aut09_fichas) <> 7 THEN
        RAISE EXCEPTION 'Fichas de prueba incompletas.';
    END IF;

    IF (SELECT count(*) FROM auth.users) <> 4 THEN
        RAISE EXCEPTION 'Usuarios de prueba incompletos.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_roles
        WHERE rolname IN ('anon', 'authenticated')
          AND (rolsuper OR rolbypassrls)
    ) THEN
        RAISE EXCEPTION 'Roles pueden evadir RLS.';
    END IF;

    FOREACH v_tabla IN ARRAY ARRAY[
        'fotografias',
        'comportamientos',
        'vacunaciones'
    ]
    LOOP
        IF NOT EXISTS (
            SELECT 1
            FROM pg_class
            WHERE oid = to_regclass(
                'public.' || v_tabla
            )
              AND relrowsecurity IS TRUE
        ) THEN
            RAISE EXCEPTION
                'RLS no habilitado en %', v_tabla;
        END IF;

        IF NOT has_column_privilege(
            'authenticated',
            'public.' || v_tabla,
            'id_animal',
            'SELECT'
        ) THEN
            RAISE EXCEPTION
                'Permiso SELECT insuficiente en %',
                v_tabla;
        END IF;
    END LOOP;

    RAISE NOTICE 'AUT-09E: Entorno verificado.';
END;
$validacion$;

-- 02. Verificar datos relacionados existentes.

DO $datos$
DECLARE
    v_ficha record;
    v_tabla text;
    v_cantidad integer;
BEGIN
    FOR v_ficha IN
        SELECT *
        FROM aut09_fichas
        ORDER BY codigo
    LOOP
        FOREACH v_tabla IN ARRAY ARRAY[
            'fotografias',
            'comportamientos',
            'vacunaciones'
        ]
        LOOP
            EXECUTE format(
                'SELECT count(*)
                 FROM public.%I
                 WHERE id_animal = $1',
                v_tabla
            )
            INTO v_cantidad
            USING v_ficha.id_animal;

            IF v_cantidad <> 1 THEN
                RAISE EXCEPTION
                    'Datos incorrectos: % / % / cantidad=%',
                    v_ficha.codigo,
                    v_tabla,
                    v_cantidad;
            END IF;
        END LOOP;
    END LOOP;

    RAISE NOTICE
        'AUT-09E: 21 registros relacionados verificados.';
END;
$datos$;

-- 03. Tabla temporal de resultados.

CREATE TEMP TABLE aut09e_resultados (
    perfil text NOT NULL,
    tabla text NOT NULL,
    codigo text NOT NULL,
    esperado boolean NOT NULL,
    obtenido boolean,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 04. Evaluar visibilidad.

DO $visibilidad$
DECLARE
    v_perfil record;
    v_ficha record;
    v_tabla text;

    v_esperado boolean;
    v_obtenido boolean;

    v_resultado text;
    v_detalle text;
    v_sqlstate text;
    v_error text;

    v_propietario uuid :=
        'a1000000-0000-4000-8000-000000000003';

BEGIN
    FOR v_perfil IN
        SELECT *
        FROM (
            VALUES
            (
                'General propietario',
                'a1000000-0000-4000-8000-000000000003'::uuid,
                1,
                'authenticated',
                true
            ),
            (
                'General no propietario',
                'a1000000-0000-4000-8000-000000000004'::uuid,
                1,
                'authenticated',
                true
            ),
            (
                'Personal autorizado',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                2,
                'authenticated',
                true
            ),
            (
                'Administrador',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                3,
                'authenticated',
                true
            ),
            (
                'Anonimo',
                NULL::uuid,
                0,
                'anon',
                false
            ),
            (
                'Usuario inactivo',
                'a1000000-0000-4000-8000-000000000004'::uuid,
                1,
                'authenticated',
                false
            )
        ) AS perfiles(
            nombre,
            usuario,
            rol,
            rol_bd,
            activo
        )
    LOOP

        -- Preparar perfil inactivo.

        IF v_perfil.nombre = 'Usuario inactivo' THEN
            UPDATE public.perfiles_usuario
            SET activo = false
            WHERE id_usuario = v_perfil.usuario;
        END IF;

        -- Verificar perfil.

        IF v_perfil.usuario IS NOT NULL THEN
            IF NOT EXISTS (
                SELECT 1
                FROM public.perfiles_usuario
                WHERE id_usuario = v_perfil.usuario
                  AND id_rol = v_perfil.rol
                  AND activo = v_perfil.activo
            ) THEN
                RAISE EXCEPTION
                    'Perfil incorrecto: %',
                    v_perfil.nombre;
            END IF;
        END IF;

        -- Configurar identidad.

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

        FOR v_ficha IN
            SELECT *
            FROM aut09_fichas
            ORDER BY codigo
        LOOP

            FOREACH v_tabla IN ARRAY ARRAY[
                'fotografias',
                'comportamientos',
                'vacunaciones'
            ]
            LOOP

                v_obtenido := NULL;
                v_resultado := NULL;
                v_detalle := NULL;
                v_sqlstate := NULL;
                v_error := NULL;

                -- Matriz objetivo para acceso directo.
                -- Las archivadas propias pueden
                -- consultarse mediante RPC controladas.

                v_esperado := CASE
                    WHEN NOT v_perfil.activo
                        THEN false

                    WHEN v_ficha.eliminado_esperado
                        THEN false

                    WHEN v_perfil.rol IN (2, 3)
                        THEN true

                    WHEN NOT v_ficha.activo_esperado
                        THEN false

                    WHEN v_perfil.usuario = v_propietario
                        THEN true

                    ELSE
                        v_ficha.revision_esperada
                            = 'aprobada'
                END;

                -- Aplicar rol real.

                EXECUTE format(
                    'SET LOCAL ROLE %I',
                    v_perfil.rol_bd
                );

                IF current_user <> v_perfil.rol_bd
                   OR auth.uid()
                       IS DISTINCT FROM v_perfil.usuario
                THEN
                    RAISE EXCEPTION
                        'Identidad incorrecta.';
                END IF;

                IF NOT row_security_active(
                    to_regclass('public.' || v_tabla)
                ) THEN
                    RAISE EXCEPTION
                        'RLS no activo en %', v_tabla;
                END IF;

                BEGIN

                    -- Consulta directa, sin RPC.

                    EXECUTE format(
                        'SELECT EXISTS (
                            SELECT 1
                            FROM public.%I
                            WHERE id_animal = $1
                        )',
                        v_tabla
                    )
                    INTO v_obtenido
                    USING v_ficha.id_animal;

                EXCEPTION
                    WHEN OTHERS THEN
                        v_sqlstate := SQLSTATE;
                        v_error := SQLERRM;
                END;

                RESET ROLE;

                -- Evaluar errores.

                IF v_sqlstate IS NOT NULL THEN
                    IF v_sqlstate = '42501'
                       AND v_perfil.nombre = 'Anonimo'
                    THEN
                        v_obtenido := false;

                        v_detalle :=
                            'Consulta anonima denegada.';
                    ELSE
                        v_resultado := 'FALLIDA';

                        v_detalle :=
                            v_sqlstate || ': ' || v_error;
                    END IF;
                ELSE
                    v_detalle := CASE
                        WHEN v_obtenido
                            THEN 'Registro relacionado visible.'
                        ELSE
                            'Registro relacionado no visible.'
                    END;
                END IF;

                -- Clasificar resultado.

                IF v_resultado IS NULL THEN

                    IF v_obtenido = v_esperado THEN

                        v_resultado := 'APROBADA';

                    ELSIF v_obtenido IS TRUE
                          AND v_esperado IS FALSE
                    THEN

                        v_resultado := 'HALLAZGO';

                        v_detalle :=
                            'Registro relacionado expuesto '
                            || 'a un perfil no autorizado.';

                    ELSIF v_obtenido IS FALSE
                          AND v_esperado IS TRUE
                    THEN

                        v_resultado := 'HALLAZGO';

                        v_detalle :=
                            'Registro relacionado restringido '
                            || 'a un perfil autorizado.';

                    ELSE

                        v_resultado := 'FALLIDA';

                        v_detalle :=
                            'Resultado inesperado.';

                    END IF;
                END IF;

                INSERT INTO aut09e_resultados
                VALUES (
                    v_perfil.nombre,
                    v_tabla,
                    v_ficha.codigo,
                    v_esperado,
                    v_obtenido,
                    v_resultado,
                    v_detalle
                );

                RAISE NOTICE
                    '% | % | % | % | esperado=% obtenido=%',
                    v_resultado,
                    v_perfil.nombre,
                    v_tabla,
                    v_ficha.codigo,
                    v_esperado,
                    v_obtenido;

            END LOOP;
        END LOOP;

        -- Restaurar perfil inactivo.

        IF v_perfil.nombre = 'Usuario inactivo' THEN
            UPDATE public.perfiles_usuario
            SET activo = true
            WHERE id_usuario = v_perfil.usuario;
        END IF;

    END LOOP;
END;
$visibilidad$;

-- 05. Verificar restauracion.

RESET ROLE;

DO $restauracion$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE id_usuario =
            'a1000000-0000-4000-8000-000000000004'
          AND activo IS TRUE
          AND id_rol = 1
    ) THEN
        RAISE EXCEPTION
            'Usuario ficticio no restaurado.';
    END IF;
END;
$restauracion$;

-- 06. Resultados por tabla.

SELECT
    tabla,
    count(*) AS ejecutadas,
    count(*) FILTER (
        WHERE resultado = 'APROBADA'
    ) AS aprobadas,
    count(*) FILTER (
        WHERE resultado = 'HALLAZGO'
    ) AS hallazgos,
    count(*) FILTER (
        WHERE resultado = 'FALLIDA'
    ) AS fallidas
FROM aut09e_resultados
GROUP BY tabla
ORDER BY tabla;

-- Resultados por perfil.

SELECT
    perfil,
    count(*) AS ejecutadas,
    count(*) FILTER (
        WHERE resultado = 'APROBADA'
    ) AS aprobadas,
    count(*) FILTER (
        WHERE resultado = 'HALLAZGO'
    ) AS hallazgos,
    count(*) FILTER (
        WHERE resultado = 'FALLIDA'
    ) AS fallidas
FROM aut09e_resultados
GROUP BY perfil
ORDER BY perfil;

-- Mostrar hallazgos.

SELECT
    perfil,
    tabla,
    codigo,
    esperado,
    obtenido,
    resultado,
    detalle
FROM aut09e_resultados
WHERE resultado <> 'APROBADA'
ORDER BY tabla, perfil, codigo;

-- 07. Resumen final.

DO $resumen$
DECLARE
    v_total integer;
    v_aprobadas integer;
    v_hallazgos integer;
    v_fallidas integer;
BEGIN
    SELECT
        count(*),
        count(*) FILTER (
            WHERE resultado = 'APROBADA'
        ),
        count(*) FILTER (
            WHERE resultado = 'HALLAZGO'
        ),
        count(*) FILTER (
            WHERE resultado = 'FALLIDA'
        )
    INTO
        v_total,
        v_aprobadas,
        v_hallazgos,
        v_fallidas
    FROM aut09e_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09E: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 126 THEN
        RAISE EXCEPTION
            'Cantidad de pruebas incorrecta.';
    END IF;

    IF v_fallidas > 0 THEN
        RAISE EXCEPTION
            'AUT-09E requiere revision.';
    END IF;

    IF v_hallazgos > 0 THEN
        RAISE NOTICE
            'AUT-09E COMPLETADA CON HALLAZGOS.';
    ELSE
        RAISE NOTICE
            'AUT-09E: TODAS LAS PRUEBAS APROBADAS.';
    END IF;
END;
$resumen$;

-- 08. Limpiar identidad simulada.

RESET ROLE;

SELECT set_config(
    'request.jwt.claim.sub', '', true
);

SELECT set_config(
    'request.jwt.claim.role', '', true
);

SELECT set_config(
    'request.jwt.claims', '{}', true
);

-- La transaccion pertenece al ejecutor principal.
-- No ejecutar COMMIT ni ROLLBACK aqui.