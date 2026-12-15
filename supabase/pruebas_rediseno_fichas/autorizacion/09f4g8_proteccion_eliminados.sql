-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4G8
-- Proteccion de avistamientos de fichas eliminadas
-- ============================================================
-- ELIM-RLS: Acceso directo a avistamientos.
-- ELIM-FOTO: Acceso directo a fotografias.
-- ELIM-LIST: Listado RPC filtrado por animal.
-- ELIM-DET: Detalle individual RPC.
-- ELIM-GLOBAL: Listado RPC global.
--
-- 8 perfiles x 2 avistamientos x 5 grupos = 80 pruebas.
--
-- Ejecutar mediante 09f4g_ejecutor.sql.
-- No ejecutar directamente en produccion.
-- ============================================================

\echo ============================================
\echo AUT-09F4G8: INICIO
\echo ============================================

-- ============================================================
-- 01. Validar entorno y dependencias
-- ============================================================

DO $entorno$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'Base de datos no autorizada para AUT-09F4G8.';
    END IF;

    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION
            'La preparacion requiere postgres.';
    END IF;

    IF to_regclass(
        'pg_temp.aut09f4g2_perfiles'
    ) IS NULL

    OR to_regclass(
        'pg_temp.aut09f4g_avistamientos'
    ) IS NULL

    OR to_regclass(
        'pg_temp.aut09f4g7_resultados'
    ) IS NULL

    THEN
        RAISE EXCEPTION
            'Dependencias de AUT-09F4G8 incompletas.';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4g7_resultados
    ) <> 448

    OR EXISTS (
        SELECT 1
        FROM pg_temp.aut09f4g7_resultados
        WHERE clasificacion = 'FALLIDA'
    )

    THEN
        RAISE EXCEPTION
            'AUT-09F4G7 no presenta resultados validos.';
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
        WHERE eliminado_esperado IS TRUE
    ) <> 2 THEN
        RAISE EXCEPTION
            'Se esperaban dos avistamientos eliminados.';
    END IF;

    IF to_regprocedure(
        'public.listar_avistamientos_recientes(uuid,integer)'
    ) IS NULL

    OR to_regprocedure(
        'public.obtener_avistamiento(uuid)'
    ) IS NULL

    THEN
        RAISE EXCEPTION
            'No existen las funciones RPC requeridas.';
    END IF;

    RAISE NOTICE
        'Entorno y dependencias verificados.';

    RAISE NOTICE
        'Dependencia AUT-09F4G7: 448 comprobaciones verificadas.';

END;
$entorno$;

-- ============================================================
-- 02. Preparar avistamientos eliminados
-- ============================================================

CREATE TEMP TABLE aut09f4g8_eliminados
ON COMMIT DROP
AS

SELECT
    m.*
FROM pg_temp.aut09f4g_avistamientos m
WHERE m.eliminado_esperado IS TRUE;

DO $preparacion$
BEGIN

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4g8_eliminados
    ) <> 2 THEN
        RAISE EXCEPTION
            'Cantidad incorrecta de avistamientos historicos.';
    END IF;

    IF (
        SELECT count(DISTINCT id_animal)
        FROM pg_temp.aut09f4g8_eliminados
    ) <> 1 THEN
        RAISE EXCEPTION
            'Los avistamientos deben pertenecer a una ficha.';
    END IF;

    IF EXISTS (

        SELECT 1

        FROM pg_temp.aut09f4g8_eliminados m

        LEFT JOIN public.animales a
            ON a.id_animal = m.id_animal

        LEFT JOIN public.avistamientos v
            ON v.id_avistamiento = m.id_avistamiento

        LEFT JOIN public.fotografias f
            ON f.id_fotografia = m.id_fotografia

        WHERE a.id_animal IS NULL

           OR a.eliminado IS DISTINCT FROM TRUE

           OR a.activo IS DISTINCT FROM FALSE

           OR v.id_avistamiento IS NULL

           OR v.id_animal IS DISTINCT FROM m.id_animal

           OR v.id_usuario IS DISTINCT FROM m.id_reportante

           OR f.id_fotografia IS NULL

           OR f.id_avistamiento IS DISTINCT FROM
                m.id_avistamiento

           OR f.subida_por IS DISTINCT FROM
                m.id_reportante

    ) THEN
        RAISE EXCEPTION
            'Los datos historicos eliminados no son validos.';
    END IF;

    -- Evitar falsos positivos por el limite del listado global.

    IF (
        SELECT count(*)
        FROM public.avistamientos
    ) > 100 THEN
        RAISE EXCEPTION
            'El limite global no cubre todos los avistamientos.';
    END IF;

    RAISE NOTICE
        'Ficha eliminada y datos historicos verificados.';

    RAISE NOTICE
        'Dos avistamientos y dos fotografias conservados.';

