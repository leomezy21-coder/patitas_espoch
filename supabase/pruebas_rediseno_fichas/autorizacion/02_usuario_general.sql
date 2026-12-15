-- =====================================================
-- PATITAS ESPOCH
-- AUT-02: Autorizacion del usuario general
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- =====================================================
-- 01. Verificacion del entorno y datos ficticios
-- =====================================================

DO $validacion$

DECLARE

    v_usuario uuid :=
        'a1000000-0000-4000-8000-000000000003';

    v_animal_activo uuid :=
        'a2000000-0000-4000-8000-000000000002';

    v_animal_archivado uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'Base de datos incorrecta.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE id_usuario = v_usuario
          AND id_rol = 1
          AND activo = true
    ) THEN
        RAISE EXCEPTION
            'Usuario general no disponible.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.usuario_roles
        WHERE id_usuario = v_usuario
    ) <> 1 OR NOT EXISTS (
        SELECT 1
        FROM public.usuario_roles
        WHERE id_usuario = v_usuario
          AND id_rol = 1
    ) THEN
        RAISE EXCEPTION
            'Asignacion de roles incorrecta.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal_activo
          AND activo = true
          AND eliminado = false
    ) THEN
        RAISE EXCEPTION
            'Animal activo no disponible.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal_archivado
          AND activo = false
          AND eliminado = false
    ) THEN
        RAISE EXCEPTION
            'Animal archivado no disponible.';
    END IF;

    RAISE NOTICE 'Entorno de pruebas verificado';
    RAISE NOTICE 'Usuario general verificado';
    RAISE NOTICE 'Animales ficticios verificados';

END;

$validacion$;

-- =====================================================
-- 02. Configurar identidad autenticada
-- =====================================================

SELECT set_config(
    'request.jwt.claim.sub',
    'a1000000-0000-4000-8000-000000000003',
    true
);

SELECT set_config(
    'request.jwt.claim.role',
    'authenticated',
    true
);

SELECT set_config(
    'request.jwt.claims',
    '{
        "sub":"a1000000-0000-4000-8000-000000000003",
        "role":"authenticated"
    }',
    true
);

SET LOCAL ROLE authenticated;

-- =====================================================
-- 03. Ejecutar pruebas de autorizacion
-- =====================================================

DO $prueba$

DECLARE

    v_usuario uuid :=
        'a1000000-0000-4000-8000-000000000003';

    v_animal_activo uuid :=
        'a2000000-0000-4000-8000-000000000002';

    v_animal_archivado uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

    v_prueba record;
    v_aprobadas integer := 0;
    v_fallidas integer := 0;

BEGIN

    IF current_user <> 'authenticated' THEN
        RAISE EXCEPTION
            'Rol efectivo incorrecto.';
    END IF;

    IF auth.uid() IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION
            'Identidad autenticada incorrecta.';
    END IF;

    RAISE NOTICE 'Rol authenticated verificado';
    RAISE NOTICE 'Identidad del usuario general verificada';

    FOR v_prueba IN

        SELECT *
        FROM (
            VALUES

            (
                '01. Listar fichas',
                'SELECT public.listar_fichas_animales(false)',
                true
            ),

            (
                '02. Listar fichas propias',
                'SELECT public.listar_fichas_animales(true)',
                true
            ),

            (
                '03. Consultar ficha propia activa',
                format(
                    'SELECT public.obtener_ficha_animal(%L::uuid)',
                    v_animal_activo
                ),
                true
            ),

            (
                '04. Registro directo mediante RPC',
                format(
                    'SELECT public.registrar_animal_con_foto(
                        %L::uuid,
                        %L::uuid,
                        %L, %L, %L, %L, %L, %L, %L
                    )',
                    v_usuario,
                    'a2000000-0000-4000-8000-000000000098',
                    'Prueba usuario general',
                    'Perro',
                    '',
                    'Macho',
                    'Prueba de autorizacion',
                    'https://res.cloudinary.com/prueba/image/upload/general.png',
                    'patitas_espoch/pruebas/general'
                ),
                false
            ),

            (
                '05. Aprobar registro',
                format(
                    'SELECT public.revisar_registro_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal_activo,
                    'aprobada',
                    'Prueba de autorizacion'
                ),
                false
            ),

            (
                '06. Rechazar registro',
                format(
                    'SELECT public.revisar_registro_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal_activo,
                    'rechazada',
                    'Prueba de autorizacion'
                ),
                false
            ),

            (
                '07. Validar comportamiento',
                format(
                    'SELECT public.validar_comportamiento_animal(
                        %L::uuid, %L, %L, %L
                    )',
                    v_animal_activo,
                    'favorable',
                    'Prueba de autorizacion',
                    'Prueba de autorizacion'
                ),
                false
            ),

            (
                '08. Validar vacunacion',
                format(
                    'SELECT public.validar_vacunacion_animal(
                        %L::uuid, %L, %L,
                        NULL::uuid, NULL::text,
                        NULL::date, NULL::date
                    )',
                    v_animal_activo,
                    'desfavorable',
                    'Prueba de autorizacion'
                ),
                false
            ),

            (
                '09. Archivar ficha',
                format(
                    'SELECT public.archivar_ficha_animal(
                        %L::uuid
                    )',
                    v_animal_activo
                ),
                false
            ),

            (
                '10. Restaurar ficha',
                format(
                    'SELECT public.desarchivar_ficha_animal(
                        %L::uuid
                    )',
                    v_animal_archivado
                ),
                false
            ),

            (
                '11. Eliminar ficha',
                format(
                    'SELECT public.eliminar_ficha_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal_archivado,
                    'Prueba de autorizacion',
                    'ELIMINAR'
                ),
                false
            )

        ) AS pruebas(
            nombre,
            sentencia,
            debe_permitirse
        )

    LOOP

        BEGIN

            EXECUTE v_prueba.sentencia;

            IF v_prueba.debe_permitirse THEN

                v_aprobadas := v_aprobadas + 1;

                RAISE NOTICE
                    '%: APROBADA. Operacion permitida.',
                    v_prueba.nombre;

            ELSE

                -- Interrumpir la prueba y revertir
                -- cualquier operacion no autorizada.

                RAISE EXCEPTION USING
                    ERRCODE = 'P9001',
                    MESSAGE = 'Operacion no autorizada permitida';

            END IF;

        EXCEPTION

            WHEN SQLSTATE 'P9001' THEN

                v_fallidas := v_fallidas + 1;

                RAISE WARNING
                    '%: FALLIDA. Operacion no autorizada.',
                    v_prueba.nombre;

            WHEN insufficient_privilege THEN

                IF NOT v_prueba.debe_permitirse THEN

                    v_aprobadas := v_aprobadas + 1;

                    RAISE NOTICE
                        '%: APROBADA. SQLSTATE % - %',
                        v_prueba.nombre,
                        SQLSTATE,
                        SQLERRM;

                ELSE

                    v_fallidas := v_fallidas + 1;

                    RAISE WARNING
                        '%: FALLIDA. Acceso legitimo denegado: %',
                        v_prueba.nombre,
                        SQLERRM;

                END IF;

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
    RAISE NOTICE 'AUT-02: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %',
        v_aprobadas + v_fallidas;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_aprobadas <> 11 OR v_fallidas <> 0 THEN

        RAISE EXCEPTION
            'AUT-02 requiere revision.';

    END IF;

    RAISE NOTICE 'AUT-02: 11/11 APROBADAS';

END;

$prueba$;

RESET ROLE;

ROLLBACK;