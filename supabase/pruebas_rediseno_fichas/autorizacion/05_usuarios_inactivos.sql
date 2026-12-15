-- =====================================================
-- PATITAS ESPOCH
-- AUT-05: Autorizacion de usuarios inactivos
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- =====================================================
-- 01. Verificar entorno y preparar usuarios
-- =====================================================

DO $preparacion$

DECLARE
    v_total integer;

BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION 'Base de datos incorrecta.';
    END IF;

    SELECT count(*)
    INTO v_total
    FROM public.perfiles_usuario
    WHERE activo = true
      AND (
          (
              id_usuario =
                  'a1000000-0000-4000-8000-000000000003'
              AND id_rol = 1
          )
          OR
          (
              id_usuario =
                  'a1000000-0000-4000-8000-000000000002'
              AND id_rol = 2
          )
      );

    IF v_total <> 2 THEN
        RAISE EXCEPTION
            'Usuarios ficticios no disponibles.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal =
            'a2000000-0000-4000-8000-000000000002'
          AND activo = true
          AND eliminado = false
    ) THEN
        RAISE EXCEPTION
            'Animal ficticio no disponible.';
    END IF;

    RAISE NOTICE 'Entorno de pruebas verificado';

    -- Desactivacion temporal dentro de la transaccion.

    UPDATE public.perfiles_usuario
    SET activo = false
    WHERE id_usuario IN (
        'a1000000-0000-4000-8000-000000000003',
        'a1000000-0000-4000-8000-000000000002'
    );

    GET DIAGNOSTICS v_total = ROW_COUNT;

    IF v_total <> 2 THEN
        RAISE EXCEPTION
            'No se desactivaron ambos usuarios.';
    END IF;

    RAISE NOTICE 'Usuario general desactivado temporalmente';
    RAISE NOTICE 'Personal autorizado desactivado temporalmente';

END;

$preparacion$;

-- =====================================================
-- 02. Ejecutar con el rol real authenticated
-- =====================================================

SET LOCAL ROLE authenticated;

DO $prueba$

DECLARE

    v_usuario record;
    v_prueba record;

    v_animal uuid :=
        'a2000000-0000-4000-8000-000000000002';

    v_archivado uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

    v_aprobadas integer := 0;
    v_fallidas integer := 0;

BEGIN

    IF current_user <> 'authenticated' THEN
        RAISE EXCEPTION 'Rol efectivo incorrecto.';
    END IF;

    FOR v_usuario IN

        SELECT *
        FROM (
            VALUES
            (
                'Usuario general inactivo',
                'a1000000-0000-4000-8000-000000000003'::uuid
            ),
            (
                'Personal autorizado inactivo',
                'a1000000-0000-4000-8000-000000000002'::uuid
            )
        ) AS usuarios(nombre, id_usuario)

    LOOP

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_usuario.id_usuario::text,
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
                'sub', v_usuario.id_usuario,
                'role', 'authenticated'
            )::text,
            true
        );

        IF auth.uid() IS DISTINCT FROM
            v_usuario.id_usuario THEN

            RAISE EXCEPTION
                'Identidad autenticada incorrecta.';

        END IF;

        RAISE NOTICE '====================================';
        RAISE NOTICE 'Evaluando: %', v_usuario.nombre;
        RAISE NOTICE 'Identidad autenticada verificada';

        FOR v_prueba IN

            SELECT *
            FROM (
                VALUES

                (
                    '01. Listar fichas',
                    'SELECT public.listar_fichas_animales(false)'
                ),

                (
                    '02. Listar fichas propias',
                    'SELECT public.listar_fichas_animales(true)'
                ),

                (
                    '03. Obtener ficha',
                    format(
                        'SELECT public.obtener_ficha_animal(%L::uuid)',
                        v_animal
                    )
                ),

                (
                    '04. Aprobar registro',
                    format(
                        'SELECT public.revisar_registro_animal(
                            %L::uuid, %L, %L
                        )',
                        v_animal,
                        'aprobada',
                        'Prueba usuario inactivo'
                    )
                ),

                (
                    '05. Rechazar registro',
                    format(
                        'SELECT public.revisar_registro_animal(
                            %L::uuid, %L, %L
                        )',
                        v_animal,
                        'rechazada',
                        'Prueba usuario inactivo'
                    )
                ),

                (
                    '06. Validar comportamiento',
                    format(
                        'SELECT public.validar_comportamiento_animal(
                            %L::uuid, %L, %L, %L
                        )',
                        v_animal,
                        'favorable',
                        'Prueba usuario inactivo',
                        'Prueba usuario inactivo'
                    )
                ),

                (
                    '07. Validar vacunacion',
                    format(
                        'SELECT public.validar_vacunacion_animal(
                            %L::uuid, %L, %L,
                            NULL::uuid, NULL::text,
                            NULL::date, NULL::date
                        )',
                        v_animal,
                        'desfavorable',
                        'Prueba usuario inactivo'
                    )
                ),

                (
                    '08. Archivar ficha',
                    format(
                        'SELECT public.archivar_ficha_animal(%L::uuid)',
                        v_animal
                    )
                ),

                (
                    '09. Restaurar ficha',
                    format(
                        'SELECT public.desarchivar_ficha_animal(%L::uuid)',
                        v_archivado
                    )
                ),

                (
                    '10. Eliminar ficha',
                    format(
                        'SELECT public.eliminar_ficha_animal(
                            %L::uuid, %L, %L
                        )',
                        v_archivado,
                        'Prueba usuario inactivo',
                        'ELIMINAR'
                    )
                )

            ) AS pruebas(nombre, sentencia)

        LOOP

            BEGIN

                EXECUTE v_prueba.sentencia;

                -- Revertir cualquier operacion
                -- que haya sido permitida inesperadamente.

                RAISE EXCEPTION USING
                    ERRCODE = 'P9001',
                    MESSAGE = 'Operacion permitida a usuario inactivo';

            EXCEPTION

                WHEN SQLSTATE 'P9001' THEN

                    v_fallidas := v_fallidas + 1;

                    RAISE WARNING
                        '%: FALLIDA. Operacion permitida.',
                        v_prueba.nombre;

                WHEN insufficient_privilege THEN

                    v_aprobadas := v_aprobadas + 1;

                    RAISE NOTICE
                        '%: APROBADA. SQLSTATE % - %',
                        v_prueba.nombre,
                        SQLSTATE,
                        SQLERRM;

                WHEN OTHERS THEN

                    v_fallidas := v_fallidas + 1;

                    RAISE WARNING
                        '%: FALLIDA. Error inesperado % - %',
                        v_prueba.nombre,
                        SQLSTATE,
                        SQLERRM;

            END;

        END LOOP;

    END LOOP;

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-05: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %',
        v_aprobadas + v_fallidas;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_aprobadas <> 20 OR v_fallidas <> 0 THEN

        RAISE EXCEPTION 'AUT-05 requiere revision.';

    END IF;

    RAISE NOTICE 'AUT-05: 20/20 APROBADAS';

END;

$prueba$;

RESET ROLE;

-- Revertir tambien la desactivacion de los usuarios.

ROLLBACK;