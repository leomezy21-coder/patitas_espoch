-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4B: Privacidad del responsable de fotografias
-- ============================================================
-- Uso exclusivo en patitas_concurrencia.
-- Requiere AUT-09A y AUT-09F4A.
-- Utiliza roles efectivos y JWT simulados.
-- No realiza conexiones externas.
-- ============================================================

\echo ====================================
\echo AUT-09F4B: PRIVACIDAD DE SUBIDA_POR
\echo ====================================

RESET ROLE;

-- 01. Verificar entorno.

DO $$
BEGIN

    IF current_database() <> 'patitas_concurrencia'
       OR current_user <> 'postgres'
    THEN
        RAISE EXCEPTION 'Entorno incorrecto';
    END IF;

    IF to_regclass('pg_temp.aut09f4_fotografias')
       IS NULL
    THEN
        RAISE EXCEPTION
            'Ejecutar primero AUT-09F4A';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4_fotografias
    ) <> 7 THEN
        RAISE EXCEPTION
            'Se esperaban siete fotografias';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4a_resultados
        WHERE aprobada
    ) <> 16 THEN
        RAISE EXCEPTION
            'Preparacion fotografica incompleta';
    END IF;

    RAISE NOTICE
        'AUT-09F4B: Entorno verificado';

END;
$$;

-- 02. Conservar estado inicial.

CREATE TEMP TABLE aut09f4b_fotografias_originales
ON COMMIT DROP AS
SELECT * FROM public.fotografias;

CREATE TEMP TABLE aut09f4b_perfiles_originales
ON COMMIT DROP AS
SELECT * FROM public.perfiles_usuario;

CREATE TEMP TABLE aut09f4b_roles_originales
ON COMMIT DROP AS
SELECT * FROM public.usuario_roles;

-- 03. Tabla de resultados.

