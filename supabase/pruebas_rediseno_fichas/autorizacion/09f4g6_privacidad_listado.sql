-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4G6
-- Privacidad del listado de avistamientos mediante RPC
-- ============================================================

\echo ============================================
\echo AUT-09F4G6: INICIO
\echo ============================================

-- ============================================================
-- 01. Validar entorno y dependencias
-- ============================================================

DO $entorno$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'Base de datos no autorizada para AUT-09F4G6.';
    END IF;

    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION
            'La preparacion requiere el usuario postgres.';
    END IF;

    IF to_regclass(
        'pg_temp.aut09f4g1_resultados'
    ) IS NULL

    OR to_regclass(
        'pg_temp.aut09f4g2_perfiles'
    ) IS NULL

    OR to_regclass(
        'pg_temp.aut09f4g_avistamientos'
    ) IS NULL

    OR to_regclass(
        'pg_temp.aut09f4g5_resultados'
    ) IS NULL

    THEN

        RAISE EXCEPTION
            'Dependencias de AUT-09F4G6 incompletas.';

    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4g2_perfiles
    ) <> 8 THEN

        RAISE EXCEPTION
            'Se esperaban ocho perfiles.';

    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4g_avistamientos
    ) <> 14 THEN

        RAISE EXCEPTION
            'Se esperaban catorce avistamientos.';

    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4g5_resultados
    ) <> 112

    OR EXISTS (
        SELECT 1
        FROM pg_temp.aut09f4g5_resultados
        WHERE clasificacion = 'FALLIDA'
    )

    THEN

        RAISE EXCEPTION
            'AUT-09F4G5 no presenta resultados validos.';

    END IF;

    RAISE NOTICE
        'Entorno y dependencias verificados.';

END;
$entorno$;

-- ============================================================
-- 02. Respaldar contenido de las tablas
-- ============================================================

