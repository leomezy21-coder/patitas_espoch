-- =====================================================
-- PATITAS ESPOCH
-- AUT-09A: Preparacion de datos de visibilidad
-- Uso exclusivo en patitas_concurrencia
--
-- Este archivo debe ejecutarse dentro de una
-- transaccion controlada por el ejecutor principal.
-- =====================================================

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

    IF (SELECT count(*) FROM auth.users) <> 3
       OR (SELECT count(*) FROM public.animales) <> 2
       OR (SELECT count(*) FROM public.fotografias) <> 2
       OR (SELECT count(*) FROM public.comportamientos) <> 0
       OR (SELECT count(*) FROM public.vacunaciones) <> 0
       OR (SELECT count(*) FROM public.vacunas) <> 0
       OR (SELECT count(*) FROM public.avistamientos) <> 0
       OR (SELECT count(*) FROM public.incidencias) <> 2
       OR (SELECT count(*) FROM public.notificaciones) <> 8
       OR (SELECT count(*) FROM public.bitacora_archivo_animales) <> 1
    THEN
        RAISE EXCEPTION 'Los datos iniciales no coinciden.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.perfiles_usuario
        WHERE activo IS TRUE
          AND (
              (
                  id_usuario =
                    'a1000000-0000-4000-8000-000000000001'
                  AND id_rol = 3
              )
              OR
              (
                  id_usuario =
                    'a1000000-0000-4000-8000-000000000002'
                  AND id_rol = 2
              )
              OR
              (
                  id_usuario =
                    'a1000000-0000-4000-8000-000000000003'
                  AND id_rol = 1
              )
          )
    ) <> 3 THEN
        RAISE EXCEPTION 'Perfiles iniciales incorrectos.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.zonas
        WHERE id_zona =
            '2e032aef-1f0f-513b-ae24-f3296a3c959a'
          AND activa IS TRUE
          AND tipo = 'sector'
    ) THEN
        RAISE EXCEPTION 'Zona de prueba no disponible.';
    END IF;

    RAISE NOTICE 'A-01: APROBADA. Entorno verificado.';

END;
$validacion$;

-- =====================================================
-- 02. Guardar contenido original
-- =====================================================

CREATE TEMP TABLE aut09_estado_original (
    esquema text,
    tabla text,
    cantidad bigint,
    contenido jsonb
) ON COMMIT DROP;

DO $respaldo$

DECLARE
    v_tabla record;

BEGIN

    FOR v_tabla IN

        SELECT
            n.nspname AS esquema,
            c.relname AS tabla
        FROM pg_class c
        JOIN pg_namespace n
            ON n.oid = c.relnamespace
        WHERE (
            n.nspname IN ('public', 'privado')
            OR (
                n.nspname = 'auth'
                AND c.relname = 'users'
            )
        )
          AND c.relkind IN ('r', 'p')

    LOOP

        EXECUTE format(
            'INSERT INTO aut09_estado_original
             SELECT %L, %L, count(*),
             COALESCE(
                 jsonb_agg(
                     to_jsonb(t)
                     ORDER BY to_jsonb(t)::text
                 ),
                 ''[]''::jsonb
             )
             FROM %I.%I t',
            v_tabla.esquema,
            v_tabla.tabla,
            v_tabla.esquema,
            v_tabla.tabla
        );

    END LOOP;

    RAISE NOTICE
        'A-02: APROBADA. Estado original guardado.';

END;
$respaldo$;

-- =====================================================
-- 03. Definir fichas de prueba
-- =====================================================

CREATE TEMP TABLE aut09_fichas (
    codigo text PRIMARY KEY,
    id_animal uuid UNIQUE NOT NULL,
    nombre text NOT NULL,
    revision_esperada text NOT NULL,
    activo_esperado boolean NOT NULL,
    eliminado_esperado boolean NOT NULL
) ON COMMIT DROP;

INSERT INTO aut09_fichas VALUES

