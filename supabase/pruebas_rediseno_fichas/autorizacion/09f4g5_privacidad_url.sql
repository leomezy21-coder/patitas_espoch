-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4G5: PRIVACIDAD DEL URL DE AVISTAMIENTOS
-- ============================================================
-- Exclusivamente para patitas_concurrencia.
-- Requiere AUT-09A, F4G1, F4G2 y F4G3.
-- No modifica permisos permanentes.
-- No realiza solicitudes a Cloudinary.
-- ============================================================

\echo ''
\echo '============================================'
\echo 'AUT-09F4G5: PRIVACIDAD DEL URL'
\echo '============================================'

-- ============================================================
-- 01. Verificar entorno y dependencias
-- ============================================================

DO $entorno$
BEGIN

    IF current_database() <> 'patitas_concurrencia'
       OR current_user <> 'postgres'
    THEN

        RAISE EXCEPTION
            'Entorno de pruebas incorrecto.';

    END IF;

    IF to_regclass(
        'pg_temp.aut09f4g_avistamientos'
    ) IS NULL

    OR to_regclass(
        'pg_temp.aut09f4g2_perfiles'
    ) IS NULL

    OR to_regclass(
        'pg_temp.aut09f4g3_resultados'
    ) IS NULL

    THEN

        RAISE EXCEPTION
            'No existen las dependencias de F4G5.';

    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4g_avistamientos
    ) <> 14

    OR (
        SELECT count(*)
        FROM pg_temp.aut09f4g2_perfiles
    ) <> 8

    OR (
        SELECT count(*)
        FROM pg_temp.aut09f4g3_resultados
    ) <> 224

    OR EXISTS (
        SELECT 1
        FROM pg_temp.aut09f4g3_resultados
        WHERE clasificacion = 'FALLIDA'
    )

    THEN

        RAISE EXCEPTION
            'La preparacion anterior no es correcta.';

    END IF;

    IF EXISTS (

        SELECT 1

        FROM pg_temp.aut09f4g_avistamientos m

        LEFT JOIN public.fotografias f
            ON f.id_fotografia = m.id_fotografia

        WHERE f.id_fotografia IS NULL

           OR f.url_fotografia
                IS DISTINCT FROM m.url_esperada

           OR f.subida_por
                IS DISTINCT FROM m.id_reportante

           OR f.url_fotografia IS NULL

           OR position(
                m.id_reportante::text
                IN f.url_fotografia
           ) = 0

    ) THEN

        RAISE EXCEPTION
            'Los identificadores ficticios no coinciden.';

    END IF;

END;
$entorno$;

-- ============================================================
-- 02. Respaldar estado inicial
-- ============================================================
-- ============================================================
-- 01B. Verificar dependencia de AUT-09F4G4
-- ============================================================

DO $dependencia_f4g4$
BEGIN

    IF to_regclass(
        'pg_temp.aut09f4g4_resultados'
    ) IS NULL THEN

        RAISE EXCEPTION
            'AUT-09F4G4 no ha sido ejecutado.';

    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4g4_resultados
    ) <> 112

    OR EXISTS (
        SELECT 1
        FROM pg_temp.aut09f4g4_resultados
        WHERE clasificacion = 'FALLIDA'
    )

    THEN

        RAISE EXCEPTION
            'AUT-09F4G4 presenta resultados incorrectos.';

    END IF;

    RAISE NOTICE
        'Dependencia AUT-09F4G4 verificada correctamente.';

END;
$dependencia_f4g4$;

