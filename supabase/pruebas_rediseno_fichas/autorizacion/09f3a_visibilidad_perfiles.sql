-- =====================================================
-- PATITAS ESPOCH
-- AUT-09F3A: Visibilidad de perfiles de usuario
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

    IF (SELECT count(*) FROM auth.users) <> 4
       OR (
           SELECT count(*)
           FROM public.perfiles_usuario
       ) <> 4
    THEN
        RAISE EXCEPTION
            'Usuarios de prueba incompletos.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE activo IS NOT TRUE
    ) THEN
        RAISE EXCEPTION
            'Estado inicial de perfiles incorrecto.';
    END IF;

    RAISE NOTICE 'AUT-09F3A: Entorno verificado.';

END;
$validacion$;

-- 02. Conservar estado original de los perfiles.

CREATE TEMP TABLE aut09f3a_original
ON COMMIT DROP
AS
SELECT *
FROM public.perfiles_usuario;

-- 03. Tabla de resultados.

CREATE TEMP TABLE aut09f3a_resultados (
    perfil text NOT NULL,
    modalidad text NOT NULL,
    destino text NOT NULL,
    esperado text,
    obtenido text,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 04. Comprobar visibilidad individual y listado.

DO $pruebas$
DECLARE

    v_perfil record;
    v_destino record;

    v_esperado boolean;
    v_obtenido boolean;

    v_respuesta jsonb;
    v_original jsonb;

    v_lista uuid[];
    v_lista_esperada uuid[];

    v_sqlstate text;
    v_error text;

    v_resultado text;
    v_detalle text;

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

        -- Configurar identidad autenticada.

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

        -- Preparar usuario inactivo.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = false
            WHERE id_usuario = v_perfil.usuario;

        END IF;

        -- Seleccionar rol mediante la RPC real.

        IF v_perfil.rol_prueba
           <> v_perfil.rol_original
        THEN

            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_prueba::smallint
            );

            RESET ROLE;

        END IF;

        -- Verificar estado del perfil.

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
                'Perfil de prueba incorrecto: %',
                v_perfil.nombre;

        END IF;

        -- 04A. Consultas individuales.

        FOR v_destino IN
            SELECT id_usuario
            FROM aut09f3a_original
            ORDER BY id_usuario
        LOOP

            v_respuesta := NULL;
            v_sqlstate := NULL;
            v_error := NULL;
            v_resultado := NULL;
            v_detalle := NULL;

            -- Obtener datos originales como postgres.

            SELECT jsonb_build_object(
                'id_usuario', p.id_usuario,
                'id_rol', p.id_rol,
                'nombre_completo', p.nombre_completo,
                'activo', p.activo,
                'fecha_registro', p.fecha_registro,
                'avatar_id', p.avatar_id
            )
            INTO STRICT v_original
            FROM public.perfiles_usuario p
            WHERE p.id_usuario = v_destino.id_usuario;

            -- Determinar acceso esperado.

            v_esperado :=
                v_perfil.usuario IS NOT NULL
                AND (
                    v_perfil.usuario = v_destino.id_usuario
                    OR (
                        v_perfil.activo
                        AND v_perfil.rol_prueba = 3
                    )
                );

            -- Ejecutar consulta con rol real.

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
                'public.perfiles_usuario'::regclass
            ) THEN

                RAISE EXCEPTION
                    'RLS no esta activa.';

            END IF;

            BEGIN

                SELECT jsonb_build_object(
                    'id_usuario', p.id_usuario,
                    'id_rol', p.id_rol,
                    'nombre_completo', p.nombre_completo,
                    'activo', p.activo,
                    'fecha_registro', p.fecha_registro,
                    'avatar_id', p.avatar_id
                )
                INTO v_respuesta
                FROM public.perfiles_usuario p
                WHERE p.id_usuario = v_destino.id_usuario;

            EXCEPTION
                WHEN OTHERS THEN

                    GET STACKED DIAGNOSTICS
                        v_sqlstate = RETURNED_SQLSTATE,
                        v_error = MESSAGE_TEXT;

            END;

            RESET ROLE;

            v_obtenido := v_respuesta IS NOT NULL;

            -- Clasificar resultado.

            IF v_sqlstate IS NOT NULL
               AND v_sqlstate <> '42501'
            THEN

                v_resultado := 'FALLIDA';

                v_detalle :=
                    v_sqlstate || ': ' || v_error;

            ELSIF v_esperado AND NOT v_obtenido THEN

                v_resultado := 'HALLAZGO';

                v_detalle :=
                    'Perfil autorizado no disponible.';

            ELSIF NOT v_esperado AND v_obtenido THEN

                v_resultado := 'HALLAZGO';

                v_detalle :=
                    'Perfil ajeno expuesto.';

            ELSIF v_obtenido
                  AND v_respuesta
                      IS DISTINCT FROM v_original
            THEN

                v_resultado := 'FALLIDA';

                v_detalle :=
                    'Datos del perfil incorrectos.';

            ELSE

                v_resultado := 'APROBADA';

                IF v_obtenido THEN

                    v_detalle :=
                        'Perfil autorizado visible.';

                ELSE

                    v_detalle :=
                        'Perfil restringido correctamente.';

                END IF;

            END IF;

            INSERT INTO aut09f3a_resultados
            VALUES (
                v_perfil.nombre,
                'INDIVIDUAL',
                v_destino.id_usuario::text,
                v_esperado::text,
                v_obtenido::text,
                v_resultado,
                v_detalle
            );

            RAISE NOTICE
                '% | % | INDIVIDUAL | % | %',
                v_resultado,
                v_perfil.nombre,
                v_destino.id_usuario,
                v_detalle;

        END LOOP;

        -- 04B. Consulta sin filtro de usuario.

        v_lista := ARRAY[]::uuid[];
        v_lista_esperada := ARRAY[]::uuid[];
        v_sqlstate := NULL;
        v_error := NULL;

        IF v_perfil.usuario IS NOT NULL THEN

            IF v_perfil.activo
               AND v_perfil.rol_prueba = 3
            THEN

                SELECT array_agg(
                    id_usuario ORDER BY id_usuario
                )
                INTO v_lista_esperada
                FROM aut09f3a_original;

            ELSE

                v_lista_esperada :=
                    ARRAY[v_perfil.usuario];

            END IF;

        END IF;

        EXECUTE format(
            'SET LOCAL ROLE %I',
            v_perfil.rol_bd
        );

        IF current_user <> v_perfil.rol_bd
           OR auth.uid()
               IS DISTINCT FROM v_perfil.usuario
           OR NOT row_security_active(
               'public.perfiles_usuario'::regclass
           )
        THEN

            RAISE EXCEPTION
                'Contexto de listado incorrecto.';

        END IF;

        BEGIN

            SELECT coalesce(
                array_agg(
                    id_usuario ORDER BY id_usuario
                ),
                ARRAY[]::uuid[]
            )
            INTO v_lista
            FROM public.perfiles_usuario;

        EXCEPTION
            WHEN OTHERS THEN

                GET STACKED DIAGNOSTICS
                    v_sqlstate = RETURNED_SQLSTATE,
                    v_error = MESSAGE_TEXT;

        END;

        RESET ROLE;

        IF v_sqlstate IS NOT NULL
           AND v_sqlstate <> '42501'
        THEN

            v_resultado := 'FALLIDA';

            v_detalle :=
                v_sqlstate || ': ' || v_error;

        ELSIF v_lista
              IS NOT DISTINCT FROM v_lista_esperada
        THEN

            v_resultado := 'APROBADA';

            v_detalle :=
                'Listado limitado a perfiles autorizados.';

        ELSE

            v_resultado := 'HALLAZGO';

            v_detalle :=
                'Listado contiene perfiles incorrectos.';

        END IF;

        INSERT INTO aut09f3a_resultados
        VALUES (
            v_perfil.nombre,
            'LISTADO',
            'TODOS',
            v_lista_esperada::text,
            v_lista::text,
            v_resultado,
            v_detalle
        );

        RAISE NOTICE
            '% | % | LISTADO | %',
            v_resultado,
            v_perfil.nombre,
            v_detalle;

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

        -- Restaurar cuenta temporalmente inactiva.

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

