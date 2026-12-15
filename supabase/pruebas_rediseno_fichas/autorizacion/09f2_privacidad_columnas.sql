-- =====================================================
-- PATITAS ESPOCH
-- AUT-09F2: Privacidad de columnas sensibles
-- Uso exclusivo en patitas_concurrencia
-- =====================================================

RESET ROLE;

-- 01. Verificar entorno.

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
          AND a.zona_habitual_asignada_por IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Ficha VIS-02 incorrecta.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM aut09_fichas f
        JOIN public.animales a
            ON a.id_animal = f.id_animal
        WHERE f.codigo = 'VIS-07'
          AND a.eliminado IS TRUE
          AND a.eliminado_por IS NOT NULL
          AND a.motivo_eliminacion IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'Ficha VIS-07 incorrecta.';
    END IF;

    RAISE NOTICE 'AUT-09F2: Entorno verificado.';
END;
$validacion$;

-- 02. Columnas evaluadas.

CREATE TEMP TABLE aut09f2_columnas (
    tabla text NOT NULL,
    columna text NOT NULL,
    PRIMARY KEY (tabla, columna)
) ON COMMIT DROP;

INSERT INTO aut09f2_columnas
VALUES
    ('animales', 'registrado_por'),
    ('animales', 'revisado_por'),
    ('animales', 'vacunacion_validada_por'),
    ('animales', 'zona_habitual_asignada_por'),
    ('animales', 'eliminado_por'),
    ('animales', 'motivo_eliminacion'),
    ('comportamientos', 'actualizado_por'),
    ('vacunaciones', 'registrado_por'),
    ('vacunaciones', 'actualizado_por');

-- 03. Tabla temporal de resultados.

