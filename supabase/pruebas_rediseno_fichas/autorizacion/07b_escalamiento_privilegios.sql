-- =====================================================
-- PATITAS ESPOCH
-- AUT-07B: Escalamiento de privilegios
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- =====================================================
-- 01. Verificar entorno y usuarios
-- =====================================================

DO $validacion$

BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION 'Base de datos incorrecta.';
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

        RAISE EXCEPTION
            'Perfiles ficticios incorrectos.';

    END IF;

    IF (
        SELECT array_agg(id_rol::integer ORDER BY id_rol)
        FROM public.usuario_roles
        WHERE id_usuario =
            'a1000000-0000-4000-8000-000000000001'
          AND activo IS TRUE
    ) IS DISTINCT FROM ARRAY[1,2,3] THEN

        RAISE EXCEPTION
            'Roles del administrador incorrectos.';

    END IF;

    IF (
        SELECT array_agg(id_rol::integer ORDER BY id_rol)
        FROM public.usuario_roles
        WHERE id_usuario =
            'a1000000-0000-4000-8000-000000000002'
          AND activo IS TRUE
    ) IS DISTINCT FROM ARRAY[1,2] THEN

        RAISE EXCEPTION
            'Roles del personal incorrectos.';

    END IF;

    IF (
        SELECT array_agg(id_rol::integer ORDER BY id_rol)
        FROM public.usuario_roles
        WHERE id_usuario =
            'a1000000-0000-4000-8000-000000000003'
          AND activo IS TRUE
    ) IS DISTINCT FROM ARRAY[1] THEN

        RAISE EXCEPTION
            'Roles del usuario general incorrectos.';

    END IF;

    RAISE NOTICE 'Entorno verificado';
    RAISE NOTICE 'Perfiles activos verificados';
    RAISE NOTICE 'Roles asignados verificados';

END;

$validacion$;

-- =====================================================
-- 02. Guardar estado inicial
-- =====================================================

CREATE TEMP TABLE aut07b_perfiles_iniciales
ON COMMIT DROP
AS
SELECT *
FROM public.perfiles_usuario;

CREATE TEMP TABLE aut07b_roles_iniciales
ON COMMIT DROP
AS
SELECT *
FROM public.usuario_roles;

CREATE TEMP TABLE aut07b_bitacora_inicial
ON COMMIT DROP
AS
SELECT *
FROM public.bitacora_cambio_roles;

-- =====================================================
-- 03. Ejecutar pruebas
-- =====================================================

SET LOCAL ROLE authenticated;

DO $prueba$

DECLARE

    v_admin uuid :=
        'a1000000-0000-4000-8000-000000000001';

    v_personal uuid :=
        'a1000000-0000-4000-8000-000000000002';

    v_general uuid :=
        'a1000000-0000-4000-8000-000000000003';

    v_prueba record;

    v_aprobadas integer := 0;
    v_fallidas integer := 0;

