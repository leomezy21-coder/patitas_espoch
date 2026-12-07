-- =====================================================
-- PATITAS ESPOCH
-- 77_habilitar_eliminacion_fichas.sql
--
-- Habilitacion definitiva de la RPC de eliminacion.
-- Conserva las protecciones de los SQL 64 al 76i.
-- No elimina ninguna ficha.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';


-- =====================================================
-- 1. VERIFICAR LA FUNCION DE ELIMINACION
-- =====================================================

DO $validacion$
BEGIN

    IF NOT EXISTS (
        SELECT 1
        FROM pg_proc p
        JOIN pg_roles r
            ON r.oid = p.proowner
        WHERE p.oid =
            'public.eliminar_ficha_animal(uuid,text,text)'
                ::regprocedure
          AND p.prosecdef IS TRUE
          AND r.rolname = 'postgres'
    ) THEN

        RAISE EXCEPTION
            'La funcion de eliminacion no tiene la configuracion de seguridad esperada.';

    END IF;

END;
$validacion$;


-- =====================================================
-- 2. VERIFICAR LOS DISPARADORES DE PROTECCION
-- =====================================================

DO $disparadores$
BEGIN

    IF NOT EXISTS (

        SELECT 1

        FROM pg_trigger t

        WHERE t.tgrelid =
              'public.animales'::regclass

          AND t.tgname =
              'trg_proteger_estado_ficha_animal'

          AND t.tgfoid =
              'privado.fn_proteger_estado_ficha_animal()'
                  ::regprocedure

          AND t.tgenabled IN ('O', 'A')

          AND NOT t.tgisinternal

    ) THEN

        RAISE EXCEPTION
            'El disparador de proteccion de fichas no esta habilitado.';

    END IF;


    IF NOT EXISTS (

        SELECT 1

        FROM pg_trigger t

        WHERE t.tgrelid =
              'public.animales'::regclass

          AND t.tgname =
              'trg_validar_eliminacion_sin_operaciones_pendientes'

          AND t.tgfoid =
              'privado.validar_eliminacion_sin_operaciones_pendientes()'
                  ::regprocedure

          AND t.tgenabled IN ('O', 'A')

          AND NOT t.tgisinternal

    ) THEN

        RAISE EXCEPTION
            'El disparador de operaciones pendientes no esta habilitado.';

    END IF;

END;
$disparadores$;


-- =====================================================
-- 3. VERIFICAR RECUPERACIONES AUTOMATICAS
-- =====================================================

DO $recuperaciones$
BEGIN

    IF (

        SELECT count(DISTINCT jobname)

        FROM cron.job

        WHERE active IS TRUE

          AND jobname IN (
              'patitas-gemini-recuperar-abandonados',
              'patitas-telegram-recuperar-abandonados',
              'patitas-fcm-recuperar-abandonados'
          )

    ) <> 3 THEN

        RAISE EXCEPTION
            'No estan activas las tres recuperaciones automaticas.';

    END IF;

END;
$recuperaciones$;


-- =====================================================
-- 4. VERIFICAR SEGURIDAD DE FIREBASE
-- =====================================================

DO $firebase$
BEGIN

    IF has_column_privilege(
        'service_role',
        'public.notificaciones',
        'estado_envio',
        'UPDATE'
    ) THEN

        RAISE EXCEPTION
            'Firebase conserva permisos de escritura directa.';

    END IF;


    IF has_function_privilege(
        'service_role',
        'public.reclamar_notificaciones_fcm_pendientes(uuid,integer,integer)',
        'EXECUTE'
    ) THEN

        RAISE EXCEPTION
            'La antigua reclamacion de Firebase sigue habilitada.';

    END IF;


    IF NOT has_function_privilege(
        'service_role',
        'public.reclamar_notificaciones_fcm_v2(uuid)',
        'EXECUTE'
    ) OR NOT has_function_privilege(
        'service_role',
        'public.reclamo_fcm_vigente(uuid,uuid,uuid)',
        'EXECUTE'
    ) OR NOT has_function_privilege(
        'service_role',
        'public.finalizar_notificacion_fcm(uuid,uuid,text)',
        'EXECUTE'
    ) THEN

        RAISE EXCEPTION
            'Las nuevas funciones de Firebase no estan disponibles.';

    END IF;

END;
$firebase$;


-- =====================================================
-- 5. HABILITAR LA FUNCION DE ELIMINACION
-- =====================================================

REVOKE ALL

ON FUNCTION
    public.eliminar_ficha_animal(uuid,text,text)

FROM PUBLIC, anon, authenticated, service_role;


GRANT EXECUTE

ON FUNCTION
    public.eliminar_ficha_animal(uuid,text,text)

TO authenticated;


-- IMPORTANTE:
--
-- El permiso authenticated permite invocar la RPC,
-- pero no autoriza automaticamente la eliminacion.
--
-- La funcion exige internamente una cuenta activa
-- con rol administrador (id_rol = 3).
--
-- Los usuarios generales y el personal autorizado
-- no pueden eliminar fichas.


-- =====================================================
-- 6. COMPROBAR LOS PERMISOS DEFINITIVOS
-- =====================================================

DO $permisos$
BEGIN

    IF has_function_privilege(
        'anon',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    ) THEN

        RAISE EXCEPTION
            'Los usuarios anonimos no deben ejecutar la eliminacion.';

    END IF;


    IF has_function_privilege(
        'service_role',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    ) THEN

        RAISE EXCEPTION
            'service_role no debe ejecutar la eliminacion.';

    END IF;


    IF NOT has_function_privilege(
        'authenticated',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    ) THEN

        RAISE EXCEPTION
            'No se pudo habilitar la funcion de eliminacion.';

    END IF;

END;
$permisos$;


-- =====================================================
-- 7. MOSTRAR RESULTADO
-- =====================================================

SELECT

    'INSTALACION COMPLETADA' AS resultado,

    has_function_privilege(
        'authenticated',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    ) AS eliminacion_habilitada,

    has_function_privilege(
        'anon',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    ) AS acceso_anonimo,

    has_function_privilege(
        'service_role',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    ) AS acceso_service_role,

    (
        SELECT count(*)
        FROM public.animales
        WHERE eliminado IS TRUE
    ) AS fichas_eliminadas;


COMMIT;