-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4C: Privacidad del identificador Cloudinary
-- ============================================================
-- Uso exclusivo en patitas_concurrencia.
-- Requiere AUT-09A y AUT-09F4A.
-- No realiza conexiones externas.
-- La transaccion pertenece al ejecutor AUT-09.
-- ============================================================

\echo ====================================
\echo AUT-09F4C: PRIVACIDAD PUBLIC_ID
\echo ====================================

RESET ROLE;

-- 01. Validar entorno.

DO $$
BEGIN
    IF current_database() <> 'patitas_concurrencia'
       OR current_user <> 'postgres'
    THEN
        RAISE EXCEPTION 'Entorno incorrecto';
    END IF;

    IF to_regclass('pg_temp.aut09f4_fotografias') IS NULL
    THEN
        RAISE EXCEPTION 'Ejecutar primero AUT-09F4A';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4_fotografias
    ) <> 7 THEN
        RAISE EXCEPTION 'Matriz fotografica incompleta';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4a_resultados
        WHERE aprobada
    ) <> 16 THEN
        RAISE EXCEPTION 'Preparacion fotografica incorrecta';
    END IF;
END;
$$;

-- 02. Conservar estado original.

CREATE TEMP TABLE aut09f4c_fotos_originales
ON COMMIT DROP AS
SELECT * FROM public.fotografias;

CREATE TEMP TABLE aut09f4c_perfiles_originales
ON COMMIT DROP AS
SELECT * FROM public.perfiles_usuario;

CREATE TEMP TABLE aut09f4c_roles_originales
ON COMMIT DROP AS
SELECT * FROM public.usuario_roles;

-- 03. Resultados.

CREATE TEMP TABLE aut09f4c_resultados (
    perfil text NOT NULL,
    ficha text NOT NULL,
    filas_visibles integer,
    public_id_obtenido text,
    identidad_propia_expuesta boolean,
    identidad_ajena_expuesta boolean,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 04. Ejecutar pruebas.

DO $pruebas$
DECLARE
    v_perfil record;
    v_foto record;

    v_filas integer;
    v_public_id text;

    v_identidad_propia boolean;
    v_identidad_ajena boolean;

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
                'authenticated', 1, 1, true
            ),
            (
                'General no propietario',
                'a1000000-0000-4000-8000-000000000004'::uuid,
                'authenticated', 1, 1, true
            ),
            (
                'Personal autorizado',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                'authenticated', 2, 2, true
            ),
            (
                'Administrador',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                'authenticated', 3, 3, true
            ),
            (
                'Anonimo',
                NULL::uuid,
                'anon', 0, 0, false
            ),
            (
                'Usuario inactivo',
                'a1000000-0000-4000-8000-000000000003'::uuid,
                'authenticated', 1, 1, false
            ),
            (
                'Administrador como general',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                'authenticated', 1, 3, true
            ),
            (
                'Personal como general',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                'authenticated', 1, 2, true
            )
        ) AS p(
            nombre,
            usuario,
            rol_bd,
            rol_prueba,
            rol_original,
            activo
        )

    LOOP

        RESET ROLE;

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

        -- Preparar contexto inactivo.

        IF v_perfil.nombre = 'Usuario inactivo' THEN
            UPDATE public.perfiles_usuario
            SET activo = false
            WHERE id_usuario = v_perfil.usuario;
        END IF;

        -- Cambiar rol mediante RPC.

        IF v_perfil.rol_prueba <>
           v_perfil.rol_original
        THEN
            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_prueba::smallint
            );

            RESET ROLE;
        END IF;

        -- Validar perfil.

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

            SELECT *
            FROM pg_temp.aut09f4_fotografias
            ORDER BY codigo

        LOOP

            RESET ROLE;

            v_filas := 0;
            v_public_id := NULL;

            v_identidad_propia := false;
            v_identidad_ajena := false;

            v_sqlstate := NULL;
            v_error := NULL;

            v_resultado := NULL;
            v_detalle := NULL;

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
                RAISE EXCEPTION 'RLS no esta activa';
            END IF;

            -- Consultar identificador interno.

            BEGIN

                SELECT
                    count(*)::integer,
                    max(f.public_id_cloudinary)
                INTO
                    v_filas,
                    v_public_id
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

            -- Comprobar identidad incluida en la ruta.

            IF v_public_id IS NOT NULL
               AND v_foto.responsable_esperado IS NOT NULL
               AND position(
                   v_foto.responsable_esperado::text
                   IN v_public_id
               ) > 0
            THEN

                IF v_foto.responsable_esperado =
                   v_perfil.usuario
                THEN
                    v_identidad_propia := true;
                ELSE
                    v_identidad_ajena := true;
                END IF;

            END IF;

            -- Clasificar resultados.

            IF v_sqlstate IS NOT NULL
               AND v_sqlstate <> '42501'
            THEN

                v_resultado := 'FALLIDA';
                v_detalle :=
                    v_sqlstate || ': ' || v_error;

            ELSIF v_sqlstate = '42501' THEN

                v_resultado := 'APROBADA';
                v_detalle :=
                    'Permiso de columna denegado';

            ELSIF v_filas > 1 THEN

                v_resultado := 'FALLIDA';
                v_detalle :=
                    'Fotografia duplicada';

            ELSIF v_public_id IS NOT NULL
               AND v_public_id IS DISTINCT FROM
                   v_foto.public_id_esperado
            THEN

                v_resultado := 'FALLIDA';
                v_detalle :=
                    'Identificador inesperado';

            ELSIF v_public_id IS NOT NULL THEN

                v_resultado := 'HALLAZGO';

                IF v_identidad_ajena THEN

                    v_detalle :=
                        'Public ID visible con UUID ajeno';

                ELSIF v_identidad_propia THEN

                    v_detalle :=
                        'Public ID visible con UUID propio';

                ELSE

                    v_detalle :=
                        'Identificador interno visible';

                END IF;

            ELSE

                v_resultado := 'APROBADA';
                v_detalle :=
                    'Identificador interno protegido';

            END IF;

            INSERT INTO pg_temp.aut09f4c_resultados
            VALUES (
                v_perfil.nombre,
                v_foto.codigo,
                v_filas,
                v_public_id,
                v_identidad_propia,
                v_identidad_ajena,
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
        SELECT * FROM aut09f4c_fotos_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f4c_fotos_originales
        EXCEPT
        SELECT * FROM public.fotografias
    )
    THEN
        RAISE EXCEPTION 'Fotografias modificadas';
    END IF;

    IF EXISTS (
        SELECT * FROM public.perfiles_usuario
        EXCEPT
        SELECT * FROM aut09f4c_perfiles_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f4c_perfiles_originales
        EXCEPT
        SELECT * FROM public.perfiles_usuario
    )
    THEN
        RAISE EXCEPTION 'Perfiles modificados';
    END IF;

    IF EXISTS (
        SELECT * FROM public.usuario_roles
        EXCEPT
        SELECT * FROM aut09f4c_roles_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f4c_roles_originales
        EXCEPT
        SELECT * FROM public.usuario_roles
    )
    THEN
        RAISE EXCEPTION 'Roles modificados';
    END IF;

    RAISE NOTICE 'AUT-09F4C: Integridad verificada';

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
FROM pg_temp.aut09f4c_resultados
GROUP BY perfil
ORDER BY perfil;

