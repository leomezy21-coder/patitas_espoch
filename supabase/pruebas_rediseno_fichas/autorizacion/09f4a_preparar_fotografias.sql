-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4A: Preparacion de fotografias ficticias
-- ============================================================
-- Base de datos exclusiva: patitas_concurrencia
-- Requiere AUT-09A.
-- No realiza conexiones externas.
-- No desactiva disparadores.
-- No modifica fotografias de animales eliminados.
-- Utiliza la transaccion del archivo principal AUT-09.
-- ============================================================

\echo ''
\echo '===================================='
\echo 'AUT-09F4A: PREPARACION FOTOGRAFIAS'
\echo '===================================='

RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '', true);
SELECT set_config('request.jwt.claim.role', '', true);
SELECT set_config('request.jwt.claims', '{}', true);

-- ============================================================
-- 1. Validar entorno
-- ============================================================

DO $$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'AUT-09F4A solo puede ejecutarse en patitas_concurrencia';
    END IF;

    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION
            'AUT-09F4A requiere el usuario postgres';
    END IF;

    IF to_regclass('pg_temp.aut09_fichas') IS NULL THEN
        RAISE EXCEPTION
            'AUT-09A debe ejecutarse previamente';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09_fichas
    ) <> 7 THEN
        RAISE EXCEPTION
            'Se esperaban siete fichas ficticias';
    END IF;

    RAISE NOTICE
        'APROBADA | Entorno y fichas ficticias verificados';

END;
$$;

-- ============================================================
-- 2. Registrar estado original de fotografias
-- ============================================================

CREATE TEMP TABLE aut09f4_fotografias_originales
ON COMMIT DROP
AS
SELECT
    f.id_fotografia,
    f.id_animal,
    to_jsonb(f) AS contenido
FROM public.fotografias f;

-- ============================================================
-- 3. Registrar estado de tablas relacionadas
-- ============================================================

CREATE TEMP TABLE aut09f4_estado_relacionado
ON COMMIT DROP
AS
SELECT
    'animales'::text AS tabla,
    count(*) AS cantidad,
    coalesce(
        jsonb_agg(to_jsonb(a) ORDER BY a.id_animal),
        '[]'::jsonb
    ) AS contenido
FROM public.animales a

UNION ALL

SELECT
    'avistamientos',
    count(*),
    coalesce(
        jsonb_agg(to_jsonb(v) ORDER BY v.id_avistamiento),
        '[]'::jsonb
    )
FROM public.avistamientos v

UNION ALL

SELECT
    'incidencias',
    count(*),
    coalesce(
        jsonb_agg(to_jsonb(i) ORDER BY i.id_incidencia),
        '[]'::jsonb
    )
FROM public.incidencias i

UNION ALL

SELECT
    'notificaciones',
    count(*),
    coalesce(
        jsonb_agg(
            to_jsonb(n)
            ORDER BY to_jsonb(n)::text
        ),
        '[]'::jsonb
    )
FROM public.notificaciones n;

-- ============================================================
-- 4. Crear matriz de fotografias
-- ============================================================

CREATE TEMP TABLE aut09f4_fotografias (
    codigo text PRIMARY KEY,
    id_animal uuid NOT NULL,
    id_fotografia uuid NOT NULL UNIQUE,
    propietario_ficha uuid NOT NULL,
    responsable_original uuid,
    responsable_esperado uuid,
    public_id_esperado text,
    url_esperada text,
    debe_modificarse boolean NOT NULL
) ON COMMIT DROP;

INSERT INTO aut09f4_fotografias (
    codigo,
    id_animal,
    id_fotografia,
    propietario_ficha,
    responsable_original,
    responsable_esperado,
    debe_modificarse
)
SELECT
    v.codigo,
    a.id_animal,
    f.id_fotografia,
    a.registrado_por,
    f.subida_por,

    CASE
        WHEN v.codigo IN ('VIS-01', 'VIS-04') THEN
            'a1000000-0000-4000-8000-000000000003'::uuid

        WHEN v.codigo IN ('VIS-02', 'VIS-05') THEN
            'a1000000-0000-4000-8000-000000000002'::uuid

        WHEN v.codigo IN ('VIS-03', 'VIS-06') THEN
            'a1000000-0000-4000-8000-000000000001'::uuid

        ELSE f.subida_por
    END,

    NOT a.eliminado

FROM pg_temp.aut09_fichas v

JOIN public.animales a
    ON a.id_animal = v.id_animal

JOIN public.fotografias f
    ON f.id_animal = a.id_animal
    AND f.id_avistamiento IS NULL;

-- ============================================================
-- 5. Validar matriz
-- ============================================================