CREATE TEMP TABLE aut09f2_resultados (
    perfil text NOT NULL,
    rol_bd text NOT NULL,
    codigo text NOT NULL,
    tabla text NOT NULL,
    columna text NOT NULL,
    permiso_select boolean NOT NULL,
    estado_acceso text NOT NULL,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 04. Evaluar permisos efectivos.

DO $pruebas$
DECLARE
    v_perfil record;
    v_ficha record;
    v_columna record;

    v_permiso boolean;
    v_estado text;
    v_resultado text;
    v_detalle text;

    v_valor text;
    v_original text;
    v_filas bigint;
    v_original_filas bigint;

    v_sqlstate text;
    v_error text;
    v_consulta text;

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
                'a1000000-0000-4000-8000-000000000004'::uuid,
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

        -- Configurar identidad de prueba.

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

        -- Desactivar temporalmente el usuario inactivo.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = false
            WHERE id_usuario = v_perfil.usuario;

        END IF;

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

        -- Verificar perfil.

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
                'Perfil incorrecto: %',
                v_perfil.nombre;

        END IF;

        FOR v_ficha IN
            SELECT *
            FROM aut09_fichas
            WHERE codigo IN ('VIS-02', 'VIS-07')
            ORDER BY codigo
        LOOP

            FOR v_columna IN
                SELECT *
                FROM aut09f2_columnas
                ORDER BY tabla, columna
            LOOP

                RESET ROLE;

                v_valor := NULL;
                v_original := NULL;
                v_filas := 0;
                v_original_filas := 0;
                v_sqlstate := NULL;
                v_error := NULL;
                v_estado := NULL;
                v_resultado := NULL;
                v_detalle := NULL;

                -- Construir consulta controlada.

                v_consulta := format(
                    'SELECT count(*), max(%I::text)
                     FROM public.%I
                     WHERE id_animal = $1',
                    v_columna.columna,
                    v_columna.tabla
                );

                -- Obtener valor original como postgres.

                EXECUTE v_consulta
                INTO v_original_filas, v_original
                USING v_ficha.id_animal;

                IF v_original_filas <> 1 THEN
                    RAISE EXCEPTION
                        'Registro original incorrecto: % / %',
                        v_ficha.codigo,
                        v_columna.tabla;
                END IF;

                -- Consultar permiso efectivo.

                v_permiso := has_column_privilege(
                    v_perfil.rol_bd,
                    format(
                        'public.%I',
                        v_columna.tabla
                    ),
                    v_columna.columna,
                    'SELECT'
                );

                -- Ejecutar consulta con rol real.

                EXECUTE format(
                    'SET LOCAL ROLE %I',
                    v_perfil.rol_bd
                );

                IF current_user <> v_perfil.rol_bd
                   OR auth.uid()
                       IS DISTINCT FROM v_perfil.usuario
                THEN
                    RAISE EXCEPTION
                        'Identidad de sesion incorrecta.';
                END IF;

                BEGIN

                    EXECUTE v_consulta
                    INTO v_filas, v_valor
                    USING v_ficha.id_animal;

                EXCEPTION
                    WHEN OTHERS THEN

                        GET STACKED DIAGNOSTICS
                            v_sqlstate = RETURNED_SQLSTATE,
                            v_error = MESSAGE_TEXT;

                END;

                RESET ROLE;

                -- Clasificar acceso efectivo.

                IF v_sqlstate = '42501' THEN

                    v_estado := 'DENEGADO';

                ELSIF v_sqlstate IS NOT NULL THEN

                    v_estado := 'ERROR';

                ELSIF v_filas = 0 THEN

                    v_estado := 'SIN FILA';

                ELSIF v_filas <> 1 THEN

                    v_estado := 'ERROR';

                ELSIF v_valor IS NULL THEN

                    v_estado := 'VALOR NULO';

                ELSE

                    v_estado := 'VALOR VISIBLE';

                END IF;

                -- Politica objetivo:
                -- las columnas administrativas sensibles
                -- deben consultarse mediante RPC controladas,
                -- no directamente desde clientes.

                IF v_estado = 'ERROR' THEN

                    v_resultado := 'FALLIDA';

                    v_detalle := coalesce(
                        v_sqlstate || ': ' || v_error,
                        'Cantidad inesperada de filas.'
                    );

                ELSIF v_estado = 'DENEGADO' THEN

                    v_resultado := 'APROBADA';

                    v_detalle :=
                        'Consulta directa denegada: 42501.';

                ELSIF NOT v_permiso THEN

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'Consulta ejecutada sin permiso esperado.';

                ELSIF v_estado = 'VALOR VISIBLE'
                      AND v_valor
                          IS DISTINCT FROM v_original
                THEN

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'Valor distinto del registro original.';

                ELSIF v_estado = 'VALOR VISIBLE'
                      AND (
                          v_ficha.codigo = 'VIS-07'
                          OR NOT v_perfil.activo
                      )
                THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Exposicion efectiva de datos restringidos.';

                ELSIF v_estado = 'VALOR VISIBLE' THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Columna sensible accesible directamente.';

                ELSIF v_estado = 'SIN FILA' THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Permiso excesivo; RLS impide '
                        || 'la exposicion efectiva.';

                ELSIF v_estado = 'VALOR NULO' THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Permiso excesivo; columna '
                        || 'sin valor visible en esta ficha.';

                ELSE

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'Resultado no contemplado.';

                END IF;

                INSERT INTO aut09f2_resultados
                VALUES (
                    v_perfil.nombre,
                    v_perfil.rol_bd,
                    v_ficha.codigo,
                    v_columna.tabla,
                    v_columna.columna,
                    v_permiso,
                    v_estado,
                    v_resultado,
                    v_detalle
                );

                RAISE NOTICE
                    '% | % | % | %.% | % | %',
                    v_resultado,
                    v_perfil.nombre,
                    v_ficha.codigo,
                    v_columna.tabla,
                    v_columna.columna,
                    v_estado,
                    v_detalle;

            END LOOP;

        END LOOP;

        -- Restaurar rol seleccionado.

        IF v_perfil.rol_prueba
           <> v_perfil.rol_original
        THEN

            SET LOCAL ROLE authenticated;

            PERFORM public.seleccionar_rol_activo(
                v_perfil.rol_original::smallint
            );

            RESET ROLE;

        END IF;

        -- Restaurar usuario inactivo.

        IF v_perfil.nombre = 'Usuario inactivo' THEN

            UPDATE public.perfiles_usuario
            SET activo = true
            WHERE id_usuario = v_perfil.usuario;

        END IF;

        -- Verificar restauracion.

        IF v_perfil.usuario IS NOT NULL
           AND NOT EXISTS (
               SELECT 1
               FROM public.perfiles_usuario
               WHERE id_usuario = v_perfil.usuario
                 AND id_rol = v_perfil.rol_original
                 AND activo IS TRUE
           )
        THEN

            RAISE EXCEPTION
                'Perfil original no restaurado: %',
                v_perfil.nombre;

        END IF;

    END LOOP;

END;
$pruebas$;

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
FROM aut09f2_resultados
GROUP BY perfil
ORDER BY perfil;

-- 06. Resultados por columna.

SELECT
    tabla,
    columna,
    count(*) AS ejecutadas,
    count(*) FILTER (
        WHERE resultado = 'APROBADA'
    ) AS aprobadas,
    count(*) FILTER (
        WHERE resultado = 'HALLAZGO'
    ) AS hallazgos,
    count(*) FILTER (
        WHERE estado_acceso = 'VALOR VISIBLE'
    ) AS valores_visibles
FROM aut09f2_resultados
GROUP BY tabla, columna
ORDER BY tabla, columna;

-- 07. Diferenciar permisos y exposicion.

SELECT
    estado_acceso,
    count(*) AS comprobaciones
FROM aut09f2_resultados
GROUP BY estado_acceso
ORDER BY estado_acceso;

-- Mostrar exposiciones efectivas.

SELECT
    perfil,
    codigo,
    tabla,
    columna,
    estado_acceso,
    detalle
FROM aut09f2_resultados
WHERE estado_acceso = 'VALOR VISIBLE'
ORDER BY perfil, codigo, tabla, columna;

-- Mostrar fallos inesperados.

SELECT *
FROM aut09f2_resultados
WHERE resultado = 'FALLIDA';

-- 08. Resumen final.

DO $resumen$
DECLARE
    v_total integer;
    v_aprobadas integer;
    v_hallazgos integer;
    v_fallidas integer;
    v_visibles integer;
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
            WHERE estado_acceso = 'VALOR VISIBLE'
        )
    INTO
        v_total,
        v_aprobadas,
        v_hallazgos,
        v_fallidas,
        v_visibles
    FROM aut09f2_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F2: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE 'Valores visibles: %', v_visibles;
    RAISE NOTICE '====================================';

    IF v_total <> 144 THEN

        RAISE EXCEPTION
            'Cantidad de pruebas incorrecta.';

    END IF;

    IF v_fallidas > 0 THEN

        RAISE EXCEPTION
            'AUT-09F2 requiere revision.';

    END IF;

    IF v_hallazgos > 0 THEN

        RAISE NOTICE
            'AUT-09F2 COMPLETADA CON HALLAZGOS.';

    ELSE

        RAISE NOTICE
            'AUT-09F2: TODAS LAS PRUEBAS APROBADAS.';

    END IF;

END;
$resumen$;

-- 09. Limpiar identidad simulada.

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