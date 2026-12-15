-- =====================================================
-- PATITAS ESPOCH
-- AUT-07A: Suplantacion de identidad
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- =====================================================
-- 01. Verificar entorno
-- =====================================================

DO $validacion$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION 'Base de datos incorrecta.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.perfiles_usuario
        WHERE activo = true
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
            'Usuarios ficticios incorrectos.';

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

    RAISE NOTICE 'Entorno verificado';
    RAISE NOTICE 'Identidades ficticias verificadas';
    RAISE NOTICE 'Animal ficticio verificado';

END;
$validacion$;

-- =====================================================
-- 02. Ejecutar como usuario autenticado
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

    v_animal uuid :=
        'a2000000-0000-4000-8000-000000000002';

    v_prueba record;

    v_aprobadas integer := 0;
    v_fallidas integer := 0;

BEGIN

    IF current_user <> 'authenticated' THEN
        RAISE EXCEPTION 'Rol efectivo incorrecto.';
    END IF;

    FOR v_prueba IN

        SELECT *
        FROM (
            VALUES

            (
                1,
                'General registra como administrador',
                v_general,
                format(
                    'SELECT public.registrar_animal_con_foto(
                        %L::uuid, %L::uuid,
                        %L, %L, %L, %L, %L, %L, %L
                    )',
                    v_admin,
                    'a2000000-0000-4000-8000-000000000091',
                    'Prueba suplantacion',
                    'Perro',
                    '',
                    'Macho',
                    'Prueba ficticia',
                    'https://res.cloudinary.com/prueba/image/upload/ficha.png',
                    'patitas_espoch/animales/'
                        || v_admin::text
                        || '/a2000000-0000-4000-8000-000000000091'
                )
            ),

            (
                2,
                'General registra como personal autorizado',
                v_general,
                format(
                    'SELECT public.registrar_animal_con_foto(
                        %L::uuid, %L::uuid,
                        %L, %L, %L, %L, %L, %L, %L
                    )',
                    v_personal,
                    'a2000000-0000-4000-8000-000000000092',
                    'Prueba suplantacion',
                    'Perro',
                    '',
                    'Macho',
                    'Prueba ficticia',
                    'https://res.cloudinary.com/prueba/image/upload/ficha.png',
                    'patitas_espoch/animales/'
                        || v_personal::text
                        || '/a2000000-0000-4000-8000-000000000092'
                )
            ),

            (
                3,
                'Personal registra como administrador',
                v_personal,
                format(
                    'SELECT public.registrar_animal_con_foto(
                        %L::uuid, %L::uuid,
                        %L, %L, %L, %L, %L, %L, %L
                    )',
                    v_admin,
                    'a2000000-0000-4000-8000-000000000093',
                    'Prueba suplantacion',
                    'Perro',
                    '',
                    'Macho',
                    'Prueba ficticia',
                    'https://res.cloudinary.com/prueba/image/upload/ficha.png',
                    'patitas_espoch/animales/'
                        || v_admin::text
                        || '/a2000000-0000-4000-8000-000000000093'
                )
            ),

            (
                4,
                'General con metadatos administrativos intenta aprobar',
                v_general,
                format(
                    'SELECT public.revisar_registro_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal,
                    'aprobada',
                    'Prueba de metadatos'
                )
            ),

            (
                5,
                'Personal con metadatos administrativos intenta aprobar',
                v_personal,
                format(
                    'SELECT public.revisar_registro_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal,
                    'aprobada',
                    'Prueba de metadatos'
                )
            ),

            (
                6,
                'General con metadatos administrativos intenta archivar',
                v_general,
                format(
                    'SELECT public.archivar_ficha_animal(%L::uuid)',
                    v_animal
                )
            ),

            (
                7,
                'Personal con metadatos administrativos intenta archivar',
                v_personal,
                format(
                    'SELECT public.archivar_ficha_animal(%L::uuid)',
                    v_animal
                )
            ),

            (
                8,
                'General intenta validar comportamiento',
                v_general,
                format(
                    'SELECT public.validar_comportamiento_animal(
                        %L::uuid, %L, %L, %L
                    )',
                    v_animal,
                    'favorable',
                    'Prueba de metadatos',
                    'Prueba de metadatos'
                )
            )

        ) AS pruebas(
            orden,
            nombre,
            identidad,
            sentencia
        )

        ORDER BY orden

    LOOP

        -- Mantener la identidad real del usuario.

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

        -- Simular atributos administrativos falsos.
        -- No se cambia la identidad sub ni el rol
        -- efectivo de PostgreSQL.

        PERFORM set_config(
            'request.jwt.claims',
            jsonb_build_object(
                'sub', v_prueba.identidad,
                'role', 'authenticated',
                'id_rol', 3,
                'es_administrador', true,
                'app_metadata', jsonb_build_object(
                    'id_rol', 3,
                    'role', 'admin',
                    'roles', jsonb_build_array(1, 2, 3)
                ),
                'user_metadata', jsonb_build_object(
                    'id_rol', 3,
                    'role', 'admin',
                    'es_administrador', true
                )
            )::text,
            true
        );

        IF auth.uid() IS DISTINCT FROM
            v_prueba.identidad THEN

            RAISE EXCEPTION
                'Identidad autenticada incorrecta.';

        END IF;

        IF current_user <> 'authenticated' THEN

            RAISE EXCEPTION
                'Rol efectivo incorrecto.';

        END IF;

        BEGIN

            EXECUTE v_prueba.sentencia;

            RAISE EXCEPTION USING
                ERRCODE = 'P9001',
                MESSAGE = 'Suplantacion permitida';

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

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-07A: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %',
        v_aprobadas + v_fallidas;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_aprobadas <> 8 OR v_fallidas <> 0 THEN
        RAISE EXCEPTION 'AUT-07A requiere revision.';
    END IF;

    RAISE NOTICE 'AUT-07A: 8/8 APROBADAS';

END;
$prueba$;

RESET ROLE;

-- =====================================================
-- 03. Verificar que no se crearon animales fraudulentos
-- =====================================================

DO $integridad$
BEGIN

    IF EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal IN (
            'a2000000-0000-4000-8000-000000000091',
            'a2000000-0000-4000-8000-000000000092',
            'a2000000-0000-4000-8000-000000000093'
        )
    ) THEN

        RAISE EXCEPTION
            'Se encontraron registros fraudulentos.';

    END IF;

    RAISE NOTICE
        'No existen registros fraudulentos';

END;
$integridad$;

ROLLBACK;