DO $$
BEGIN

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4_fotografias
    ) <> 7 THEN
        RAISE EXCEPTION
            'La matriz debe contener siete fotografias';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4_fotografias
        WHERE debe_modificarse
    ) <> 6 THEN
        RAISE EXCEPTION
            'Deben existir seis fotografias modificables';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_temp.aut09f4_fotografias
        WHERE codigo = 'VIS-07'
        AND NOT debe_modificarse
    ) THEN
        RAISE EXCEPTION
            'VIS-07 debe permanecer protegida';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_temp.aut09f4_fotografias
        WHERE responsable_esperado IS NULL
    ) THEN
        RAISE EXCEPTION
            'Todas las fotografias deben tener responsable';
    END IF;

    RAISE NOTICE
        'APROBADA | Matriz de siete fotografias verificada';

END;
$$;

-- ============================================================
-- 6. Construir identificadores ficticios
-- ============================================================

UPDATE pg_temp.aut09f4_fotografias
SET public_id_esperado =
    'patitas_espoch/animales/'
    || responsable_esperado::text
    || '/'
    || id_animal::text
WHERE debe_modificarse;

UPDATE pg_temp.aut09f4_fotografias
SET url_esperada =
    'https://res.cloudinary.com/prueba/image/upload/v1/'
    || public_id_esperado
    || '.png'
WHERE debe_modificarse;

-- Conservar los valores originales de VIS-07.

UPDATE pg_temp.aut09f4_fotografias m
SET
    public_id_esperado = f.public_id_cloudinary,
    url_esperada = f.url_fotografia
FROM public.fotografias f
WHERE f.id_fotografia = m.id_fotografia
AND NOT m.debe_modificarse;

-- ============================================================
-- 7. Preparar fotografias ficticias
-- ============================================================

DO $$
DECLARE
    v_modificadas integer;
BEGIN

    UPDATE public.fotografias f
    SET
        subida_por = m.responsable_esperado,
        public_id_cloudinary = m.public_id_esperado,
        url_fotografia = m.url_esperada
    FROM pg_temp.aut09f4_fotografias m
    WHERE f.id_fotografia = m.id_fotografia
    AND m.debe_modificarse
    AND f.id_avistamiento IS NULL;

    GET DIAGNOSTICS v_modificadas = ROW_COUNT;

    IF v_modificadas <> 6 THEN
        RAISE EXCEPTION
            'Se esperaban seis modificaciones, obtenidas: %',
            v_modificadas;
    END IF;

    RAISE NOTICE
        'APROBADA | Seis fotografias ficticias preparadas';

END;
$$;

-- ============================================================
-- 8. Verificar resultados
-- ============================================================

CREATE TEMP TABLE aut09f4a_resultados (
    codigo text PRIMARY KEY,
    descripcion text NOT NULL,
    aprobada boolean NOT NULL
) ON COMMIT DROP;

-- Prueba 01: siete fotografias.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-01',
    'Siete fotografias identificadas',
    count(*) = 7
FROM pg_temp.aut09f4_fotografias;

-- Prueba 02: seis modificables.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-02',
    'Seis fotografias modificables',
    count(*) = 6
FROM pg_temp.aut09f4_fotografias
WHERE debe_modificarse;

-- Prueba 03: responsables correctos.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-03',
    'Responsables fotograficos correctos',
    count(*) = 7
    AND bool_and(
        f.subida_por IS NOT DISTINCT FROM
        m.responsable_esperado
    )
FROM pg_temp.aut09f4_fotografias m
JOIN public.fotografias f
    ON f.id_fotografia = m.id_fotografia;

-- Prueba 04: identificadores correctos.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-04',
    'Identificadores Cloudinary correctos',
    count(*) = 7
    AND bool_and(
        f.public_id_cloudinary IS NOT DISTINCT FROM
        m.public_id_esperado
    )
FROM pg_temp.aut09f4_fotografias m
JOIN public.fotografias f
    ON f.id_fotografia = m.id_fotografia;

-- Prueba 05: URL correctas.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-05',
    'URL ficticias correctas',
    count(*) = 7
    AND bool_and(
        f.url_fotografia IS NOT DISTINCT FROM
        m.url_esperada
    )
FROM pg_temp.aut09f4_fotografias m
JOIN public.fotografias f
    ON f.id_fotografia = m.id_fotografia;

-- Prueba 06: identidad incorporada en identificadores.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-06',
    'UUID del responsable incorporado en public_id',
    count(*) = 6
    AND bool_and(
        position(
            m.responsable_esperado::text
            IN f.public_id_cloudinary
        ) > 0
    )
FROM pg_temp.aut09f4_fotografias m
JOIN public.fotografias f
    ON f.id_fotografia = m.id_fotografia
WHERE m.debe_modificarse;

-- Prueba 07: identidad incorporada en URL.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-07',
    'UUID del responsable incorporado en URL',
    count(*) = 6
    AND bool_and(
        position(
            m.responsable_esperado::text
            IN f.url_fotografia
        ) > 0
    )
FROM pg_temp.aut09f4_fotografias m
JOIN public.fotografias f
    ON f.id_fotografia = m.id_fotografia
WHERE m.debe_modificarse;

-- Prueba 08: responsables diferentes al propietario.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-08',
    'Cuatro fotografias con responsable diferente al propietario',
    count(*) = 4
