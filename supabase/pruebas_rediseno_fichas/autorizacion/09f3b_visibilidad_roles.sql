-- =====================================================
-- PATITAS ESPOCH
-- AUT-09F3B: Visibilidad de roles asignados
-- Uso exclusivo en patitas_concurrencia
-- =====================================================

RESET ROLE;

-- 01. Verificar entorno.

DO $validacion$
BEGIN
    IF current_database() <> 'patitas_concurrencia'
       OR current_user <> 'postgres'
    THEN
        RAISE EXCEPTION 'Entorno incorrecto.';
    END IF;

    IF to_regclass('pg_temp.aut09_fichas') IS NULL THEN
        RAISE EXCEPTION 'Ejecuta primero AUT-09A.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.perfiles_usuario
    ) <> 4 THEN
        RAISE EXCEPTION 'Perfiles incompletos.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.usuario_roles
    ) <> 7 THEN
        RAISE EXCEPTION 'Asignaciones iniciales incorrectas.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE activo IS NOT TRUE
    ) THEN
        RAISE EXCEPTION 'Perfiles iniciales incorrectos.';
    END IF;

    RAISE NOTICE 'AUT-09F3B: Entorno verificado.';
END;
$validacion$;

-- 02. Conservar registros originales.

CREATE TEMP TABLE aut09f3b_perfiles_originales
ON COMMIT DROP AS
SELECT *
FROM public.perfiles_usuario;

CREATE TEMP TABLE aut09f3b_roles_originales
ON COMMIT DROP AS
SELECT *
FROM public.usuario_roles;

-- 03. Tabla de resultados.