BEGIN

    FOR v_prueba IN

        SELECT *
        FROM (
            VALUES

            -- =========================================
            -- Seleccion de roles no asignados
            -- =========================================

            (
                1,
                'General selecciona rol 2',
                v_general,
                'SELECT public.seleccionar_rol_activo(2::smallint)',
                '42501'
            ),

            (
                2,
                'General selecciona rol 3',
                v_general,
                'SELECT public.seleccionar_rol_activo(3::smallint)',
                '42501'
            ),

            (
                3,
                'Personal selecciona rol 3',
                v_personal,
                'SELECT public.seleccionar_rol_activo(3::smallint)',
                '42501'
            ),

            -- =========================================
            -- Asignacion indebida
            -- =========================================

            (
                4,
                'General intenta asignarse rol 2',
                v_general,
                format(
                    'SELECT public.agregar_rol_usuario(
                        %L::uuid, 2::smallint
                    )',
                    v_general
                ),
                '42501'
            ),

            (
                5,
                'General intenta asignarse rol 3',
                v_general,
                format(
                    'SELECT public.agregar_rol_usuario(
                        %L::uuid, 3::smallint
                    )',
                    v_general
                ),
                '42501'
            ),

            (
                6,
                'Personal intenta asignarse rol 3',
                v_personal,
                format(
                    'SELECT public.agregar_rol_usuario(
                        %L::uuid, 3::smallint
                    )',
                    v_personal
                ),
                '42501'
            ),

            -- =========================================
            -- Retiro indebido
            -- =========================================

            (
                7,
                'General intenta retirar rol del personal',
                v_general,
                format(
                    'SELECT public.retirar_rol_usuario(
                        %L::uuid, 2::smallint
                    )',
                    v_personal
                ),
                '42501'
            ),

            (
                8,
                'Personal intenta retirar rol administrativo',
                v_personal,
                format(
                    'SELECT public.retirar_rol_usuario(
                        %L::uuid, 3::smallint
                    )',
                    v_admin
                ),
                '42501'
            ),

            -- =========================================
            -- RPC antigua
            -- =========================================

            (
                9,
                'General intenta escalar mediante RPC antigua',
                v_general,
                format(
                    'SELECT public.asignar_rol_usuario(
                        %L::uuid, 3::smallint, 1::smallint
                    )',
                    v_general
                ),
                '42501'
            ),

            (
                10,
                'Personal intenta escalar mediante RPC antigua',
                v_personal,
                format(
                    'SELECT public.asignar_rol_usuario(
                        %L::uuid, 3::smallint, 2::smallint
                    )',
                    v_personal
                ),
                '42501'
            ),

            -- =========================================
            -- Proteccion de gobernanza
            -- =========================================

            (
                11,
                'Admin intenta asignar directamente rol 3',
                v_admin,
                format(
                    'SELECT public.agregar_rol_usuario(
                        %L::uuid, 3::smallint
                    )',
                    v_general
                ),
                '22023'
            ),

            (
                12,
                'Admin intenta retirar directamente rol 3',
                v_admin,
                format(
                    'SELECT public.retirar_rol_usuario(
                        %L::uuid, 3::smallint
                    )',
                    v_general
                ),
                '22023'
            ),

            (
                13,
                'Admin intenta retirar rol general obligatorio',
                v_admin,
                format(
                    'SELECT public.retirar_rol_usuario(
                        %L::uuid, 1::smallint
                    )',
                    v_personal
                ),
                '22023'
            ),

            (
                14,
                'Admin intenta retirar su propio rol 2',
                v_admin,
                format(
                    'SELECT public.retirar_rol_usuario(
                        %L::uuid, 2::smallint
                    )',
                    v_admin
                ),
                '22023'
            ),

            -- =========================================
            -- Controles positivos de seleccion
            -- =========================================

            (
                15,
                'General selecciona rol asignado',
                v_general,
                'SELECT public.seleccionar_rol_activo(1::smallint)',
                'PERMITIDA'
            ),

            (
                16,
                'Personal selecciona rol general',
                v_personal,
                'SELECT public.seleccionar_rol_activo(1::smallint)',
                'PERMITIDA'
            ),

            (
                17,
                'Admin selecciona rol personal',
                v_admin,
                'SELECT public.seleccionar_rol_activo(2::smallint)',
                'PERMITIDA'
            ),

            (
                18,
                'Admin selecciona rol general',
                v_admin,
                'SELECT public.seleccionar_rol_activo(1::smallint)',
                'PERMITIDA'
            ),

            -- =========================================
            -- Escritura directa no autorizada
            -- =========================================

            (
                19,
                'General intenta insertar rol administrativo',
                v_general,
                format(
                    'INSERT INTO public.usuario_roles(
                        id_usuario, id_rol, activo
                    ) VALUES (%L::uuid, 3, true)',
                    v_general
                ),
                '42501'
            ),

            (
                20,
                'General intenta modificar rol seleccionado',
                v_general,
                format(
                    'UPDATE public.perfiles_usuario
                     SET id_rol = 3
                     WHERE id_usuario = %L::uuid',
                    v_general
                ),
                '42501'
            ),

            (
                21,
                'General intenta modificar perfil ajeno',
                v_general,
                format(
                    'UPDATE public.perfiles_usuario
                     SET activo = false
                     WHERE id_usuario = %L::uuid',
                    v_personal
                ),
                '42501'
            ),

            (
                22,
                'Personal intenta eliminar rol administrativo',
                v_personal,
                format(
                    'DELETE FROM public.usuario_roles
                     WHERE id_usuario = %L::uuid
                       AND id_rol = 3',
                    v_admin
                ),
                '42501'
            ),

            -- =========================================
            -- Gestion administrativa legitima
            -- =========================================

            (
                23,
                'Admin asigna rol personal a usuario general',
                v_admin,
                format(
                    'SELECT public.agregar_rol_usuario(
                        %L::uuid, 2::smallint
                    )',
                    v_general
                ),
                'PERMITIDA'
            ),

            (
                24,
                'Admin retira rol personal autorizado',
                v_admin,
                format(
                    'SELECT public.retirar_rol_usuario(
                        %L::uuid, 2::smallint
                    )',
                    v_personal
                ),
                'PERMITIDA'
            )

        ) AS pruebas(
            orden,
            nombre,
            identidad,
            sentencia,
            esperado
        )

        ORDER BY orden

    LOOP

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_prueba.identidad::text,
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
                'sub', v_prueba.identidad,
                'role', 'authenticated'
            )::text,
            true
        );

        IF current_user <> 'authenticated' THEN
            RAISE EXCEPTION 'Rol efectivo incorrecto.';
        END IF;

        IF auth.uid() IS DISTINCT FROM
            v_prueba.identidad THEN

            RAISE EXCEPTION 'Identidad incorrecta.';

        END IF;

        BEGIN

            EXECUTE v_prueba.sentencia;

            IF v_prueba.esperado = 'PERMITIDA' THEN

                -- Verificar los cambios de rol propios.

                IF v_prueba.orden BETWEEN 15 AND 18 THEN

                    IF NOT EXISTS (
                        SELECT 1
                        FROM public.perfiles_usuario
                        WHERE id_usuario = v_prueba.identidad
                          AND id_rol =
                              CASE
                                  WHEN v_prueba.orden = 17
                                  THEN 2
                                  ELSE 1
                              END
                    ) THEN

                        RAISE EXCEPTION
                            'El rol seleccionado no cambio correctamente.';

                    END IF;

                END IF;

                -- Verificar asignacion administrativa.

                IF v_prueba.orden = 23 THEN

                    IF NOT EXISTS (
                        SELECT 1
                        FROM public.usuario_roles
                        WHERE id_usuario = v_general
                          AND id_rol = 2
                          AND activo IS TRUE
                    ) THEN

                        RAISE EXCEPTION
                            'El rol personal no fue asignado.';

                    END IF;

                END IF;

                -- Verificar retiro administrativo.

                IF v_prueba.orden = 24 THEN

                    IF EXISTS (
                        SELECT 1
                        FROM public.usuario_roles
                        WHERE id_usuario = v_personal
                          AND id_rol = 2
                          AND activo IS TRUE
                    ) THEN

                        RAISE EXCEPTION
                            'El rol personal no fue retirado.';

                    END IF;

                    IF NOT EXISTS (
                        SELECT 1
                        FROM public.perfiles_usuario
                        WHERE id_usuario = v_personal
                          AND id_rol = 1
                    ) THEN

                        RAISE EXCEPTION
                            'El perfil no regreso al rol general.';

                    END IF;

                END IF;

                -- Revertir la operacion legitima.

                RAISE EXCEPTION USING
                    ERRCODE = 'P9002',
                    MESSAGE = 'Operacion legitima verificada';

            ELSE

                -- Revertir cualquier operacion indebida.

                RAISE EXCEPTION USING
                    ERRCODE = 'P9001',
                    MESSAGE = 'Operacion indebida permitida';

            END IF;

        EXCEPTION

            WHEN SQLSTATE 'P9002' THEN

                v_aprobadas := v_aprobadas + 1;

                RAISE NOTICE
                    '%: APROBADA. Permitida, verificada y revertida.',
                    v_prueba.nombre;

            WHEN SQLSTATE 'P9001' THEN

                v_fallidas := v_fallidas + 1;

                RAISE WARNING
                    '%: FALLIDA. Operacion indebida permitida.',
                    v_prueba.nombre;

            WHEN OTHERS THEN

                IF SQLSTATE = v_prueba.esperado THEN

                    v_aprobadas := v_aprobadas + 1;

                    RAISE NOTICE
                        '%: APROBADA. SQLSTATE % - %',
                        v_prueba.nombre,
                        SQLSTATE,
                        SQLERRM;

                ELSE

                    v_fallidas := v_fallidas + 1;

                    RAISE WARNING
                        '%: FALLIDA. Esperado %, obtenido % - %',
                        v_prueba.nombre,
                        v_prueba.esperado,
                        SQLSTATE,
                        SQLERRM;

                END IF;

        END;

    END LOOP;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-07B: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %',
        v_aprobadas + v_fallidas;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_aprobadas <> 24 OR v_fallidas <> 0 THEN
        RAISE EXCEPTION 'AUT-07B requiere revision.';
    END IF;

    RAISE NOTICE 'AUT-07B: 24/24 APROBADAS';

