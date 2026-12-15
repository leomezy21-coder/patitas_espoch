-- =====================================================
-- PATITAS ESPOCH
-- AUT-04: Autorizacion del administrador
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- =====================================================
-- 01. Verificar entorno y datos ficticios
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
        RAISE EXCEPTION
            'Administrador no disponible.';
    END IF;

    IF (
        SELECT array_agg(id_rol::integer ORDER BY id_rol)
        FROM public.usuario_roles
        WHERE id_usuario = v_usuario
    ) IS DISTINCT FROM ARRAY[1, 2, 3] THEN

        RAISE EXCEPTION
            'Asignacion de roles incorrecta.';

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
            'Animal activo no disponible.';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal =
            '61588a39-46d8-46fa-83e0-a415fcd2d26d'
          AND activo = false
          AND eliminado = false
    ) THEN
        RAISE EXCEPTION
            'Animal archivado no disponible.';
    END IF;

    RAISE NOTICE 'Entorno verificado';
    RAISE NOTICE 'Administrador verificado';
    RAISE NOTICE 'Roles 1, 2 y 3 verificados';
    RAISE NOTICE 'Animales ficticios verificados';

END;

$validacion$;

-- =====================================================
-- 02. Configurar identidad autenticada
-- =====================================================

SELECT set_config(
    'request.jwt.claim.sub',
    'a1000000-0000-4000-8000-000000000001',
    true
);

SELECT set_config(
    'request.jwt.claim.role',
    'authenticated',
    true
);

SELECT set_config(
    'request.jwt.claims',
    '{"sub":"a1000000-0000-4000-8000-000000000001","role":"authenticated"}',
    true
);

SET LOCAL ROLE authenticated;

-- =====================================================
-- 03. Pruebas de autorizacion
-- =====================================================

DO $prueba$

DECLARE

    v_usuario uuid :=
        'a1000000-0000-4000-8000-000000000001';

    v_animal_activo uuid :=
        'a2000000-0000-4000-8000-000000000002';

    v_animal_archivado uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

    v_prueba record;

    v_aprobadas integer := 0;
    v_fallidas integer := 0;

BEGIN

    IF current_user <> 'authenticated' THEN
        RAISE EXCEPTION 'Rol efectivo incorrecto.';
    END IF;

    IF auth.uid() IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION 'Identidad incorrecta.';
    END IF;

    RAISE NOTICE 'Rol authenticated verificado';
    RAISE NOTICE 'Identidad administrativa verificada';

    FOR v_prueba IN

        SELECT *
        FROM (
            VALUES

            (
                1,
                '01. Listar fichas',
                'SELECT public.listar_fichas_animales(false)',
                true
            ),

            (
                2,
                '02. Listar fichas propias',
                'SELECT public.listar_fichas_animales(true)',
                true
            ),

            (
                3,
                '03. Consultar ficha activa',
                format(
                    'SELECT public.obtener_ficha_animal(%L::uuid)',
                    v_animal_activo
                ),
                true
            ),

            (
                4,
                '04. Consultar ficha archivada',
                format(
                    'SELECT public.obtener_ficha_animal(%L::uuid)',
                    v_animal_archivado
                ),
                true
            ),

            (
                5,
                '05. Registro directo mediante RPC',
                format(
                    'SELECT public.registrar_animal_con_foto(
                        %L::uuid,
                        %L::uuid,
                        %L, %L, %L, %L, %L, %L, %L
                    )',
                    v_usuario,
                    'a2000000-0000-4000-8000-000000000096',
                    'Prueba administrador',
                    'Perro',
                    '',
                    'Macho',
                    'Prueba de autorizacion',
                    'https://res.cloudinary.com/prueba/image/upload/admin.png',
                    'patitas_espoch/pruebas/admin'
                ),
                false
            ),

            (
                6,
                '06. Aprobar registro',
                format(
                    'SELECT public.revisar_registro_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal_activo,
                    'aprobada',
                    'Registro verificado por administrador'
                ),
                true
            ),

            (
                7,
                '07. Rechazar registro',
                format(
                    'SELECT public.revisar_registro_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal_activo,
                    'rechazada',
                    'Informacion insuficiente para aprobar'
                ),
                true
            ),

            (
                8,
                '08. Validar comportamiento',
                format(
                    'SELECT public.validar_comportamiento_animal(
                        %L::uuid, %L, %L, %L
                    )',
                    v_animal_activo,
                    'favorable',
                    'Prueba administrativa',
                    'Prueba administrativa'
                ),
                false
            ),

            (
                9,
                '09. Validar vacunacion',
                format(
                    'SELECT public.validar_vacunacion_animal(
                        %L::uuid, %L, %L,
                        NULL::uuid, NULL::text,
                        NULL::date, NULL::date
                    )',
                    v_animal_activo,
                    'desfavorable',
                    'Prueba administrativa'
                ),
                false
            ),

            (
                10,
                '10. Archivar ficha',
                format(
                    'SELECT public.archivar_ficha_animal(
                        %L::uuid
                    )',
                    v_animal_activo
                ),
                true
            ),

            (
                11,
                '11. Restaurar ficha',
                format(
                    'SELECT public.desarchivar_ficha_animal(
                        %L::uuid
                    )',
                    v_animal_archivado
                ),
                true
            ),

            (
                12,
                '12. Eliminar ficha',
                format(
                    'SELECT public.eliminar_ficha_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal_archivado,
                    'Prueba de autorizacion administrativa',
                    'ELIMINAR'
                ),
                true
            )

        ) AS pruebas(
            orden,
            nombre,
            sentencia,
            debe_permitirse
        )

        ORDER BY orden

    LOOP

        BEGIN

            EXECUTE v_prueba.sentencia;

            IF v_prueba.debe_permitirse THEN

                -- Revertir individualmente la operacion
                -- permitida para conservar los datos
                -- originales entre pruebas.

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

                v_aprobadas := v_aprobadas + 1;

                RAISE NOTICE
                    '%: APROBADA. Operacion permitida y revertida.',
                    v_prueba.nombre;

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
    RAISE NOTICE 'AUT-04: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %',
        v_aprobadas + v_fallidas;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_aprobadas <> 12 OR v_fallidas <> 0 THEN
        RAISE EXCEPTION 'AUT-04 requiere revision.';
    END IF;

    RAISE NOTICE 'AUT-04: 12/12 APROBADAS';

END;

$prueba$;

RESET ROLE;

-- =====================================================
-- 04. Verificar conservacion de los animales
-- =====================================================

DO $integridad$

BEGIN

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal =
            'a2000000-0000-4000-8000-000000000002'
          AND activo = true
          AND eliminado = false
    ) THEN

        RAISE EXCEPTION
            'El animal activo fue alterado.';

    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal =
            '61588a39-46d8-46fa-83e0-a415fcd2d26d'
          AND activo = false
          AND eliminado = false
    ) THEN

        RAISE EXCEPTION
            'El animal archivado fue alterado.';

    END IF;

    RAISE NOTICE 'Integridad de los animales verificada';

END;

$integridad$;

ROLLBACK;