(
    'VIS-01',
    'a9000000-0000-4000-8000-000000000001',
    'VIS-01 Pendiente activa',
    'pendiente',
    true,
    false
),
(
    'VIS-02',
    'a9000000-0000-4000-8000-000000000002',
    'VIS-02 Aprobada activa',
    'aprobada',
    true,
    false
),
(
    'VIS-03',
    'a9000000-0000-4000-8000-000000000003',
    'VIS-03 Rechazada activa',
    'rechazada',
    true,
    false
),
(
    'VIS-04',
    'a9000000-0000-4000-8000-000000000004',
    'VIS-04 Pendiente archivada',
    'pendiente',
    false,
    false
),
(
    'VIS-05',
    'a9000000-0000-4000-8000-000000000005',
    'VIS-05 Aprobada archivada',
    'aprobada',
    false,
    false
),
(
    'VIS-06',
    'a9000000-0000-4000-8000-000000000006',
    'VIS-06 Rechazada archivada',
    'rechazada',
    false,
    false
),
(
    'VIS-07',
    'a9000000-0000-4000-8000-000000000007',
    'VIS-07 Eliminada',
    'aprobada',
    false,
    true
);

-- =====================================================
-- 04. Crear segundo usuario general
-- =====================================================

INSERT INTO auth.users (
    id,
    email
)
VALUES (
    'a1000000-0000-4000-8000-000000000004',
    'visibilidad.general@espoch.edu.ec'
);

UPDATE public.perfiles_usuario
SET
    activo = true,
    id_rol = 1
WHERE id_usuario =
    'a1000000-0000-4000-8000-000000000004';

DO $usuario$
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
            'No se pudo preparar el segundo usuario.';
    END IF;

    RAISE NOTICE
        'A-03: APROBADA. Segundo usuario general creado.';

END;
$usuario$;

-- =====================================================
-- 05. Registrar animales y fotografias
-- =====================================================

DO $registro$

DECLARE

    v_ficha record;

    v_propietario uuid :=
        'a1000000-0000-4000-8000-000000000003';

BEGIN

    FOR v_ficha IN

        SELECT *
        FROM aut09_fichas
        ORDER BY codigo

    LOOP

        SET LOCAL ROLE service_role;

        PERFORM public.registrar_animal_con_foto(
            v_propietario,
            v_ficha.id_animal,
            v_ficha.nombre,
            'Perro',
            '',
            'Macho',
            'Animal ficticio para pruebas AUT-09.',
            'https://res.cloudinary.com/prueba/image/upload/'
                || v_ficha.codigo || '.png',
            'patitas_espoch/animales/'
                || v_propietario::text
                || '/'
                || v_ficha.id_animal::text
        );

        RESET ROLE;

        RAISE NOTICE
            'Animal registrado: %',
            v_ficha.codigo;

    END LOOP;

    IF (
        SELECT count(*)
        FROM public.animales a
        JOIN aut09_fichas f
            ON f.id_animal = a.id_animal
        WHERE a.registrado_por = v_propietario
          AND a.activo IS TRUE
          AND a.eliminado IS FALSE
          AND a.revision_administrativa = 'pendiente'
    ) <> 7 THEN
        RAISE EXCEPTION
            'Los animales no se registraron correctamente.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.fotografias p
        JOIN aut09_fichas f
            ON f.id_animal = p.id_animal
        WHERE p.subida_por = v_propietario
          AND p.id_avistamiento IS NULL
    ) <> 7 THEN
        RAISE EXCEPTION
            'Las fotografias no se registraron correctamente.';
    END IF;

    RAISE NOTICE
        'A-04: APROBADA. Siete animales y fotografias creados.';

END;
$registro$;

-- =====================================================
-- 06. Evaluar comportamiento y vacunacion
-- =====================================================

DO $evaluaciones$

DECLARE

    v_ficha record;

    v_personal uuid :=
        'a1000000-0000-4000-8000-000000000002';

    v_fecha date :=
        (now() AT TIME ZONE 'America/Guayaquil')::date;

