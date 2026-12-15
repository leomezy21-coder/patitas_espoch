-- =====================================================
-- PATITAS ESPOCH
-- AUT-09C: Visibilidad del detalle de fichas
-- Uso exclusivo en patitas_concurrencia
-- =====================================================

RESET ROLE;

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
        FROM public.animales
        WHERE id_animal =
            'a9000000-0000-4000-8000-000000000099'
    ) THEN
        RAISE EXCEPTION
            'El identificador inexistente esta ocupado.';
    END IF;

    RAISE NOTICE 'AUT-09C: Entorno verificado.';

END;
$validacion$;

-- =====================================================
-- 02. Tabla temporal de resultados
-- =====================================================

CREATE TEMP TABLE aut09c_resultados (
    perfil text NOT NULL,
    codigo text NOT NULL,
    esperado boolean NOT NULL,
    obtenido boolean,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- =====================================================
-- 03. Evaluar acceso al detalle
-- =====================================================

DO $detalle$

DECLARE

    v_perfil record;
    v_ficha record;

    v_respuesta jsonb;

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

        -- Preparar temporalmente el usuario inactivo.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = false
            WHERE id_usuario = v_perfil.usuario;

        END IF;

        -- Verificar el perfil real.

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

        -- Simular identidad JWT.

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

        -- Evaluar las siete fichas.
        -- Agregar un identificador inexistente
        -- para los cuatro perfiles activos.

        FOR v_ficha IN

            SELECT
                codigo,
                id_animal,
                revision_esperada,
                activo_esperado,
                eliminado_esperado
            FROM aut09_fichas

            UNION ALL

            SELECT
                'INEXISTENTE',
                'a9000000-0000-4000-8000-000000000099'::uuid,
                'inexistente',
                false,
                false
            WHERE v_perfil.activo IS TRUE

            ORDER BY codigo

        LOOP

            -- Limpiar variables de cada prueba.

            v_respuesta := NULL;
            v_obtenido := NULL;
            v_resultado := NULL;
            v_detalle := NULL;
            v_sqlstate := NULL;
            v_error := NULL;

            -- Determinar visibilidad esperada.

            v_esperado := CASE

                WHEN NOT v_perfil.activo
                    THEN false

                WHEN v_ficha.codigo = 'INEXISTENTE'
                    THEN false

                WHEN v_ficha.eliminado_esperado
                    THEN false

                WHEN v_perfil.rol IN (2, 3)
                    THEN true

                WHEN v_perfil.usuario = v_propietario
                    THEN true

                ELSE
                    v_ficha.activo_esperado
                    AND
                    v_ficha.revision_esperada = 'aprobada'

            END;

            -- Ejecutar bajo el rol real.

            EXECUTE format(
                'SET LOCAL ROLE %I',
                v_perfil.rol_bd
            );

            IF current_user <> v_perfil.rol_bd
               OR auth.uid()
                    IS DISTINCT FROM v_perfil.usuario
            THEN

                RAISE EXCEPTION
                    'Identidad incorrecta: %',
                    v_perfil.nombre;

            END IF;

            BEGIN

                SELECT to_jsonb(
                    public.obtener_ficha_animal(
                        v_ficha.id_animal
                    )
                )
                INTO v_respuesta;

            EXCEPTION

                WHEN OTHERS THEN

                    v_sqlstate := SQLSTATE;
                    v_error := SQLERRM;

            END;

            RESET ROLE;

            -- Evaluar respuesta.

            IF v_sqlstate IS NOT NULL THEN

                IF v_sqlstate = '42501' THEN

                    v_obtenido := false;
                    v_detalle :=
                        'Acceso denegado: 42501';

                ELSE

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        v_sqlstate || ': ' || v_error;

                END IF;

            ELSIF v_respuesta IS NULL
               OR v_respuesta = 'null'::jsonb
            THEN

                v_obtenido := false;
                v_detalle := 'Sin ficha devuelta.';

            ELSIF jsonb_typeof(v_respuesta) = 'object'
            THEN

                IF v_respuesta->>'id_animal'
                    IS DISTINCT FROM
                        v_ficha.id_animal::text
                THEN

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'Identificador devuelto incorrecto.';

                ELSE

                    v_obtenido := true;
                    v_detalle := 'Ficha devuelta.';

                END IF;

            ELSE

                v_resultado := 'FALLIDA';

                v_detalle :=
                    'Formato de respuesta inesperado.';

            END IF;

            -- Clasificar resultado.

            IF v_resultado IS NULL THEN

                IF NOT v_perfil.activo
                   AND v_sqlstate IS DISTINCT FROM '42501'
                THEN

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'La RPC no rechazo la sesion '
                        || 'anonima o inactiva con 42501.';

                ELSIF v_obtenido = v_esperado THEN

                    v_resultado := 'APROBADA';

                ELSIF
                    v_perfil.nombre =
                        'General no propietario'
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
                        || 'accesible mediante su UUID.';

                ELSE

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'Diferencia inesperada de visibilidad.';

                END IF;

            END IF;

            INSERT INTO aut09c_resultados
            VALUES (
                v_perfil.nombre,
                v_ficha.codigo,
                v_esperado,
                v_obtenido,
                v_resultado,
                v_detalle
            );

            RAISE NOTICE
                '% | % | % | esperado=% obtenido=% | %',
                v_resultado,
                v_perfil.nombre,
                v_ficha.codigo,
                v_esperado,
                v_obtenido,
                v_detalle;

        END LOOP;

        -- Restaurar usuario temporalmente desactivado.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = true
            WHERE id_usuario = v_perfil.usuario;

        END IF;

    END LOOP;

END;
$detalle$;

-- =====================================================
-- 04. Verificar restauracion del usuario
-- =====================================================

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
            'El usuario ficticio no fue restaurado.';

    END IF;

END;
$restauracion$;

-- =====================================================
-- 05. Mostrar resultados
-- =====================================================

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
FROM aut09c_resultados
GROUP BY perfil
ORDER BY perfil;

-- Mostrar hallazgos y errores.

SELECT
    perfil,
    codigo,
    esperado,
    obtenido,
    resultado,
    detalle
FROM aut09c_resultados
WHERE resultado <> 'APROBADA'
ORDER BY perfil, codigo;

-- =====================================================
-- 06. Validar resultado final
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
    FROM aut09c_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09C: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 46 THEN

        RAISE EXCEPTION
            'Cantidad de pruebas incorrecta.';

    END IF;

    IF v_fallidas > 0 THEN

        RAISE EXCEPTION
            'AUT-09C requiere revision.';

    END IF;

    IF v_hallazgos > 0 THEN

        RAISE NOTICE
            'AUT-09C COMPLETADA CON HALLAZGOS.';

    ELSE

        RAISE NOTICE
            'AUT-09C: TODAS LAS PRUEBAS APROBADAS.';

    END IF;

END;
$resumen$;

-- =====================================================
-- 07. Limpiar identidad simulada
-- =====================================================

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