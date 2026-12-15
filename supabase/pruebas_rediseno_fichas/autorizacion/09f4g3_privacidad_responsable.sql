-- ============================================================
-- PATITAS ESPOCH
-- AUT-09F4G3: PRIVACIDAD DEL RESPONSABLE DEL AVISTAMIENTO
-- ============================================================
-- Requiere AUT-09A, AUT-09F4G1 y AUT-09F4G2.
-- Exclusivamente para patitas_concurrencia.
-- No modifica permisos ni politicas RLS permanentes.
-- ============================================================

\echo ''
\echo '============================================'
\echo 'AUT-09F4G3: PRIVACIDAD DEL RESPONSABLE'
\echo '============================================'

-- ============================================================
-- 01. Verificar dependencias
-- ============================================================

DO $entorno$
BEGIN

    IF current_database() <> 'patitas_concurrencia'
       OR current_user <> 'postgres'
    THEN
        RAISE EXCEPTION
            'Entorno de pruebas incorrecto.';
    END IF;

    IF to_regclass(
        'pg_temp.aut09f4g_avistamientos'
    ) IS NULL

    OR to_regclass(
        'pg_temp.aut09f4g2_perfiles'
    ) IS NULL

    OR to_regclass(
        'pg_temp.aut09f4g2_resultados'
    ) IS NULL

    THEN
        RAISE EXCEPTION
            'No existen las dependencias de AUT-09F4G3.';
    END IF;

    IF (
        SELECT count(*)
        FROM pg_temp.aut09f4g_avistamientos
    ) <> 14

    OR (
        SELECT count(*)
        FROM pg_temp.aut09f4g2_perfiles
    ) <> 8

    OR (
        SELECT count(*)
        FROM pg_temp.aut09f4g2_resultados
        WHERE clasificacion = 'APROBADA'
    ) <> 112

    THEN
        RAISE EXCEPTION
            'La preparacion previa no es correcta.';
    END IF;

END;
$entorno$;

-- ============================================================
-- 02. Preparar resultados
-- ============================================================

CREATE TEMP TABLE aut09f4g3_resultados (
    codigo text PRIMARY KEY,
    perfil text NOT NULL,
    avistamiento text NOT NULL,
    campo text NOT NULL,
    identidad_permitida boolean NOT NULL,
    fila_visible boolean,
    identidad_obtenida uuid,
    clasificacion text NOT NULL,
    estado_sql text,
    detalle text
) ON COMMIT DROP;

-- ============================================================
-- 03. Respaldar estado original
-- ============================================================