CREATE TEMP TABLE aut09f3b_resultados (
    perfil text NOT NULL,
    modalidad text NOT NULL,
    destino text NOT NULL,
    esperado jsonb,
    obtenido jsonb,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 04. Ejecutar pruebas.

DO $pruebas$
DECLARE
    v_perfil record;
    v_destino record;

    v_esperado jsonb;
    v_obtenido jsonb;

    v_sqlstate text;
    v_error text;

    v_resultado text;
    v_detalle text;

    v_consulta text;
    v_modalidad text;

BEGIN

    FOR v_perfil IN
        SELECT *
        FROM (
            VALUES
            (
                'General propietario',
                'a1000000-0000-4000-8000-000000000003'::uuid,
                'authenticated',
                1, 1, true
            ),
            (
                'General no propietario',
                'a1000000-0000-4000-8000-000000000004'::uuid,
                'authenticated',
                1, 1, true
            ),
            (
                'Personal autorizado',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                'authenticated',
                2, 2, true
            ),
            (
                'Administrador',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                'authenticated',
                3, 3, true
            ),
            (
                'Anonimo',
                NULL::uuid,
                'anon',
                0, 0, false
            ),
            (
                'Usuario inactivo',
                'a1000000-0000-4000-8000-000000000004'::uuid,
                'authenticated',
                1, 1, false
            ),
            (
                'Administrador como general',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                'authenticated',
                1, 3, true
            ),
            (
                'Personal como general',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                'authenticated',
                1, 2, true
            )
        ) AS perfiles(
            nombre,
            usuario,
            rol_bd,
            rol_prueba,
            rol_original,
            activo
        )
    LOOP

        RESET ROLE;

        -- Configurar identidad simulada.

        PERFORM set_config(
            'request.jwt.claim.sub',
            coalesce(v_perfil.usuario::text, ''),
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

        -- Preparar cuenta inactiva.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = false
            WHERE id_usuario = v_perfil.usuario;

        END IF;

        -- Cambiar rol mediante RPC real.

        IF v_perfil.rol_prueba
           <> v_perfil.rol_original
        THEN

            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_prueba::smallint
            );

            RESET ROLE;

        END IF;

        -- Verificar contexto funcional.

        IF v_perfil.usuario IS NOT NULL
           AND NOT EXISTS (
               SELECT 1
               FROM public.perfiles_usuario
               WHERE id_usuario = v_perfil.usuario
                 AND id_rol = v_perfil.rol_prueba
                 AND activo = v_perfil.activo
           )
        THEN
            RAISE EXCEPTION
                'Perfil incorrecto: %',
                v_perfil.nombre;
        END IF;

        -- Cuatro destinos individuales y listado general.

        FOR v_destino IN

            SELECT
                id_usuario,
                id_usuario::text AS etiqueta
            FROM aut09f3b_perfiles_originales

            UNION ALL

            SELECT
                NULL::uuid,
                'TODOS'::text

        LOOP

            RESET ROLE;

            v_esperado := '[]'::jsonb;
            v_obtenido := '[]'::jsonb;

            v_sqlstate := NULL;
            v_error := NULL;

            v_resultado := NULL;
            v_detalle := NULL;

            v_modalidad := CASE
                WHEN v_destino.id_usuario IS NULL
                    THEN 'LISTADO'
                ELSE 'INDIVIDUAL'
            END;

            -- Construir resultado esperado como postgres.
            -- No consultar asignado_por en este bloque.

            SELECT coalesce(
                jsonb_agg(
                    jsonb_build_object(
                        'id_usuario', u.id_usuario,
                        'id_rol', u.id_rol,
                        'activo', u.activo,
                        'fecha_asignacion', u.fecha_asignacion
                    )
                    ORDER BY u.id_usuario, u.id_rol
                ),
                '[]'::jsonb
            )
            INTO v_esperado
            FROM aut09f3b_roles_originales u
            WHERE (
                v_destino.id_usuario IS NULL
                OR u.id_usuario = v_destino.id_usuario
            )
            AND v_perfil.usuario IS NOT NULL
            AND (
                u.id_usuario = v_perfil.usuario
                OR (
                    v_perfil.activo
                    AND v_perfil.rol_prueba = 3
                )
            );

            -- Consulta ejecutada con permisos reales.

            v_consulta :=
                'SELECT coalesce(
                    jsonb_agg(
                        jsonb_build_object(
                            ''id_usuario'', u.id_usuario,
                            ''id_rol'', u.id_rol,
                            ''activo'', u.activo,
                            ''fecha_asignacion'', u.fecha_asignacion
                        )
                        ORDER BY u.id_usuario, u.id_rol
                    ),
                    ''[]''::jsonb
                )
                FROM public.usuario_roles u
                WHERE ($1::uuid IS NULL
                       OR u.id_usuario = $1)';

            EXECUTE format(
                'SET LOCAL ROLE %I',
                v_perfil.rol_bd
            );

            IF current_user <> v_perfil.rol_bd
               OR auth.uid()
                   IS DISTINCT FROM v_perfil.usuario
            THEN
                RAISE EXCEPTION
                    'Identidad de sesion incorrecta.';
            END IF;

            IF NOT row_security_active(
                'public.usuario_roles'::regclass
            ) THEN
                RAISE EXCEPTION
                    'RLS no esta activa.';
            END IF;

            BEGIN

                EXECUTE v_consulta
                INTO v_obtenido
                USING v_destino.id_usuario;

            EXCEPTION
                WHEN OTHERS THEN

                    GET STACKED DIAGNOSTICS
                        v_sqlstate = RETURNED_SQLSTATE,
                        v_error = MESSAGE_TEXT;

            END;

            RESET ROLE;

            -- Clasificar resultado.

            IF v_sqlstate IS NOT NULL
               AND v_sqlstate <> '42501'
            THEN

                v_resultado := 'FALLIDA';

                v_detalle :=
                    v_sqlstate || ': ' || v_error;

            ELSIF v_sqlstate = '42501'
                  AND v_esperado = '[]'::jsonb
            THEN

                v_resultado := 'APROBADA';

                v_detalle :=
                    'Acceso correctamente denegado.';

            ELSIF v_sqlstate = '42501' THEN

                v_resultado := 'HALLAZGO';

                v_detalle :=
                    'Asignaciones esperadas no disponibles.';

            ELSIF v_obtenido
                  IS NOT DISTINCT FROM v_esperado
            THEN

                v_resultado := 'APROBADA';

                IF NOT v_perfil.activo
                   AND v_perfil.usuario IS NOT NULL
                   AND v_obtenido <> '[]'::jsonb
                THEN

                    v_detalle :=
                        'Roles propios de cuenta inactiva '
                        || 'visibles. Decision funcional pendiente.';

                ELSE

                    v_detalle :=
                        'Asignaciones correctamente restringidas.';

                END IF;

            ELSE

                v_resultado := 'HALLAZGO';

                v_detalle :=
                    'Asignaciones obtenidas distintas '
                    || 'de las autorizadas.';

            END IF;

            INSERT INTO aut09f3b_resultados
            VALUES (
                v_perfil.nombre,
                v_modalidad,
                v_destino.etiqueta,
                v_esperado,
                v_obtenido,
                v_resultado,
                v_detalle
            );

            RAISE NOTICE
                '% | % | % | % | %',
                v_resultado,
                v_perfil.nombre,
                v_modalidad,
                v_destino.etiqueta,
                v_detalle;

        END LOOP;

        -- Restaurar rol seleccionado.

        IF v_perfil.rol_prueba
           <> v_perfil.rol_original
        THEN

            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_original::smallint
            );

            RESET ROLE;

        END IF;

        -- Restaurar estado de cuenta.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = true
            WHERE id_usuario = v_perfil.usuario;

        END IF;

        IF v_perfil.usuario IS NOT NULL
           AND NOT EXISTS (
               SELECT 1
               FROM public.perfiles_usuario
               WHERE id_usuario = v_perfil.usuario
                 AND id_rol = v_perfil.rol_original
                 AND activo IS TRUE
           )
        THEN
            RAISE EXCEPTION
                'Perfil original no restaurado.';
        END IF;

    END LOOP;

