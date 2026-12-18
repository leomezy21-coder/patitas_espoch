-- PATITAS ESPOCH - F04: correccion de datos del animal.
-- SOLO en una base de pruebas local vacia.
-- Requiere los SQL 99 al 107 instalados.
-- Datos ficticios. No utiliza Cloudinary.

\set ON_ERROR_STOP on

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
DECLARE

    v_admin uuid := gen_random_uuid();
    v_personal uuid := gen_random_uuid();
    v_general uuid := gen_random_uuid();

    v_animal uuid := gen_random_uuid();
    v_solicitud uuid := gen_random_uuid();
    v_verificacion uuid;

    v_version bigint;
    v_ciclo integer;

    v_inicio jsonb;
    v_resultado jsonb;
    v_reintento jsonb;

    v_token uuid;
    v_huella text;

    v_contenido jsonb;
    v_total integer;

BEGIN

    -- =====================================================
    -- F04-01. PROTEGER EL ENTORNO
    -- =====================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F04: base de datos incorrecta';
    END IF;

   IF EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id IN (v_admin, v_personal, v_general)
       OR email IN (
           'f04.admin@espoch.edu.ec',
           'f04.personal@espoch.edu.ec',
           'f04.general@espoch.edu.ec'
       )
)
OR EXISTS (
    SELECT 1
    FROM public.animales
    WHERE id_animal = v_animal
)
OR EXISTS (
    SELECT 1
    FROM privado.solicitudes_correccion_animal
    WHERE id_solicitud = v_solicitud
)
THEN
    RAISE EXCEPTION
        'F04: conflicto con los identificadores de prueba';