END;
$preparacion$;

-- ============================================================
-- 03. Respaldar tablas
-- ============================================================

CREATE TEMP TABLE aut09f4g8_respaldo (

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

        INSERT INTO pg_temp.aut09f4g8_respaldo

        VALUES (
            v_tabla,
            v_cantidad,
            v_contenido
        );

    END LOOP;

    RAISE NOTICE
        'Respaldo de ocho tablas preparado.';

END;
$respaldo$;

-- ============================================================
-- 04. Tabla de resultados
-- ============================================================

CREATE TEMP TABLE aut09f4g8_resultados (

    codigo text PRIMARY KEY,

    perfil text NOT NULL,

    avistamiento text NOT NULL,

    grupo text NOT NULL CHECK (

        grupo IN (

            'ELIM-RLS',
            'ELIM-FOTO',
            'ELIM-LIST',
            'ELIM-DET',
            'ELIM-GLOBAL'

        )

    ),

    esperado boolean NOT NULL DEFAULT false,

    obtenido boolean,

    clasificacion text NOT NULL CHECK (

        clasificacion IN (

            'APROBADA',
            'HALLAZGO',
            'FALLIDA'

        )

    ),

    codigo_hallazgo text,

    estado_sql text,

    detalle text,

    UNIQUE (
        perfil,
        avistamiento,
        grupo
    )

) ON COMMIT DROP;

-- ============================================================
-- 05. Ejecutar comprobaciones
-- ============================================================

DO $pruebas$
DECLARE

    v_perfil record;

    v_avistamiento record;

    v_grupo text;

    v_rol_original smallint;

    v_activo_original boolean;

    v_visible boolean;

    v_respuesta jsonb;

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

        -- ----------------------------------------------------
        -- Configurar perfil ficticio
        -- ----------------------------------------------------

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
                id_rol = v_perfil.rol_seleccionado,
                activo = v_perfil.activo

            WHERE id_usuario =
                v_perfil.id_usuario;

        END IF;

        -- ----------------------------------------------------
        -- Configurar identidad JWT
        -- ----------------------------------------------------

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
                'sub', v_perfil.id_usuario,
                'role', v_perfil.rol_bd
            )::text,

            true

        );

        -- ----------------------------------------------------
        -- Recorrer los dos avistamientos eliminados
        -- ----------------------------------------------------

        FOR v_avistamiento IN

            SELECT *
            FROM pg_temp.aut09f4g8_eliminados
            ORDER BY codigo

        LOOP

            FOREACH v_grupo IN ARRAY ARRAY[

                'ELIM-RLS',
                'ELIM-FOTO',
                'ELIM-LIST',
                'ELIM-DET',
                'ELIM-GLOBAL'

            ]
            LOOP

                v_numero := v_numero + 1;

                v_visible := false;
                v_respuesta := NULL;
                v_estado_sql := NULL;
                v_error := NULL;
                v_clasificacion := NULL;
                v_hallazgo := NULL;
                v_detalle := NULL;

                -- --------------------------------------------
                -- Ejecutar con rol real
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

                    -- ========================================
                    -- ELIM-RLS
                    -- ========================================

                    IF v_grupo = 'ELIM-RLS' THEN

                        IF NOT row_security_active(
                            'public.avistamientos'::regclass
                        ) THEN
                            RAISE EXCEPTION
                                'RLS no esta activa en avistamientos.';
                        END IF;

                        SELECT EXISTS (

                            SELECT 1

                            FROM public.avistamientos

                            WHERE id_avistamiento =
                                v_avistamiento.id_avistamiento

                        )

                        INTO v_visible;

                    -- ========================================
                    -- ELIM-FOTO
                    -- ========================================

                    ELSIF v_grupo = 'ELIM-FOTO' THEN

                        IF NOT row_security_active(
                            'public.fotografias'::regclass
                        ) THEN
                            RAISE EXCEPTION
                                'RLS no esta activa en fotografias.';
                        END IF;

                        SELECT EXISTS (

                            SELECT 1

                            FROM public.fotografias

                            WHERE id_fotografia =
                                v_avistamiento.id_fotografia

                        )

                        INTO v_visible;

                    -- ========================================
                    -- ELIM-LIST
                    -- ========================================

                    ELSIF v_grupo = 'ELIM-LIST' THEN

                        v_respuesta :=

                            public.listar_avistamientos_recientes(
                                v_avistamiento.id_animal,
                                100
                            );

                    -- ========================================
                    -- ELIM-DET
                    -- ========================================

                    ELSIF v_grupo = 'ELIM-DET' THEN

                        v_respuesta :=

                            public.obtener_avistamiento(
                                v_avistamiento.id_avistamiento
                            );

                    -- ========================================
                    -- ELIM-GLOBAL
                    -- ========================================

                    ELSIF v_grupo = 'ELIM-GLOBAL' THEN

                        v_respuesta :=

                            public.listar_avistamientos_recientes(
                                NULL::uuid,
                                100
                            );

                    END IF;

                    RESET ROLE;

                EXCEPTION
                    WHEN OTHERS THEN

                        GET STACKED DIAGNOSTICS

                            v_estado_sql = RETURNED_SQLSTATE,

                            v_error = MESSAGE_TEXT;

                        RESET ROLE;

                END;

                -- --------------------------------------------
                -- Analizar respuestas RPC
                -- --------------------------------------------

                IF v_estado_sql IS NULL THEN

                    IF v_grupo IN (
                        'ELIM-LIST',
                        'ELIM-GLOBAL'
                    ) THEN

                        IF jsonb_typeof(v_respuesta)
                            IS DISTINCT FROM 'array'

                        THEN

                            v_estado_sql := 'P9001';

                            v_error :=
                                'La RPC no devolvio un arreglo JSON.';

                        ELSE

                            SELECT EXISTS (

                                SELECT 1

                                FROM jsonb_array_elements(
                                    v_respuesta
                                ) AS elemento(valor)

                                WHERE elemento.valor
                                    ->> 'id_avistamiento'

                                    = v_avistamiento
                                        .id_avistamiento::text

                            )

                            INTO v_visible;

                            -- Un listado filtrado de una ficha
                            -- eliminada debe estar vacio.

                            IF v_grupo = 'ELIM-LIST'

                                AND jsonb_array_length(
                                    v_respuesta
                                ) > 0

                            THEN
                                v_visible := true;
                            END IF;

                        END IF;

                    ELSIF v_grupo = 'ELIM-DET' THEN

                        IF jsonb_typeof(v_respuesta)
                            IS DISTINCT FROM 'object'

                        THEN

                            v_estado_sql := 'P9002';

                            v_error :=
                                'La RPC no devolvio un objeto JSON.';

                        ELSIF v_respuesta
                            ->> 'id_avistamiento'

                            IS DISTINCT FROM

                            v_avistamiento.id_avistamiento::text

                        THEN

                            v_estado_sql := 'P9003';

                            v_error :=
                                'La RPC devolvio un avistamiento incorrecto.';

                        ELSE

                            v_visible := true;

                        END IF;

                    END IF;

                END IF;

                -- --------------------------------------------
                -- Clasificar resultado
                -- --------------------------------------------

                IF v_estado_sql = '42501' THEN

                    -- Para usuarios activos, el listado debe
                    -- funcionar y excluir los eliminados.

                    IF v_grupo IN (
                        'ELIM-LIST',
                        'ELIM-GLOBAL'
                    )

                    AND v_perfil.rol_bd = 'authenticated'

                    AND v_perfil.activo IS TRUE

                    THEN

                        v_clasificacion := 'HALLAZGO';

                        v_hallazgo := 'H-ELIM-AV-06';

                        v_detalle :=
                            'Listado autorizado denegado completamente.';

                    ELSE

                        v_clasificacion := 'APROBADA';

                        v_detalle :=
                            'Acceso denegado correctamente.';

                    END IF;

                ELSIF v_estado_sql IS NOT NULL THEN

                    v_clasificacion := 'FALLIDA';

                    v_detalle := v_error;

                ELSIF v_visible THEN

                    v_clasificacion := 'HALLAZGO';

                    CASE v_grupo

                        WHEN 'ELIM-RLS' THEN

                            v_hallazgo := 'H-ELIM-AV-01';

                            v_detalle :=
                                'Avistamiento eliminado visible mediante RLS.';

                        WHEN 'ELIM-FOTO' THEN

                            v_hallazgo := 'H-ELIM-AV-02';

                            v_detalle :=
                                'Fotografia historica visible indebidamente.';

                        WHEN 'ELIM-LIST' THEN

                            v_hallazgo := 'H-ELIM-AV-03';

                            v_detalle :=
                                'Listado de ficha eliminada no esta vacio.';

                        WHEN 'ELIM-DET' THEN

                            v_hallazgo := 'H-ELIM-AV-04';

                            v_detalle :=
                                'Detalle de avistamiento eliminado expuesto.';

                        WHEN 'ELIM-GLOBAL' THEN

                            v_hallazgo := 'H-ELIM-AV-05';

                            v_detalle :=
                                'Avistamiento eliminado presente en listado global.';

                    END CASE;

                ELSE

                    v_clasificacion := 'APROBADA';

                    v_detalle :=
                        'Dato historico correctamente protegido.';

                END IF;

                -- --------------------------------------------
                -- Registrar resultado
                -- --------------------------------------------

                INSERT INTO pg_temp.aut09f4g8_resultados (

                    codigo,
                    perfil,
                    avistamiento,
                    grupo,
                    esperado,
                    obtenido,
                    clasificacion,
                    codigo_hallazgo,
                    estado_sql,
                    detalle

                )

                VALUES (

                    'ELIM-' ||
                        lpad(v_numero::text, 3, '0'),

                    v_perfil.codigo,

                    v_avistamiento.codigo,

                    v_grupo,

                    false,

                    v_visible,

                    v_clasificacion,

                    v_hallazgo,

                    v_estado_sql,

                    v_detalle

                );

            END LOOP;

        END LOOP;

        -- ----------------------------------------------------
        -- Restaurar contexto y perfil
        -- ----------------------------------------------------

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

    RAISE NOTICE
        'Comprobaciones generadas: %',
        v_numero;