CREATE TEMP TABLE aut09f4g6_respaldo (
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
        'animales',
        'avistamientos',
        'fotografias',
        'coincidencias_fotograficas',
        'incidencias',
        'notificaciones',
        'perfiles_usuario',
        'usuario_roles'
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

        INSERT INTO pg_temp.aut09f4g6_respaldo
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

CREATE TEMP TABLE aut09f4g6_resultados (

    codigo text PRIMARY KEY,

    perfil text NOT NULL,

    avistamiento text NOT NULL,

    ficha text NOT NULL,

    grupo text NOT NULL,

    esperado boolean,

    obtenido boolean,

    clasificacion text NOT NULL

        CHECK (
            clasificacion IN (
                'APROBADA',
                'HALLAZGO',
                'FALLIDA'
            )
        ),

    codigo_hallazgo text,

    estado_sql text,

    detalle text

) ON COMMIT DROP;

-- ============================================================
-- 04. Ejecutar pruebas con roles reales
-- ============================================================

DO $pruebas$

DECLARE

    v_perfil record;

    v_avistamiento record;

    v_rol_original smallint;

    v_activo_original boolean;

    v_propietario uuid;

    v_respuesta jsonb;

    v_elemento jsonb;

    v_cantidad integer;

    v_visible_esperado boolean;

    v_visible boolean;

    v_identidad_esperada uuid;

    v_identidad_obtenida text;

    v_url text;

    v_uuid_en_url boolean;

    v_public_id_expuesto boolean;

    v_estado_sql text;

    v_error text;

    v_clasificacion text;

    v_hallazgo text;

    v_detalle text;

    v_numero integer := 0;

BEGIN

    FOR v_perfil IN

        SELECT *
        FROM pg_temp.aut09f4g2_perfiles
        ORDER BY codigo

    LOOP

        -- Guardar y configurar el perfil ficticio.

        IF v_perfil.id_usuario IS NOT NULL THEN

            SELECT id_rol, activo

            INTO
                v_rol_original,
                v_activo_original

            FROM public.perfiles_usuario

            WHERE id_usuario =
                v_perfil.id_usuario;

            IF NOT FOUND THEN

                RAISE EXCEPTION
                    'Perfil ficticio inexistente: %',
                    v_perfil.codigo;

            END IF;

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

            -- --------------------------------------------
            -- Reiniciar variables
            -- --------------------------------------------

            v_respuesta := NULL;
            v_elemento := NULL;
            v_cantidad := 0;

            v_visible := false;

            v_identidad_obtenida := NULL;
            v_identidad_esperada := NULL;

            v_url := NULL;

            v_uuid_en_url := false;
            v_public_id_expuesto := false;

            v_estado_sql := NULL;
            v_error := NULL;

            -- Obtener propietario de la ficha
            -- desde los datos de referencia.

            SELECT registrado_por

            INTO STRICT v_propietario

            FROM public.animales

            WHERE id_animal =
                v_avistamiento.id_animal;

            -- --------------------------------------------
            -- Comportamiento objetivo
            -- --------------------------------------------

            v_visible_esperado := coalesce(

                v_perfil.rol_bd = 'authenticated'

                AND v_perfil.activo

                AND NOT
                    v_avistamiento.eliminado_esperado

                AND (

                    v_perfil.es_staff

                    OR v_perfil.id_usuario =
                        v_propietario

                    OR (

                        v_avistamiento.activo_esperado

                        AND
                            v_avistamiento.revision_esperada
                            = 'aprobada'

                    )

                ),

                false

            );

            -- --------------------------------------------
            -- Configurar JWT ficticio
            -- --------------------------------------------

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

                jsonb_build_object(

                    'sub',
                    v_perfil.id_usuario,

                    'role',
                    v_perfil.rol_bd

                )::text,

                true

            );

            -- --------------------------------------------
            -- Ejecutar RPC con el rol real
            -- --------------------------------------------

            BEGIN

                EXECUTE format(
                    'SET LOCAL ROLE %I',
                    v_perfil.rol_bd
                );

                IF current_user <>
                    v_perfil.rol_bd

                THEN

                    RAISE EXCEPTION
                        'Rol de base de datos incorrecto.';

                END IF;

                IF auth.uid() IS DISTINCT FROM
                    v_perfil.id_usuario

                THEN

                    RAISE EXCEPTION
                        'Identidad JWT incorrecta.';

                END IF;

                BEGIN

                    v_respuesta :=

                        public.listar_avistamientos_recientes(

                            v_avistamiento.id_animal,

                            100

                        );

                EXCEPTION

                    WHEN OTHERS THEN

                        GET STACKED DIAGNOSTICS

                            v_estado_sql =
                                RETURNED_SQLSTATE,

                            v_error =
                                MESSAGE_TEXT;

                END;

                RESET ROLE;

            EXCEPTION

                WHEN OTHERS THEN

                    GET STACKED DIAGNOSTICS

                        v_estado_sql =
                            RETURNED_SQLSTATE,

                        v_error =
                            MESSAGE_TEXT;

                    RESET ROLE;

            END;

            -- --------------------------------------------
            -- Analizar respuesta JSON
            -- --------------------------------------------

            IF v_estado_sql IS NULL THEN

                IF jsonb_typeof(v_respuesta)
                    IS DISTINCT FROM 'array'

                THEN

                    v_estado_sql := 'P9001';

                    v_error :=
                        'La RPC no devolvio un arreglo JSON.';

                ELSE

                    SELECT

                        count(*),

                        (array_agg(e.elemento))[1]

                    INTO

                        v_cantidad,

                        v_elemento

                    FROM jsonb_array_elements(
                        v_respuesta
                    ) AS e(elemento)

                    WHERE e.elemento
                        ->> 'id_avistamiento'

                        = v_avistamiento
                            .id_avistamiento::text;

                    v_visible := v_cantidad > 0;

                    IF v_cantidad > 1 THEN

                        v_estado_sql := 'P9002';

                        v_error :=
                            'Avistamiento duplicado en el listado.';

                    END IF;

                END IF;

            END IF;

            IF v_visible THEN

                v_identidad_obtenida :=

                    v_elemento ->> 'id_usuario';

                v_url :=

                    v_elemento ->> 'url_fotografia';

                v_uuid_en_url := coalesce(

                    position(

                        lower(
                            v_avistamiento
                                .id_reportante::text
                        )

                        IN lower(v_url)

                    ) > 0,

                    false

                );

                v_public_id_expuesto :=

                    coalesce(

                        v_elemento
                            ->> 'public_id_cloudinary',

                        v_elemento
                            ->> 'public_id'

                    ) IS NOT NULL;

                IF v_perfil.id_usuario =
                    v_avistamiento.id_reportante

                THEN

                    v_identidad_esperada :=

                        v_avistamiento.id_reportante;

                END IF;

            END IF;

            -- ============================================
            -- GRUPO 1: Visibilidad
            -- ============================================

            v_numero := v_numero + 1;

            v_hallazgo := NULL;

            IF v_estado_sql IS NOT NULL THEN

                IF v_estado_sql = '42501'

                    AND NOT v_visible_esperado

                THEN

                    v_clasificacion := 'APROBADA';

                    v_detalle :=
                        'Acceso denegado correctamente.';

                ELSE

                    v_clasificacion := 'FALLIDA';

                    v_detalle := v_error;

                END IF;

            ELSIF v_visible IS DISTINCT FROM
                v_visible_esperado

            THEN

                v_hallazgo := 'H-LIST-AV-01';

                v_clasificacion := 'HALLAZGO';

                v_detalle :=
                    'Visibilidad diferente al comportamiento objetivo.';

            ELSE

                v_clasificacion := 'APROBADA';

                v_detalle :=
                    'Visibilidad correcta.';

            END IF;

            INSERT INTO pg_temp.aut09f4g6_resultados

            VALUES (

                'LIST-' ||
                    lpad(v_numero::text, 3, '0'),

                v_perfil.codigo,

                v_avistamiento.codigo,

                v_avistamiento.codigo_ficha,

                'LIST-VIS',

                v_visible_esperado,

                v_visible,

                v_clasificacion,

                v_hallazgo,

                v_estado_sql,

                v_detalle

            );

            -- ============================================
            -- GRUPO 2: Identidad del reportante
            -- ============================================

            v_numero := v_numero + 1;

            v_hallazgo := NULL;

            IF v_estado_sql IS NOT NULL

                AND NOT (

                    v_estado_sql = '42501'

                    AND NOT v_visible_esperado

                )

            THEN

                v_clasificacion := 'FALLIDA';

                v_detalle := v_error;

            ELSIF NOT v_visible THEN

                v_clasificacion := 'APROBADA';

                v_detalle :=
                    'Identidad no entregada.';

            ELSIF v_identidad_obtenida

                IS DISTINCT FROM

                v_identidad_esperada::text

            THEN

                v_clasificacion := 'HALLAZGO';

                v_hallazgo := 'H-LIST-AV-02';

                v_detalle :=
                    'Identidad diferente a la autorizada.';

            ELSE

                v_clasificacion := 'APROBADA';

                v_detalle :=
                    'Identidad correctamente protegida.';

            END IF;

            INSERT INTO pg_temp.aut09f4g6_resultados

            VALUES (

                'LIST-' ||
                    lpad(v_numero::text, 3, '0'),

                v_perfil.codigo,

                v_avistamiento.codigo,

                v_avistamiento.codigo_ficha,

                'LIST-ID',

                v_identidad_esperada IS NOT NULL,

                v_identidad_obtenida IS NOT NULL,

                v_clasificacion,

                v_hallazgo,

                v_estado_sql,

                v_detalle

            );

            -- ============================================
            -- GRUPO 3: Privacidad de URL
            -- ============================================

            v_numero := v_numero + 1;

            v_hallazgo := NULL;

            IF v_estado_sql IS NOT NULL

                AND NOT (

                    v_estado_sql = '42501'

                    AND NOT v_visible_esperado

                )

            THEN

                v_clasificacion := 'FALLIDA';

                v_detalle := v_error;

            ELSIF v_url IS NOT NULL

                AND v_url IS DISTINCT FROM
                    v_avistamiento.url_esperada

            THEN

                v_clasificacion := 'FALLIDA';

                v_detalle :=
                    'URL diferente a la fotografia ficticia.';

            ELSIF v_url IS NOT NULL

                AND NOT v_visible_esperado

            THEN

                v_clasificacion := 'HALLAZGO';

                v_hallazgo := 'H-LIST-AV-03';

                v_detalle :=
                    'URL entregada sin autorizacion.';

            ELSIF v_uuid_en_url THEN

                v_clasificacion := 'HALLAZGO';

                IF v_perfil.id_usuario =
                    v_avistamiento.id_reportante

                THEN

                    v_hallazgo := 'H-LIST-AV-04';

                    v_detalle :=
                        'URL contiene UUID propio.';

                ELSE

                    v_hallazgo := 'H-LIST-AV-05';

                    v_detalle :=
                        'URL contiene UUID ajeno.';

                END IF;

            ELSE

                v_clasificacion := 'APROBADA';

                v_detalle :=
                    'URL protegida o sin UUID del reportante.';

            END IF;

            INSERT INTO pg_temp.aut09f4g6_resultados

            VALUES (

                'LIST-' ||
                    lpad(v_numero::text, 3, '0'),

                v_perfil.codigo,

                v_avistamiento.codigo,

                v_avistamiento.codigo_ficha,

                'LIST-URL',

                false,

                v_uuid_en_url,

                v_clasificacion,

                v_hallazgo,

                v_estado_sql,

                v_detalle

            );

            -- ============================================
            -- GRUPO 4: Public ID interno
            -- ============================================

            v_numero := v_numero + 1;

            v_hallazgo := NULL;

            IF v_estado_sql IS NOT NULL

                AND NOT (

                    v_estado_sql = '42501'

                    AND NOT v_visible_esperado

                )

            THEN

                v_clasificacion := 'FALLIDA';

                v_detalle := v_error;

            ELSIF v_public_id_expuesto THEN

                v_clasificacion := 'HALLAZGO';

                v_hallazgo := 'H-LIST-AV-06';

                v_detalle :=
                    'Public ID interno entregado por RPC.';

            ELSE

                v_clasificacion := 'APROBADA';

                v_detalle :=
                    'Public ID interno protegido.';

            END IF;

            INSERT INTO pg_temp.aut09f4g6_resultados

            VALUES (

                'LIST-' ||
                    lpad(v_numero::text, 3, '0'),

                v_perfil.codigo,

                v_avistamiento.codigo,

                v_avistamiento.codigo_ficha,

                'LIST-PID',

                false,

                v_public_id_expuesto,

                v_clasificacion,

                v_hallazgo,

                v_estado_sql,

                v_detalle

            );

        END LOOP;

        -- --------------------------------------------
        -- Restaurar perfil ficticio
        -- --------------------------------------------

        RESET ROLE;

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

        IF v_perfil.id_usuario IS NOT NULL THEN

            UPDATE public.perfiles_usuario

            SET

                id_rol = v_rol_original,

                activo = v_activo_original

            WHERE id_usuario =
                v_perfil.id_usuario;

        END IF;

    END LOOP;

