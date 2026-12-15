-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4D: Privacidad de URL fotograficas
-- ============================================================
-- Uso exclusivo en patitas_concurrencia.
-- Requiere AUT-09A y AUT-09F4A.
-- No realiza solicitudes HTTP ni conexiones externas.
-- La transaccion pertenece al ejecutor AUT-09.
-- ============================================================

\echo ====================================
\echo AUT-09F4D: PRIVACIDAD DE URL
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
        RAISE EXCEPTION 'Preparacion incorrecta';
    END IF;

END;
$$;

-- 02. Conservar estado original.

CREATE TEMP TABLE aut09f4d_fotos_originales
ON COMMIT DROP AS
SELECT * FROM public.fotografias;

CREATE TEMP TABLE aut09f4d_perfiles_originales
ON COMMIT DROP AS
SELECT * FROM public.perfiles_usuario;

CREATE TEMP TABLE aut09f4d_roles_originales
ON COMMIT DROP AS
SELECT * FROM public.usuario_roles;

-- 03. Tabla de resultados.

CREATE TEMP TABLE aut09f4d_resultados (
    perfil text NOT NULL,
    ficha text NOT NULL,
    url_permitida boolean NOT NULL,
    filas_visibles integer,
    url_visible boolean NOT NULL,
    identidad_propia boolean NOT NULL,
    identidad_ajena boolean NOT NULL,
    acceso_indebido boolean NOT NULL,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 04. Ejecutar pruebas.

DO $pruebas$
DECLARE

    v_perfil record;
    v_foto record;

    v_permitida boolean;
    v_filas integer;
    v_url text;

    v_visible boolean;
    v_propia boolean;
    v_ajena boolean;
    v_indebido boolean;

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

        -- Preparar usuario inactivo.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = false
            WHERE id_usuario = v_perfil.usuario;

        END IF;

        -- Cambiar rol seleccionado.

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

        -- Evaluar las siete fotografias.

        FOR v_foto IN

            SELECT
                m.*,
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
            v_url := NULL;

            v_visible := false;
            v_propia := false;
            v_ajena := false;
            v_indebido := false;

            v_sqlstate := NULL;
            v_error := NULL;

            v_resultado := NULL;
            v_detalle := NULL;

            -- Politica esperada de acceso directo.

            v_permitida := coalesce(

                v_perfil.usuario IS NOT NULL

                AND v_perfil.activo

                AND NOT v_foto.eliminado

                AND (

                    v_perfil.rol_prueba IN (2, 3)

                    OR (

                        v_foto.activo

                        AND v_foto.revision_administrativa =
                            'aprobada'

                    )

                ),

                false
            );

            -- Aplicar rol real.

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

            -- Consultar URL.

            BEGIN

                SELECT
                    count(*)::integer,
                    max(f.url_fotografia)

                INTO
                    v_filas,
                    v_url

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

            -- Analizar la URL obtenida.

            v_visible := v_url IS NOT NULL;

            v_indebido :=
                v_visible AND NOT v_permitida;

            IF v_visible
               AND v_foto.responsable_esperado IS NOT NULL
               AND position(
                   v_foto.responsable_esperado::text
                   IN v_url
               ) > 0
            THEN

                IF v_foto.responsable_esperado =
                   v_perfil.usuario
                THEN

                    v_propia := true;

                ELSE

                    v_ajena := true;

                END IF;

            END IF;

            -- Clasificar resultado.

            IF v_sqlstate IS NOT NULL
               AND v_sqlstate <> '42501'
            THEN

                v_resultado := 'FALLIDA';

                v_detalle :=
                    v_sqlstate || ': ' || v_error;

            ELSIF v_filas > 1 THEN

                v_resultado := 'FALLIDA';

                v_detalle :=
                    'Fotografia duplicada';

            ELSIF v_visible
               AND v_url IS DISTINCT FROM
                   v_foto.url_esperada
            THEN

                v_resultado := 'FALLIDA';

                v_detalle :=
                    'URL inesperada';

            ELSIF v_indebido THEN

                v_resultado := 'HALLAZGO';

                v_detalle :=
                    'URL visible de ficha no autorizada';

                IF v_ajena THEN

                    v_detalle := v_detalle
                        || ' con UUID ajeno';

                ELSIF v_propia THEN

                    v_detalle := v_detalle
                        || ' con UUID propio';

                END IF;

            ELSIF v_permitida AND NOT v_visible THEN

                v_resultado := 'HALLAZGO';

                v_detalle :=
                    'URL autorizada no disponible';

            ELSIF v_visible
               AND (v_propia OR v_ajena)
            THEN

                v_resultado := 'HALLAZGO';

                IF v_ajena THEN

                    v_detalle :=
                        'URL autorizada contiene UUID ajeno';

                ELSE

                    v_detalle :=
                        'URL autorizada contiene UUID propio';

                END IF;

            ELSE

                v_resultado := 'APROBADA';

                IF v_visible THEN

                    v_detalle :=
                        'URL autorizada sin UUID del responsable';

                ELSE

                    v_detalle :=
                        'URL correctamente protegida';

                END IF;

            END IF;

            INSERT INTO pg_temp.aut09f4d_resultados
            VALUES (
                v_perfil.nombre,
                v_foto.codigo,
                v_permitida,
                v_filas,
                v_visible,
                v_propia,
                v_ajena,
                v_indebido,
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
        SELECT * FROM aut09f4d_fotos_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f4d_fotos_originales
        EXCEPT
        SELECT * FROM public.fotografias
    )
    THEN
        RAISE EXCEPTION 'Fotografias modificadas';
    END IF;

    IF EXISTS (
        SELECT * FROM public.perfiles_usuario
        EXCEPT
        SELECT * FROM aut09f4d_perfiles_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f4d_perfiles_originales
        EXCEPT
        SELECT * FROM public.perfiles_usuario
    )
    THEN
        RAISE EXCEPTION 'Perfiles modificados';
    END IF;

    IF EXISTS (
        SELECT * FROM public.usuario_roles
        EXCEPT
        SELECT * FROM aut09f4d_roles_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f4d_roles_originales
        EXCEPT
        SELECT * FROM public.usuario_roles
    )
    THEN
        RAISE EXCEPTION 'Roles modificados';
    END IF;

    RAISE NOTICE 'AUT-09F4D: Integridad verificada';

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
    ) AS fallidas,

    count(*) FILTER (
        WHERE acceso_indebido
    ) AS accesos_indebidos