-- 05. Casos adicionales de cuentas inactivas.

DO $inactivos$
DECLARE

    v_admin uuid :=
        'a1000000-0000-4000-8000-000000000001';

    v_inactivo uuid :=
        'a1000000-0000-4000-8000-000000000004';

    v_perfil jsonb;
    v_rol jsonb;

    v_correcto boolean;
    v_resultado text;

BEGIN

    RESET ROLE;

    UPDATE public.perfiles_usuario
    SET activo = false
    WHERE id_usuario = v_inactivo;

    -- 05A. Administrador consulta cuenta inactiva.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claim.role',
        'authenticated',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    IF auth.uid() IS DISTINCT FROM v_admin
       OR current_user <> 'authenticated'
    THEN
        RAISE EXCEPTION 'Sesion incorrecta.';
    END IF;

    SELECT jsonb_build_object(
        'id_usuario', id_usuario,
        'activo', activo
    )
    INTO v_perfil
    FROM public.perfiles_usuario
    WHERE id_usuario = v_inactivo;

    RESET ROLE;

    v_correcto := coalesce(
        v_perfil->>'id_usuario' = v_inactivo::text
        AND v_perfil->>'activo' = 'false',
        false
    );

    v_resultado := CASE
        WHEN v_correcto THEN 'APROBADA'
        ELSE 'HALLAZGO'
    END;

    INSERT INTO aut09f3a_resultados
    VALUES (
        'Administrador',
        'CUENTA INACTIVA',
        v_inactivo::text,
        'Perfil visible con activo=false',
        coalesce(v_perfil::text, 'NULL'),
        v_resultado,
        'Consulta administrativa de cuenta inactiva.'
    );

    RAISE NOTICE
        '% | Administrador | Cuenta inactiva',
        v_resultado;

    -- 05B. Reproducir consulta relacional de Flutter.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_inactivo::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_inactivo,
            'role', 'authenticated'
        )::text,
        true
    );

    v_perfil := NULL;
    v_rol := NULL;

    SET LOCAL ROLE authenticated;

    IF auth.uid() IS DISTINCT FROM v_inactivo
       OR current_user <> 'authenticated'
    THEN
        RAISE EXCEPTION 'Sesion incorrecta.';
    END IF;

    SELECT
        jsonb_build_object(
            'id_usuario', p.id_usuario,
            'id_rol', p.id_rol,
            'nombre_completo', p.nombre_completo,
            'activo', p.activo,
            'fecha_registro', p.fecha_registro
        ),
        CASE
            WHEN r.id_rol IS NULL THEN NULL
            ELSE jsonb_build_object(
                'id_rol', r.id_rol,
                'nombre', r.nombre,
                'descripcion', r.descripcion
            )
        END
    INTO v_perfil, v_rol
    FROM public.perfiles_usuario p
    LEFT JOIN public.roles r
        ON r.id_rol = p.id_rol
    WHERE p.id_usuario = v_inactivo;

    RESET ROLE;

    v_correcto := coalesce(
        v_perfil->>'id_usuario' = v_inactivo::text
        AND v_perfil->>'activo' = 'false'
        AND v_perfil->>'id_rol' = '1'
        AND v_rol IS NULL,
        false
    );

    v_resultado := CASE
        WHEN v_correcto THEN 'APROBADA'
        ELSE 'HALLAZGO'
    END;

    INSERT INTO aut09f3a_resultados
    VALUES (
        'Usuario inactivo',
        'CONSULTA RELACIONAL',
        v_inactivo::text,
        'Perfil propio visible; rol relacionado nulo',
        jsonb_build_object(
            'perfil', v_perfil,
            'rol', v_rol
        )::text,
        v_resultado,
        'Compatibilidad con deteccion de cuenta inactiva.'
    );

    RAISE NOTICE
        '% | Usuario inactivo | Consulta relacional',
        v_resultado;

    -- Restaurar estado.

    UPDATE public.perfiles_usuario
    SET activo = true
    WHERE id_usuario = v_inactivo;