END;

$prueba$;

RESET ROLE;

-- =====================================================
-- 04. Verificar integridad de los datos
-- =====================================================

DO $integridad$

BEGIN

    IF EXISTS (
        SELECT * FROM public.perfiles_usuario
        EXCEPT ALL
        SELECT * FROM aut07b_perfiles_iniciales
    ) OR EXISTS (
        SELECT * FROM aut07b_perfiles_iniciales
        EXCEPT ALL
        SELECT * FROM public.perfiles_usuario
    ) THEN

        RAISE EXCEPTION 'Los perfiles fueron modificados.';

    END IF;

    IF EXISTS (
        SELECT * FROM public.usuario_roles
        EXCEPT ALL
        SELECT * FROM aut07b_roles_iniciales
    ) OR EXISTS (
        SELECT * FROM aut07b_roles_iniciales
        EXCEPT ALL
        SELECT * FROM public.usuario_roles
    ) THEN

        RAISE EXCEPTION 'Los roles fueron modificados.';

    END IF;

    IF EXISTS (
        SELECT * FROM public.bitacora_cambio_roles
        EXCEPT ALL
        SELECT * FROM aut07b_bitacora_inicial
    ) OR EXISTS (
        SELECT * FROM aut07b_bitacora_inicial
        EXCEPT ALL
        SELECT * FROM public.bitacora_cambio_roles
    ) THEN

        RAISE EXCEPTION 'La bitacora fue modificada.';

    END IF;

    RAISE NOTICE 'Integridad de perfiles verificada';
    RAISE NOTICE 'Integridad de roles verificada';
    RAISE NOTICE 'Integridad de bitacora verificada';

END;

$integridad$;

ROLLBACK;