BEGIN

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_personal::text,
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
            'sub', v_personal,
            'role', 'authenticated'
        )::text,
        true
    );

    FOR v_ficha IN

        SELECT *
        FROM aut09_fichas
        ORDER BY codigo

    LOOP

        SET LOCAL ROLE authenticated;

        IF auth.uid() IS DISTINCT FROM v_personal THEN
            RAISE EXCEPTION 'Identidad incorrecta.';
        END IF;

        PERFORM public.validar_comportamiento_animal(
            v_ficha.id_animal,
            'favorable',
            'Evaluacion ficticia de comportamiento.',
            'Recomendacion ficticia AUT-09.'
        );

        PERFORM public.validar_vacunacion_animal(
            v_ficha.id_animal,
            'favorable',
            'Vacunacion ficticia AUT-09.',
            NULL::uuid,
            'Vacuna ficticia AUT-09',
            v_fecha,
            v_fecha + 365
        );

        RESET ROLE;

        RAISE NOTICE
            'Evaluaciones registradas: %',
            v_ficha.codigo;

    END LOOP;

    IF (
        SELECT count(*)
        FROM public.comportamientos c
        JOIN aut09_fichas f
            ON f.id_animal = c.id_animal
        WHERE c.estado_validacion = 'favorable'
          AND c.actualizado_por = v_personal
    ) <> 7 THEN
        RAISE EXCEPTION
            'Evaluaciones de comportamiento incorrectas.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.vacunaciones v
        JOIN aut09_fichas f
            ON f.id_animal = v.id_animal
        WHERE v.registrado_por = v_personal
          AND v.fecha_aplicacion = v_fecha
    ) <> 7 THEN
        RAISE EXCEPTION
            'Registros de vacunacion incorrectos.';
    END IF;

    IF (SELECT count(*) FROM public.vacunas) <> 1 THEN
        RAISE EXCEPTION
            'Catalogo de vacunas incorrecto.';
    END IF;

    RAISE NOTICE
        'A-05: APROBADA. Siete comportamientos registrados.';

    RAISE NOTICE
        'A-06: APROBADA. Siete vacunaciones registradas.';

    RAISE NOTICE
        'A-07: APROBADA. Una vacuna creada en el catalogo.';

END;
$evaluaciones$;

-- =====================================================
-- 07. Asignar zonas y realizar revisiones
-- =====================================================

DO $administracion$

DECLARE

    v_ficha record;

    v_admin uuid :=
        'a1000000-0000-4000-8000-000000000001';

    v_zona uuid :=
        '2e032aef-1f0f-513b-ae24-f3296a3c959a';

BEGIN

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

    FOR v_ficha IN

        SELECT *
        FROM aut09_fichas
        ORDER BY codigo

    LOOP

        SET LOCAL ROLE authenticated;

        IF auth.uid() IS DISTINCT FROM v_admin THEN
            RAISE EXCEPTION 'Identidad incorrecta.';
        END IF;

        PERFORM public.asignar_zona_habitual(
            v_ficha.id_animal,
            v_zona,
            NULL::uuid
        );

        IF v_ficha.revision_esperada = 'aprobada' THEN

            PERFORM public.revisar_registro_animal(
                v_ficha.id_animal,
                'aprobada',
                'Aprobacion ficticia AUT-09.'
            );

        ELSIF v_ficha.revision_esperada = 'rechazada' THEN

            PERFORM public.revisar_registro_animal(
                v_ficha.id_animal,
                'rechazada',
                'Rechazo ficticio AUT-09.'
            );

        END IF;

        RESET ROLE;

    END LOOP;

    IF (
        SELECT count(*)
        FROM public.animales a
        JOIN aut09_fichas f
            ON f.id_animal = a.id_animal
        WHERE a.id_zona_habitual = v_zona
    ) <> 7 THEN
        RAISE EXCEPTION 'Asignaciones de zona incorrectas.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.animales a
        JOIN aut09_fichas f
            ON f.id_animal = a.id_animal
        WHERE a.revision_administrativa
            IS DISTINCT FROM f.revision_esperada
    ) THEN
        RAISE EXCEPTION 'Estados de revision incorrectos.';
    END IF;

    RAISE NOTICE
        'A-08: APROBADA. Siete zonas habituales asignadas.';

    RAISE NOTICE
        'A-09: APROBADA. Revisiones administrativas correctas.';

END;
$administracion$;

-- =====================================================
-- Preparacion opcional de avistamientos historicos.
-- Solo se ejecuta desde AUT-09F4G.
-- =====================================================

\if :{?aut09_preparar_avistamientos}
    \if :aut09_preparar_avistamientos

        \ir 09f4g1_preparar_avistamientos.sql

    \endif
\endif

-- =====================================================
-- 08. Archivar y eliminar fichas
-- =====================================================

DO $ciclo_vida$

DECLARE

    v_ficha record;

    v_admin uuid :=
        'a1000000-0000-4000-8000-000000000001';

