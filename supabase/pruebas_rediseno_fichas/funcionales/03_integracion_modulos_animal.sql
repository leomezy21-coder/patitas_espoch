-- ============================================================
-- PATITAS ESPOCH
-- F03: Integracion de modulos con el ciclo de vida animal
-- Datos ficticios - ROLLBACK obligatorio
-- ============================================================

\set ON_ERROR_STOP on

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
DECLARE
    v_admin uuid := gen_random_uuid();
    v_personal uuid := gen_random_uuid();
    v_general uuid := gen_random_uuid();
    v_visitante uuid := gen_random_uuid();

    v_animal uuid := gen_random_uuid();
    v_incidencia uuid := gen_random_uuid();

    v_recomendacion uuid;
    v_version bigint;
    v_total integer;
    v_error text;

BEGIN

    -- ========================================================
    -- 01. PROTEGER EL ENTORNO
    -- ========================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F03: base de datos incorrecta';
    END IF;

    IF EXISTS (SELECT 1 FROM auth.users)
       OR EXISTS (SELECT 1 FROM public.animales)
       OR EXISTS (SELECT 1 FROM public.incidencias)
       OR EXISTS (SELECT 1 FROM public.notificaciones)
    THEN
        RAISE EXCEPTION 'F03: se requiere una base local vacia';
    END IF;

    RAISE NOTICE 'F03-01 OK: entorno preparado';

    -- ========================================================
    -- 02. CREAR USUARIOS Y ROLES
    -- ========================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f03.admin@espoch.edu.ec'),
        (v_personal, 'f03.personal@espoch.edu.ec'),
        (v_general, 'f03.general@espoch.edu.ec'),
        (v_visitante, 'f03.visitante@espoch.edu.ec');

    INSERT INTO public.usuario_roles (id_usuario, id_rol)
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
    WHERE id_usuario IN (v_general, v_visitante);

    RAISE NOTICE 'F03-02 OK: usuarios y roles preparados';

    -- ========================================================
    -- 03. REGISTRAR ANIMAL PENDIENTE
    -- ========================================================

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
        'Animal F03',
        'Perro',
        '',
        'Macho',
        'Animal ficticio para integracion de modulos',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'
            || v_general::text || '/'
            || v_animal::text
    );

    RESET ROLE;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F03-03 OK: animal pendiente registrado';

    -- ========================================================
    -- 04. BLOQUEAR INCIDENCIA SOBRE ANIMAL PENDIENTE
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.role',
        'authenticated',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_general,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    BEGIN

        PERFORM public.registrar_incidencia(
            v_incidencia,
            v_animal,
            'herido',
            'Incidencia sobre ficha pendiente',
            NULL,
            NULL,
            NULL
        );

        RAISE EXCEPTION USING
            ERRCODE = 'ZX001',
            MESSAGE = 'F03: se permitio incidencia sobre ficha pendiente';

    EXCEPTION
        WHEN SQLSTATE 'ZX001' THEN
            RAISE;
        WHEN OTHERS THEN
            v_error := SQLERRM;
    END;

    RESET ROLE;

    IF EXISTS (
        SELECT 1
        FROM public.incidencias
        WHERE id_incidencia = v_incidencia
    ) THEN
        RAISE EXCEPTION 'F03: incidencia pendiente registrada';
    END IF;

    RAISE NOTICE
        'F03-04 OK: incidencia sobre ficha pendiente bloqueada: %',
        v_error;

    -- ========================================================
    -- 05. VISIBILIDAD PARA USUARIO AJENO
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_visitante::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_visitante,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    SELECT count(*)
    INTO v_total
    FROM public.animales
    WHERE id_animal = v_animal;

    RESET ROLE;

    IF v_total <> 0 THEN
        RAISE EXCEPTION 'F03: ficha pendiente visible para terceros';
    END IF;

    RAISE NOTICE 'F03-05 OK: ficha pendiente protegida';

    -- ========================================================
    -- 06. VISIBILIDAD PARA EL REGISTRANTE
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_general::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_general,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    SELECT count(*)
    INTO v_total
    FROM public.animales
    WHERE id_animal = v_animal;

    RESET ROLE;

    IF v_total <> 1 THEN
        RAISE EXCEPTION 'F03: registrante no puede ver su ficha';
    END IF;

    RAISE NOTICE 'F03-06 OK: registrante puede consultar su ficha';

    -- ========================================================
    -- 07. ASIGNAR Y VERIFICAR
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_personal::text,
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

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_verificacion_fisica_animal(
        v_animal,
        v_version,
        'verificada',
        true,
        true,
        true,
        'Verificacion ficticia para integracion'
    );

    PERFORM public.emitir_recomendacion_revision_animal(
        v_animal,
        v_version,
        'favorable',
        'Animal correctamente identificado',
        NULL
    );

    RESET ROLE;

    SELECT id_recomendacion
    INTO STRICT v_recomendacion
    FROM public.recomendaciones_revision_animales
    WHERE id_animal = v_animal;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F03-07 OK: revision y recomendacion completadas';

    -- ========================================================
    -- 08. APROBAR FICHA
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.decidir_revision_animal(
        v_animal,
        v_version,
        v_recomendacion,
        'aprobada',
        'Ficha aprobada para integracion',
        NULL,
        NULL
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND revision_administrativa = 'aprobada'
          AND activo IS TRUE
          AND eliminado IS FALSE
    ) THEN
        RAISE EXCEPTION 'F03: aprobacion incorrecta';
    END IF;

    RAISE NOTICE 'F03-08 OK: ficha aprobada';

    -- ========================================================
    -- 09. REGISTRAR INCIDENCIA SOBRE ANIMAL APROBADO
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_general::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_general,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_incidencia(
        v_incidencia,
        v_animal,
        'herido',
        'Incidencia ficticia sobre animal aprobado',
        NULL,
        NULL,
        NULL
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.incidencias
        WHERE id_incidencia = v_incidencia
          AND id_animal = v_animal
    ) THEN
        RAISE EXCEPTION 'F03: incidencia no registrada';
    END IF;

    RAISE NOTICE 'F03-09 OK: incidencia registrada';

    -- ========================================================
    -- 10. IMPEDIR ARCHIVADO CON INCIDENCIA PENDIENTE
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    BEGIN

        PERFORM public.archivar_ficha_animal(v_animal);

        RAISE EXCEPTION USING
            ERRCODE = 'ZX001',
            MESSAGE = 'F03: archivado permitido con incidencia pendiente';

    EXCEPTION
        WHEN SQLSTATE 'ZX001' THEN
            RAISE;
        WHEN OTHERS THEN
            v_error := SQLERRM;
    END;

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND activo IS TRUE
    ) THEN
        RAISE EXCEPTION 'F03: animal archivado incorrectamente';
    END IF;

    RAISE NOTICE
        'F03-10 OK: archivado bloqueado: %',
        v_error;

    -- ========================================================
    -- 11. ATENDER Y RESOLVER INCIDENCIA
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_personal::text,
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

    PERFORM public.actualizar_estado_incidencia(
        v_incidencia,
        'reportada',
        'en_atencion'
    );

    PERFORM public.actualizar_estado_incidencia(
        v_incidencia,
        'en_atencion',
        'resuelta'
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.incidencias
        WHERE id_incidencia = v_incidencia
          AND estado = 'resuelta'
    ) THEN
        RAISE EXCEPTION 'F03: incidencia no resuelta';
    END IF;

    RAISE NOTICE 'F03-11 OK: incidencia resuelta';

    -- ========================================================
    -- 12. COMPROBAR NOTIFICACIONES INTERNAS
    -- ========================================================

    SELECT count(*)
    INTO v_total
    FROM public.notificaciones
    WHERE id_incidencia = v_incidencia;

    IF v_total = 0 THEN
        RAISE EXCEPTION 'F03: faltan notificaciones de incidencia';
    END IF;

    RAISE NOTICE
        'F03-12 OK: % notificaciones de incidencia',
        v_total;

    SELECT count(*)
    INTO v_total
    FROM public.notificaciones
    WHERE id_animal = v_animal;

    IF v_total = 0 THEN
        RAISE EXCEPTION 'F03: faltan notificaciones de revision';
    END IF;

    RAISE NOTICE
        'F03-12 OK: % notificaciones de revision',
        v_total;

    -- ========================================================
    -- 13. ARCHIVAR ANIMAL SIN OPERACIONES PENDIENTES
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.archivar_ficha_animal(v_animal);

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND activo IS FALSE
          AND eliminado IS FALSE
          AND revision_administrativa = 'aprobada'
    ) THEN
        RAISE EXCEPTION 'F03: archivado incorrecto';
    END IF;

    RAISE NOTICE 'F03-13 OK: animal archivado';

    -- ========================================================
    -- 14. IMPEDIR NUEVAS INCIDENCIAS SOBRE ANIMAL ARCHIVADO
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_general::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_general,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    BEGIN

        PERFORM public.registrar_incidencia(
            gen_random_uuid(),
            v_animal,
            'herido',
            'Incidencia sobre animal archivado',
            NULL,
            NULL,
            NULL
        );

        RAISE EXCEPTION USING
            ERRCODE = 'ZX001',
            MESSAGE = 'F03: incidencia permitida sobre animal archivado';

    EXCEPTION
        WHEN SQLSTATE 'ZX001' THEN
            RAISE;
        WHEN OTHERS THEN
            v_error := SQLERRM;
    END;

    RESET ROLE;

    RAISE NOTICE
        'F03-14 OK: incidencia sobre archivado bloqueada: %',
        v_error;

    -- ========================================================
    -- 15. OCULTAR ANIMAL ARCHIVADO PARA TERCEROS
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_visitante::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_visitante,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    SELECT count(*)
    INTO v_total
    FROM public.animales
    WHERE id_animal = v_animal;

    RESET ROLE;

    IF v_total <> 0 THEN
        RAISE EXCEPTION 'F03: animal archivado visible para terceros';
    END IF;

    RAISE NOTICE 'F03-15 OK: animal archivado oculto';

    -- ========================================================
    -- 16. CONSERVAR INCIDENCIAS HISTORICAS
    -- ========================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.incidencias
        WHERE id_incidencia = v_incidencia
          AND id_animal = v_animal
          AND estado = 'resuelta'
    ) THEN
        RAISE EXCEPTION 'F03: historial de incidencia perdido';
    END IF;

    RAISE NOTICE 'F03-16 OK: incidencia historica conservada';

    -- ========================================================
    -- 17. RESTAURAR FICHA APROBADA
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.desarchivar_ficha_animal(v_animal);

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND activo IS TRUE
          AND eliminado IS FALSE
          AND revision_administrativa = 'aprobada'
    ) THEN
        RAISE EXCEPTION 'F03: restauracion incorrecta';
    END IF;

    RAISE NOTICE 'F03-17 OK: animal restaurado';

    -- ========================================================
    -- 18. COMPROBAR VISIBILIDAD RESTAURADA
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_visitante::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_visitante,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    SELECT count(*)
    INTO v_total
    FROM public.animales
    WHERE id_animal = v_animal;

    RESET ROLE;

    IF v_total <> 1 THEN
        RAISE EXCEPTION 'F03: animal restaurado no visible';
    END IF;

    RAISE NOTICE 'F03-18 OK: visibilidad restaurada';

    -- ========================================================
    -- 19. IMPEDIR ESCRITURA DIRECTA
    -- ========================================================

    SET LOCAL ROLE authenticated;

    BEGIN

        UPDATE public.animales
        SET nombre = 'Modificacion no autorizada'
        WHERE id_animal = v_animal;

        RAISE EXCEPTION USING
            ERRCODE = 'ZX001',
            MESSAGE = 'F03: escritura directa permitida';

    EXCEPTION
        WHEN insufficient_privilege THEN
            RAISE NOTICE 'F03-19 OK: escritura directa bloqueada';
    END;

    RESET ROLE;

    -- ========================================================
    -- 20. VALIDAR INTEGRIDAD FINAL
    -- ========================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.bitacora_archivo_animales
        WHERE id_animal = v_animal
          AND archivado_por = v_admin
          AND desarchivado_por = v_admin
          AND fecha_desarchivo IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'F03: bitacora incompleta';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.decisiones_revision_animales
        WHERE id_animal = v_animal
          AND decision = 'aprobada'
    ) THEN
        RAISE EXCEPTION 'F03: decision administrativa perdida';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.incidencias
        WHERE id_incidencia = v_incidencia
          AND estado = 'resuelta'
    ) THEN
        RAISE EXCEPTION 'F03: incidencia historica perdida';
    END IF;

    RAISE NOTICE 'F03-20 OK: integridad final conservada';

END;
$$;

SET CONSTRAINTS ALL IMMEDIATE;

ROLLBACK;

\echo '===================================================='
\echo 'F03: 20 BLOQUES FUNCIONALES SUPERADOS'
\echo 'ROLLBACK: datos ficticios descartados'
\echo '===================================================='