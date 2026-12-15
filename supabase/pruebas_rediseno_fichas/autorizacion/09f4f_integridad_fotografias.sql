-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4F: Integridad fotografica
-- ============================================================
-- Uso exclusivo en patitas_concurrencia.
-- Requiere AUT-09F4A, B, C, D y E.
-- Restaura exclusivamente datos ficticios de prueba.
-- No realiza conexiones externas.
-- ============================================================

\echo ====================================
\echo AUT-09F4F: INTEGRIDAD FOTOGRAFICA
\echo ====================================

RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '', true);
SELECT set_config('request.jwt.claim.role', '', true);
SELECT set_config('request.jwt.claims', '{}', true);

-- 01. Validar entorno y dependencias.

DO $$
DECLARE
    v_tabla text;
BEGIN

    IF current_database() <> 'patitas_concurrencia'
       OR current_user <> 'postgres'
    THEN
        RAISE EXCEPTION 'Entorno incorrecto';
    END IF;

    FOREACH v_tabla IN ARRAY ARRAY[
        'aut09f4_fotografias',
        'aut09f4_fotografias_originales',
        'aut09f4_estado_relacionado',
        'aut09f4a_resultados',
        'aut09f4b_resultados',
        'aut09f4c_resultados',
        'aut09f4d_resultados',
        'aut09f4e_resultados'
    ]
    LOOP

        IF to_regclass(
            'pg_temp.' || v_tabla
        ) IS NULL THEN

            RAISE EXCEPTION
                'Dependencia no disponible: %',
                v_tabla;

        END IF;

    END LOOP;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4a_resultados
        WHERE aprobada
    ) <> 16 THEN
        RAISE EXCEPTION 'Preparacion incorrecta';
    END IF;

END;
$$;

-- 02. Crear tabla de resultados.

CREATE TEMP TABLE aut09f4f_resultados (
    codigo text PRIMARY KEY,
    descripcion text NOT NULL,
    aprobada boolean NOT NULL
) ON COMMIT DROP;

-- 03. Verificar integridad antes de restaurar.

DO $integridad$
DECLARE

    v_tabla text;
    v_codigo text;

    v_cantidad bigint;
    v_cantidad_original bigint;

    v_contenido jsonb;
    v_contenido_original jsonb;

    v_correcto boolean;

