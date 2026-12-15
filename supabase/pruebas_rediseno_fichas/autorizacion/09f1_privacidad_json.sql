-- =====================================================
-- PATITAS ESPOCH
-- AUT-09F1: Privacidad de identidades en respuestas JSON
-- Uso exclusivo en patitas_concurrencia
-- =====================================================

RESET ROLE;

-- 01. Validar entorno.

DO $validacion$
BEGIN
    IF current_database() <> 'patitas_concurrencia'
       OR current_user <> 'postgres'
    THEN
        RAISE EXCEPTION 'Entorno incorrecto.';
    END IF;

    IF to_regclass('pg_temp.aut09_fichas') IS NULL THEN
        RAISE EXCEPTION 'Ejecuta primero AUT-09A.';
    END IF;

    IF (SELECT count(*) FROM aut09_fichas) <> 7 THEN
        RAISE EXCEPTION 'Fichas de prueba incompletas.';
    END IF;

    IF (SELECT count(*) FROM auth.users) <> 4 THEN
        RAISE EXCEPTION 'Usuarios de prueba incompletos.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM aut09_fichas f
        JOIN public.animales a
            ON a.id_animal = f.id_animal
        WHERE f.codigo = 'VIS-02'
          AND a.activo IS TRUE
          AND a.eliminado IS FALSE
          AND a.revision_administrativa = 'aprobada'
    ) THEN
        RAISE EXCEPTION 'Ficha VIS-02 incorrecta.';
    END IF;

    RAISE NOTICE 'AUT-09F1: Entorno verificado.';
END;
$validacion$;

-- 02. Tabla temporal de resultados.

CREATE TEMP TABLE aut09f1_resultados (
    perfil text NOT NULL,
    mecanismo text NOT NULL,
    campo text NOT NULL,
    esperado text,
    obtenido text,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 03. Tabla de identidades reales.

CREATE TEMP TABLE aut09f1_identidades (
    campo text PRIMARY KEY,
    identidad uuid
) ON COMMIT DROP;

-- Obtener las identidades directamente de la BD.
-- No depender de UUID de actores supuestos.

DO $identidades$
DECLARE
    v_animal uuid;
BEGIN
    SELECT id_animal
    INTO STRICT v_animal
    FROM aut09_fichas
    WHERE codigo = 'VIS-02';

    IF (
        SELECT count(*)
        FROM public.vacunaciones
        WHERE id_animal = v_animal
    ) <> 1 THEN
        RAISE EXCEPTION
            'Se esperaba exactamente una vacunacion.';
    END IF;

    INSERT INTO aut09f1_identidades
    SELECT 'registrado_por', registrado_por
    FROM public.animales
    WHERE id_animal = v_animal

    UNION ALL

    SELECT 'revisado_por', revisado_por
    FROM public.animales
    WHERE id_animal = v_animal

    UNION ALL

    SELECT
        'vacunacion_validada_por',
        vacunacion_validada_por
    FROM public.animales
    WHERE id_animal = v_animal

    UNION ALL

    SELECT
        'comportamiento_validado_por',
        actualizado_por
    FROM public.comportamientos
    WHERE id_animal = v_animal

    UNION ALL

    SELECT
        'vacunaciones.registrado_por',
        registrado_por
    FROM public.vacunaciones
    WHERE id_animal = v_animal

    UNION ALL

    SELECT
        'vacunaciones.actualizado_por',
        actualizado_por
    FROM public.vacunaciones
    WHERE id_animal = v_animal;

    IF (
        SELECT count(*)
        FROM aut09f1_identidades
    ) <> 6 THEN
        RAISE EXCEPTION
            'Identidades de prueba incompletas.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM aut09f1_identidades
        WHERE identidad IS NULL
          AND campo <> 'vacunaciones.actualizado_por'
    ) THEN
        RAISE EXCEPTION
            'Identidad obligatoria ausente.';
    END IF;

    RAISE NOTICE
        'AUT-09F1: Identidades originales verificadas.';
END;
$identidades$;

SELECT *
FROM aut09f1_identidades
ORDER BY campo;

-- 04. Evaluar privacidad.

DO $privacidad$
DECLARE
    v_perfil record;
    v_campo record;

    v_animal uuid;
    v_mecanismo text;

    v_respuesta jsonb;
    v_listado jsonb;
    v_vacunacion jsonb;

    v_esperado text;
    v_obtenido text;

    v_resultado text;
    v_detalle text;

    v_existe_campo boolean;
    v_coincidencias integer;

