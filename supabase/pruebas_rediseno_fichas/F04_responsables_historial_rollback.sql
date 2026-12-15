BEGIN;

SET LOCAL statement_timeout = '30s';
SET LOCAL lock_timeout = '5s';

DO $prueba$

DECLARE

    v_admin uuid := gen_random_uuid();
    v_personal uuid := gen_random_uuid();
    v_general uuid := gen_random_uuid();
    v_ajeno uuid := gen_random_uuid();
    v_animal uuid := gen_random_uuid();

    v_resultado jsonb;
    v_bloqueado boolean;

BEGIN

    -- ========================================================
    -- 01. Crear usuarios ficticios
    -- ========================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (
            v_admin,
            v_admin::text || '@espoch.edu.ec'
        ),
        (
            v_personal,
            v_personal::text || '@espoch.edu.ec'
        ),
        (
            v_general,
            v_general::text || '@espoch.edu.ec'
        ),
        (
            v_ajeno,
            v_ajeno::text || '@espoch.edu.ec'
        );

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
    SET
        id_rol = 3,
        activo = TRUE,
        nombre_completo = 'Administrador F04'
    WHERE id_usuario = v_admin;

    UPDATE public.perfiles_usuario
    SET
        id_rol = 2,
        activo = TRUE,
        nombre_completo = 'Personal F04'
    WHERE id_usuario = v_personal;

    UPDATE public.perfiles_usuario
    SET
        id_rol = 1,
        activo = TRUE,
        nombre_completo = 'Registrante F04'
    WHERE id_usuario = v_general;

    UPDATE public.perfiles_usuario
    SET
        id_rol = 1,
        activo = TRUE,
        nombre_completo = 'Usuario ajeno F04'
    WHERE id_usuario = v_ajeno;

    RAISE NOTICE 'F04-01 OK: Usuarios ficticios preparados.';

    -- ========================================================
    -- 02. Registrar ficha ficticia
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.role',
        'service_role',
        TRUE
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'role', 'service_role'
        )::text,
        TRUE
    );

    SET LOCAL ROLE service_role;

    PERFORM public.registrar_animal_con_foto(
        v_general,
        v_animal,
        'Animal prueba F04',
        'Perro',
        '',
        'Macho',
        'Ficha ficticia para probar responsables.',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'
            || v_general::text
            || '/'
            || v_animal::text
    );

    RESET ROLE;

    RAISE NOTICE 'F04-02 OK: Ficha ficticia registrada.';

    -- ========================================================
    -- 03. Personal autorizado toma la revision
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_personal::text,
        TRUE
    );

    PERFORM set_config(
        'request.jwt.claim.role',
        'authenticated',
        TRUE
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_personal,
            'role', 'authenticated'
        )::text,
        TRUE
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.tomar_revision_animal(
        v_animal,
        1
    );

    RAISE NOTICE 'F04-03 OK: Revision asignada.';

    -- ========================================================
    -- 04. Consultar responsables como personal autorizado
    -- ========================================================

    v_resultado :=
        public.obtener_responsables_historial_animal(
            v_animal
        );

    IF jsonb_typeof(v_resultado)
        IS DISTINCT FROM 'object' THEN

        RAISE EXCEPTION
            'F04-04 ERROR: La respuesta no es un objeto JSON.';

    END IF;

    RAISE NOTICE 'F04-04 OK: Formato JSON correcto.';

    IF v_resultado ->> v_personal::text
        IS DISTINCT FROM 'Personal F04' THEN

        RAISE EXCEPTION
            'F04-05 ERROR: No se identifico al responsable.';

    END IF;

    RAISE NOTICE 'F04-05 OK: Nombre del responsable correcto.';

    IF v_resultado ->> v_general::text
        IS DISTINCT FROM 'Registrante F04' THEN

        RAISE EXCEPTION
            'F04-06 ERROR: No se identifico al registrante.';

    END IF;

    RAISE NOTICE 'F04-06 OK: Nombre del registrante correcto.';

    IF v_resultado ? v_ajeno::text THEN

        RAISE EXCEPTION
            'F04-07 ERROR: Se incluyo un usuario ajeno.';

    END IF;

    RAISE NOTICE 'F04-07 OK: Usuario ajeno excluido.';

    IF v_resultado::text LIKE '%@espoch.edu.ec%' THEN

        RAISE EXCEPTION
            'F04-08 ERROR: Se encontraron correos electronicos.';

    END IF;

    RAISE NOTICE 'F04-08 OK: No se exponen correos.';

    RESET ROLE;

    -- ========================================================
    -- 05. Consultar como administrador
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        TRUE
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        TRUE
    );

    SET LOCAL ROLE authenticated;

    v_resultado :=
        public.obtener_responsables_historial_animal(
            v_animal
        );

    IF v_resultado ->> v_personal::text
        IS DISTINCT FROM 'Personal F04' THEN

        RAISE EXCEPTION
            'F04-09 ERROR: Consulta administrativa incorrecta.';

    END IF;

    RAISE NOTICE 'F04-09 OK: Administrador autorizado.';

    RESET ROLE;

    -- ========================================================
    -- 06. Bloquear al usuario general propietario
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_general::text,
        TRUE
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_general,
            'role', 'authenticated'
        )::text,
        TRUE
    );

    SET LOCAL ROLE authenticated;

    v_bloqueado := FALSE;

    BEGIN

        PERFORM
            public.obtener_responsables_historial_animal(
                v_animal
            );

    EXCEPTION

        WHEN insufficient_privilege THEN

            v_bloqueado := TRUE;

    END;

    IF NOT v_bloqueado THEN

        RAISE EXCEPTION
            'F04-10 ERROR: Usuario general obtuvo acceso.';

    END IF;

    RAISE NOTICE 'F04-10 OK: Usuario general bloqueado.';

    RESET ROLE;

    -- ========================================================
    -- 07. Conservar responsables historicos
    -- ========================================================

    UPDATE public.perfiles_usuario
    SET
        id_rol = 1
    WHERE id_usuario = v_personal;

    DELETE FROM public.usuario_roles
    WHERE id_usuario = v_personal
      AND id_rol = 2;

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        TRUE
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        TRUE
    );

    SET LOCAL ROLE authenticated;

    v_resultado :=
        public.obtener_responsables_historial_animal(
            v_animal
        );

    IF v_resultado ->> v_personal::text
        IS DISTINCT FROM 'Personal F04' THEN

        RAISE EXCEPTION
            'F04-11 ERROR: Responsable historico perdido.';

    END IF;

    RAISE NOTICE 'F04-11 OK: Responsable historico conservado.';

    -- ========================================================
    -- 08. Bloquear consultas de fichas inexistentes
    -- ========================================================

    v_bloqueado := FALSE;

    BEGIN

        PERFORM
            public.obtener_responsables_historial_animal(
                gen_random_uuid()
            );

    EXCEPTION

        WHEN insufficient_privilege THEN

            v_bloqueado := TRUE;

    END;

    IF NOT v_bloqueado THEN

        RAISE EXCEPTION
            'F04-12 ERROR: Consulta inexistente no bloqueada.';

    END IF;

    RAISE NOTICE 'F04-12 OK: Ficha inexistente bloqueada.';

    RESET ROLE;

    RAISE NOTICE '========================================';
    RAISE NOTICE 'F04: 12 DE 12 VALIDACIONES APROBADAS';
    RAISE NOTICE '========================================';

END;

$prueba$;

ROLLBACK;