END;
$inactivos$;

-- 06. Verificar integridad de perfiles.

DO $integridad$
BEGIN

    IF EXISTS (
        SELECT *
        FROM public.perfiles_usuario

        EXCEPT

        SELECT *
        FROM aut09f3a_original
    )
    OR EXISTS (
        SELECT *
        FROM aut09f3a_original

        EXCEPT

        SELECT *
        FROM public.perfiles_usuario
    )
    THEN

        RAISE EXCEPTION
            'Los perfiles originales fueron modificados.';

    END IF;

    RAISE NOTICE
        'AUT-09F3A: Integridad de perfiles verificada.';

END;
$integridad$;

-- 07. Resultados por perfil.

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
FROM aut09f3a_resultados
GROUP BY perfil
ORDER BY perfil;

-- Resultados por modalidad.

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
FROM aut09f3a_resultados
GROUP BY modalidad
ORDER BY modalidad;

-- Mostrar hallazgos y fallos.

SELECT *
FROM aut09f3a_resultados
WHERE resultado <> 'APROBADA'
ORDER BY perfil, modalidad, destino;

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
    FROM aut09f3a_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F3A: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 42 THEN

        RAISE EXCEPTION
            'Cantidad de pruebas incorrecta.';

    END IF;

    IF v_fallidas > 0 THEN

        RAISE EXCEPTION
            'AUT-09F3A requiere revision.';

    END IF;

    IF v_hallazgos > 0 THEN

        RAISE NOTICE
            'AUT-09F3A COMPLETADA CON HALLAZGOS.';

    ELSE

        RAISE NOTICE
            'AUT-09F3A: TODAS LAS PRUEBAS APROBADAS.';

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