BEGIN

    -- INT-FOTO-01: Dependencias.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-01',
        'Dependencias disponibles',
        true
    );

    -- INT-FOTO-02: Matriz fotografica.

    INSERT INTO pg_temp.aut09f4f_resultados
    SELECT
        'INT-FOTO-02',
        'Matriz de siete fotografias',
        count(*) = 7
        AND count(DISTINCT id_fotografia) = 7
        AND count(*) FILTER (
            WHERE debe_modificarse
        ) = 6
    FROM pg_temp.aut09f4_fotografias;

    -- INT-FOTO-03: Cantidad original.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-03',
        'Cantidad de fotografias conservada',
        (
            SELECT count(*)
            FROM public.fotografias
        ) = (
            SELECT count(*)
            FROM pg_temp.aut09f4_fotografias_originales
        )
    );

    -- INT-FOTO-04: Identificadores.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-04',
        'Identificadores fotograficos conservados',
        NOT EXISTS (
            SELECT id_fotografia
            FROM public.fotografias

            EXCEPT

            SELECT id_fotografia
            FROM pg_temp.aut09f4_fotografias_originales
        )
        AND NOT EXISTS (
            SELECT id_fotografia
            FROM pg_temp.aut09f4_fotografias_originales

            EXCEPT

            SELECT id_fotografia
            FROM public.fotografias
        )
    );

    -- INT-FOTO-05: Relaciones con animales.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-05',
        'Relaciones con animales conservadas',
        NOT EXISTS (
            SELECT 1
            FROM public.fotografias f

            JOIN pg_temp.aut09f4_fotografias_originales o
                USING (id_fotografia)

            WHERE f.id_animal IS DISTINCT FROM
                o.id_animal
        )
    );

    -- INT-FOTO-06: Relaciones con avistamientos.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-06',
        'Relaciones con avistamientos conservadas',
        NOT EXISTS (
            SELECT 1
            FROM public.fotografias f

            JOIN pg_temp.aut09f4_fotografias_originales o
                USING (id_fotografia)

            WHERE to_jsonb(f) -> 'id_avistamiento'
                IS DISTINCT FROM
                o.contenido -> 'id_avistamiento'
        )
    );

    -- INT-FOTO-07: Fechas originales.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-07',
        'Fechas de subida conservadas',
        NOT EXISTS (
            SELECT 1
            FROM public.fotografias f

            JOIN pg_temp.aut09f4_fotografias_originales o
                USING (id_fotografia)

            WHERE to_jsonb(f) -> 'fecha_subida'
                IS DISTINCT FROM
                o.contenido -> 'fecha_subida'
        )
    );

    -- INT-FOTO-08: Responsables esperados.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-08',
        'Responsables fotograficos esperados',
        NOT EXISTS (
            SELECT 1
            FROM pg_temp.aut09f4_fotografias m

            LEFT JOIN public.fotografias f
                USING (id_fotografia)

            WHERE f.id_fotografia IS NULL

               OR f.subida_por IS DISTINCT FROM
                    m.responsable_esperado
        )
    );

    -- INT-FOTO-09: Public ID esperados.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-09',
        'Identificadores Cloudinary esperados',
        NOT EXISTS (
            SELECT 1
            FROM pg_temp.aut09f4_fotografias m

            LEFT JOIN public.fotografias f
                USING (id_fotografia)

            WHERE f.id_fotografia IS NULL

               OR f.public_id_cloudinary
                    IS DISTINCT FROM
                    m.public_id_esperado
        )
    );

    -- INT-FOTO-10: URL esperadas.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-10',
        'URL fotograficas esperadas',
        NOT EXISTS (
            SELECT 1
            FROM pg_temp.aut09f4_fotografias m

            LEFT JOIN public.fotografias f
                USING (id_fotografia)

            WHERE f.id_fotografia IS NULL

               OR f.url_fotografia
                    IS DISTINCT FROM
                    m.url_esperada
        )
    );

    -- INT-FOTO-11: Fotografia de ficha eliminada.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-11',
        'Fotografia eliminada sin modificaciones',
        (
            SELECT count(*)

            FROM pg_temp.aut09f4_fotografias m

            JOIN public.fotografias f
                USING (id_fotografia)

            JOIN pg_temp.aut09f4_fotografias_originales o
                USING (id_fotografia)

            WHERE m.codigo = 'VIS-07'

              AND NOT m.debe_modificarse

              AND to_jsonb(f) = o.contenido
        ) = 1
    );

    -- INT-FOTO-12: Fotografias externas.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-12',
        'Fotografias externas a la matriz intactas',
        NOT EXISTS (
            SELECT 1

            FROM pg_temp.aut09f4_fotografias_originales o

            LEFT JOIN public.fotografias f
                USING (id_fotografia)

            WHERE NOT EXISTS (
                SELECT 1
                FROM pg_temp.aut09f4_fotografias m
                WHERE m.id_fotografia = o.id_fotografia
            )

            AND (
                f.id_fotografia IS NULL

                OR to_jsonb(f)
                    IS DISTINCT FROM o.contenido
            )
        )
    );

    -- INT-FOTO-13 a 16:
    -- Comparar tablas relacionadas con sus respaldos.

    FOR v_tabla, v_codigo IN

        SELECT *
        FROM (
            VALUES
                ('animales', 'INT-FOTO-13'),
                ('avistamientos', 'INT-FOTO-14'),
                ('incidencias', 'INT-FOTO-15'),
                ('notificaciones', 'INT-FOTO-16')
        ) AS t(tabla, codigo)

    LOOP

        SELECT cantidad, contenido

        INTO STRICT
            v_cantidad_original,
            v_contenido_original

        FROM pg_temp.aut09f4_estado_relacionado

        WHERE tabla = v_tabla;

        EXECUTE format(
            'SELECT
                count(*),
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

        INTO
            v_cantidad,
            v_contenido;

     -- Comparar contenido completo sin depender
-- del orden de los registros en el arreglo JSON.

IF jsonb_typeof(v_contenido_original)
       IS DISTINCT FROM 'array'

   OR jsonb_typeof(v_contenido)
       IS DISTINCT FROM 'array'

THEN

    v_correcto := false;

ELSE

    v_correcto := coalesce(

        v_cantidad = v_cantidad_original

        AND jsonb_array_length(v_contenido_original)
            = v_cantidad_original

        AND jsonb_array_length(v_contenido)
            = v_cantidad

        AND NOT EXISTS (

            SELECT value
            FROM jsonb_array_elements(
                v_contenido_original
            )

            EXCEPT ALL

            SELECT value
            FROM jsonb_array_elements(
                v_contenido
            )

        )

        AND NOT EXISTS (

            SELECT value
            FROM jsonb_array_elements(
                v_contenido
            )

            EXCEPT ALL

            SELECT value
            FROM jsonb_array_elements(
                v_contenido_original
            )

        ),

        false

    );

END IF;

RAISE NOTICE
    'INTEGRIDAD | Tabla: % | Original: % | Actual: % | Contenido equivalente: %',
    v_tabla,
    v_cantidad_original,
    v_cantidad,
    v_correcto;
-- Diagnosticar diferencias sin modificar datos.

IF NOT v_correcto THEN

    RAISE NOTICE
        'DIAGNOSTICO | Tabla: %',
        v_tabla;

    RAISE NOTICE
        'DIAGNOSTICO | Cantidad original: %',
        v_cantidad_original;

    RAISE NOTICE
        'DIAGNOSTICO | Cantidad actual: %',
        v_cantidad;

    RAISE NOTICE
        'DIAGNOSTICO | Tipo JSON original: %',
        jsonb_typeof(v_contenido_original);

    RAISE NOTICE
        'DIAGNOSTICO | Tipo JSON actual: %',
        jsonb_typeof(v_contenido);

    IF jsonb_typeof(v_contenido_original) = 'array'
       AND jsonb_typeof(v_contenido) = 'array'
    THEN

        RAISE NOTICE
            'DIAGNOSTICO | Registros originales ausentes o modificados: %',
            (
                SELECT coalesce(
                    jsonb_agg(d.registro),
                    '[]'::jsonb
                )
                FROM (
                    SELECT value AS registro
                    FROM jsonb_array_elements(
                        v_contenido_original
                    )

                    EXCEPT ALL

                    SELECT value AS registro
                    FROM jsonb_array_elements(
                        v_contenido
                    )
                ) d
            );

        RAISE NOTICE
            'DIAGNOSTICO | Registros actuales nuevos o modificados: %',
            (
                SELECT coalesce(
                    jsonb_agg(d.registro),
                    '[]'::jsonb
                )
                FROM (
                    SELECT value AS registro
                    FROM jsonb_array_elements(
                        v_contenido
                    )

                    EXCEPT ALL

                    SELECT value AS registro
                    FROM jsonb_array_elements(
                        v_contenido_original
                    )
                ) d
            );

        RAISE NOTICE
            'DIAGNOSTICO | Contenido equivalente sin considerar orden: %',
            (
                v_cantidad = v_cantidad_original

                AND NOT EXISTS (
                    SELECT value
                    FROM jsonb_array_elements(
                        v_contenido_original
                    )

                    EXCEPT ALL

                    SELECT value
                    FROM jsonb_array_elements(
                        v_contenido
                    )
                )

                AND NOT EXISTS (
                    SELECT value
                    FROM jsonb_array_elements(
                        v_contenido
                    )

                    EXCEPT ALL

                    SELECT value
                    FROM jsonb_array_elements(
                        v_contenido_original
                    )
                )
            );

    END IF;

END IF;
        INSERT INTO pg_temp.aut09f4f_resultados
        VALUES (
            v_codigo,
            'Integridad de ' || v_tabla,
            v_correcto
        );

    END LOOP;

    -- INT-FOTO-17: Triggers habilitados.

    INSERT INTO pg_temp.aut09f4f_resultados
    SELECT
        'INT-FOTO-17',
        'Triggers fotograficos habilitados',
        count(*) = 2
        AND bool_and(tgenabled IN ('O', 'A'))

    FROM pg_trigger

    WHERE tgrelid = 'public.fotografias'::regclass

      AND NOT tgisinternal;

    -- INT-FOTO-18: RLS.

    INSERT INTO pg_temp.aut09f4f_resultados
    SELECT
        'INT-FOTO-18',
        'RLS habilitada en fotografias',
        relrowsecurity

    FROM pg_class

    WHERE oid = 'public.fotografias'::regclass;

END;
$integridad$;

-- 04. Validar resultados antes de restaurar.

SELECT *
FROM pg_temp.aut09f4f_resultados
ORDER BY codigo;

DO $validacion$
BEGIN

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4f_resultados
    ) <> 18 THEN

        RAISE EXCEPTION
            'Comprobaciones preliminares incompletas';

    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_temp.aut09f4f_resultados
        WHERE NOT aprobada
    ) THEN

        RAISE EXCEPTION
            'Integridad previa comprometida';

    END IF;

    RAISE NOTICE
        'Integridad previa: 18/18 comprobaciones correctas';