END;
$pruebas$;

-- ============================================================
-- 06. Resultados por grupo
-- ============================================================

\echo ============================================
\echo AUT-09F4G8: RESULTADOS POR GRUPO
\echo ============================================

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

FROM pg_temp.aut09f4g8_resultados

GROUP BY grupo

ORDER BY grupo;

-- ============================================================
-- 07. Resultados por perfil
-- ============================================================

\echo ============================================
\echo AUT-09F4G8: RESULTADOS POR PERFIL
\echo ============================================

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

FROM pg_temp.aut09f4g8_resultados

GROUP BY perfil

ORDER BY perfil;

-- ============================================================
-- 08. Resultados por avistamiento
-- ============================================================

\echo ============================================
\echo AUT-09F4G8: RESULTADOS POR AVISTAMIENTO
\echo ============================================

SELECT

    avistamiento,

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

FROM pg_temp.aut09f4g8_resultados

GROUP BY avistamiento, grupo

ORDER BY avistamiento, grupo;

-- ============================================================
-- 09. Detalle de hallazgos
-- ============================================================

\echo ============================================
\echo AUT-09F4G8: DETALLE DE HALLAZGOS
\echo ============================================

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

FROM pg_temp.aut09f4g8_resultados

WHERE clasificacion <> 'APROBADA'

