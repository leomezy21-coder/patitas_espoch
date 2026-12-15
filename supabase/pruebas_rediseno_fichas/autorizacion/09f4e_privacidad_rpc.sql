-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4E: Privacidad fotografica mediante RPC
-- ============================================================
-- Uso exclusivo en patitas_concurrencia.
-- Requiere AUT-09A y AUT-09F4A.
-- No realiza conexiones externas.
-- ============================================================

\echo ====================================
\echo AUT-09F4E: PRIVACIDAD MEDIANTE RPC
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

CREATE TEMP TABLE aut09f4e_fotos_originales
ON COMMIT DROP AS
SELECT * FROM public.fotografias;

CREATE TEMP TABLE aut09f4e_animales_originales
ON COMMIT DROP AS
SELECT * FROM public.animales;

CREATE TEMP TABLE aut09f4e_perfiles_originales
ON COMMIT DROP AS
SELECT * FROM public.perfiles_usuario;

CREATE TEMP TABLE aut09f4e_roles_originales
ON COMMIT DROP AS
SELECT * FROM public.usuario_roles;

-- 03. Tabla de resultados.

CREATE TEMP TABLE aut09f4e_resultados (
    perfil text NOT NULL,
    modalidad text NOT NULL,
    ficha text NOT NULL,
    acceso_permitido boolean NOT NULL,
    ficha_visible boolean NOT NULL,
    url_visible boolean NOT NULL,
    identidad_propia boolean NOT NULL,
    identidad_ajena boolean NOT NULL,
    public_id_expuesto boolean NOT NULL,
    responsable_expuesto boolean NOT NULL,
    acceso_indebido boolean NOT NULL,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 04. Ejecutar pruebas.

DO $pruebas$
DECLARE
    v_perfil record;
    v_foto record;
    v_modalidad text;

    v_listado jsonb;
    v_json jsonb;
    v_url text;

    v_permitido boolean;
    v_visible boolean;
    v_url_visible boolean;

    v_propia boolean;
    v_ajena boolean;

    v_public_id boolean;
    v_responsable boolean;
    v_indebido boolean;

    v_sqlstate text;
    v_error text;

    v_listado_sqlstate text;
    v_listado_error text;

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

        IF v_perfil.nombre = 'Usuario inactivo' THEN
            UPDATE public.perfiles_usuario
            SET activo = false
            WHERE id_usuario = v_perfil.usuario;
        END IF;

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

        -- Ejecutar listado una vez por perfil.

        v_listado := NULL;
        v_listado_sqlstate := NULL;
        v_listado_error := NULL;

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

        BEGIN

            SELECT to_jsonb(
                public.listar_fichas_animales(false)
            )
            INTO v_listado;

        EXCEPTION
            WHEN OTHERS THEN
                GET STACKED DIAGNOSTICS
                    v_listado_sqlstate = RETURNED_SQLSTATE,
                    v_listado_error = MESSAGE_TEXT;
        END;

        RESET ROLE;

        IF v_listado_sqlstate IS NULL
           AND jsonb_typeof(v_listado)
               IS DISTINCT FROM 'array'
        THEN
            RAISE EXCEPTION
                'Formato inesperado de listado';
        END IF;

        -- Evaluar las siete fichas.

        FOR v_foto IN

            SELECT
                m.*,
                a.activo,
                a.eliminado,
                a.revision_administrativa,
                a.registrado_por AS propietario

            FROM pg_temp.aut09f4_fotografias m

            JOIN public.animales a
                ON a.id_animal = m.id_animal

            ORDER BY m.codigo

        LOOP

            -- Politica esperada de acceso mediante RPC.

            v_permitido := coalesce(

                v_perfil.usuario IS NOT NULL
                AND v_perfil.activo
                AND NOT v_foto.eliminado

                AND (
                    v_perfil.rol_prueba IN (2, 3)

                    OR v_foto.propietario =
                       v_perfil.usuario

                    OR (
                        v_foto.activo
                        AND v_foto.revision_administrativa =
                            'aprobada'
                    )
                ),

                false
            );

            FOREACH v_modalidad IN ARRAY
                ARRAY['Listado', 'Detalle']

            LOOP

                RESET ROLE;

                v_json := NULL;
                v_url := NULL;

                v_sqlstate := NULL;
                v_error := NULL;

                v_visible := false;
                v_url_visible := false;

                v_propia := false;
                v_ajena := false;

                v_public_id := false;
                v_responsable := false;
                v_indebido := false;

                v_resultado := NULL;
                v_detalle := NULL;

                IF v_modalidad = 'Listado' THEN

                    v_sqlstate := v_listado_sqlstate;
                    v_error := v_listado_error;

                    IF v_sqlstate IS NULL THEN

                        SELECT elemento
                        INTO v_json

                        FROM jsonb_array_elements(
                            v_listado
                        ) AS x(elemento)

                        WHERE elemento ->> 'id_animal' =
                            v_foto.id_animal::text;

                    END IF;

                ELSE

                    EXECUTE format(
                        'SET LOCAL ROLE %I',
                        v_perfil.rol_bd
                    );

                    IF current_user <> v_perfil.rol_bd
                       OR auth.uid()
                          IS DISTINCT FROM v_perfil.usuario
                    THEN
                        RAISE EXCEPTION
                            'Identidad incorrecta';
                    END IF;

                    BEGIN

                        SELECT to_jsonb(
                            public.obtener_ficha_animal(
                                v_foto.id_animal
                            )
                        )
                        INTO v_json;

                    EXCEPTION
                        WHEN OTHERS THEN
                            GET STACKED DIAGNOSTICS
                                v_sqlstate = RETURNED_SQLSTATE,
                                v_error = MESSAGE_TEXT;
                    END;

                    RESET ROLE;

                END IF;

                -- Analizar respuesta JSON.

                v_visible := coalesce(
                    jsonb_typeof(v_json) = 'object',
                    false
                );

                IF v_visible THEN

                    v_url := v_json ->> 'url_fotografia';

                    v_url_visible :=
                        v_url IS NOT NULL;

                    v_public_id := coalesce(
                        v_json ->> 'public_id_cloudinary'
                            IS NOT NULL,
                        false
                    );

                    v_responsable := coalesce(
                        v_json ->> 'subida_por'
                            IS NOT NULL,
                        false
                    );

                    IF v_url_visible
                       AND v_foto.responsable_esperado
                           IS NOT NULL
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

                END IF;

                v_indebido :=
                    v_visible AND NOT v_permitido;

                -- Clasificar resultado.

                IF v_sqlstate IS NOT NULL
                   AND v_sqlstate <> '42501'
                THEN

                    v_resultado := 'FALLIDA';
                    v_detalle :=
                        v_sqlstate || ': ' || v_error;

                ELSIF v_visible
                   AND (
                       v_json ->> 'id_animal'
                   ) IS DISTINCT FROM
                       v_foto.id_animal::text
                THEN

                    v_resultado := 'FALLIDA';
                    v_detalle :=
                        'Identificador de ficha incorrecto';

                ELSIF v_url_visible
                   AND v_url IS DISTINCT FROM
                       v_foto.url_esperada
                THEN

                    v_resultado := 'FALLIDA';
                    v_detalle :=
                        'URL fotografica inesperada';

                ELSIF v_indebido THEN

                    v_resultado := 'HALLAZGO';
                    v_detalle :=
                        'Ficha visible sin autorizacion';

                    IF v_url_visible THEN
                        v_detalle := v_detalle
                            || ' con URL fotografica';
                    END IF;

                ELSIF v_permitido AND NOT v_visible THEN

                    v_resultado := 'HALLAZGO';
                    v_detalle :=
                        'Ficha autorizada no disponible';

                ELSIF v_permitido AND NOT v_url_visible THEN

                    v_resultado := 'HALLAZGO';
                    v_detalle :=
                        'URL autorizada no disponible';

                ELSIF v_public_id THEN

                    v_resultado := 'HALLAZGO';
                    v_detalle :=
                        'RPC expone identificador Cloudinary';

                ELSIF v_responsable THEN

                    v_resultado := 'HALLAZGO';
                    v_detalle :=
                        'RPC expone responsable fotografico';

                ELSIF v_propia OR v_ajena THEN

                    v_resultado := 'HALLAZGO';

                    IF v_ajena THEN
                        v_detalle :=
                            'URL contiene UUID ajeno';
                    ELSE
                        v_detalle :=
                            'URL contiene UUID propio';
                    END IF;

                ELSE

                    v_resultado := 'APROBADA';
                    v_detalle :=
                        'Privacidad fotografica correcta';

                END IF;

                INSERT INTO pg_temp.aut09f4e_resultados
                VALUES (
                    v_perfil.nombre,
                    v_modalidad,
                    v_foto.codigo,
                    v_permitido,
                    v_visible,
                    v_url_visible,
                    v_propia,
                    v_ajena,
                    v_public_id,
                    v_responsable,
                    v_indebido,
                    v_resultado,
                    v_detalle
                );

                RAISE NOTICE
                    '% | % | % | % | %',
                    v_resultado,
                    v_perfil.nombre,
                    v_modalidad,
                    v_foto.codigo,
                    v_detalle;

            END LOOP;

        END LOOP;

        -- Restaurar contexto original.

        IF v_perfil.rol_prueba <>
           v_perfil.rol_original
        THEN
            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_original::smallint
            );

            RESET ROLE;
        END IF;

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
DECLARE
    v_tabla record;
    v_diferencias boolean;