END;
$validacion$;

-- 05. Restaurar las seis fotografias ficticias.

DO $restauracion$
DECLARE

    v_restauradas integer;

BEGIN

    UPDATE public.fotografias f

    SET
        subida_por =
            (o.contenido ->> 'subida_por')::uuid,

        public_id_cloudinary =
            o.contenido ->> 'public_id_cloudinary',

        url_fotografia =
            o.contenido ->> 'url_fotografia'

    FROM pg_temp.aut09f4_fotografias_originales o

    JOIN pg_temp.aut09f4_fotografias m
        USING (id_fotografia)

    JOIN public.animales a
        ON a.id_animal = m.id_animal

    WHERE f.id_fotografia = o.id_fotografia

      AND m.debe_modificarse

      AND NOT a.eliminado;

    GET DIAGNOSTICS
        v_restauradas = ROW_COUNT;

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-19',
        'Restauracion de seis fotografias ficticias',
        v_restauradas = 6
    );

    RAISE NOTICE
        'Fotografias restauradas: %',
        v_restauradas;

    -- INT-FOTO-20: Comparacion completa.

    INSERT INTO pg_temp.aut09f4f_resultados
    VALUES (
        'INT-FOTO-20',
        'Igualdad completa con respaldo original',

        NOT EXISTS (
            SELECT
                id_fotografia,
                to_jsonb(f)

            FROM public.fotografias f

            EXCEPT

            SELECT
                id_fotografia,
                contenido

            FROM pg_temp.aut09f4_fotografias_originales
        )

        AND NOT EXISTS (
            SELECT
                id_fotografia,
                contenido

            FROM pg_temp.aut09f4_fotografias_originales

            EXCEPT

            SELECT
                id_fotografia,
                to_jsonb(f)

            FROM public.fotografias f
        )
    );