BEGIN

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

    FOR v_ficha IN

        SELECT *
        FROM aut09_fichas
        WHERE activo_esperado IS FALSE
        ORDER BY codigo

    LOOP

        SET LOCAL ROLE authenticated;

        PERFORM public.archivar_ficha_animal(
            v_ficha.id_animal
        );

        RESET ROLE;

        RAISE NOTICE
            'Ficha archivada: %',
            v_ficha.codigo;

    END LOOP;

    IF (
        SELECT count(*)
        FROM public.bitacora_archivo_animales b
        JOIN aut09_fichas f
            ON f.id_animal = b.id_animal
    ) <> 4 THEN
        RAISE EXCEPTION 'Bitacora de archivo incorrecta.';
    END IF;

    RAISE NOTICE
        'A-10: APROBADA. Cuatro fichas archivadas.';

    SET LOCAL ROLE authenticated;

    PERFORM public.eliminar_ficha_animal(
        'a9000000-0000-4000-8000-000000000007',
        'Eliminacion ficticia para pruebas de visibilidad.',
        'ELIMINAR'
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal =
            'a9000000-0000-4000-8000-000000000007'
          AND eliminado IS TRUE
          AND activo IS FALSE
          AND eliminado_por = v_admin
    ) THEN
        RAISE EXCEPTION 'Eliminacion logica incorrecta.';
    END IF;

    RAISE NOTICE
        'A-11: APROBADA. Eliminacion logica registrada.';

END;
$ciclo_vida$;

-- =====================================================
-- 09. Verificar todos los datos preparados
-- =====================================================

RESET ROLE;

DO $verificacion$

DECLARE

    v_modo_avistamientos boolean := false;

    v_avistamientos_adicionales bigint := 0;
    v_fotografias_adicionales bigint := 0;

    v_avistamientos_esperados bigint := 0;
    v_fotografias_esperadas bigint := 9;

    v_total_preparacion bigint;
    v_aprobadas_preparacion bigint;

    v_control record;
    v_cantidad_actual bigint;