END;
$pruebas$;

-- ============================================================
-- 05. Resultados por grupo
-- ============================================================

SELECT

    grupo,

    count(*) AS ejecutadas,

    count(*) FILTER (
        WHERE clasificacion = 'APROBADA'
    ) AS aprobadas,

    count(*) FILTER (
        WHERE clasificacion = 'HALLAZGO'
    ) AS hallazgos,

    count(*) FILTER (
        WHERE clasificacion = 'FALLIDA'
    ) AS fallidas

FROM pg_temp.aut09f4g6_resultados

GROUP BY grupo

ORDER BY grupo;

-- ============================================================
-- 06. Resultados por perfil
-- ============================================================

SELECT

    perfil,

    count(*) AS ejecutadas,

    count(*) FILTER (
        WHERE clasificacion = 'APROBADA'
    ) AS aprobadas,

    count(*) FILTER (
        WHERE clasificacion = 'HALLAZGO'
    ) AS hallazgos,

    count(*) FILTER (
        WHERE clasificacion = 'FALLIDA'
    ) AS fallidas

FROM pg_temp.aut09f4g6_resultados

GROUP BY perfil

ORDER BY perfil;

-- ============================================================
-- 07. Resultados por estado de ficha
-- ============================================================

SELECT

    ficha,

    grupo,

    count(*) AS ejecutadas,

    count(*) FILTER (
        WHERE clasificacion = 'APROBADA'
    ) AS aprobadas,

    count(*) FILTER (
        WHERE clasificacion = 'HALLAZGO'
    ) AS hallazgos,

    count(*) FILTER (
        WHERE clasificacion = 'FALLIDA'
    ) AS fallidas

