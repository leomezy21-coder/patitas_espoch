-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4G1: PREPARACION DE AVISTAMIENTOS HISTORICOS
-- ============================================================
-- Exclusivamente para patitas_concurrencia.
-- Requiere AUT-09A antes del archivado y eliminacion.
-- No realiza llamadas a servicios externos.
-- No ejecuta COMMIT ni ROLLBACK propios.
-- ============================================================

\echo ''
\echo '============================================'
\echo 'AUT-09F4G1: PREPARACION DE AVISTAMIENTOS'
\echo '============================================'

-- ============================================================
-- 01. Verificar entorno y dependencias
-- ============================================================

DO $entorno$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'Base de datos incorrecta: %',
            current_database();
    END IF;

    IF current_user <> 'postgres' THEN
        RAISE EXCEPTION
            'La preparacion requiere postgres.';
    END IF;

    IF to_regclass('pg_temp.aut09_fichas') IS NULL THEN
        RAISE EXCEPTION
            'No existe la matriz AUT-09.';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09_fichas
    ) <> 7 THEN
        RAISE EXCEPTION
            'La matriz debe contener siete fichas.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_temp.aut09_fichas f
        LEFT JOIN public.animales a
            ON a.id_animal = f.id_animal
        WHERE a.id_animal IS NULL
           OR a.activo IS DISTINCT FROM true
           OR a.eliminado IS DISTINCT FROM false
    ) THEN
        RAISE EXCEPTION
            'Los avistamientos deben prepararse antes del archivado.';
    END IF;

END;
$entorno$;

-- ============================================================
-- 02. Tabla temporal de resultados
-- ============================================================

CREATE TEMP TABLE aut09f4g1_resultados (
    codigo text PRIMARY KEY,
    descripcion text NOT NULL,
    aprobada boolean NOT NULL
) ON COMMIT DROP;

INSERT INTO aut09f4g1_resultados
VALUES (
    'PRE-AV-01',
    'Entorno y dependencias correctos',
    true
);

-- ============================================================
-- 03. Respaldar registros existentes
-- ============================================================