FROM pg_temp.aut09f4_fotografias
WHERE debe_modificarse
AND propietario_ficha <> responsable_esperado;

-- Prueba 09: fotografia eliminada intacta.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-09',
    'Fotografia de VIS-07 permanece intacta',
    count(*) = 1
    AND bool_and(to_jsonb(f) = o.contenido)
FROM pg_temp.aut09f4_fotografias m
JOIN public.fotografias f
    ON f.id_fotografia = m.id_fotografia
JOIN pg_temp.aut09f4_fotografias_originales o
    ON o.id_fotografia = f.id_fotografia
WHERE m.codigo = 'VIS-07';

-- Prueba 10: fotografias ajenas intactas.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-10',
    'Fotografias ajenas a la matriz intactas',
    NOT EXISTS (
        SELECT 1
        FROM pg_temp.aut09f4_fotografias_originales o
        LEFT JOIN public.fotografias f
            ON f.id_fotografia = o.id_fotografia
        WHERE NOT EXISTS (
            SELECT 1
            FROM pg_temp.aut09f4_fotografias m
            WHERE m.id_fotografia = o.id_fotografia
            AND m.debe_modificarse
        )
        AND (
            f.id_fotografia IS NULL
            OR to_jsonb(f) IS DISTINCT FROM o.contenido
        )
    );

-- Prueba 11: cantidad de fotografias preservada.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-11',
    'Cantidad de fotografias preservada',
    (
        SELECT count(*)
        FROM public.fotografias
    ) = (
        SELECT count(*)
        FROM pg_temp.aut09f4_fotografias_originales
    );

-- Prueba 12: animales intactos.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-12',
    'Datos de animales intactos',
    (
        SELECT coalesce(
            jsonb_agg(to_jsonb(a) ORDER BY a.id_animal),
            '[]'::jsonb
        )
        FROM public.animales a
    ) = contenido
FROM pg_temp.aut09f4_estado_relacionado
WHERE tabla = 'animales';

-- Prueba 13: avistamientos intactos.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-13',
    'Datos de avistamientos intactos',
    (
        SELECT coalesce(
            jsonb_agg(
                to_jsonb(v)
                ORDER BY v.id_avistamiento
            ),
            '[]'::jsonb
        )
        FROM public.avistamientos v
    ) = contenido
FROM pg_temp.aut09f4_estado_relacionado
WHERE tabla = 'avistamientos';

-- Prueba 14: incidencias intactas.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-14',
    'Datos de incidencias intactos',
    (
        SELECT coalesce(
            jsonb_agg(
                to_jsonb(i)
                ORDER BY i.id_incidencia
            ),
            '[]'::jsonb
        )
        FROM public.incidencias i
    ) = contenido
FROM pg_temp.aut09f4_estado_relacionado
WHERE tabla = 'incidencias';

-- Prueba 15: notificaciones intactas.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-15',
    'Datos de notificaciones intactos',
    (
        SELECT coalesce(
            jsonb_agg(
                to_jsonb(n)
                ORDER BY to_jsonb(n)::text
            ),
            '[]'::jsonb
        )
        FROM public.notificaciones n
    ) = contenido
FROM pg_temp.aut09f4_estado_relacionado
WHERE tabla = 'notificaciones';

-- Prueba 16: disparadores habilitados.

INSERT INTO aut09f4a_resultados
SELECT
    'PRE-16',
    'Disparadores de proteccion habilitados',
    count(*) = 2
    AND bool_and(tgenabled IN ('O', 'A'))
FROM pg_trigger
WHERE tgrelid = 'public.fotografias'::regclass
AND tgname IN (
    'trg_generar_incidencia_automatica_fuera_zona',
    'trg_proteger_datos_animal_relacionados'
);

-- ============================================================
-- 9. Mostrar matriz preparada
-- ============================================================

SELECT
    codigo,
    propietario_ficha,
    responsable_esperado,
    debe_modificarse,
    public_id_esperado,
    url_esperada
FROM pg_temp.aut09f4_fotografias
ORDER BY codigo;

-- ============================================================
-- 10. Mostrar resultados
-- ============================================================

SELECT
    codigo,
    descripcion,
    CASE
        WHEN aprobada THEN 'APROBADA'
        ELSE 'FALLIDA'
    END AS resultado
FROM pg_temp.aut09f4a_resultados
ORDER BY codigo;

DO $$
DECLARE
    v_total integer;
    v_aprobadas integer;
    v_fallidas integer;
BEGIN

    SELECT
        count(*),
        count(*) FILTER (WHERE aprobada),
        count(*) FILTER (WHERE NOT aprobada)
    INTO
        v_total,
        v_aprobadas,
        v_fallidas
    FROM pg_temp.aut09f4a_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F4A: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 16 OR v_fallidas <> 0 THEN
        RAISE EXCEPTION
            'AUT-09F4A: PREPARACION FALLIDA';
    END IF;

    RAISE NOTICE
        'AUT-09F4A: TODAS LAS PRUEBAS APROBADAS.';

END;
$$;