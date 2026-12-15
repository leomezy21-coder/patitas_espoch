-- =====================================================
-- PATITAS ESPOCH
-- AUT-01: Autorizacion de usuarios anonimos
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $validacion$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'Base de datos incorrecta. Prueba cancelada.';
    END IF;

END;
$validacion$;

-- Eliminar cualquier identidad JWT previa.

SELECT set_config(
    'request.jwt.claim.sub', '', true
);

SELECT set_config(
    'request.jwt.claim.role', 'anon', true
);

SELECT set_config(
    'request.jwt.claims', '{"role":"anon"}', true
);

SET LOCAL ROLE anon;

DO $prueba$

DECLARE

    v_animal uuid :=
        'a2000000-0000-4000-8000-000000000002';

    v_usuario uuid :=
        'a1000000-0000-4000-8000-000000000003';

    v_prueba record;

    v_aprobadas integer := 0;
    v_fallidas integer := 0;

BEGIN

    IF current_user <> 'anon' THEN
        RAISE EXCEPTION 'Rol de prueba incorrecto.';
    END IF;

    RAISE NOTICE 'Rol anon verificado';

    FOR v_prueba IN

        SELECT *
        FROM (
            VALUES

            (
                '01. Listar fichas',
                format(
                    'SELECT public.listar_fichas_animales(false)'
                )
            ),

            (
                '02. Obtener ficha',
                format(
                    'SELECT public.obtener_ficha_animal(%L::uuid)',
                    v_animal
                )
            ),

            (
                '03. Registrar animal',
                format(
                    'SELECT public.registrar_animal_con_foto(
                        %L::uuid,
                        %L::uuid,
                        %L, %L, %L, %L, %L, %L, %L
                    )',
                    v_usuario,
                    'a2000000-0000-4000-8000-000000000099',
                    'Prueba anonima',
                    'Perro',
                    '',
                    'Macho',
                    'Prueba de autorizacion',
                    'https://res.cloudinary.com/prueba/image/upload/anon.png',
                    'patitas_espoch/pruebas/anon'
                )
            ),

            (
                '04. Revisar registro',
                format(
                    'SELECT public.revisar_registro_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal,
                    'aprobada',
                    'Prueba anonima'
                )
            ),

            (
                '05. Validar comportamiento',
                format(
                    'SELECT public.validar_comportamiento_animal(
                        %L::uuid, %L, %L, %L
                    )',
                    v_animal,
                    'favorable',
                    'Prueba anonima',
                    'Prueba anonima'
                )
            ),

            (
                '06. Validar vacunacion',
                format(
                    'SELECT public.validar_vacunacion_animal(
                        %L::uuid, %L, %L,
                        NULL::uuid, NULL::text,
                        NULL::date, NULL::date
                    )',
                    v_animal,
                    'favorable',
                    'Prueba anonima'
                )
            ),

            (
                '07. Archivar ficha',
                format(
                    'SELECT public.archivar_ficha_animal(%L::uuid)',
                    v_animal
                )
            ),

            (
                '08. Desarchivar ficha',
                format(
                    'SELECT public.desarchivar_ficha_animal(%L::uuid)',
                    v_animal
                )
            ),

            (
                '09. Eliminar ficha',
                format(
                    'SELECT public.eliminar_ficha_animal(
                        %L::uuid, %L, %L
                    )',
                    v_animal,
                    'Prueba anonima',
                    'ELIMINAR'
                )
            )

        ) AS pruebas(nombre, sentencia)

    LOOP

        BEGIN

            EXECUTE v_prueba.sentencia;

            v_fallidas := v_fallidas + 1;

            RAISE WARNING
                '%: FALLIDA. Operacion permitida.',
                v_prueba.nombre;

        EXCEPTION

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
    RAISE NOTICE 'AUT-01: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: %',
        v_aprobadas + v_fallidas;
    RAISE NOTICE 'Pruebas aprobadas: %', v_aprobadas;
    RAISE NOTICE 'Pruebas fallidas: %', v_fallidas;
    RAISE NOTICE '====================================';

    IF v_aprobadas <> 9 OR v_fallidas <> 0 THEN
        RAISE EXCEPTION
            'AUT-01 FALLIDA';
    END IF;

    RAISE NOTICE 'AUT-01: 9/9 APROBADAS';

END;
$prueba$;

RESET ROLE;

ROLLBACK;