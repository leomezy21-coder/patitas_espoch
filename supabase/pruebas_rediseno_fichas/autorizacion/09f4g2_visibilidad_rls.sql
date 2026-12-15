-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4G2: VISIBILIDAD DE AVISTAMIENTOS MEDIANTE RLS
-- ============================================================
-- Exclusivamente para patitas_concurrencia.
-- Requiere AUT-09A y AUT-09F4G1 completados.
-- No modifica politicas RLS ni permisos permanentes.
-- No ejecuta COMMIT ni ROLLBACK propios.
-- ============================================================

\echo ''
\echo '============================================'
\echo 'AUT-09F4G2: VISIBILIDAD MEDIANTE RLS'
\echo '============================================'

-- ============================================================
-- 01. Verificar entorno
-- ============================================================

DO $entorno$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'Base de datos incorrecta.';
    END IF;

    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION
            'El ejecutor debe iniciar como postgres.';
    END IF;

    IF to_regclass(
        'pg_temp.aut09f4g_avistamientos'
    ) IS NULL THEN
        RAISE EXCEPTION
            'No existe la matriz de avistamientos.';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4g_avistamientos
    ) <> 14 THEN
        RAISE EXCEPTION
            'Se requieren catorce avistamientos.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_class c
        WHERE c.oid = 'public.avistamientos'::regclass
        AND c.relrowsecurity IS TRUE
    ) THEN
        RAISE EXCEPTION
            'RLS no esta habilitada.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_roles
        WHERE rolname IN ('anon', 'authenticated')
        AND (
            rolbypassrls IS TRUE
            OR rolsuper IS TRUE
        )
    ) THEN
        RAISE EXCEPTION
            'Los roles de prueba pueden omitir RLS.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_temp.aut09f4g_avistamientos m
        LEFT JOIN public.avistamientos a
            ON a.id_avistamiento = m.id_avistamiento
        LEFT JOIN public.animales an
            ON an.id_animal = m.id_animal
        WHERE a.id_avistamiento IS NULL
           OR an.id_animal IS NULL
           OR a.id_usuario
                IS DISTINCT FROM m.id_reportante
           OR an.activo
                IS DISTINCT FROM m.activo_esperado
           OR an.eliminado
                IS DISTINCT FROM m.eliminado_esperado
           OR an.revision_administrativa
                IS DISTINCT FROM m.revision_esperada
    ) THEN
        RAISE EXCEPTION
            'La matriz historica no coincide.';
    END IF;

END;
$entorno$;

-- ============================================================
-- 02. Respaldar estado inicial
-- ============================================================

CREATE TEMP TABLE aut09f4g2_respaldo (
    tabla text PRIMARY KEY,
    cantidad bigint NOT NULL,
    contenido jsonb NOT NULL
) ON COMMIT DROP;

DO $respaldo$
DECLARE

    v_tabla text;
    v_cantidad bigint;
    v_contenido jsonb;

BEGIN

    FOREACH v_tabla IN ARRAY ARRAY[
        'perfiles_usuario',
        'usuario_roles',
        'animales',
        'avistamientos',
        'fotografias',
        'incidencias',
        'notificaciones',
        'coincidencias_fotograficas'
    ]

    LOOP

        EXECUTE format(
            'SELECT count(*),
                coalesce(
                    jsonb_agg(
                        to_jsonb(t)
                        ORDER BY to_jsonb(t)
                    ),
                    ''[]''::jsonb
                )
             FROM public.%I t',
            v_tabla
        )
        INTO v_cantidad, v_contenido;

        INSERT INTO aut09f4g2_respaldo
        VALUES (
            v_tabla,
            v_cantidad,
            v_contenido
        );

    END LOOP;

END;
$respaldo$;

-- ============================================================
-- 03. Preparar contextos de autenticacion
-- ============================================================

CREATE TEMP TABLE aut09f4g2_perfiles (
    codigo text PRIMARY KEY,
    descripcion text NOT NULL,
    id_usuario uuid,
    rol_bd text NOT NULL,
    rol_seleccionado smallint,
    activo boolean NOT NULL,
    es_staff boolean NOT NULL
) ON COMMIT DROP;

INSERT INTO aut09f4g2_perfiles
VALUES

(
    'P01',
    'General propietario',
    'a1000000-0000-4000-8000-000000000003',
    'authenticated',
    1,
    true,
    false
),

(
    'P02',
    'General no propietario',
    'a1000000-0000-4000-8000-000000000004',
    'authenticated',
    1,
    true,
    false
),