FROM pg_temp.aut09f4g6_resultados

GROUP BY ficha, grupo

ORDER BY ficha, grupo;

-- ============================================================
-- 08. Detalle de hallazgos y fallos
-- ============================================================

SELECT

    codigo,

    perfil,

    avistamiento,

    grupo,

    esperado,

    obtenido,

    codigo_hallazgo,

    clasificacion,

    estado_sql,

    detalle

FROM pg_temp.aut09f4g6_resultados

WHERE clasificacion <> 'APROBADA'

ORDER BY codigo;

SELECT

    codigo_hallazgo,

    count(*) AS casos

FROM pg_temp.aut09f4g6_resultados

WHERE codigo_hallazgo IS NOT NULL

GROUP BY codigo_hallazgo

ORDER BY codigo_hallazgo;

-- ============================================================
-- 09. Verificar integridad
-- ============================================================

DO $integridad$

DECLARE

    v_respaldo record;

    v_cantidad bigint;

    v_contenido jsonb;

BEGIN

    FOR v_respaldo IN

        SELECT *
        FROM pg_temp.aut09f4g6_respaldo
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

            v_cantidad,

            v_contenido;

        IF v_cantidad IS DISTINCT FROM
            v_respaldo.cantidad

        OR v_contenido IS DISTINCT FROM
            v_respaldo.contenido

        THEN

            RAISE EXCEPTION

                'Integridad alterada en tabla %',

                v_respaldo.tabla;

        END IF;

        RAISE NOTICE

            'INTEGRIDAD LIST-AV | % | % registros | CORRECTA',

            v_respaldo.tabla,

            v_cantidad;

    END LOOP;