-- 07. Mostrar hallazgos.

SELECT
    perfil,
    ficha,
    filas_visibles,
    identidad_propia_expuesta,
    identidad_ajena_expuesta,
    resultado,
    detalle
FROM pg_temp.aut09f4c_resultados
WHERE resultado <> 'APROBADA'
ORDER BY perfil, ficha;

-- 08. Resumen.

DO $resumen$
DECLARE
    v_total integer;
    v_aprobadas integer;
    v_hallazgos integer;
    v_fallidas integer;
    v_propias integer;
    v_ajenas integer;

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
        ),
        count(*) FILTER (
            WHERE identidad_propia_expuesta
        ),
        count(*) FILTER (
            WHERE identidad_ajena_expuesta
        )
    INTO
        v_total,
        v_aprobadas,
        v_hallazgos,
        v_fallidas,
        v_propias,
        v_ajenas
    FROM pg_temp.aut09f4c_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F4C: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE 'UUID propios expuestos: %', v_propias;
    RAISE NOTICE 'UUID ajenos expuestos: %', v_ajenas;
    RAISE NOTICE '====================================';

    IF v_total <> 56 OR v_fallidas > 0 THEN
        RAISE EXCEPTION 'AUT-09F4C requiere revision';
    END IF;

    IF v_hallazgos > 0 THEN
        RAISE NOTICE
            'AUT-09F4C COMPLETADA CON HALLAZGOS';
    ELSE
        RAISE NOTICE
            'AUT-09F4C: TODAS LAS PRUEBAS APROBADAS';
    END IF;

END;
$resumen$;

-- 09. Limpiar contexto.

RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '', true);
SELECT set_config('request.jwt.claim.role', '', true);
SELECT set_config('request.jwt.claims', '{}', true);

-- No ejecutar COMMIT ni ROLLBACK aqui.