FROM pg_temp.aut09f4d_resultados

GROUP BY perfil

ORDER BY perfil;

-- 07. Mostrar hallazgos.

SELECT
    perfil,
    ficha,
    url_permitida,
    url_visible,
    identidad_propia,
    identidad_ajena,
    acceso_indebido,
    resultado,
    detalle

FROM pg_temp.aut09f4d_resultados

WHERE resultado <> 'APROBADA'

ORDER BY perfil, ficha;

-- 08. Resumen final.

DO $resumen$
DECLARE

    v_total integer;
    v_aprobadas integer;
    v_hallazgos integer;
    v_fallidas integer;

    v_propias integer;
    v_ajenas integer;
    v_indebidos integer;
    v_autorizadas_con_uuid integer;
    v_no_disponibles integer;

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
            WHERE identidad_propia
        ),

        count(*) FILTER (
            WHERE identidad_ajena
        ),

        count(*) FILTER (
            WHERE acceso_indebido
        ),

        count(*) FILTER (
            WHERE url_permitida
            AND url_visible
            AND (identidad_propia OR identidad_ajena)
        ),

        count(*) FILTER (
            WHERE url_permitida
            AND NOT url_visible
        )

    INTO
        v_total,
        v_aprobadas,
        v_hallazgos,
        v_fallidas,
        v_propias,
        v_ajenas,
        v_indebidos,
        v_autorizadas_con_uuid,
        v_no_disponibles

    FROM pg_temp.aut09f4d_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F4D: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;

    RAISE NOTICE
        'UUID propios expuestos: %', v_propias;

    RAISE NOTICE
        'UUID ajenos expuestos: %', v_ajenas;

    RAISE NOTICE
        'Accesos indebidos a URL: %', v_indebidos;

    RAISE NOTICE
        'URL autorizadas con UUID: %',
        v_autorizadas_con_uuid;

    RAISE NOTICE
        'URL autorizadas no disponibles: %',
        v_no_disponibles;

    RAISE NOTICE '====================================';

    IF v_total <> 56 OR v_fallidas > 0 THEN

        RAISE EXCEPTION
            'AUT-09F4D requiere revision';

    END IF;

    IF v_hallazgos > 0 THEN

        RAISE NOTICE
            'AUT-09F4D COMPLETADA CON HALLAZGOS';

    ELSE

        RAISE NOTICE
            'AUT-09F4D: TODAS LAS PRUEBAS APROBADAS';

    END IF;

END;
$resumen$;

-- 09. Limpiar contexto.

RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '', true);
SELECT set_config('request.jwt.claim.role', '', true);
SELECT set_config('request.jwt.claims', '{}', true);

-- No ejecutar COMMIT ni ROLLBACK aqui.