BEGIN

    FOR v_tabla IN

        SELECT *
        FROM (
            VALUES
            (
                'fotografias',
                'aut09f4e_fotos_originales'
            ),
            (
                'animales',
                'aut09f4e_animales_originales'
            ),
            (
                'perfiles_usuario',
                'aut09f4e_perfiles_originales'
            ),
            (
                'usuario_roles',
                'aut09f4e_roles_originales'
            )
        ) AS t(tabla, respaldo)

    LOOP

        EXECUTE format(
            'SELECT EXISTS (
                SELECT * FROM public.%I
                EXCEPT
                SELECT * FROM pg_temp.%I
            ) OR EXISTS (
                SELECT * FROM pg_temp.%I
                EXCEPT
                SELECT * FROM public.%I
            )',
            v_tabla.tabla,
            v_tabla.respaldo,
            v_tabla.respaldo,
            v_tabla.tabla
        )
        INTO v_diferencias;

        IF v_diferencias THEN
            RAISE EXCEPTION
                'Integridad comprometida: %',
                v_tabla.tabla;
        END IF;

        RAISE NOTICE
            'Integridad correcta: %',
            v_tabla.tabla;

    END LOOP;

END;
$integridad$;

-- 06. Resultados por perfil y modalidad.

SELECT
    perfil,
    modalidad,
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
FROM pg_temp.aut09f4e_resultados
GROUP BY perfil, modalidad
ORDER BY perfil, modalidad;