CREATE TEMP TABLE aut09f4b_resultados (
    perfil text NOT NULL,
    ficha text NOT NULL,
    id_fotografia uuid NOT NULL,
    responsable uuid,
    identidad_permitida boolean NOT NULL,
    filas_visibles integer,
    identidad_obtenida uuid,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 04. Ejecutar pruebas.

DO $pruebas$
DECLARE

    v_perfil record;
    v_foto record;

    v_permitido boolean;
    v_filas integer;
    v_identidad uuid;

    v_sqlstate text;
    v_error text;

    v_resultado text;
    v_detalle text;

BEGIN

    FOR v_perfil IN

        SELECT *
        FROM (
            VALUES
            (
                'General propietario',
                'a1000000-0000-4000-8000-000000000003'::uuid,
                'authenticated',
                1, 1, true
            ),
            (
                'General no propietario',
                'a1000000-0000-4000-8000-000000000004'::uuid,
                'authenticated',
                1, 1, true
            ),
            (
                'Personal autorizado',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                'authenticated',
                2, 2, true
            ),
            (
                'Administrador',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                'authenticated',
                3, 3, true
            ),
            (
                'Anonimo',
                NULL::uuid,
                'anon',
                0, 0, false
            ),
            (
                'Usuario inactivo',
                'a1000000-0000-4000-8000-000000000003'::uuid,
                'authenticated',
                1, 1, false
            ),
            (
                'Administrador como general',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                'authenticated',
                1, 3, true
            ),
            (
                'Personal como general',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                'authenticated',
                1, 2, true
            )

        ) AS perfiles(
            nombre,
            usuario,
            rol_bd,
            rol_prueba,
            rol_original,
            activo
        )

    LOOP

        RESET ROLE;

        -- Configurar identidad.

        PERFORM set_config(
            'request.jwt.claim.sub',
            coalesce(v_perfil.usuario::text, ''),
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

        -- Preparar cuenta inactiva.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = false
            WHERE id_usuario = v_perfil.usuario;

        END IF;

        -- Cambiar rol seleccionado mediante RPC.

        IF v_perfil.rol_prueba <>
           v_perfil.rol_original
        THEN

            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_prueba::smallint
            );

            RESET ROLE;

        END IF;

        -- Validar contexto.

        IF v_perfil.usuario IS NOT NULL
           AND NOT EXISTS (
               SELECT 1
               FROM public.perfiles_usuario
               WHERE id_usuario = v_perfil.usuario
                 AND id_rol = v_perfil.rol_prueba
                 AND activo = v_perfil.activo
           )
        THEN

            RAISE EXCEPTION
                'Contexto incorrecto: %',
                v_perfil.nombre;

        END IF;

        -- Evaluar siete fotografias.

        FOR v_foto IN

            SELECT
                m.codigo,
                m.id_fotografia,
                m.id_animal,
                m.responsable_esperado,
                m.propietario_ficha,
                a.activo,
                a.eliminado,
                a.revision_administrativa

            FROM pg_temp.aut09f4_fotografias m

            JOIN public.animales a
                ON a.id_animal = m.id_animal

            ORDER BY m.codigo

        LOOP

            RESET ROLE;

            v_filas := 0;
            v_identidad := NULL;

            v_sqlstate := NULL;
            v_error := NULL;

            v_resultado := NULL;
            v_detalle := NULL;

            -- Politica esperada.
            -- Para acceso directo, una cuenta general
            -- solo consulta identidad propia en una
            -- fotografia de ficha aprobada y activa.

            v_permitido := coalesce(

                v_perfil.usuario IS NOT NULL

                AND v_perfil.activo

                AND NOT v_foto.eliminado

                AND (

                    v_perfil.rol_prueba IN (2, 3)

                    OR (

                        v_foto.responsable_esperado =
                            v_perfil.usuario

                        AND v_foto.activo

                        AND v_foto.revision_administrativa =
                            'aprobada'

                    )

                ),

                false
            );

            -- Aplicar rol real de PostgreSQL.

            EXECUTE format(
                'SET LOCAL ROLE %I',
                v_perfil.rol_bd
            );

            IF current_user <> v_perfil.rol_bd
               OR auth.uid()
                  IS DISTINCT FROM v_perfil.usuario
            THEN

                RAISE EXCEPTION
                    'Identidad de sesion incorrecta';

            END IF;

            IF NOT row_security_active(
                'public.fotografias'::regclass
            ) THEN

                RAISE EXCEPTION
                    'RLS no esta activa';

            END IF;

            -- Consultar identidad directamente.

            BEGIN

                SELECT
                    count(*)::integer,
                    (
                        array_agg(f.subida_por)
                    )[1]

                INTO
                    v_filas,
                    v_identidad

                FROM public.fotografias f

                WHERE f.id_fotografia =
                    v_foto.id_fotografia;

            EXCEPTION
                WHEN OTHERS THEN

                    GET STACKED DIAGNOSTICS
                        v_sqlstate = RETURNED_SQLSTATE,
                        v_error = MESSAGE_TEXT;

            END;

            RESET ROLE;

            -- Clasificar resultado.

            IF v_sqlstate IS NOT NULL
               AND v_sqlstate <> '42501'
            THEN

                v_resultado := 'FALLIDA';

                v_detalle :=
                    v_sqlstate || ': ' || v_error;

            ELSIF v_sqlstate = '42501' THEN

                IF v_permitido THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Identidad autorizada no disponible';

                ELSE

                    v_resultado := 'APROBADA';

                    v_detalle :=
                        'Acceso correctamente denegado';

                END IF;

            ELSIF v_filas > 1 THEN

                v_resultado := 'FALLIDA';

                v_detalle :=
                    'Fotografia duplicada inesperadamente';

            ELSIF v_permitido THEN

                IF v_filas = 1
                   AND v_identidad IS NOT DISTINCT FROM
                       v_foto.responsable_esperado
                THEN

                    v_resultado := 'APROBADA';

                    v_detalle :=
                        'Identidad autorizada correcta';

                ELSE

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Identidad autorizada no disponible';

                END IF;

            ELSIF v_identidad IS NOT NULL THEN

                v_resultado := 'HALLAZGO';

                IF v_identidad =
                   v_perfil.usuario
                THEN

                    v_detalle :=
                        'Identidad propia visible fuera '
                        || 'del contexto autorizado';

                ELSE

                    v_detalle :=
                        'Identidad ajena visible fuera '
                        || 'del contexto autorizado';

                END IF;

            ELSE

                v_resultado := 'APROBADA';

                v_detalle :=
                    'Identidad correctamente protegida';

            END IF;

            INSERT INTO pg_temp.aut09f4b_resultados
            VALUES (
                v_perfil.nombre,
                v_foto.codigo,
                v_foto.id_fotografia,
                v_foto.responsable_esperado,
                v_permitido,
                v_filas,
                v_identidad,
                v_resultado,
                v_detalle
            );

            RAISE NOTICE
                '% | % | % | %',
                v_resultado,
                v_perfil.nombre,
                v_foto.codigo,
                v_detalle;

        END LOOP;

        -- Restaurar rol seleccionado.

        IF v_perfil.rol_prueba <>
           v_perfil.rol_original
        THEN

            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_original::smallint
            );

            RESET ROLE;

        END IF;

        -- Restaurar cuenta activa.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = true
            WHERE id_usuario = v_perfil.usuario;

        END IF;

    END LOOP;