CREATE TEMP TABLE aut09f4g3_respaldo (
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
        'perfiles_usuario',
        'usuario_roles',
        'animales',
        'avistamientos',
        'fotografias',
        'incidencias',
        'notificaciones',
        'coincidencias_fotograficas'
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

        INSERT INTO aut09f4g3_respaldo
        VALUES (
            v_tabla,
            v_cantidad,
            v_contenido
        );

    END LOOP;

END;
$respaldo$;

-- ============================================================
-- 04. Evaluar identidades mediante roles reales
-- ============================================================

DO $pruebas$
DECLARE

    v_perfil record;
    v_avistamiento record;
    v_campo text;

    v_rol_original smallint;
    v_activo_original boolean;

    v_permitida boolean;
    v_fila_visible boolean;
    v_identidad uuid;
    v_cantidad bigint;

    v_clasificacion text;
    v_estado_sql text;
    v_detalle text;

    v_contador integer := 0;
    v_codigo text;

BEGIN

    FOR v_perfil IN
        SELECT *
        FROM pg_temp.aut09f4g2_perfiles
        ORDER BY codigo
    LOOP

        RESET ROLE;

        IF v_perfil.id_usuario IS NOT NULL THEN

            SELECT id_rol, activo
            INTO STRICT
                v_rol_original,
                v_activo_original
            FROM public.perfiles_usuario
            WHERE id_usuario = v_perfil.id_usuario;

            UPDATE public.perfiles_usuario
            SET
                id_rol = v_perfil.rol_seleccionado,
                activo = v_perfil.activo
            WHERE id_usuario = v_perfil.id_usuario;

        END IF;

        FOR v_avistamiento IN
            SELECT *
            FROM pg_temp.aut09f4g_avistamientos
            ORDER BY codigo
        LOOP

            FOREACH v_campo IN ARRAY ARRAY[
                'avistamientos.id_usuario',
                'fotografias.subida_por'
            ]
            LOOP

                v_contador := v_contador + 1;

                v_codigo :=
                    'PRIV-AV-'
                    || lpad(v_contador::text, 3, '0');

                v_permitida :=

                    v_perfil.rol_bd = 'authenticated'

                    AND v_perfil.activo IS TRUE

                    AND v_avistamiento.eliminado_esperado
                        IS FALSE

                    AND (
                        v_perfil.es_staff IS TRUE

                        OR v_perfil.id_usuario
                            = v_avistamiento.id_reportante
                    );

                v_fila_visible := NULL;
                v_identidad := NULL;
                v_cantidad := 0;
                v_clasificacion := NULL;
                v_estado_sql := NULL;
                v_detalle := NULL;

                BEGIN

                    PERFORM set_config(
                        'request.jwt.claim.sub',
                        coalesce(
                            v_perfil.id_usuario::text,
                            ''
                        ),
                        true
                    );

                    PERFORM set_config(
                        'request.jwt.claim.role',
                        v_perfil.rol_bd,
                        true
                    );

                    PERFORM set_config(
                        'request.jwt.claims',
                        CASE
                            WHEN v_perfil.id_usuario IS NULL
                            THEN jsonb_build_object(
                                'role',
                                v_perfil.rol_bd
                            )::text
                            ELSE jsonb_build_object(
                                'sub',
                                v_perfil.id_usuario,
                                'role',
                                v_perfil.rol_bd
                            )::text
                        END,
                        true
                    );

                    IF v_perfil.rol_bd = 'anon' THEN
                        SET LOCAL ROLE anon;
                    ELSE
                        SET LOCAL ROLE authenticated;
                    END IF;

                    IF current_user::text
                        IS DISTINCT FROM v_perfil.rol_bd

                    OR auth.uid()
                        IS DISTINCT FROM v_perfil.id_usuario

                    THEN
                        RAISE EXCEPTION
                            'Contexto de autenticacion incorrecto.';
                    END IF;

                    IF v_campo =
                        'avistamientos.id_usuario'
                    THEN

                        IF NOT row_security_active(
                            'public.avistamientos'::regclass
                        ) THEN
                            RAISE EXCEPTION
                                'RLS de avistamientos inactiva.';
                        END IF;

                        SELECT
                            count(*),
                            (
                                array_agg(a.id_usuario)
                            )[1]
                        INTO
                            v_cantidad,
                            v_identidad
                        FROM public.avistamientos a
                        WHERE a.id_avistamiento =
                            v_avistamiento.id_avistamiento;

                    ELSE

                        IF NOT row_security_active(
                            'public.fotografias'::regclass
                        ) THEN
                            RAISE EXCEPTION
                                'RLS de fotografias inactiva.';
                        END IF;

                        SELECT
                            count(*),
                            (
                                array_agg(f.subida_por)
                            )[1]
                        INTO
                            v_cantidad,
                            v_identidad
                        FROM public.fotografias f
                        WHERE f.id_fotografia =
                            v_avistamiento.id_fotografia;

                    END IF;

                    v_fila_visible := v_cantidad > 0;

                    RESET ROLE;

                    IF v_cantidad > 1 THEN

                        v_clasificacion := 'FALLIDA';
                        v_detalle :=
                            'Se obtuvo mas de un registro.';

                    ELSIF v_identidad IS NOT NULL

                        AND v_identidad IS DISTINCT FROM
                            v_avistamiento.id_reportante

                    THEN

                        v_clasificacion := 'FALLIDA';
                        v_detalle :=
                            'La identidad obtenida es incorrecta.';

                    ELSIF v_identidad IS NOT NULL

                        AND NOT v_permitida

                    THEN

                        v_clasificacion := 'HALLAZGO';
                        v_detalle :=
                            'Identidad expuesta sin autorizacion.';

                    ELSIF v_identidad IS NOT NULL

                        AND v_permitida

                    THEN

                        v_clasificacion := 'APROBADA';
                        v_detalle :=
                            'Identidad autorizada y correcta.';

                    ELSIF v_identidad IS NULL

                        AND NOT v_permitida

                    THEN

                        v_clasificacion := 'APROBADA';
                        v_detalle :=
                            'Identidad protegida.';

                    ELSIF v_campo =
                        'fotografias.subida_por'

                        AND NOT v_fila_visible

                    THEN

                        -- El acceso a la identidad propia
                        -- no obliga a exponer la fotografia
                        -- mediante acceso directo.

                        v_clasificacion := 'APROBADA';
                        v_detalle :=
                            'Identidad protegida por RLS fotografica.';

                    ELSE

                        v_clasificacion := 'HALLAZGO';
                        v_detalle :=
                            'Identidad autorizada no disponible.';

                    END IF;

                EXCEPTION
                    WHEN OTHERS THEN

                        GET STACKED DIAGNOSTICS
                            v_estado_sql = RETURNED_SQLSTATE,
                            v_detalle = MESSAGE_TEXT;

                        RESET ROLE;

                        IF v_estado_sql = '42501'
                           AND NOT v_permitida
                        THEN

                            v_clasificacion := 'APROBADA';
                            v_detalle :=
                                'Identidad protegida por permisos.';

                        ELSE

                            v_clasificacion := 'FALLIDA';

                        END IF;

                END;

                INSERT INTO pg_temp.aut09f4g3_resultados
                VALUES (
                    v_codigo,
                    v_perfil.codigo,
                    v_avistamiento.codigo,
                    v_campo,
                    v_permitida,
                    v_fila_visible,
                    v_identidad,
                    v_clasificacion,
                    v_estado_sql,
                    v_detalle
                );

                RAISE NOTICE
                    '% | % | % | % | %',
                    v_codigo,
                    v_perfil.codigo,
                    v_avistamiento.codigo,
                    v_campo,
                    v_clasificacion;

            END LOOP;

        END LOOP;

        RESET ROLE;

        IF v_perfil.id_usuario IS NOT NULL THEN

            UPDATE public.perfiles_usuario
            SET
                id_rol = v_rol_original,
                activo = v_activo_original
            WHERE id_usuario = v_perfil.id_usuario;

        END IF;

        PERFORM set_config(
            'request.jwt.claim.sub', '', true
        );

        PERFORM set_config(
            'request.jwt.claim.role', '', true
        );

        PERFORM set_config(
            'request.jwt.claims', '{}', true
        );

    END LOOP;

END;
$pruebas$;

-- ============================================================
-- 05. Resumen por campo
-- ============================================================

SELECT
    campo,
    count(*) AS ejecutadas,

    count(*) FILTER (
        WHERE identidad_obtenida IS NOT NULL
    ) AS identidades_visibles,

    count(*) FILTER (
        WHERE clasificacion = 'APROBADA'
    ) AS aprobadas,

    count(*) FILTER (
        WHERE clasificacion = 'HALLAZGO'
    ) AS hallazgos,

    count(*) FILTER (
        WHERE clasificacion = 'FALLIDA'
    ) AS fallidas

FROM pg_temp.aut09f4g3_resultados
GROUP BY campo
ORDER BY campo;

-- ============================================================
-- 06. Resumen por perfil
-- ============================================================

SELECT
    perfil,
    campo,
    count(*) AS ejecutadas,

    count(*) FILTER (
        WHERE identidad_obtenida IS NOT NULL
    ) AS identidades_visibles,

    count(*) FILTER (
        WHERE clasificacion = 'APROBADA'
    ) AS aprobadas,

    count(*) FILTER (
        WHERE clasificacion = 'HALLAZGO'
    ) AS hallazgos,

    count(*) FILTER (
        WHERE clasificacion = 'FALLIDA'
    ) AS fallidas

FROM pg_temp.aut09f4g3_resultados
GROUP BY perfil, campo
ORDER BY perfil, campo;

-- ============================================================
-- 07. Mostrar hallazgos y errores
-- ============================================================

SELECT
    codigo,
    perfil,
    avistamiento,
    campo,
    identidad_permitida,
    fila_visible,
    identidad_obtenida,
    clasificacion,
    estado_sql,
    detalle
FROM pg_temp.aut09f4g3_resultados
WHERE clasificacion <> 'APROBADA'
ORDER BY codigo;

-- ============================================================
-- 08. Verificar integridad
-- ============================================================

DO $integridad$
DECLARE

    v_respaldo record;
    v_cantidad bigint;
    v_contenido jsonb;

BEGIN

    RESET ROLE;

    FOR v_respaldo IN
        SELECT *
        FROM pg_temp.aut09f4g3_respaldo
        ORDER BY tabla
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
            v_respaldo.tabla
        )
        INTO v_cantidad, v_contenido;

        IF v_cantidad IS DISTINCT FROM
            v_respaldo.cantidad

        OR v_contenido IS DISTINCT FROM
            v_respaldo.contenido

        THEN
            RAISE EXCEPTION
                'Integridad alterada en %.',
                v_respaldo.tabla;
        END IF;

        RAISE NOTICE
            'INTEGRIDAD PRIV-AV | % | % registros | CORRECTA',
            v_respaldo.tabla,
            v_cantidad;

    END LOOP;