CREATE TEMP TABLE aut09f4g5_respaldo (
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

        INSERT INTO pg_temp.aut09f4g5_respaldo
        VALUES (
            v_tabla,
            v_cantidad,
            v_contenido
        );

    END LOOP;

END;
$respaldo$;

-- ============================================================
-- 03. Preparar resultados
-- ============================================================

CREATE TEMP TABLE aut09f4g5_resultados (

    codigo text PRIMARY KEY,

    perfil text NOT NULL,

    avistamiento text NOT NULL,

    ficha text NOT NULL,

    eliminado boolean NOT NULL,

    fila_visible boolean,

    url_visible boolean,

    contiene_uuid_reportante boolean,

    identidad_propia boolean,

    identidad_ajena boolean,

    codigo_hallazgo text,

    clasificacion text NOT NULL,

    estado_sql text,

    detalle text

) ON COMMIT DROP;

-- ============================================================
-- 04. Ejecutar comprobaciones
-- ============================================================

DO $pruebas$
DECLARE

    v_perfil record;
    v_avistamiento record;

    v_rol_original smallint;
    v_activo_original boolean;

    v_cantidad bigint;

    v_url text;

    v_fila_visible boolean;
    v_url_visible boolean;

    v_contiene_uuid boolean;

    v_identidad_propia boolean;
    v_identidad_ajena boolean;

    v_clasificacion text;
    v_estado_sql text;
    v_detalle text;
    v_hallazgo text;

    v_contador integer := 0;
    v_codigo text;

BEGIN

    FOR v_perfil IN

        SELECT *
        FROM pg_temp.aut09f4g2_perfiles
        ORDER BY codigo

    LOOP

        RESET ROLE;

        IF v_perfil.id_usuario IS NOT NULL THEN

            SELECT
                id_rol,
                activo

            INTO STRICT
                v_rol_original,
                v_activo_original

            FROM public.perfiles_usuario

            WHERE id_usuario =
                v_perfil.id_usuario;

            UPDATE public.perfiles_usuario

            SET
                id_rol =
                    v_perfil.rol_seleccionado,

                activo =
                    v_perfil.activo

            WHERE id_usuario =
                v_perfil.id_usuario;

        END IF;

        FOR v_avistamiento IN

            SELECT *
            FROM pg_temp.aut09f4g_avistamientos
            ORDER BY codigo

        LOOP

            v_contador := v_contador + 1;

            v_codigo :=
                'URL-AV-'
                || lpad(
                    v_contador::text,
                    3,
                    '0'
                );

            v_cantidad := 0;

            v_url := NULL;

            v_fila_visible := NULL;
            v_url_visible := NULL;

            v_contiene_uuid := NULL;

            v_identidad_propia := NULL;
            v_identidad_ajena := NULL;

            v_clasificacion := NULL;
            v_estado_sql := NULL;
            v_detalle := NULL;
            v_hallazgo := NULL;

            BEGIN

                -- Configurar identidad JWT.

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

                -- Utilizar el rol PostgreSQL real.

                IF v_perfil.rol_bd = 'anon' THEN

                    SET LOCAL ROLE anon;

                ELSE

                    SET LOCAL ROLE authenticated;

                END IF;

                IF current_user::text
                    IS DISTINCT FROM v_perfil.rol_bd

                OR auth.uid()
                    IS DISTINCT FROM v_perfil.id_usuario

                THEN

                    RAISE EXCEPTION
                        'Contexto de autenticacion incorrecto.';

                END IF;

                IF NOT row_security_active(
                    'public.fotografias'::regclass
                ) THEN

                    RAISE EXCEPTION
                        'RLS fotografica no esta activa.';

                END IF;

                -- Consulta directa de la columna interna.

                BEGIN

                    SELECT

                        count(*),

                        (
                            array_agg(
                                f.url_fotografia
                            )
                        )[1]

                    INTO
                        v_cantidad,
                        v_url

                    FROM public.fotografias f

                    WHERE f.id_fotografia =
                        v_avistamiento.id_fotografia;

                    v_fila_visible :=
                        v_cantidad > 0;

                    v_url_visible :=
                        v_url IS NOT NULL;

                    v_contiene_uuid :=

                        v_url IS NOT NULL

                        AND position(

                            v_avistamiento.id_reportante::text

                            IN v_url

                        ) > 0;

                    v_identidad_propia :=

                        v_contiene_uuid

                        AND coalesce(

                            v_perfil.id_usuario =
                                v_avistamiento.id_reportante,

                            false

                        );

                    v_identidad_ajena :=

                        v_contiene_uuid

                        AND NOT v_identidad_propia;

                    IF v_cantidad > 1 THEN

    v_clasificacion := 'FALLIDA';

    v_detalle :=
        'Se obtuvo mas de una fotografia.';

ELSIF v_url IS NOT NULL

    AND v_url IS DISTINCT FROM
        v_avistamiento.url_esperada

THEN

    v_clasificacion := 'FALLIDA';

    v_detalle :=
        'URL diferente a la esperada.';

ELSIF v_fila_visible

    AND v_avistamiento.eliminado_esperado

THEN

    v_clasificacion := 'HALLAZGO';

    v_hallazgo := 'H-URL-AV-04';

    v_detalle :=
        'Fotografia de ficha eliminada accesible.';

ELSIF NOT v_url_visible THEN

    v_clasificacion := 'APROBADA';

    v_detalle :=
        'URL protegida.';

ELSIF NOT (

    v_perfil.rol_bd = 'authenticated'

    AND v_perfil.activo IS TRUE

    AND v_perfil.es_staff IS TRUE

) THEN

    v_clasificacion := 'HALLAZGO';

    v_hallazgo := 'H-URL-AV-05';

    v_detalle :=
        'URL accesible directamente por perfil no autorizado.';

ELSIF v_identidad_ajena THEN

    v_clasificacion := 'HALLAZGO';

    v_hallazgo := 'H-URL-AV-01';

    v_detalle :=
        'URL contiene UUID ajeno.';

ELSIF v_identidad_propia THEN

    v_clasificacion := 'HALLAZGO';

    v_hallazgo := 'H-URL-AV-02';

    v_detalle :=
        'URL contiene UUID propio.';

ELSE

    v_clasificacion := 'APROBADA';

    v_hallazgo := NULL;

    v_detalle :=
        'URL autorizada sin UUID del reportante.';

END IF;

EXCEPTION

    WHEN insufficient_privilege THEN

        GET STACKED DIAGNOSTICS

            v_estado_sql =
                RETURNED_SQLSTATE,

            v_detalle =
                MESSAGE_TEXT;

        v_clasificacion := 'APROBADA';

        v_url_visible := false;

        v_contiene_uuid := false;

        v_identidad_propia := false;
        v_identidad_ajena := false;

        v_detalle :=
            'URL protegida por permisos.';

END;

RESET ROLE;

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

            -- Registrar sin almacenar el URL completo.

            INSERT INTO pg_temp.aut09f4g5_resultados

            VALUES (

                v_codigo,

                v_perfil.codigo,

                v_avistamiento.codigo,

                v_avistamiento.codigo_ficha,

                v_avistamiento.eliminado_esperado,

                v_fila_visible,

                v_url_visible,

                v_contiene_uuid,

                v_identidad_propia,

                v_identidad_ajena,

                v_hallazgo,

                v_clasificacion,

                v_estado_sql,

                v_detalle

            );

            RAISE NOTICE

                '% | % | % | URL: % | UUID: % | %',

                v_codigo,

                v_perfil.codigo,

                v_avistamiento.codigo,

                v_url_visible,

                v_contiene_uuid,

                v_clasificacion;

        END LOOP;

        -- Restaurar perfil original.

        RESET ROLE;

        IF v_perfil.id_usuario IS NOT NULL THEN

            UPDATE public.perfiles_usuario

            SET
                id_rol = v_rol_original,
                activo = v_activo_original

            WHERE id_usuario =
                v_perfil.id_usuario;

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
-- 05. Resumen por perfil
-- ============================================================

SELECT

    perfil,

    count(*) AS ejecutadas,

    count(*) FILTER (
        WHERE url_visible IS TRUE
    ) AS url_visibles,

    count(*) FILTER (
        WHERE identidad_propia IS TRUE
    ) AS uuid_propios,

    count(*) FILTER (
        WHERE identidad_ajena IS TRUE
    ) AS uuid_ajenos,

    count(*) FILTER (
        WHERE clasificacion = 'APROBADA'
    ) AS aprobadas,

    count(*) FILTER (
        WHERE clasificacion = 'HALLAZGO'
    ) AS hallazgos,

    count(*) FILTER (
        WHERE clasificacion = 'FALLIDA'
    ) AS fallidas

FROM pg_temp.aut09f4g5_resultados

GROUP BY perfil

ORDER BY perfil;

-- ============================================================
-- 06. Resumen por ficha
-- ============================================================

SELECT

    ficha,

    count(*) AS ejecutadas,

    count(*) FILTER (
        WHERE url_visible IS TRUE
    ) AS url_visibles,

    count(*) FILTER (
        WHERE contiene_uuid_reportante IS TRUE
    ) AS uuid_visibles,

    count(*) FILTER (
        WHERE clasificacion = 'APROBADA'
    ) AS aprobadas,

    count(*) FILTER (
        WHERE clasificacion = 'HALLAZGO'
    ) AS hallazgos,

    count(*) FILTER (
        WHERE clasificacion = 'FALLIDA'
    ) AS fallidas

FROM pg_temp.aut09f4g5_resultados

GROUP BY ficha

ORDER BY ficha;

-- ============================================================
-- 07. Mostrar hallazgos
-- ============================================================

SELECT

    codigo,

    perfil,

    avistamiento,

    url_visible,

    identidad_propia,

    identidad_ajena,

    codigo_hallazgo,

    clasificacion,

    estado_sql,

    detalle

FROM pg_temp.aut09f4g5_resultados

WHERE clasificacion <> 'APROBADA'

ORDER BY codigo;

-- ============================================================
-- 08. Agrupar tipos de hallazgos
-- ============================================================

SELECT

    codigo_hallazgo,

    count(*) AS casos

FROM pg_temp.aut09f4g5_resultados

WHERE clasificacion = 'HALLAZGO'

GROUP BY codigo_hallazgo

ORDER BY codigo_hallazgo;

-- ============================================================
-- 09. Verificar integridad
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
        FROM pg_temp.aut09f4g5_respaldo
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

            'INTEGRIDAD URL-AV | % | % registros | CORRECTA',

            v_respaldo.tabla,

            v_cantidad_actual;

    END LOOP;

END;
$integridad$;

-- ============================================================
-- 10. Resultados finales
-- ============================================================

DO $resultados$
DECLARE

    v_total integer;
    v_aprobadas integer;
    v_hallazgos integer;
    v_fallidas integer;

    v_url integer;
    v_uuid_propios integer;
    v_uuid_ajenos integer;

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
            WHERE url_visible IS TRUE
        ),

        count(*) FILTER (
            WHERE identidad_propia IS TRUE
        ),

        count(*) FILTER (
            WHERE identidad_ajena IS TRUE
        )

    INTO

        v_total,

        v_aprobadas,

        v_hallazgos,

        v_fallidas,

        v_url,

        v_uuid_propios,

        v_uuid_ajenos

    FROM pg_temp.aut09f4g5_resultados;

    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'AUT-09F4G5: RESULTADOS';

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
        'URL visibles: %',
        v_url;

    RAISE NOTICE
        'UUID propios visibles: %',
        v_uuid_propios;

    RAISE NOTICE
        'UUID ajenos visibles: %',
        v_uuid_ajenos;

    RAISE NOTICE
        '============================================';

    IF v_total <> 112

       OR v_total <>
          v_aprobadas + v_hallazgos + v_fallidas

       OR v_fallidas <> 0

    THEN

        RAISE EXCEPTION
            'AUT-09F4G5: Ejecucion incorrecta.';

    END IF;

    RAISE NOTICE
        'AUT-09F4G5: EJECUCION COMPLETADA';

END;
$resultados$;

-- ============================================================
-- 11. Limpiar contexto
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