END;
$pruebas$;

-- 05. Verificar integridad.

DO $integridad$
BEGIN

    IF EXISTS (
        SELECT * FROM public.fotografias
        EXCEPT
        SELECT * FROM aut09f4b_fotografias_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f4b_fotografias_originales
        EXCEPT
        SELECT * FROM public.fotografias
    )
    THEN
        RAISE EXCEPTION
            'Fotografias modificadas';
    END IF;

    IF EXISTS (
        SELECT * FROM public.perfiles_usuario
        EXCEPT
        SELECT * FROM aut09f4b_perfiles_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f4b_perfiles_originales
        EXCEPT
        SELECT * FROM public.perfiles_usuario
    )
    THEN
        RAISE EXCEPTION
            'Perfiles modificados';
    END IF;

    IF EXISTS (
        SELECT * FROM public.usuario_roles
        EXCEPT
        SELECT * FROM aut09f4b_roles_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f4b_roles_originales
        EXCEPT
        SELECT * FROM public.usuario_roles
    )
    THEN
        RAISE EXCEPTION
            'Asignaciones modificadas';
    END IF;

    RAISE NOTICE
        'AUT-09F4B: Integridad verificada';

END;
$integridad$;

-- 06. Resultados por perfil.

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

FROM pg_temp.aut09f4b_resultados

GROUP BY perfil

ORDER BY perfil;

-- 07. Mostrar hallazgos.

SELECT
    perfil,
    ficha,
    identidad_permitida,
    filas_visibles,
    responsable,
    identidad_obtenida,
    resultado,
    detalle

FROM pg_temp.aut09f4b_resultados

WHERE resultado <> 'APROBADA'

ORDER BY perfil, ficha;

-- 08. Resumen final.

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

    FROM pg_temp.aut09f4b_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F4B: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 56 THEN

        RAISE EXCEPTION
            'Cantidad de pruebas incorrecta';

    END IF;

    IF v_fallidas > 0 THEN

        RAISE EXCEPTION
            'AUT-09F4B requiere revision';

    END IF;

    IF v_hallazgos > 0 THEN

        RAISE NOTICE
            'AUT-09F4B COMPLETADA CON HALLAZGOS';

    ELSE

        RAISE NOTICE
            'AUT-09F4B: TODAS LAS PRUEBAS APROBADAS';

    END IF;

END;
$resumen$;

-- 09. Limpiar contexto.

RESET ROLE;

SELECT set_config(
    'request.jwt.claim.sub', '', true
);

SELECT set_config(
    'request.jwt.claim.role', '', true
);

SELECT set_config(
    'request.jwt.claims', '{}', true
);

-- La transaccion pertenece al ejecutor AUT-09.
-- No ejecutar COMMIT ni ROLLBACK aqui.