BEGIN

    -- =================================================
    -- 01. Identificar escenario de ejecucion
    -- =================================================

    v_modo_avistamientos :=
        to_regclass(
            'pg_temp.aut09f4g_avistamientos'
        ) IS NOT NULL;

    IF v_modo_avistamientos THEN

        IF to_regclass(
            'pg_temp.aut09f4g1_resultados'
        ) IS NULL THEN

            RAISE EXCEPTION
                'No existen los resultados de AUT-09F4G1.';

        END IF;

        SELECT
            count(*),
            count(*) FILTER (
                WHERE aprobada IS TRUE
            )
        INTO
            v_total_preparacion,
            v_aprobadas_preparacion
        FROM pg_temp.aut09f4g1_resultados;

        IF v_total_preparacion <> 26
           OR v_aprobadas_preparacion <> 26
        THEN

            RAISE EXCEPTION
                'AUT-09F4G1 no tiene las 26 comprobaciones aprobadas.';

        END IF;

        SELECT count(*)
        INTO v_avistamientos_adicionales
        FROM pg_temp.aut09f4g_avistamientos;

        SELECT count(DISTINCT id_fotografia)
        INTO v_fotografias_adicionales
        FROM pg_temp.aut09f4g_avistamientos;

        IF v_avistamientos_adicionales <> 14
           OR v_fotografias_adicionales <> 14
        THEN

            RAISE EXCEPTION
                'La matriz historica debe contener 14 avistamientos y 14 fotografias.';

        END IF;

        v_avistamientos_esperados :=
            v_avistamientos_adicionales;

        v_fotografias_esperadas :=
            9 + v_fotografias_adicionales;

        RAISE NOTICE
            'MODO AUT-09A: AVISTAMIENTOS HISTORICOS';

    ELSE

        RAISE NOTICE
            'MODO AUT-09A: HABITUAL';

    END IF;

    -- =================================================
    -- 02. Verificar estados finales de las fichas
    -- =================================================

    IF EXISTS (
        SELECT 1
        FROM aut09_fichas f
        LEFT JOIN public.animales a
            ON a.id_animal = f.id_animal
        WHERE a.id_animal IS NULL
           OR a.revision_administrativa
                IS DISTINCT FROM f.revision_esperada
           OR a.activo
                IS DISTINCT FROM f.activo_esperado
           OR a.eliminado
                IS DISTINCT FROM f.eliminado_esperado
    ) THEN

        RAISE EXCEPTION
            'Los estados finales no coinciden.';

    END IF;

    -- =================================================
    -- 03. Verificar cantidades finales
    -- =================================================

    FOR v_control IN

        SELECT *
        FROM (
            VALUES
                ('auth', 'users', 4::bigint),
                ('public', 'animales', 9::bigint),
                (
                    'public',
                    'fotografias',
                    v_fotografias_esperadas
                ),
                (
                    'public',
                    'avistamientos',
                    v_avistamientos_esperados
                ),
                ('public', 'comportamientos', 7::bigint),
                ('public', 'vacunas', 1::bigint),
                ('public', 'vacunaciones', 7::bigint),
                ('public', 'bitacora_archivo_animales', 5::bigint),
                ('public', 'zonas', 19::bigint),
                ('public', 'incidencias', 2::bigint)

        ) AS controles(
            esquema,
            tabla,
            esperado
        )

    LOOP

        EXECUTE format(
            'SELECT count(*) FROM %I.%I',
            v_control.esquema,
            v_control.tabla
        )
        INTO v_cantidad_actual;

        RAISE NOTICE
            'CONTROL FINAL | %.% | Esperado: % | Actual: %',
            v_control.esquema,
            v_control.tabla,
            v_control.esperado,
            v_cantidad_actual;

        IF v_cantidad_actual
            IS DISTINCT FROM v_control.esperado
        THEN

            RAISE EXCEPTION
                'Cantidad incorrecta en %.%: esperado %, obtenido %.',
                v_control.esquema,
                v_control.tabla,
                v_control.esperado,
                v_cantidad_actual;

        END IF;

    END LOOP;

    -- =================================================
    -- 04. Verificar relaciones historicas
    -- =================================================

    IF v_modo_avistamientos THEN

        IF EXISTS (
            SELECT 1
            FROM pg_temp.aut09f4g_avistamientos m
            LEFT JOIN public.avistamientos a
                ON a.id_avistamiento = m.id_avistamiento
            LEFT JOIN public.fotografias f
                ON f.id_fotografia = m.id_fotografia
            WHERE a.id_avistamiento IS NULL
               OR f.id_fotografia IS NULL
               OR a.id_animal
                    IS DISTINCT FROM m.id_animal
               OR a.id_usuario
                    IS DISTINCT FROM m.id_reportante
               OR f.id_avistamiento
                    IS DISTINCT FROM m.id_avistamiento
               OR f.subida_por
                    IS DISTINCT FROM m.id_reportante
               OR f.public_id_cloudinary
                    IS DISTINCT FROM m.public_id_esperado
               OR f.url_fotografia
                    IS DISTINCT FROM m.url_esperada
        ) THEN

            RAISE EXCEPTION
                'Los registros historicos no se conservaron correctamente.';

        END IF;

        RAISE NOTICE
            'INTEGRIDAD HISTORICA: 14 avistamientos y 14 fotografias conservados.';

    END IF;

    -- =================================================
    -- 05. Mostrar resultados finales
    -- =================================================

    RAISE NOTICE
        'A-12: APROBADA. Estados y cantidades correctos.';

    RAISE NOTICE
        '====================================';

    RAISE NOTICE
        'AUT-09A: PREPARACION COMPLETADA';

    RAISE NOTICE
        'Comprobaciones aprobadas: 12/12';

    RAISE NOTICE
        'Usuarios disponibles: 4';

    RAISE NOTICE
        'Animales de prueba nuevos: 7';

    RAISE NOTICE
        'Fotografias totales: %',
        v_fotografias_esperadas;

    RAISE NOTICE
        'Avistamientos totales: %',
        v_avistamientos_esperados;

    RAISE NOTICE
        '====================================';

END;
$verificacion$;

-- =====================================================
-- 10. Mostrar matriz de datos preparados
-- =====================================================

SELECT
    f.codigo,
    a.nombre,
    a.revision_administrativa,
    a.activo,
    a.eliminado,
    a.estado_vacunacion,
    c.estado_validacion AS comportamiento
FROM aut09_fichas f
JOIN public.animales a
    ON a.id_animal = f.id_animal
LEFT JOIN public.comportamientos c
    ON c.id_animal = a.id_animal
ORDER BY f.codigo;

-- No ejecutar COMMIT ni ROLLBACK en este archivo.
-- La transaccion pertenece al ejecutor principal.