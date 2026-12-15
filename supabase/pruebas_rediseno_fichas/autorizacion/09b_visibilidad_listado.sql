-- =====================================================
-- PATITAS ESPOCH
-- AUT-09B: Visibilidad del listado de fichas
-- Uso exclusivo en patitas_concurrencia
-- =====================================================

RESET ROLE;

-- =====================================================
-- 01. Validar preparacion
-- =====================================================

DO $validacion$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION 'Base de datos incorrecta.';
    END IF;

    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION 'Usuario inicial incorrecto.';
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

    RAISE NOTICE 'AUT-09B: Entorno verificado.';

END;
$validacion$;

-- =====================================================
-- 02. Tabla temporal de resultados
-- =====================================================

CREATE TEMP TABLE aut09b_resultados (
    perfil text NOT NULL,
    modalidad text NOT NULL,
    codigo text NOT NULL,
    esperado boolean NOT NULL,
    obtenido boolean,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- =====================================================
-- 03. Evaluar usuarios activos
-- =====================================================

DO $listados$

DECLARE

    v_perfil record;
    v_ficha record;
    v_solo_propios boolean;
    v_modalidad text;

    v_listado jsonb;

    v_esperado boolean;
    v_obtenido boolean;

    v_resultado text;
    v_detalle text;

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
                1
            ),
            (
                'General no propietario',
                'a1000000-0000-4000-8000-000000000004'::uuid,
                1
            ),
            (
                'Personal autorizado',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                2
            ),
            (
                'Administrador',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                3
            )
        ) AS perfiles(nombre, usuario, rol)

    LOOP

        IF NOT EXISTS (
            SELECT 1
            FROM public.perfiles_usuario
            WHERE id_usuario = v_perfil.usuario
              AND activo IS TRUE
              AND id_rol = v_perfil.rol
        ) THEN
            RAISE EXCEPTION
                'Perfil incorrecto: %',
                v_perfil.nombre;
        END IF;

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_perfil.usuario::text,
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
                'sub', v_perfil.usuario,
                'role', 'authenticated'
            )::text,
            true
        );

        FOREACH v_solo_propios IN ARRAY
            ARRAY[false, true]

        LOOP

            v_modalidad := CASE
                WHEN v_solo_propios THEN 'Propios'
                ELSE 'General'
            END;

            -- Ejecutar RPC bajo el rol real.

            SET LOCAL ROLE authenticated;

            IF current_user <> 'authenticated'
               OR auth.uid()
                    IS DISTINCT FROM v_perfil.usuario
            THEN
                RAISE EXCEPTION
                    'Identidad de prueba incorrecta.';
            END IF;

            SELECT to_jsonb(
                public.listar_fichas_animales(
                    v_solo_propios
                )
            )
            INTO v_listado;

            RESET ROLE;

            IF v_listado IS NULL
               OR jsonb_typeof(v_listado) <> 'array'
            THEN
                RAISE EXCEPTION
                    'Formato inesperado del listado: %',
                    v_perfil.nombre;
            END IF;

            -- Evaluar las siete fichas.

            FOR v_ficha IN

                SELECT *
                FROM aut09_fichas
                ORDER BY codigo

            LOOP

                v_obtenido := EXISTS (
                    SELECT 1
                    FROM jsonb_array_elements(
                        v_listado
                    ) AS elemento
                    WHERE elemento->>'id_animal'
                        = v_ficha.id_animal::text
                );

                -- Matriz objetivo del rediseño.

                v_esperado := CASE

                    WHEN v_ficha.eliminado_esperado
                        THEN false

                    WHEN v_solo_propios
                        THEN v_perfil.usuario
                            = v_propietario

                    WHEN v_perfil.rol IN (2, 3)
                        THEN true

                    WHEN v_perfil.usuario
                        = v_propietario
                        THEN true

                    ELSE
                        v_ficha.activo_esperado
                        AND
                        v_ficha.revision_esperada
                            = 'aprobada'

                END;

                v_detalle := NULL;

                IF v_obtenido = v_esperado THEN

                    v_resultado := 'APROBADA';

                ELSIF
                    v_perfil.nombre =
                        'General no propietario'
                    AND NOT v_solo_propios
                    AND v_ficha.codigo IN (
                        'VIS-01',
                        'VIS-03'
                    )
                    AND v_obtenido IS TRUE
                    AND v_esperado IS FALSE
                THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Ficha activa no aprobada '
                        || 'visible para otro usuario.';

                ELSE

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'Diferencia inesperada '
                        || 'respecto a la matriz objetivo.';

                END IF;

                INSERT INTO aut09b_resultados
                VALUES (
                    v_perfil.nombre,
                    v_modalidad,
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
                    v_modalidad,
                    v_ficha.codigo,
                    v_esperado,
                    v_obtenido;

            END LOOP;

        END LOOP;

    END LOOP;

END;
$listados$;

-- =====================================================
-- 04. Evaluar usuario anonimo
-- =====================================================

DO $anonimo$

DECLARE

    v_solo_propios boolean;
    v_modalidad text;
    v_resultado text;
    v_detalle text;
    v_permitido boolean;

BEGIN

    PERFORM set_config(
        'request.jwt.claim.sub',
        '',
        true
    );

    PERFORM set_config(
        'request.jwt.claim.role',
        'anon',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        '{"role":"anon"}',
        true
    );

    FOREACH v_solo_propios IN ARRAY
        ARRAY[false, true]

    LOOP

        v_modalidad := CASE
            WHEN v_solo_propios THEN 'Propios'
            ELSE 'General'
        END;

        SET LOCAL ROLE anon;

        IF current_user <> 'anon'
           OR auth.uid() IS NOT NULL
        THEN
            RAISE EXCEPTION
                'Sesion anonima incorrecta.';
        END IF;

        v_permitido := NULL;

        BEGIN

            PERFORM public.listar_fichas_animales(
                v_solo_propios
            );

            v_resultado := 'FALLIDA';
            v_permitido := true;
            v_detalle := 'RPC permitida a un anonimo.';

        EXCEPTION

            WHEN insufficient_privilege THEN

                v_resultado := 'APROBADA';
                v_permitido := false;
                v_detalle := 'Acceso denegado: 42501';

            WHEN OTHERS THEN

                v_resultado := 'FALLIDA';
                v_detalle := SQLSTATE || ': ' || SQLERRM;

        END;

        RESET ROLE;

        INSERT INTO aut09b_resultados
        VALUES (
            'Anonimo',
            v_modalidad,
            'ACCESO',
            false,
            v_permitido,
            v_resultado,
            v_detalle
        );

    END LOOP;

END;
$anonimo$;

-- =====================================================
-- 05. Evaluar usuario inactivo
-- =====================================================

DO $inactivo$

DECLARE

    v_usuario uuid :=
        'a1000000-0000-4000-8000-000000000004';

    v_solo_propios boolean;
    v_modalidad text;
    v_resultado text;
    v_detalle text;
    v_permitido boolean;

BEGIN

    UPDATE public.perfiles_usuario
    SET activo = false
    WHERE id_usuario = v_usuario;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Usuario no encontrado.';
    END IF;

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_usuario::text,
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
            'sub', v_usuario,
            'role', 'authenticated'
        )::text,
        true
    );

    FOREACH v_solo_propios IN ARRAY
        ARRAY[false, true]

    LOOP

        v_modalidad := CASE
            WHEN v_solo_propios THEN 'Propios'
            ELSE 'General'
        END;

        SET LOCAL ROLE authenticated;

        IF current_user <> 'authenticated'
           OR auth.uid() IS DISTINCT FROM v_usuario
        THEN
            RAISE EXCEPTION
                'Sesion de usuario inactivo incorrecta.';
        END IF;

        v_permitido := NULL;

        BEGIN

            PERFORM public.listar_fichas_animales(
                v_solo_propios
            );

            v_resultado := 'FALLIDA';
            v_permitido := true;
            v_detalle := 'RPC permitida a usuario inactivo.';

        EXCEPTION

            WHEN insufficient_privilege THEN

                v_resultado := 'APROBADA';
                v_permitido := false;
                v_detalle := 'Acceso denegado: 42501';

            WHEN OTHERS THEN

                v_resultado := 'FALLIDA';
                v_detalle := SQLSTATE || ': ' || SQLERRM;

        END;

        RESET ROLE;

        INSERT INTO aut09b_resultados
        VALUES (
            'Usuario inactivo',
            v_modalidad,
            'ACCESO',
            false,
            v_permitido,
            v_resultado,
            v_detalle
        );

    END LOOP;

    -- Reactivar para las siguientes pruebas.

    UPDATE public.perfiles_usuario
    SET activo = true
    WHERE id_usuario = v_usuario;

    IF NOT EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE id_usuario = v_usuario
          AND activo IS TRUE
          AND id_rol = 1
    ) THEN
        RAISE EXCEPTION
            'No se restauro el usuario ficticio.';
    END IF;

