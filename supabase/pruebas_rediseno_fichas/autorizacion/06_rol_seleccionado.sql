-- =====================================================
-- PATITAS ESPOCH
-- AUT-06: Seguridad del rol seleccionado
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- =====================================================
-- 01. Verificar entorno
-- =====================================================

DO $validacion$

DECLARE

    v_usuario uuid :=
        'a1000000-0000-4000-8000-000000000001';

BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION 'Base de datos incorrecta.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE id_usuario = v_usuario
          AND id_rol = 3
          AND activo = true
    ) THEN
        RAISE EXCEPTION 'Administrador no disponible.';
    END IF;

    IF (
        SELECT array_agg(id_rol::integer ORDER BY id_rol)
        FROM public.usuario_roles
        WHERE id_usuario = v_usuario
    ) IS DISTINCT FROM ARRAY[1, 2, 3] THEN

        RAISE EXCEPTION 'Asignacion de roles incorrecta.';

    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal =
            'a2000000-0000-4000-8000-000000000002'
          AND activo = true
          AND eliminado = false
    ) THEN
        RAISE EXCEPTION 'Animal activo no disponible.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal =
            '61588a39-46d8-46fa-83e0-a415fcd2d26d'
          AND activo = false
          AND eliminado = false
    ) THEN
        RAISE EXCEPTION 'Animal archivado no disponible.';
    END IF;

    RAISE NOTICE 'Entorno verificado';
    RAISE NOTICE 'Administrador activo verificado';
    RAISE NOTICE 'Roles asignados: 1, 2 y 3';
    RAISE NOTICE 'Animales ficticios verificados';

END;

$validacion$;

-- =====================================================
-- 02. Evaluar los tres roles seleccionados
-- =====================================================

DO $prueba$

DECLARE

    v_usuario uuid :=
        'a1000000-0000-4000-8000-000000000001';

    v_animal uuid :=
        'a2000000-0000-4000-8000-000000000002';

    v_archivado uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

    v_rol integer;
    v_prueba record;

    v_permitida boolean;

    v_aprobadas integer := 0;
    v_fallidas integer := 0;

    v_aprobadas_rol integer;
    v_fallidas_rol integer;