CREATE TEMP TABLE aut09f4g_estado_original (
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
        'incidencias',
        'notificaciones',
        'coincidencias_fotograficas',
        'zonas'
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

        INSERT INTO aut09f4g_estado_original
        VALUES (
            v_tabla,
            v_cantidad,
            v_contenido
        );

    END LOOP;

END;
$respaldo$;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-02',
    'Respaldo de siete tablas relacionadas',
    count(*) = 7
FROM aut09f4g_estado_original;

-- ============================================================
-- 04. Preparar coordenadas geograficas
-- ============================================================

CREATE TEMP TABLE aut09f4g_geografia (
    id_zona uuid NOT NULL,
    id_campus uuid NOT NULL,
    latitud double precision NOT NULL,
    longitud double precision NOT NULL
) ON COMMIT DROP;

INSERT INTO aut09f4g_geografia (
    id_zona,
    id_campus,
    latitud,
    longitud
)
SELECT
    z.id_zona,
    c.id_campus,
    extensions.ST_Y(
        extensions.ST_PointOnSurface(z.geometria)
    ),
    extensions.ST_X(
        extensions.ST_PointOnSurface(z.geometria)
    )
FROM public.zonas z
JOIN privado.geocercas_rf11 g
    ON g.id_zona = z.id_zona
CROSS JOIN LATERAL
    privado.clasificar_geocercas_rf11(
        extensions.ST_PointOnSurface(z.geometria)
    ) c
WHERE z.id_zona =
    '2e032aef-1f0f-513b-ae24-f3296a3c959a'
AND z.activa IS TRUE
AND g.nivel = 'sector'
AND extensions.ST_SRID(z.geometria) = 4326
AND extensions.ST_IsValid(z.geometria)
AND c.dentro IS TRUE
AND c.id_sector = z.id_zona
AND c.id_campus IS NOT NULL
AND extensions.ST_Covers(
    z.geometria,
    extensions.ST_PointOnSurface(z.geometria)
);

DO $geografia$
BEGIN

    IF (
        SELECT count(*)
        FROM aut09f4g_geografia
    ) <> 1 THEN

        RAISE EXCEPTION
            'No se obtuvo una ubicacion geografica valida.';

    END IF;

    IF EXISTS (
        SELECT 1
        FROM aut09_fichas f
        JOIN public.animales a
            ON a.id_animal = f.id_animal
        CROSS JOIN aut09f4g_geografia g
        WHERE a.id_zona_habitual
            IS DISTINCT FROM g.id_zona
    ) THEN

        RAISE EXCEPTION
            'Las fichas no comparten la zona esperada.';

    END IF;

END;
$geografia$;

INSERT INTO aut09f4g1_resultados
VALUES (
    'PRE-AV-03',
    'Coordenadas y zona habitual verificadas',
    true
);

-- ============================================================
-- 05. Crear matriz de avistamientos
-- ============================================================

CREATE TEMP TABLE aut09f4g_avistamientos (
    codigo text PRIMARY KEY,
    codigo_ficha text NOT NULL,
    id_animal uuid NOT NULL,
    id_avistamiento uuid UNIQUE NOT NULL,
    id_propietario uuid NOT NULL,
    id_reportante uuid NOT NULL,
    tipo_reportante text NOT NULL,
    revision_esperada text NOT NULL,
    activo_esperado boolean NOT NULL,
    eliminado_esperado boolean NOT NULL,
    fecha_avistamiento timestamptz NOT NULL,
    public_id_esperado text,
    url_esperada text,
    id_fotografia uuid
) ON COMMIT DROP;

INSERT INTO aut09f4g_avistamientos (
    codigo,
    codigo_ficha,
    id_animal,
    id_avistamiento,
    id_propietario,
    id_reportante,
    tipo_reportante,
    revision_esperada,
    activo_esperado,
    eliminado_esperado,
    fecha_avistamiento
)
SELECT
    f.codigo || '-' || r.tipo,
    f.codigo,
    f.id_animal,
    gen_random_uuid(),
    a.registrado_por,
    r.usuario,
    r.tipo,
    f.revision_esperada,
    f.activo_esperado,
    f.eliminado_esperado,
    clock_timestamp()
FROM aut09_fichas f
JOIN public.animales a
    ON a.id_animal = f.id_animal
CROSS JOIN (
    VALUES
    (
        'PROPIO',
        'a1000000-0000-4000-8000-000000000003'::uuid
    ),
    (
        'AJENO',
        'a1000000-0000-4000-8000-000000000004'::uuid
    )
) AS r(tipo, usuario);

-- Rutas ficticias que reproducen el formato actual.

UPDATE aut09f4g_avistamientos
SET public_id_esperado =
    'patitas_espoch/avistamientos/'
    || id_reportante::text
    || '/'
    || id_avistamiento::text;

UPDATE aut09f4g_avistamientos
SET url_esperada =
    'https://res.cloudinary.com/prueba/image/upload/v1/'
    || public_id_esperado
    || '.png';

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-04',
    'Matriz de catorce avistamientos',
    count(*) = 14
FROM aut09f4g_avistamientos;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-05',
    'Siete reportantes propietarios',
    count(*) = 7
FROM aut09f4g_avistamientos
WHERE tipo_reportante = 'PROPIO'
AND id_reportante = id_propietario;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-06',
    'Siete reportantes no propietarios',
    count(*) = 7
FROM aut09f4g_avistamientos
WHERE tipo_reportante = 'AJENO'
AND id_reportante <> id_propietario;

-- ============================================================
-- 06. Registrar avistamientos mediante RPC reales
-- ============================================================

DO $registro$
DECLARE

    v_avistamiento record;
    v_geografia record;

BEGIN

    SELECT *
    INTO STRICT v_geografia
    FROM aut09f4g_geografia;

    IF EXISTS (
        SELECT 1
        FROM aut09f4g1_resultados
        WHERE aprobada IS NOT TRUE
    ) THEN

        RAISE EXCEPTION
            'La preparacion previa no es correcta.';

    END IF;

    FOR v_avistamiento IN

        SELECT *
        FROM aut09f4g_avistamientos
        ORDER BY codigo

    LOOP

        -- Simular el contexto del backend autorizado.

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_avistamiento.id_reportante::text,
            true
        );

        PERFORM set_config(
            'request.jwt.claim.role',
            'service_role',
            true
        );

        PERFORM set_config(
            'request.jwt.claims',
            jsonb_build_object(
                'sub',
                v_avistamiento.id_reportante,
                'role',
                'service_role'
            )::text,
            true
        );

        SET LOCAL ROLE service_role;

        IF current_user <> 'service_role' THEN

            RAISE EXCEPTION
                'No se pudo establecer service_role.';

        END IF;

        PERFORM public.preparar_avistamiento(
            p_usuario =>
                v_avistamiento.id_reportante,

            p_id_avistamiento =>
                v_avistamiento.id_avistamiento,

            p_id_animal =>
                v_avistamiento.id_animal,

            p_latitud =>
                v_geografia.latitud,

            p_longitud =>
                v_geografia.longitud,

            p_precision_gps_m =>
                5::numeric,

            p_fecha_avistamiento =>
                v_avistamiento.fecha_avistamiento,

            p_observaciones =>
                'Avistamiento ficticio AUT-09F4G '
                || v_avistamiento.codigo
        );

        PERFORM public.registrar_avistamiento_con_foto(
            p_usuario =>
                v_avistamiento.id_reportante,

            p_id_avistamiento =>
                v_avistamiento.id_avistamiento,

            p_id_animal =>
                v_avistamiento.id_animal,

            p_latitud =>
                v_geografia.latitud,

            p_longitud =>
                v_geografia.longitud,

            p_precision_gps_m =>
                5::numeric,

            p_fecha_avistamiento =>
                v_avistamiento.fecha_avistamiento,

            p_observaciones =>
                'Avistamiento ficticio AUT-09F4G '
                || v_avistamiento.codigo,

            p_url_fotografia =>
                v_avistamiento.url_esperada,

            p_public_id =>
                v_avistamiento.public_id_esperado
        );

        RESET ROLE;

        RAISE NOTICE
            'AVISTAMIENTO REGISTRADO | % | %',
            v_avistamiento.codigo,
            v_avistamiento.id_avistamiento;

    END LOOP;