(
    'P03',
    'Personal autorizado',
    'a1000000-0000-4000-8000-000000000002',
    'authenticated',
    2,
    true,
    true
),

(
    'P04',
    'Administrador',
    'a1000000-0000-4000-8000-000000000001',
    'authenticated',
    3,
    true,
    true
),

(
    'P05',
    'Anonimo',
    NULL,
    'anon',
    NULL,
    false,
    false
),

(
    'P06',
    'General inactivo',
    'a1000000-0000-4000-8000-000000000003',
    'authenticated',
    1,
    false,
    false
),

(
    'P07',
    'Administrador como general',
    'a1000000-0000-4000-8000-000000000001',
    'authenticated',
    1,
    true,
    false
),

(
    'P08',
    'Personal autorizado como general',
    'a1000000-0000-4000-8000-000000000002',
    'authenticated',
    1,
    true,
    false
);

-- ============================================================
-- 04. Preparar resultados
-- ============================================================

CREATE TEMP TABLE aut09f4g2_resultados (
    codigo text PRIMARY KEY,
    perfil text NOT NULL,
    avistamiento text NOT NULL,
    ficha text NOT NULL,
    tipo_reportante text NOT NULL,
    esperado boolean NOT NULL,
    obtenido boolean,
    clasificacion text NOT NULL,
    estado_sql text,
    detalle text
) ON COMMIT DROP;

-- ============================================================
-- 05. Ejecutar comprobaciones con roles reales
-- ============================================================

DO $pruebas$
DECLARE

    v_perfil record;
    v_avistamiento record;

    v_rol_original smallint;
    v_activo_original boolean;

    v_esperado boolean;
    v_obtenido boolean;

    v_clasificacion text;
    v_estado_sql text;
    v_detalle text;

    v_codigo text;

    v_contador integer := 0;