END IF;

    RAISE NOTICE 'F04-01 OK: entorno protegido';

    -- =====================================================
    -- F04-02. CREAR USUARIOS FICTICIOS
    -- =====================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f04.admin@espoch.edu.ec'),
        (v_personal, 'f04.personal@espoch.edu.ec'),
        (v_general, 'f04.general@espoch.edu.ec');

    INSERT INTO public.usuario_roles (
        id_usuario,
        id_rol
    )
    VALUES
        (v_admin, 2),
        (v_admin, 3),
        (v_personal, 2)
    ON CONFLICT DO NOTHING;

    UPDATE public.perfiles_usuario
    SET id_rol = 3, activo = true
    WHERE id_usuario = v_admin;

    UPDATE public.perfiles_usuario
    SET id_rol = 2, activo = true
    WHERE id_usuario = v_personal;

    UPDATE public.perfiles_usuario
    SET id_rol = 1, activo = true
    WHERE id_usuario = v_general;

    RAISE NOTICE 'F04-02 OK: usuarios preparados';

    -- =====================================================
    -- F04-03. REGISTRAR ANIMAL
    -- =====================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_general::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claim.role',
        'service_role',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_general,
            'role', 'service_role'
        )::text,
        true
    );

    SET LOCAL ROLE service_role;

    PERFORM public.registrar_animal_con_foto(
        v_general,
        v_animal,
        'Animal F04',
        'Perro',
        '',
        'Macho',
        'Caracteristicas originales',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'
            || v_general::text
            || '/'
            || v_animal::text
    );

    RESET ROLE;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F04-03 OK: animal registrado';

    -- =====================================================
    -- F04-04. ASIGNAR REVISION
    -- =====================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_personal::text,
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
            'sub', v_personal,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.tomar_revision_animal(
        v_animal,
        v_version
    );

    RESET ROLE;

    SELECT version_ficha, ciclo_revision
    INTO STRICT v_version, v_ciclo
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F04-04 OK: revision asignada';

    -- =====================================================
    -- F04-05. REGISTRAR VERIFICACION CON OBSERVACIONES
    -- =====================================================

    SET LOCAL ROLE authenticated;

    v_verificacion :=
        public.registrar_verificacion_fisica_animal(
            v_animal,
            v_version,
            'con_observaciones',
            true,
            false,
            true,
            'Se requiere corregir los datos del animal'
        );

    RESET ROLE;

    IF v_verificacion IS NULL THEN
        RAISE EXCEPTION
            'F04: no se registro la verificacion';
    END IF;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F04-05 OK: verificacion registrada';

    -- =====================================================
    -- F04-06. INICIAR CORRECCION CON CONTENIDO
    -- =====================================================

    PERFORM set_config(
        'request.jwt.claim.role',
        'service_role',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_personal,
            'role', 'service_role'
        )::text,
        true
    );

    SET LOCAL ROLE service_role;

    v_inicio :=
        public.iniciar_correccion_animal_con_contenido(
            v_personal,
            v_solicitud,
            v_animal,
            v_version,
            true,
            false,
            'Animal F04 corregido',
            'Perro',
            '',
            'Macho',
            'Caracteristicas fisicas corregidas',
            'Observaciones corregidas',
            'Correccion de datos verificados',
            NULL
        );

    RESET ROLE;

    IF v_inicio ->> 'estado'
        IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION
            'F04: estado de inicio incorrecto: %',
            v_inicio;
    END IF;

    SELECT
        token_procesamiento,
        huella_solicitud,
        contenido_solicitud
    INTO STRICT
        v_token,
        v_huella,
        v_contenido
    FROM privado.solicitudes_correccion_animal
    WHERE id_solicitud = v_solicitud;

    IF v_token IS NULL
        OR v_huella IS NULL
        OR v_contenido IS NULL
    THEN
        RAISE EXCEPTION
            'F04: solicitud incompleta';
    END IF;

    RAISE NOTICE 'F04-06 OK: solicitud persistida';

    -- =====================================================
    -- F04-07. COMPROBAR VERIFICACION ORIGINAL
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND id_verificacion = v_verificacion
          AND id_animal = v_animal
          AND id_usuario = v_personal
          AND corregir_datos = true
          AND corregir_fotografia = false
    ) THEN
        RAISE EXCEPTION
            'F04: vinculacion de verificacion incorrecta';
    END IF;

    RAISE NOTICE 'F04-07 OK: verificacion vinculada';

    -- =====================================================
    -- F04-08. COMPROBAR INMUTABILIDAD
    -- =====================================================

    BEGIN

        UPDATE privado.solicitudes_correccion_animal
        SET contenido_solicitud =
            jsonb_set(
                contenido_solicitud,
                '{motivo}',
                '"Contenido alterado"'::jsonb
            )
        WHERE id_solicitud = v_solicitud;

        RAISE EXCEPTION
            'F04: se permitio modificar el contenido';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            NULL;

    END;

    RAISE NOTICE 'F04-08 OK: contenido inmutable';

    -- =====================================================
    -- F04-09. COMPROBAR RESTRICCION DIFERIDA
    -- =====================================================

    SET CONSTRAINTS ALL IMMEDIATE;

    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE 'F04-09 OK: restricciones satisfechas';

    -- =====================================================
    -- F04-10. CONFIRMAR CORRECCION
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_resultado :=
        public.confirmar_correccion_animal_persistida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella
        );

    RESET ROLE;

    IF v_resultado ->> 'estado'
        IS DISTINCT FROM 'completada'
    THEN
        RAISE EXCEPTION
            'F04: correccion no completada: %',
            v_resultado;
    END IF;

    RAISE NOTICE 'F04-10 OK: correccion completada';

    -- =====================================================
    -- F04-11. COMPROBAR DATOS Y VERSION
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND nombre = 'Animal F04 corregido'
          AND caracteristicas_fisicas =
              'Caracteristicas fisicas corregidas'
          AND observaciones = 'Observaciones corregidas'
          AND version_ficha = v_version + 1
          AND ciclo_revision = v_ciclo
          AND revision_asignada_a = v_personal
    ) THEN
        RAISE EXCEPTION
            'F04: datos o version incorrectos';
    END IF;

    RAISE NOTICE 'F04-11 OK: datos y version correctos';

    -- =====================================================
    -- F04-12. COMPROBAR SOLICITUD FINALIZADA
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND estado = 'completada'
          AND token_procesamiento IS NULL
          AND procesamiento_hasta IS NULL
          AND contenido_solicitud = v_contenido
          AND resultado = v_resultado
    ) THEN
        RAISE EXCEPTION
            'F04: estado final incorrecto';
    END IF;

    RAISE NOTICE 'F04-12 OK: resultado persistido';

    -- =====================================================
    -- F04-13. COMPROBAR REINTENTO IDEMPOTENTE
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_reintento :=
        public.confirmar_correccion_animal_persistida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella
        );

    RESET ROLE;

    IF v_reintento IS DISTINCT FROM v_resultado THEN
        RAISE EXCEPTION
            'F04: resultado diferente durante reintento';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND version_ficha = v_version + 1
    ) THEN
        RAISE EXCEPTION
            'F04: el reintento modifico la version';
    END IF;

    RAISE NOTICE 'F04-13 OK: reintento idempotente';

    -- =====================================================
    -- F04-14. COMPROBAR QUE NO SE DUPLICO LA FOTOGRAFIA
    -- =====================================================

    SELECT count(*)
    INTO v_total
    FROM public.fotografias
    WHERE id_animal = v_animal
      AND id_avistamiento IS NULL;

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'F04: cantidad inesperada de fotografias';
    END IF;

    RAISE NOTICE 'F04-14 OK: fotografia original conservada';

    RAISE NOTICE 'F04: TODAS LAS PRUEBAS SUPERADAS';

END;
$$;

ROLLBACK;