BEGIN
    SELECT id_animal
    INTO STRICT v_animal
    FROM aut09_fichas
    WHERE codigo = 'VIS-02';

    FOR v_perfil IN
        SELECT *
        FROM (
            VALUES
            (
                'General propietario',
                'a1000000-0000-4000-8000-000000000003'::uuid,
                1,
                1
            ),
            (
                'General no propietario',
                'a1000000-0000-4000-8000-000000000004'::uuid,
                1,
                1
            ),
            (
                'Personal autorizado',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                2,
                2
            ),
            (
                'Administrador',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                3,
                3
            ),
            (
                'Administrador como general',
                'a1000000-0000-4000-8000-000000000001'::uuid,
                1,
                3
            ),
            (
                'Personal como general',
                'a1000000-0000-4000-8000-000000000002'::uuid,
                1,
                2
            )
        ) AS perfiles(
            nombre,
            usuario,
            rol_prueba,
            rol_original
        )
    LOOP

        -- Configurar identidad simulada.

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_perfil.usuario::text,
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
                'sub', v_perfil.usuario,
                'role', 'authenticated'
            )::text,
            true
        );

        -- Cambiar rol mediante la RPC real.

        IF v_perfil.rol_prueba
           <> v_perfil.rol_original
        THEN
            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_prueba::smallint
            );

            RESET ROLE;
        END IF;

        -- Verificar rol seleccionado.

        IF NOT EXISTS (
            SELECT 1
            FROM public.perfiles_usuario
            WHERE id_usuario = v_perfil.usuario
              AND id_rol = v_perfil.rol_prueba
              AND activo IS TRUE
        ) THEN
            RAISE EXCEPTION
                'Perfil incorrecto: %',
                v_perfil.nombre;
        END IF;

        FOREACH v_mecanismo IN ARRAY ARRAY[
            'DETALLE',
            'LISTADO'
        ]
        LOOP

            v_respuesta := NULL;
            v_listado := NULL;
            v_vacunacion := NULL;

            SET LOCAL ROLE authenticated;

            IF current_user <> 'authenticated'
               OR auth.uid()
                   IS DISTINCT FROM v_perfil.usuario
            THEN
                RAISE EXCEPTION
                    'Identidad de sesion incorrecta.';
            END IF;

            IF v_mecanismo = 'DETALLE' THEN

                SELECT to_jsonb(
                    public.obtener_ficha_animal(
                        v_animal
                    )
                )
                INTO v_respuesta;

            ELSE

                SELECT to_jsonb(
                    public.listar_fichas_animales(false)
                )
                INTO v_listado;

                IF jsonb_typeof(v_listado)
                   IS DISTINCT FROM 'array'
                THEN
                    RAISE EXCEPTION
                        'Listado JSON incorrecto.';
                END IF;

                SELECT count(*)
                INTO v_coincidencias
                FROM jsonb_array_elements(v_listado) e
                WHERE e->>'id_animal' = v_animal::text;

                IF v_coincidencias <> 1 THEN
                    RAISE EXCEPTION
                        'Ficha ausente o duplicada.';
                END IF;

                SELECT e
                INTO v_respuesta
                FROM jsonb_array_elements(v_listado) e
                WHERE e->>'id_animal' = v_animal::text;

            END IF;

            RESET ROLE;

            -- Verificar estructura JSON.

            IF jsonb_typeof(v_respuesta)
               IS DISTINCT FROM 'object'
            THEN
                RAISE EXCEPTION
                    'Respuesta JSON incorrecta.';
            END IF;

            IF v_respuesta->>'id_animal'
               IS DISTINCT FROM v_animal::text
            THEN
                RAISE EXCEPTION
                    'Identificador incorrecto.';
            END IF;

            IF jsonb_typeof(
                v_respuesta->'vacunaciones'
            ) IS DISTINCT FROM 'array'
            THEN
                RAISE EXCEPTION
                    'Historial de vacunacion incorrecto.';
            END IF;

            IF jsonb_array_length(
                v_respuesta->'vacunaciones'
            ) <> 1 THEN
                RAISE EXCEPTION
                    'Cantidad de vacunaciones incorrecta.';
            END IF;

            v_vacunacion :=
                v_respuesta->'vacunaciones'->0;

            IF jsonb_typeof(v_vacunacion)
               IS DISTINCT FROM 'object'
            THEN
                RAISE EXCEPTION
                    'Vacunacion JSON incorrecta.';
            END IF;

            -- Evaluar los seis campos.

            FOR v_campo IN
                SELECT *
                FROM aut09f1_identidades
                ORDER BY campo
            LOOP

                v_esperado := NULL;
                v_obtenido := NULL;
                v_resultado := NULL;
                v_detalle := NULL;

                -- Identidad visible para staff
                -- o cuando pertenece al usuario actual.

                IF v_perfil.rol_prueba IN (2, 3)
                   OR v_campo.identidad = v_perfil.usuario
                THEN
                    v_esperado :=
                        v_campo.identidad::text;
                END IF;

                -- Extraer campo JSON.

                IF v_campo.campo LIKE 'vacunaciones.%'
                THEN

                    v_existe_campo :=
                        v_vacunacion ?
                        split_part(v_campo.campo, '.', 2);

                    v_obtenido :=
                        v_vacunacion->>
                        split_part(v_campo.campo, '.', 2);

                ELSE

                    v_existe_campo :=
                        v_respuesta ? v_campo.campo;

                    v_obtenido :=
                        v_respuesta->>v_campo.campo;

                END IF;

                -- Clasificar resultados.

                IF NOT v_existe_campo THEN

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'Campo JSON obligatorio ausente.';

                ELSIF v_obtenido
                      IS NOT DISTINCT FROM v_esperado
                THEN

                    v_resultado := 'APROBADA';

                    IF v_campo.identidad IS NULL THEN
                        v_detalle :=
                            'Identidad original nula; '
                            || 'sin evidencia de ocultamiento.';
                    ELSIF v_esperado IS NULL THEN
                        v_detalle :=
                            'Identidad ajena protegida.';
                    ELSE
                        v_detalle :=
                            'Identidad autorizada visible.';
                    END IF;

                ELSIF v_esperado IS NULL
                      AND v_obtenido IS NOT NULL
                THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Identidad no autorizada expuesta.';

                ELSIF v_esperado IS NOT NULL
                      AND v_obtenido IS NULL
                THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Identidad autorizada restringida.';

                ELSE

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'Identidad devuelta incorrecta.';

                END IF;

                INSERT INTO aut09f1_resultados
                VALUES (
                    v_perfil.nombre,
                    v_mecanismo,
                    v_campo.campo,
                    v_esperado,
                    v_obtenido,
                    v_resultado,
                    v_detalle
                );

                RAISE NOTICE
                    '% | % | % | % | %',
                    v_resultado,
                    v_perfil.nombre,
                    v_mecanismo,
                    v_campo.campo,
                    v_detalle;

            END LOOP;

        END LOOP;

        -- Restaurar rol original.

        IF v_perfil.rol_prueba
           <> v_perfil.rol_original
        THEN

            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_original::smallint
            );

            RESET ROLE;

        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM public.perfiles_usuario
            WHERE id_usuario = v_perfil.usuario
              AND id_rol = v_perfil.rol_original
              AND activo IS TRUE
        ) THEN
            RAISE EXCEPTION
                'Rol original no restaurado.';
        END IF;

    END LOOP;