BEGIN

    FOR v_rol IN 1..3 LOOP

        RESET ROLE;

        -- Seleccion temporal del rol.
        -- No se modifican los roles asignados.

        UPDATE public.perfiles_usuario
        SET id_rol = v_rol
        WHERE id_usuario = v_usuario;

        IF NOT EXISTS (
            SELECT 1
            FROM public.perfiles_usuario
            WHERE id_usuario = v_usuario
              AND id_rol = v_rol
              AND activo = true
        ) THEN
            RAISE EXCEPTION
                'No se pudo seleccionar el rol %.',
                v_rol;
        END IF;

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_usuario::text,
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
                'sub', v_usuario,
                'role', 'authenticated'
            )::text,
            true
        );

        SET LOCAL ROLE authenticated;

        IF current_user <> 'authenticated' THEN
            RAISE EXCEPTION 'Rol efectivo incorrecto.';
        END IF;

        IF auth.uid() IS DISTINCT FROM v_usuario THEN
            RAISE EXCEPTION 'Identidad incorrecta.';
        END IF;

        v_aprobadas_rol := 0;
        v_fallidas_rol := 0;

        RAISE NOTICE '====================================';
        RAISE NOTICE 'ROL SELECCIONADO: %', v_rol;
        RAISE NOTICE 'Identidad autenticada verificada';

        FOR v_prueba IN

            SELECT *
            FROM (
                VALUES

                (
                    1,
                    'Listar fichas',
                    'SELECT public.listar_fichas_animales(false)',
                    ARRAY[1, 2, 3]
                ),

                (
                    2,
                    'Consultar ficha activa',
                    format(
                        'SELECT public.obtener_ficha_animal(%L::uuid)',
                        v_animal
                    ),
                    ARRAY[1, 2, 3]
                ),

                (
                    3,
                    'Aprobar registro',
                    format(
                        'SELECT public.revisar_registro_animal(
                            %L::uuid, %L, %L
                        )',
                        v_animal,
                        'aprobada',
                        'Prueba de rol seleccionado'
                    ),
                    ARRAY[3]
                ),

                (
                    4,
                    'Rechazar registro',
                    format(
                        'SELECT public.revisar_registro_animal(
                            %L::uuid, %L, %L
                        )',
                        v_animal,
                        'rechazada',
                        'Prueba de rol seleccionado'
                    ),
                    ARRAY[3]
                ),

                (
                    5,
                    'Validar comportamiento',
                    format(
                        'SELECT public.validar_comportamiento_animal(
                            %L::uuid, %L, %L, %L
                        )',
                        v_animal,
                        'favorable',
                        'Prueba de rol seleccionado',
                        'Seguimiento periodico'
                    ),
                    ARRAY[2]
                ),

                (
                    6,
                    'Validar vacunacion',
                    format(
                        'SELECT public.validar_vacunacion_animal(
                            %L::uuid, %L, %L,
                            NULL::uuid, NULL::text,
                            NULL::date, NULL::date
                        )',
                        v_animal,
                        'desfavorable',
                        'Prueba de rol seleccionado'
                    ),
                    ARRAY[2]
                ),

                (
                    7,
                    'Archivar ficha',
                    format(
                        'SELECT public.archivar_ficha_animal(%L::uuid)',
                        v_animal
                    ),
                    ARRAY[3]
                ),

                (
                    8,
                    'Restaurar ficha',
                    format(
                        'SELECT public.desarchivar_ficha_animal(%L::uuid)',
                        v_archivado
                    ),
                    ARRAY[3]
                ),

                (
                    9,
                    'Eliminar ficha',
                    format(
                        'SELECT public.eliminar_ficha_animal(
                            %L::uuid, %L, %L
                        )',
                        v_archivado,
                        'Prueba de rol seleccionado',
                        'ELIMINAR'
                    ),
                    ARRAY[3]
                ),

                (
                    10,
                    'Registro directo mediante RPC',
                    format(
                        'SELECT public.registrar_animal_con_foto(
                            %L::uuid,
                            %L::uuid,
                            %L, %L, %L, %L, %L, %L, %L
                        )',
                        v_usuario,
                        'a2000000-0000-4000-8000-000000000095',
                        'Prueba rol seleccionado',
                        'Perro',
                        '',
                        'Macho',
                        'Prueba de autorizacion',
                        'https://res.cloudinary.com/prueba/image/upload/rol.png',
                        'patitas_espoch/pruebas/rol'
                    ),
                    ARRAY[]::integer[]
                )

            ) AS pruebas(
                orden,
                nombre,
                sentencia,
                roles_permitidos
            )

            ORDER BY orden

        LOOP

            v_permitida :=
                v_rol = ANY(v_prueba.roles_permitidos);

            BEGIN

                EXECUTE v_prueba.sentencia;

                IF v_permitida THEN

                    RAISE EXCEPTION USING
                        ERRCODE = 'P9002',
                        MESSAGE = 'Operacion permitida verificada';

                ELSE

                    RAISE EXCEPTION USING
                        ERRCODE = 'P9001',
                        MESSAGE = 'Operacion no autorizada permitida';

                END IF;

            EXCEPTION

                WHEN SQLSTATE 'P9002' THEN

                    v_aprobadas_rol := v_aprobadas_rol + 1;

                    RAISE NOTICE
                        'Rol % - %: APROBADA. Permitida y revertida.',
                        v_rol,
                        v_prueba.nombre;

                WHEN SQLSTATE 'P9001' THEN

                    v_fallidas_rol := v_fallidas_rol + 1;

                    RAISE WARNING
                        'Rol % - %: FALLIDA. Operacion no autorizada.',
                        v_rol,
                        v_prueba.nombre;

                WHEN insufficient_privilege THEN

                    IF NOT v_permitida THEN

                        v_aprobadas_rol :=
                            v_aprobadas_rol + 1;

                        RAISE NOTICE
                            'Rol % - %: APROBADA. Denegada: %',
                            v_rol,
                            v_prueba.nombre,
                            SQLERRM;

                    ELSE

                        v_fallidas_rol :=
                            v_fallidas_rol + 1;

                        RAISE WARNING
                            'Rol % - %: FALLIDA. Acceso legitimo denegado.',
                            v_rol,
                            v_prueba.nombre;

                    END IF;

                WHEN OTHERS THEN

                    v_fallidas_rol := v_fallidas_rol + 1;

                    RAISE WARNING
                        'Rol % - %: FALLIDA. Error % - %',
                        v_rol,
                        v_prueba.nombre,
                        SQLSTATE,
                        SQLERRM;

            END;

        END LOOP;

        RAISE NOTICE
            'RESULTADO ROL %: %/10 APROBADAS',
            v_rol,
            v_aprobadas_rol;

        v_aprobadas := v_aprobadas + v_aprobadas_rol;
        v_fallidas := v_fallidas + v_fallidas_rol;

        RESET ROLE;

    END LOOP;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-06: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %',
        v_aprobadas + v_fallidas;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_aprobadas <> 30 OR v_fallidas <> 0 THEN
        RAISE EXCEPTION 'AUT-06 requiere revision.';
    END IF;

    RAISE NOTICE 'AUT-06: 30/30 APROBADAS';

END;

$prueba$;

RESET ROLE;

ROLLBACK;