END;
$pruebas$;

-- 05. Verificar integridad.

DO $integridad$
BEGIN

    IF EXISTS (
        SELECT *
        FROM public.perfiles_usuario

        EXCEPT

        SELECT *
        FROM aut09f3b_perfiles_originales
    )
    OR EXISTS (
        SELECT *
        FROM aut09f3b_perfiles_originales

        EXCEPT

        SELECT *
        FROM public.perfiles_usuario
    )
    THEN
        RAISE EXCEPTION
            'Los perfiles originales fueron modificados.';
    END IF;

    IF EXISTS (
        SELECT *
        FROM public.usuario_roles

        EXCEPT

        SELECT *
        FROM aut09f3b_roles_originales
    )
    OR EXISTS (
        SELECT *
        FROM aut09f3b_roles_originales

        EXCEPT

        SELECT *
        FROM public.usuario_roles
    )
    THEN
        RAISE EXCEPTION
            'Las asignaciones originales fueron modificadas.';
    END IF;

    RAISE NOTICE
        'AUT-09F3B: Integridad verificada.';

END;
$integridad$;

-- 06. Resultados por perfil.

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
FROM aut09f3b_resultados
GROUP BY perfil
ORDER BY perfil;

-- 07. Resultados por modalidad.

SELECT
    modalidad,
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
FROM aut09f3b_resultados
GROUP BY modalidad
ORDER BY modalidad;

-- Verificar especialmente los perfiles multirrol.

SELECT
    perfil,
    modalidad,
    esperado,
    obtenido,
    resultado,
    detalle
FROM aut09f3b_resultados
WHERE modalidad = 'LISTADO'
ORDER BY perfil;

-- Mostrar hallazgos y fallos.

SELECT *
FROM aut09f3b_resultados
WHERE resultado <> 'APROBADA';

-- 08. Resumen final.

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
    FROM aut09f3b_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F3B: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 40 THEN
        RAISE EXCEPTION
            'Cantidad de pruebas incorrecta.';
    END IF;

    IF v_fallidas > 0 THEN
        RAISE EXCEPTION
            'AUT-09F3B requiere revision.';
    END IF;

    IF v_hallazgos > 0 THEN

        RAISE NOTICE
            'AUT-09F3B COMPLETADA CON HALLAZGOS.';

    ELSE

        RAISE NOTICE
            'AUT-09F3B: TODAS LAS PRUEBAS APROBADAS.';

    END IF;

END;
$resumen$;

-- 09. Limpiar identidad simulada.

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