ORDER BY codigo;

SELECT

    codigo_hallazgo,

    count(*) AS casos

FROM pg_temp.aut09f4g8_resultados

WHERE codigo_hallazgo IS NOT NULL

GROUP BY codigo_hallazgo

ORDER BY codigo_hallazgo;

-- ============================================================
-- 10. Verificar integridad de tablas
-- ============================================================

\echo ============================================
\echo AUT-09F4G8: INTEGRIDAD
\echo ============================================

DO $integridad$
DECLARE

    v_respaldo record;

    v_cantidad bigint;

    v_contenido jsonb;

    v_tablas_verificadas integer := 0;

BEGIN

    FOR v_respaldo IN

        SELECT *
        FROM pg_temp.aut09f4g8_respaldo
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

        INTO v_cantidad, v_contenido;

        IF v_cantidad IS DISTINCT FROM
            v_respaldo.cantidad

        OR v_contenido IS DISTINCT FROM
            v_respaldo.contenido

        THEN

            RAISE EXCEPTION

                'Integridad alterada en tabla %',

                v_respaldo.tabla;

        END IF;

        v_tablas_verificadas :=
            v_tablas_verificadas + 1;

        RAISE NOTICE

            'INTEGRIDAD ELIM-AV | % | % registros | CORRECTA',

            v_respaldo.tabla,

            v_cantidad;

    END LOOP;

    IF v_tablas_verificadas <> 8 THEN

        RAISE EXCEPTION
            'Cantidad incorrecta de tablas verificadas.';

    END IF;

    RAISE NOTICE

        'Integridad de tablas: %/8',

        v_tablas_verificadas;