END;
$registro$;

-- ============================================================
-- 07. Recuperar identificadores fotograficos
-- ============================================================

UPDATE aut09f4g_avistamientos m
SET id_fotografia = f.id_fotografia
FROM public.fotografias f
WHERE f.id_avistamiento = m.id_avistamiento;

-- ============================================================
-- 08. Verificar registros y relaciones
-- ============================================================

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-07',
    'Catorce avistamientos registrados',
    count(*) = 14
FROM public.avistamientos a
JOIN aut09f4g_avistamientos m
    ON m.id_avistamiento = a.id_avistamiento;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-08',
    'Catorce fotografias registradas',
    count(*) = 14
FROM public.fotografias f
JOIN aut09f4g_avistamientos m
    ON m.id_avistamiento = f.id_avistamiento;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-09',
    'Identificadores fotograficos completos',
    count(id_fotografia) = 14
    AND count(DISTINCT id_fotografia) = 14
FROM aut09f4g_avistamientos;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-10',
    'Relacion correcta con animales',
    count(*) = 14
FROM public.avistamientos a
JOIN aut09f4g_avistamientos m
    ON m.id_avistamiento = a.id_avistamiento
WHERE a.id_animal = m.id_animal;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-11',
    'Identidades de reportantes correctas',
    count(*) = 14
FROM public.avistamientos a
JOIN aut09f4g_avistamientos m
    ON m.id_avistamiento = a.id_avistamiento
WHERE a.id_usuario = m.id_reportante;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-12',
    'Responsables fotograficos correctos',
    count(*) = 14
FROM public.fotografias f
JOIN aut09f4g_avistamientos m
    ON m.id_fotografia = f.id_fotografia
WHERE f.subida_por = m.id_reportante;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-13',
    'Identificadores Cloudinary correctos',
    count(*) = 14
FROM public.fotografias f
JOIN aut09f4g_avistamientos m
    ON m.id_fotografia = f.id_fotografia
WHERE f.public_id_cloudinary = m.public_id_esperado;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-14',
    'URL fotograficas correctas',
    count(*) = 14
FROM public.fotografias f
JOIN aut09f4g_avistamientos m
    ON m.id_fotografia = f.id_fotografia
WHERE f.url_fotografia = m.url_esperada;

-- ============================================================
-- 09. Verificar clasificacion geografica
-- ============================================================

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-15',
    'Avistamientos dentro del campus',
    count(*) = 14
FROM public.avistamientos a
JOIN aut09f4g_avistamientos m
    ON m.id_avistamiento = a.id_avistamiento
WHERE a.dentro_campus IS TRUE;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-16',
    'Sectores geograficos correctos',
    count(*) = 14
FROM public.avistamientos a
JOIN aut09f4g_avistamientos m
    ON m.id_avistamiento = a.id_avistamiento
CROSS JOIN aut09f4g_geografia g
WHERE a.id_zona_detectada = g.id_zona
AND a.id_campus_detectado = g.id_campus;

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-17',
    'Avistamientos dentro de la zona habitual',
    count(*) = 14
FROM public.avistamientos a
JOIN aut09f4g_avistamientos m
    ON m.id_avistamiento = a.id_avistamiento
CROSS JOIN aut09f4g_geografia g
WHERE a.fuera_zona_habitual IS FALSE
AND a.id_zona_habitual_referencia = g.id_zona;

-- ============================================================
-- 10. Verificar ausencia de efectos secundarios
-- ============================================================

DO $integridad$
DECLARE

    v_tabla text;
    v_original jsonb;
    v_actual jsonb;
    v_codigo text;