-- 07. Mostrar hallazgos.

SELECT *
FROM pg_temp.aut09f4e_resultados
WHERE resultado <> 'APROBADA'
ORDER BY perfil, modalidad, ficha;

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

    v_public_ids integer;
    v_responsables integer;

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
            WHERE public_id_expuesto
        ),
        count(*) FILTER (
            WHERE responsable_expuesto
        )

    INTO
        v_total,
        v_aprobadas,
        v_hallazgos,
        v_fallidas,
        v_propias,
        v_ajenas,
        v_indebidos,
        v_public_ids,
        v_responsables

    FROM pg_temp.aut09f4e_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F4E: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE 'UUID propios expuestos: %', v_propias;
    RAISE NOTICE 'UUID ajenos expuestos: %', v_ajenas;
    RAISE NOTICE 'Fichas visibles indebidamente: %',
        v_indebidos;
    RAISE NOTICE 'Public ID expuestos directamente: %',
        v_public_ids;
    RAISE NOTICE 'Responsables expuestos directamente: %',
        v_responsables;
    RAISE NOTICE '====================================';

    IF v_total <> 112 OR v_fallidas > 0 THEN
        RAISE EXCEPTION 'AUT-09F4E requiere revision';
    END IF;

    IF v_hallazgos > 0 THEN
        RAISE NOTICE
            'AUT-09F4E COMPLETADA CON HALLAZGOS';
    ELSE
        RAISE NOTICE
            'AUT-09F4E: TODAS LAS PRUEBAS APROBADAS';
    END IF;

END;
$resumen$;

-- 09. Limpiar contexto.

RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '', true);
SELECT set_config('request.jwt.claim.role', '', true);
SELECT set_config('request.jwt.claims', '{}', true);

-- No ejecutar COMMIT ni ROLLBACK aqui.