END;
$integridad$;

-- ============================================================
-- 10. Resumen y validacion final
-- ============================================================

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
            WHERE clasificacion = 'APROBADA'
        ),

        count(*) FILTER (
            WHERE clasificacion = 'HALLAZGO'
        ),

        count(*) FILTER (
            WHERE clasificacion = 'FALLIDA'
        )

    INTO

        v_total,

        v_aprobadas,

        v_hallazgos,

        v_fallidas

    FROM pg_temp.aut09f4g6_resultados;

    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'AUT-09F4G6: RESULTADOS';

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

    IF v_total <> 448 THEN

        RAISE EXCEPTION

            'Cantidad incorrecta: % de 448',

            v_total;

    END IF;

    IF (

        SELECT count(*)

        FROM (

            SELECT grupo

            FROM pg_temp.aut09f4g6_resultados

            GROUP BY grupo

            HAVING count(*) = 112

        ) grupos

    ) <> 4 THEN

        RAISE EXCEPTION
            'Distribucion incorrecta de comprobaciones.';

    END IF;

    IF v_fallidas <> 0 THEN

        RAISE EXCEPTION

            'AUT-09F4G6 presenta % fallos inesperados.',

            v_fallidas;

    END IF;

    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'AUT-09F4G6: EJECUCION COMPLETADA';

END;
$resumen$;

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

-- El ROLLBACK pertenece al ejecutor principal.
-- No agregar COMMIT ni ROLLBACK en este archivo.