BEGIN

    FOREACH v_tabla IN ARRAY ARRAY[
        'animales',
        'incidencias',
        'notificaciones',
        'coincidencias_fotograficas',
        'zonas'
    ]

    LOOP

        SELECT contenido
        INTO STRICT v_original
        FROM aut09f4g_estado_original
        WHERE tabla = v_tabla;

        EXECUTE format(
            'SELECT coalesce(
                jsonb_agg(
                    to_jsonb(t)
                    ORDER BY to_jsonb(t)
                ),
                ''[]''::jsonb
             )
             FROM public.%I t',
            v_tabla
        )
        INTO v_actual;

        v_codigo := CASE v_tabla
            WHEN 'animales' THEN 'PRE-AV-18'
            WHEN 'incidencias' THEN 'PRE-AV-19'
            WHEN 'notificaciones' THEN 'PRE-AV-20'
            WHEN 'coincidencias_fotograficas' THEN 'PRE-AV-21'
            WHEN 'zonas' THEN 'PRE-AV-22'
        END;

        INSERT INTO aut09f4g1_resultados
        VALUES (
            v_codigo,
            'Integridad de ' || v_tabla,
            v_original IS NOT DISTINCT FROM v_actual
        );

    END LOOP;

END;
$integridad$;

-- Verificar incremento exacto de avistamientos.

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-23',
    'Incremento exacto de catorce avistamientos',
    (
        SELECT count(*)
        FROM public.avistamientos
    ) = cantidad + 14
FROM aut09f4g_estado_original
WHERE tabla = 'avistamientos';

-- Verificar incremento exacto de fotografias.

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-24',
    'Incremento exacto de catorce fotografias',
    (
        SELECT count(*)
        FROM public.fotografias
    ) = cantidad + 14
FROM aut09f4g_estado_original
WHERE tabla = 'fotografias';

-- Verificar triggers habilitados.

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-25',
    'Seis triggers de proteccion habilitados',
    count(*) = 6
    AND bool_and(t.tgenabled IN ('O','A'))
FROM pg_trigger t
JOIN pg_class c
    ON c.oid = t.tgrelid
JOIN pg_namespace n
    ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
AND c.relname IN (
    'avistamientos',
    'fotografias',
    'coincidencias_fotograficas'
)
AND NOT t.tgisinternal;

-- Verificar RLS.

INSERT INTO aut09f4g1_resultados
SELECT
    'PRE-AV-26',
    'RLS habilitada en tres tablas',
    count(*) = 3
    AND bool_and(c.relrowsecurity)
FROM pg_class c
JOIN pg_namespace n
    ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
AND c.relname IN (
    'avistamientos',
    'fotografias',
    'coincidencias_fotograficas'
);

-- ============================================================
-- 11. Mostrar matriz preparada
-- ============================================================

SELECT
    m.codigo,
    m.codigo_ficha,
    m.tipo_reportante,
    m.revision_esperada,
    m.activo_esperado,
    m.eliminado_esperado,
    a.dentro_campus,
    a.fuera_zona_habitual,
    m.id_fotografia IS NOT NULL AS tiene_fotografia
FROM aut09f4g_avistamientos m
JOIN public.avistamientos a
    ON a.id_avistamiento = m.id_avistamiento
ORDER BY m.codigo;

-- ============================================================
-- 12. Mostrar resultados
-- ============================================================

SELECT
    codigo,
    descripcion,
    CASE
        WHEN aprobada THEN 'APROBADA'
        ELSE 'FALLIDA'
    END AS resultado
FROM aut09f4g1_resultados
ORDER BY codigo;

DO $resultados$
DECLARE

    v_total integer;
    v_aprobadas integer;
    v_fallidas integer;

BEGIN

    SELECT
        count(*),
        count(*) FILTER (
            WHERE aprobada IS TRUE
        ),
        count(*) FILTER (
            WHERE aprobada IS NOT TRUE
        )
    INTO
        v_total,
        v_aprobadas,
        v_fallidas
    FROM aut09f4g1_resultados;

    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'AUT-09F4G1: RESULTADOS';

    RAISE NOTICE
        'Comprobaciones ejecutadas: %',
        v_total;

    RAISE NOTICE
        'Comprobaciones aprobadas: %',
        v_aprobadas;

    RAISE NOTICE
        'Comprobaciones fallidas: %',
        v_fallidas;

    IF v_total <> 26
       OR v_aprobadas <> 26
       OR v_fallidas <> 0
    THEN

        RAISE EXCEPTION
            'AUT-09F4G1: Preparacion incorrecta.';

    END IF;

    RAISE NOTICE
        'AUT-09F4G1: PREPARACION CORRECTA';

    RAISE NOTICE
        '============================================';

END;
$resultados$;

-- ============================================================
-- 13. Limpiar contexto de autenticacion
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

-- La transaccion continua en AUT-09A.
-- El ejecutor principal realizara ROLLBACK.