BEGIN

    FOR v_perfil IN

        SELECT *
        FROM pg_temp.aut09f4g2_perfiles
        ORDER BY codigo

    LOOP

        RESET ROLE;

        -- Guardar y configurar temporalmente el perfil.

        IF v_perfil.id_usuario IS NOT NULL THEN

            SELECT
                id_rol,
                activo
            INTO STRICT
                v_rol_original,
                v_activo_original
            FROM public.perfiles_usuario
            WHERE id_usuario = v_perfil.id_usuario;

            UPDATE public.perfiles_usuario
            SET
                id_rol = v_perfil.rol_seleccionado,
                activo = v_perfil.activo
            WHERE id_usuario = v_perfil.id_usuario;

        END IF;

        RAISE NOTICE
            'PERFIL | % | %',
            v_perfil.codigo,
            v_perfil.descripcion;

        FOR v_avistamiento IN

            SELECT *
            FROM pg_temp.aut09f4g_avistamientos
            ORDER BY codigo

        LOOP

            v_contador := v_contador + 1;

            v_codigo :=
                'RLS-AV-'
                || lpad(
                    v_contador::text,
                    3,
                    '0'
                );

            -- Regla esperada:
            -- Usuario activo y autenticado.
            -- Animal no eliminado.
            -- Reportante propio o staff seleccionado.

            v_esperado :=

                v_perfil.rol_bd = 'authenticated'

                AND v_perfil.activo IS TRUE

                AND v_avistamiento.eliminado_esperado
                    IS FALSE

                AND (
                    v_perfil.es_staff IS TRUE

                    OR v_perfil.id_usuario
                        = v_avistamiento.id_reportante
                );

            v_obtenido := NULL;
            v_clasificacion := NULL;
            v_estado_sql := NULL;
            v_detalle := NULL;

            BEGIN

                -- Configurar JWT simulado.

                PERFORM set_config(
                    'request.jwt.claim.sub',
                    coalesce(
                        v_perfil.id_usuario::text,
                        ''
                    ),
                    true
                );

                PERFORM set_config(
                    'request.jwt.claim.role',
                    v_perfil.rol_bd,
                    true
                );

                PERFORM set_config(
                    'request.jwt.claims',

                    CASE

                        WHEN v_perfil.id_usuario IS NULL

                        THEN jsonb_build_object(
                            'role',
                            v_perfil.rol_bd
                        )::text

                        ELSE jsonb_build_object(
                            'sub',
                            v_perfil.id_usuario,
                            'role',
                            v_perfil.rol_bd
                        )::text

                    END,

                    true
                );

                -- Cambiar al rol PostgreSQL real.

                IF v_perfil.rol_bd = 'anon' THEN

                    SET LOCAL ROLE anon;

                ELSE

                    SET LOCAL ROLE authenticated;

                END IF;

                IF current_user::text
                    IS DISTINCT FROM v_perfil.rol_bd
                THEN

                    RAISE EXCEPTION
                        'Rol PostgreSQL incorrecto.';

                END IF;

                IF auth.uid()
                    IS DISTINCT FROM v_perfil.id_usuario
                THEN

                    RAISE EXCEPTION
                        'Identidad JWT incorrecta.';

                END IF;

                IF NOT row_security_active(
                    'public.avistamientos'::regclass
                ) THEN

                    RAISE EXCEPTION
                        'RLS no esta activa para el rol.';

                END IF;

                -- Consulta directa.
                -- No utiliza funciones SECURITY DEFINER.

                SELECT EXISTS (

                    SELECT 1

                    FROM public.avistamientos a

                    WHERE a.id_avistamiento =
                        v_avistamiento.id_avistamiento

                )
                INTO v_obtenido;

                RESET ROLE;

                IF v_obtenido
                    IS NOT DISTINCT FROM v_esperado
                THEN

                    v_clasificacion := 'APROBADA';

                    v_detalle :=
                        'Visibilidad conforme a la regla.';

                ELSE

                    v_clasificacion := 'HALLAZGO';

                    IF v_obtenido IS TRUE THEN

                        v_detalle :=
                            'Acceso directo no esperado.';

                    ELSE

                        v_detalle :=
                            'Acceso legitimo bloqueado.';

                    END IF;

                END IF;

            EXCEPTION

                WHEN OTHERS THEN

                    GET STACKED DIAGNOSTICS

                        v_estado_sql =
                            RETURNED_SQLSTATE,

                        v_detalle =
                            MESSAGE_TEXT;

                    RESET ROLE;

                    v_clasificacion := 'FALLIDA';

            END;

            -- Registrar resultado como postgres.

            INSERT INTO pg_temp.aut09f4g2_resultados (
                codigo,
                perfil,
                avistamiento,
                ficha,
                tipo_reportante,
                esperado,
                obtenido,
                clasificacion,
                estado_sql,
                detalle
            )
            VALUES (
                v_codigo,
                v_perfil.codigo,
                v_avistamiento.codigo,
                v_avistamiento.codigo_ficha,
                v_avistamiento.tipo_reportante,
                v_esperado,
                v_obtenido,
                v_clasificacion,
                v_estado_sql,
                v_detalle
            );

            RAISE NOTICE
                '% | % | % | Esperado: % | Obtenido: % | %',

                v_codigo,

                v_perfil.codigo,

                v_avistamiento.codigo,

                v_esperado,

                v_obtenido,

                v_clasificacion;

        END LOOP;

        -- Restaurar configuracion original.

        RESET ROLE;

        IF v_perfil.id_usuario IS NOT NULL THEN

            UPDATE public.perfiles_usuario
            SET
                id_rol = v_rol_original,
                activo = v_activo_original
            WHERE id_usuario = v_perfil.id_usuario;

        END IF;

        PERFORM set_config(
            'request.jwt.claim.sub',
            '',
            true
        );

        PERFORM set_config(
            'request.jwt.claim.role',
            '',
            true
        );

        PERFORM set_config(
            'request.jwt.claims',
            '{}',
            true
        );

    END LOOP;

END;
$pruebas$;

-- ============================================================
-- 06. Mostrar resultados individuales
-- ============================================================

SELECT
    codigo,
    perfil,
    avistamiento,
    esperado,
    obtenido,
    clasificacion
FROM pg_temp.aut09f4g2_resultados
ORDER BY codigo;

-- ============================================================
-- 07. Resumen por perfil
-- ============================================================

SELECT

    p.codigo,

    p.descripcion,

    count(r.codigo) AS ejecutadas,

    count(*) FILTER (
        WHERE r.esperado IS TRUE
    ) AS visibles_esperados,

    count(*) FILTER (
        WHERE r.obtenido IS TRUE
    ) AS visibles_obtenidos,

    count(*) FILTER (
        WHERE r.clasificacion = 'APROBADA'
    ) AS aprobadas,

    count(*) FILTER (
        WHERE r.clasificacion = 'HALLAZGO'
    ) AS hallazgos,

    count(*) FILTER (
        WHERE r.clasificacion = 'FALLIDA'
    ) AS fallidas

FROM pg_temp.aut09f4g2_perfiles p

JOIN pg_temp.aut09f4g2_resultados r
    ON r.perfil = p.codigo

GROUP BY
    p.codigo,
    p.descripcion

ORDER BY p.codigo;

-- ============================================================
-- 08. Resumen por estado de ficha
-- ============================================================