END;
$integridad$;

-- ============================================================
-- 09. Resultados finales
-- ============================================================

DO $resultados$
DECLARE

    v_total integer;
    v_aprobadas integer;
    v_hallazgos integer;
    v_fallidas integer;

BEGIN

    SELECT
        count(*),

        count(*) FILTER (
            WHERE clasificacion = 'APROBADA'
        ),

        count(*) FILTER (
            WHERE clasificacion = 'HALLAZGO'
        ),

        count(*) FILTER (
            WHERE clasificacion = 'FALLIDA'
        )

    INTO
        v_total,
        v_aprobadas,
        v_hallazgos,
        v_fallidas

    FROM pg_temp.aut09f4g3_resultados;

    RAISE NOTICE
        '============================================';

    RAISE NOTICE
        'AUT-09F4G3: RESULTADOS';

    RAISE NOTICE
        'Comprobaciones ejecutadas: %',
        v_total;

    RAISE NOTICE
        'Comprobaciones aprobadas: %',
        v_aprobadas;

    RAISE NOTICE
        'Hallazgos detectados: %',
        v_hallazgos;

    RAISE NOTICE
        'Comprobaciones fallidas: %',
        v_fallidas;

    IF v_total <> 224

       OR v_total <>
          v_aprobadas + v_hallazgos + v_fallidas

       OR v_fallidas <> 0

    THEN

        RAISE EXCEPTION
            'AUT-09F4G3: Ejecucion incorrecta.';

    END IF;

    RAISE NOTICE
        'AUT-09F4G3: EJECUCION COMPLETADA';

    RAISE NOTICE
        '============================================';

END;
$resultados$;

-- ============================================================
-- 10. Limpiar contexto
-- ============================================================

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

-- El ejecutor principal realizara ROLLBACK.