END;
$restauracion$;

-- 06. Mostrar resultados.

SELECT
    codigo,
    descripcion,

    CASE
        WHEN aprobada THEN 'APROBADA'
        ELSE 'FALLIDA'
    END AS resultado

FROM pg_temp.aut09f4f_resultados

ORDER BY codigo;

-- 07. Resumen final.

DO $resumen$
DECLARE

    v_total integer;
    v_aprobadas integer;
    v_fallidas integer;

BEGIN

    SELECT
        count(*),

        count(*) FILTER (
            WHERE aprobada
        ),

        count(*) FILTER (
            WHERE NOT aprobada
        )

    INTO
        v_total,
        v_aprobadas,
        v_fallidas

    FROM pg_temp.aut09f4f_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F4F: RESULTADOS';
    RAISE NOTICE 'Comprobaciones ejecutadas: %', v_total;
    RAISE NOTICE 'Comprobaciones aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Comprobaciones fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 20 OR v_fallidas > 0 THEN

        RAISE EXCEPTION
            'AUT-09F4F requiere revision';

    END IF;

    RAISE NOTICE
        'AUT-09F4F: INTEGRIDAD FOTOGRAFICA VERIFICADA';

END;
$resumen$;

-- 08. Limpiar contexto.

RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '', true);
SELECT set_config('request.jwt.claim.role', '', true);
SELECT set_config('request.jwt.claims', '{}', true);

-- No ejecutar COMMIT ni ROLLBACK aqui.