END;
$privacidad$;

-- 05. Resultados por perfil.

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
FROM aut09f1_resultados
GROUP BY perfil
ORDER BY perfil;

-- Resultados por mecanismo.

SELECT
    mecanismo,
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
FROM aut09f1_resultados
GROUP BY mecanismo
ORDER BY mecanismo;

-- Mostrar hallazgos y fallos.

SELECT *
FROM aut09f1_resultados
WHERE resultado <> 'APROBADA'
ORDER BY perfil, mecanismo, campo;

-- Identificar comprobaciones con identidad original nula.

SELECT
    r.campo,
    count(*) AS comprobaciones_sin_identidad_original
FROM aut09f1_resultados r
JOIN aut09f1_identidades i
    ON i.campo = r.campo
WHERE i.identidad IS NULL
GROUP BY r.campo;

-- 06. Resumen final.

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
    FROM aut09f1_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F1: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 72 THEN
        RAISE EXCEPTION
            'Cantidad de pruebas incorrecta.';
    END IF;

    IF v_fallidas > 0 THEN
        RAISE EXCEPTION
            'AUT-09F1 requiere revision.';
    END IF;

    IF v_hallazgos > 0 THEN
        RAISE NOTICE
            'AUT-09F1 COMPLETADA CON HALLAZGOS.';
    ELSE
        RAISE NOTICE
            'AUT-09F1: TODAS LAS PRUEBAS APROBADAS.';
    END IF;
END;
$resumen$;

-- 07. Limpiar identidad simulada.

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

-- La transaccion pertenece al ejecutor principal.
-- No ejecutar COMMIT ni ROLLBACK aqui.