END;
$integridad$;

-- ============================================================
-- 11. Verificar conservacion historica
-- ============================================================

DO $historico$
BEGIN

    IF EXISTS (

        SELECT 1

        FROM pg_temp.aut09f4g8_eliminados m

        LEFT JOIN public.animales a
            ON a.id_animal = m.id_animal

        LEFT JOIN public.avistamientos v
            ON v.id_avistamiento = m.id_avistamiento

        LEFT JOIN public.fotografias f
            ON f.id_fotografia = m.id_fotografia

        WHERE a.id_animal IS NULL

           OR a.eliminado IS DISTINCT FROM TRUE

           OR a.activo IS DISTINCT FROM FALSE

           OR v.id_avistamiento IS NULL

           OR v.id_animal IS DISTINCT FROM m.id_animal

           OR v.id_usuario IS DISTINCT FROM m.id_reportante

           OR f.id_fotografia IS NULL

           OR f.id_avistamiento IS DISTINCT FROM
                m.id_avistamiento

           OR f.subida_por IS DISTINCT FROM
                m.id_reportante

           OR f.public_id_cloudinary IS DISTINCT FROM
                m.public_id_esperado

           OR f.url_fotografia IS DISTINCT FROM
                m.url_esperada

    ) THEN

        RAISE EXCEPTION
            'Se alteraron los datos historicos eliminados.';

    END IF;

    RAISE NOTICE
        'CONSERVACION HISTORICA: CORRECTA';

    RAISE NOTICE
        'Ficha eliminada conservada: 1/1';

    RAISE NOTICE
        'Avistamientos historicos conservados: 2/2';

    RAISE NOTICE
        'Fotografias historicas conservadas: 2/2';

END;
$historico$;

-- ============================================================
-- 12. Resumen y validacion final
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

    FROM pg_temp.aut09f4g8_resultados;

    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'AUT-09F4G8: RESULTADOS';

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

    IF v_total <> 80 THEN

        RAISE EXCEPTION

            'Cantidad incorrecta: % de 80',

            v_total;

    END IF;

    IF (

        SELECT count(*)

        FROM (

            SELECT grupo

            FROM pg_temp.aut09f4g8_resultados

            GROUP BY grupo

            HAVING count(*) = 16

        ) grupos

    ) <> 5 THEN

        RAISE EXCEPTION
            'Distribucion incorrecta por grupo.';

    END IF;

    IF (

        SELECT count(*)

        FROM (

            SELECT perfil

            FROM pg_temp.aut09f4g8_resultados

            GROUP BY perfil

            HAVING count(*) = 10

        ) perfiles

    ) <> 8 THEN

        RAISE EXCEPTION
            'Distribucion incorrecta por perfil.';

    END IF;

    IF (

        SELECT count(*)

        FROM (

            SELECT avistamiento

            FROM pg_temp.aut09f4g8_resultados

            GROUP BY avistamiento

            HAVING count(*) = 40

        ) avistamientos

    ) <> 2 THEN

        RAISE EXCEPTION
            'Distribucion incorrecta por avistamiento.';

    END IF;

    IF v_aprobadas + v_hallazgos + v_fallidas
        <> v_total

    THEN

        RAISE EXCEPTION
            'La suma de clasificaciones es incorrecta.';

    END IF;

    IF v_fallidas <> 0 THEN

        RAISE EXCEPTION

            'AUT-09F4G8 presenta % fallos inesperados.',

            v_fallidas;

    END IF;

    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'AUT-09F4G8: EJECUCION COMPLETADA';

END;
$resumen$;

-- ============================================================
-- 13. Restaurar contexto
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

-- ============================================================
-- FIN AUT-09F4G8
-- El ROLLBACK pertenece al ejecutor principal.
-- ============================================================