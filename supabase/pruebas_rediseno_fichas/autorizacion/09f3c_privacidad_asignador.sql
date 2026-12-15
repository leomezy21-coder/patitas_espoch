-- =====================================================
-- PATITAS ESPOCH
-- AUT-09F3C: Privacidad del responsable de asignacion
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

    IF (SELECT count(*) FROM public.perfiles_usuario) <> 4
       OR (SELECT count(*) FROM public.usuario_roles) <> 7
    THEN
        RAISE EXCEPTION 'Datos iniciales incorrectos.';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.usuario_roles
        WHERE id_usuario =
            'a1000000-0000-4000-8000-000000000004'
        AND id_rol = 2
    ) THEN
        RAISE EXCEPTION 'El receptor ya tiene el rol 2.';
    END IF;

    RAISE NOTICE 'AUT-09F3C: Entorno verificado.';

END;
$validacion$;

-- 02. Conservar registros originales.

CREATE TEMP TABLE aut09f3c_perfiles_originales
ON COMMIT DROP AS
SELECT * FROM public.perfiles_usuario;

CREATE TEMP TABLE aut09f3c_roles_originales
ON COMMIT DROP AS
SELECT * FROM public.usuario_roles;

CREATE TEMP TABLE aut09f3c_bitacora_original
ON COMMIT DROP AS
SELECT * FROM public.bitacora_cambio_roles;

-- 03. Tabla de resultados.