END;
$inactivo$;

-- =====================================================
-- 06. Mostrar resultados
-- =====================================================

RESET ROLE;

SELECT
    perfil,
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
FROM aut09b_resultados
GROUP BY perfil, modalidad
ORDER BY perfil, modalidad;

-- Mostrar problemas detectados.

SELECT
    perfil,
    modalidad,
    codigo,
    esperado,
    obtenido,
    resultado,
    detalle
FROM aut09b_resultados
WHERE resultado <> 'APROBADA'
ORDER BY perfil, modalidad, codigo;

-- =====================================================
-- 07. Validar resultado final
-- =====================================================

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
    FROM aut09b_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09B: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 60 THEN
        RAISE EXCEPTION
            'Cantidad de pruebas incorrecta.';
    END IF;

    IF v_fallidas > 0 THEN
        RAISE EXCEPTION
            'AUT-09B requiere revision.';
    END IF;

    IF v_hallazgos > 0 THEN

        RAISE NOTICE
            'AUT-09B COMPLETADA CON HALLAZGOS.';

    ELSE

        RAISE NOTICE
            'AUT-09B: TODAS LAS PRUEBAS APROBADAS.';

    END IF;

END;
$resumen$;

-- Limpiar identidad simulada.

RESET ROLE;

SELECT set_config(
    'request.jwt.claim.sub',
    '',
    true
);

SELECT set_config(
    'request.jwt.claim.role',
    '',
    true
);

SELECT set_config(
    'request.jwt.claims',
    '{}',
    true
);

-- No ejecutar COMMIT ni ROLLBACK.
-- La transaccion pertenece al ejecutor principal.