SELECT

    ficha,

    count(*) AS ejecutadas,

    count(*) FILTER (
        WHERE esperado IS TRUE
    ) AS visibles_esperados,

    count(*) FILTER (
        WHERE obtenido IS TRUE
    ) AS visibles_obtenidos,

    count(*) FILTER (
        WHERE clasificacion = 'APROBADA'
    ) AS aprobadas,

    count(*) FILTER (
        WHERE clasificacion = 'HALLAZGO'
    ) AS hallazgos,

    count(*) FILTER (
        WHERE clasificacion = 'FALLIDA'
    ) AS fallidas

FROM pg_temp.aut09f4g2_resultados

GROUP BY ficha

ORDER BY ficha;

-- ============================================================
-- 09. Mostrar hallazgos y errores
-- ============================================================

SELECT
    codigo,
    perfil,
    avistamiento,
    esperado,
    obtenido,
    clasificacion,
    estado_sql,
    detalle
FROM pg_temp.aut09f4g2_resultados
WHERE clasificacion <> 'APROBADA'
ORDER BY codigo;

-- ============================================================
-- 10. Verificar integridad
-- ============================================================

DO $integridad$
DECLARE

    v_respaldo record;
    v_cantidad_actual bigint;
    v_contenido_actual jsonb;

BEGIN

    RESET ROLE;

    FOR v_respaldo IN

        SELECT *
        FROM pg_temp.aut09f4g2_respaldo
        ORDER BY tabla

    LOOP

        EXECUTE format(
            'SELECT count(*),
                coalesce(
                    jsonb_agg(
                        to_jsonb(t)
                        ORDER BY to_jsonb(t)
                    ),
                    ''[]''::jsonb
                )
             FROM public.%I t',
            v_respaldo.tabla
        )
        INTO
            v_cantidad_actual,
            v_contenido_actual;

        IF v_cantidad_actual
            IS DISTINCT FROM v_respaldo.cantidad

           OR v_contenido_actual
            IS DISTINCT FROM v_respaldo.contenido

        THEN

            RAISE EXCEPTION
                'Integridad alterada en %.',
                v_respaldo.tabla;

        END IF;

        RAISE NOTICE
            'INTEGRIDAD RLS-AV | % | % registros | CORRECTA',

            v_respaldo.tabla,

            v_cantidad_actual;

    END LOOP;

END;
$integridad$;

-- ============================================================
-- 11. Resultados finales
-- ============================================================

DO $resultados$
DECLARE

    v_total integer;
    v_aprobadas integer;
    v_hallazgos integer;
    v_fallidas integer;

    v_visibles_esperados integer;
    v_visibles_obtenidos integer;

BEGIN

    SELECT

        count(*),

        count(*) FILTER (
            WHERE clasificacion = 'APROBADA'
        ),

        count(*) FILTER (
            WHERE clasificacion = 'HALLAZGO'
        ),

        count(*) FILTER (
            WHERE clasificacion = 'FALLIDA'
        ),

        count(*) FILTER (
            WHERE esperado IS TRUE
        ),

        count(*) FILTER (
            WHERE obtenido IS TRUE
        )

    INTO

        v_total,

        v_aprobadas,

        v_hallazgos,

        v_fallidas,

        v_visibles_esperados,

        v_visibles_obtenidos

    FROM pg_temp.aut09f4g2_resultados;

    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'AUT-09F4G2: RESULTADOS';

    RAISE NOTICE
        'Comprobaciones ejecutadas: %',
        v_total;

    RAISE NOTICE
        'Comprobaciones aprobadas: %',
        v_aprobadas;

    RAISE NOTICE
        'Hallazgos detectados: %',
        v_hallazgos;

    RAISE NOTICE
        'Comprobaciones fallidas: %',
        v_fallidas;

    RAISE NOTICE
        'Accesos visibles esperados: %',
        v_visibles_esperados;

    RAISE NOTICE
        'Accesos visibles obtenidos: %',
        v_visibles_obtenidos;

    RAISE NOTICE
        '============================================';

    IF v_total <> 112

       OR v_visibles_esperados <> 36

       OR v_total <>
            v_aprobadas + v_hallazgos + v_fallidas

       OR v_fallidas <> 0

    THEN

        RAISE EXCEPTION
            'AUT-09F4G2: Ejecucion incorrecta.';

    END IF;

    RAISE NOTICE
        'AUT-09F4G2: EJECUCION COMPLETADA';

END;
$resultados$;

-- ============================================================
-- 12. Limpiar contexto
-- ============================================================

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

-- El ejecutor principal realizara ROLLBACK.