CREATE TEMP TABLE aut09f3c_resultados (
    perfil text NOT NULL,
    mecanismo text NOT NULL,
    esperado text,
    obtenido text,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;

-- 04. Ejecutar pruebas dentro de una subtransaccion.

DO $pruebas$
DECLARE

    v_admin uuid :=
        'a1000000-0000-4000-8000-000000000001';

    v_personal uuid :=
        'a1000000-0000-4000-8000-000000000002';

    v_general uuid :=
        'a1000000-0000-4000-8000-000000000003';

    v_receptor uuid :=
        'a1000000-0000-4000-8000-000000000004';

    v_perfil record;
    v_mecanismo record;

    v_respuesta jsonb;
    v_resultados jsonb := '[]'::jsonb;

    v_id_bitacora bigint;
    v_asignador uuid;

    v_filas bigint;
    v_valor text;

    v_sqlstate text;
    v_error text;

    v_esperado boolean;
    v_visible boolean;

    v_resultado text;
    v_detalle text;

BEGIN

    BEGIN

        -- 04A. Asignar rol mediante RPC real.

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

        SET LOCAL ROLE authenticated;

        IF current_user <> 'authenticated'
           OR auth.uid() IS DISTINCT FROM v_admin
        THEN
            RAISE EXCEPTION 'Sesion administrativa incorrecta.';
        END IF;

        v_respuesta := public.agregar_rol_usuario(
            v_receptor,
            2::smallint
        );

        RESET ROLE;

        -- 04B. Verificar identidad registrada.

        SELECT asignado_por
        INTO STRICT v_asignador
        FROM public.usuario_roles
        WHERE id_usuario = v_receptor
          AND id_rol = 2
          AND activo IS TRUE;

        IF v_asignador IS DISTINCT FROM v_admin THEN
            RAISE EXCEPTION
                'La RPC registro un asignador incorrecto.';
        END IF;

        v_resultados := v_resultados ||
            jsonb_build_array(
                jsonb_build_object(
                    'perfil', 'Administrador',
                    'mecanismo', 'RPC ASIGNACION',
                    'esperado', v_admin::text,
                    'obtenido', v_asignador::text,
                    'resultado', 'APROBADA',
                    'detalle', 'Identidad administrativa correcta.'
                )
            );

        -- 04C. Verificar registro historico nuevo.

        SELECT b.id_registro
        INTO STRICT v_id_bitacora
        FROM public.bitacora_cambio_roles b
        WHERE b.id_administrador = v_admin
          AND b.id_usuario_afectado = v_receptor
          AND b.rol_anterior = 1
          AND b.rol_nuevo = 2
          AND b.accion = 'asignacion'
          AND NOT EXISTS (
              SELECT 1
              FROM aut09f3c_bitacora_original o
              WHERE o.id_registro = b.id_registro
          );

        v_resultados := v_resultados ||
            jsonb_build_array(
                jsonb_build_object(
                    'perfil', 'Administrador',
                    'mecanismo', 'REGISTRO HISTORICO',
                    'esperado', 'Nueva entrada valida',
                    'obtenido', v_id_bitacora::text,
                    'resultado', 'APROBADA',
                    'detalle', 'Bitacora administrativa correcta.'
                )
            );

        RAISE NOTICE
            'Asignacion temporal e historial verificados.';

        -- 04D. Consultar desde nueve perfiles.

        FOR v_perfil IN
            SELECT *
            FROM (
                VALUES
                (
                    'General receptor',
                    v_receptor,
                    'authenticated',
                    1, 1, true
                ),
                (
                    'General ajeno',
                    v_general,
                    'authenticated',
                    1, 1, true
                ),
                (
                    'Personal receptor',
                    v_receptor,
                    'authenticated',
                    2, 1, true
                ),
                (
                    'Personal ajeno',
                    v_personal,
                    'authenticated',
                    2, 2, true
                ),
                (
                    'Administrador',
                    v_admin,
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
                    'Receptor inactivo',
                    v_receptor,
                    'authenticated',
                    1, 1, false
                ),
                (
                    'Administrador como general',
                    v_admin,
                    'authenticated',
                    1, 3, true
                ),
                (
                    'Personal ajeno como general',
                    v_personal,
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

            IF v_perfil.nombre = 'Receptor inactivo' THEN

                UPDATE public.perfiles_usuario
                SET activo = false
                WHERE id_usuario = v_receptor;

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

            -- Verificar contexto funcional.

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

            -- Dos mecanismos de consulta.

            FOR v_mecanismo IN
                SELECT *
                FROM (
                    VALUES
                    (
                        'ASIGNACION',
                        'public.usuario_roles',
                        'SELECT count(*),
                                max(asignado_por::text)
                         FROM public.usuario_roles
                         WHERE id_usuario = $1
                           AND id_rol = 2'
                    ),
                    (
                        'BITACORA',
                        'public.bitacora_cambio_roles',
                        'SELECT count(*),
                                max(id_administrador::text)
                         FROM public.bitacora_cambio_roles
                         WHERE id_usuario_afectado = $1
                           AND id_registro = $2'
                    )
                ) AS mecanismos(
                    nombre,
                    tabla,
                    consulta
                )
            LOOP

                v_filas := 0;
                v_valor := NULL;
                v_sqlstate := NULL;
                v_error := NULL;

                v_esperado :=
                    v_perfil.activo
                    AND v_perfil.rol_prueba = 3;

                EXECUTE format(
                    'SET LOCAL ROLE %I',
                    v_perfil.rol_bd
                );

                IF current_user <> v_perfil.rol_bd
                   OR auth.uid()
                       IS DISTINCT FROM v_perfil.usuario
                THEN
                    RAISE EXCEPTION 'Identidad incorrecta.';
                END IF;

                IF NOT row_security_active(
                    v_mecanismo.tabla::regclass
                ) THEN
                    RAISE EXCEPTION
                        'RLS no activa en %',
                        v_mecanismo.tabla;
                END IF;

                BEGIN

                    IF v_mecanismo.nombre = 'ASIGNACION' THEN

                        EXECUTE v_mecanismo.consulta
                        INTO v_filas, v_valor
                        USING v_receptor;

                    ELSE

                        EXECUTE v_mecanismo.consulta
                        INTO v_filas, v_valor
                        USING v_receptor, v_id_bitacora;

                    END IF;

                EXCEPTION
                    WHEN OTHERS THEN

                        GET STACKED DIAGNOSTICS
                            v_sqlstate = RETURNED_SQLSTATE,
                            v_error = MESSAGE_TEXT;

                END;

                RESET ROLE;

                v_visible :=
                    v_sqlstate IS NULL
                    AND v_filas > 0
                    AND v_valor IS NOT NULL;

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
                        'Cantidad inesperada de registros.';

                ELSIF v_visible
                      AND v_valor <> v_admin::text
                THEN

                    v_resultado := 'FALLIDA';

                    v_detalle :=
                        'Identidad administrativa incorrecta.';

                ELSIF v_visible AND NOT v_esperado THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Identidad del asignador visible '
                        || 'fuera del rol administrativo.';

                ELSIF v_esperado AND NOT v_visible THEN

                    v_resultado := 'HALLAZGO';

                    v_detalle :=
                        'Identidad no disponible para administrador.';

                ELSE

                    v_resultado := 'APROBADA';

                    v_detalle := CASE

                        WHEN v_visible THEN
                            'Identidad autorizada.'

                        WHEN v_sqlstate = '42501' THEN
                            'Permiso de consulta denegado.'

                        WHEN v_filas = 0 THEN
                            'Registro restringido.'

                        ELSE
                            'Identidad no visible.'

                    END;

                END IF;

                v_resultados := v_resultados ||
                    jsonb_build_array(
                        jsonb_build_object(
                            'perfil', v_perfil.nombre,
                            'mecanismo', v_mecanismo.nombre,
                            'esperado',
                                CASE
                                    WHEN v_esperado
                                        THEN 'VISIBLE'
                                    ELSE 'RESTRINGIDO'
                                END,
                            'obtenido',
                                CASE
                                    WHEN v_visible
                                        THEN v_valor
                                    WHEN v_sqlstate IS NOT NULL
                                        THEN v_sqlstate
                                    ELSE 'NO VISIBLE'
                                END,
                            'resultado', v_resultado,
                            'detalle', v_detalle
                        )
                    );

                RAISE NOTICE
                    '% | % | % | %',
                    v_resultado,
                    v_perfil.nombre,
                    v_mecanismo.nombre,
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

            -- Restaurar cuenta inactiva.

            IF v_perfil.nombre = 'Receptor inactivo' THEN

                UPDATE public.perfiles_usuario
                SET activo = true
                WHERE id_usuario = v_receptor;

            END IF;

        END LOOP;

        -- Revertir asignacion e historial de prueba.
        -- Las variables PL/pgSQL conservan los resultados.

        RAISE EXCEPTION
            USING ERRCODE = 'P9002',
                  MESSAGE = 'Reversion controlada AUT-09F3C';

    EXCEPTION
        WHEN SQLSTATE 'P9002' THEN

            RAISE NOTICE
                'Asignacion temporal revertida.';

    END;

    RESET ROLE;

    -- Guardar resultados fuera de la subtransaccion.

    INSERT INTO aut09f3c_resultados
    SELECT *
    FROM jsonb_to_recordset(v_resultados) AS r(
        perfil text,
        mecanismo text,
        esperado text,
        obtenido text,
        resultado text,
        detalle text
    );

END;
$pruebas$;

-- 05. Verificar integridad.

DO $integridad$
BEGIN

    IF EXISTS (
        SELECT * FROM public.perfiles_usuario
        EXCEPT
        SELECT * FROM aut09f3c_perfiles_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f3c_perfiles_originales
        EXCEPT
        SELECT * FROM public.perfiles_usuario
    )
    THEN
        RAISE EXCEPTION 'Perfiles modificados.';
    END IF;

    IF EXISTS (
        SELECT * FROM public.usuario_roles
        EXCEPT
        SELECT * FROM aut09f3c_roles_originales
    )
    OR EXISTS (
        SELECT * FROM aut09f3c_roles_originales
        EXCEPT
        SELECT * FROM public.usuario_roles
    )
    THEN
        RAISE EXCEPTION 'Asignaciones modificadas.';
    END IF;

    IF EXISTS (
        SELECT * FROM public.bitacora_cambio_roles
        EXCEPT
        SELECT * FROM aut09f3c_bitacora_original
    )
    OR EXISTS (
        SELECT * FROM aut09f3c_bitacora_original
        EXCEPT
        SELECT * FROM public.bitacora_cambio_roles
    )
    THEN
        RAISE EXCEPTION 'Bitacora modificada.';
    END IF;

    RAISE NOTICE
        'AUT-09F3C: Integridad verificada.';

END;
$integridad$;

-- 06. Resultados detallados.

SELECT
    perfil,
    mecanismo,
    esperado,
    obtenido,
    resultado,
    detalle
FROM aut09f3c_resultados
ORDER BY mecanismo, perfil;

-- Hallazgos y fallos.

SELECT *
FROM aut09f3c_resultados
WHERE resultado <> 'APROBADA'
ORDER BY mecanismo, perfil;

-- 07. Resumen.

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
    FROM aut09f3c_resultados;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-09F3C: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %', v_total;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Hallazgos: %', v_hallazgos;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_total <> 20 THEN
        RAISE EXCEPTION 'Cantidad de pruebas incorrecta.';
    END IF;

    IF v_fallidas > 0 THEN
        RAISE EXCEPTION 'AUT-09F3C requiere revision.';
    END IF;

    IF v_hallazgos > 0 THEN

        RAISE NOTICE
            'AUT-09F3C COMPLETADA CON HALLAZGOS.';

    ELSE

        RAISE NOTICE
            'AUT-09F3C: TODAS LAS PRUEBAS APROBADAS.';

    END IF;

END;
$resumen$;

-- 08. Limpiar identidad simulada.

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

-- No ejecutar COMMIT ni ROLLBACK aqui.
-- La transaccion pertenece al ejecutor AUT-09.