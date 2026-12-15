-- ============================================================
-- PATITAS ESPOCH
-- F01: Flujo funcional de revision y aprobacion de animales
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
    v_fotografia uuid := gen_random_uuid();

    v_recomendacion uuid;
    v_version bigint;
    v_estado text;
    v_total integer;

BEGIN

    -- ========================================================
    -- 01. PROTECCION DEL ENTORNO
    -- ========================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F01: base de datos incorrecta';
    END IF;

    IF EXISTS (SELECT 1 FROM auth.users)
       OR EXISTS (SELECT 1 FROM public.animales)
       OR EXISTS (SELECT 1 FROM public.incidencias)
       OR EXISTS (SELECT 1 FROM public.notificaciones)
    THEN
        RAISE EXCEPTION 'F01: se requiere una base local vacia';
    END IF;

    RAISE NOTICE 'F01-01 OK: entorno preparado';

    -- ========================================================
    -- 02. USUARIOS FICTICIOS
    -- ========================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f01.admin@espoch.edu.ec'),
        (v_personal, 'f01.personal@espoch.edu.ec'),
        (v_general, 'f01.general@espoch.edu.ec'),
        (v_visitante, 'f01.visitante@espoch.edu.ec');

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

    RAISE NOTICE 'F01-02 OK: usuarios y roles creados';

    -- ========================================================
    -- 03. REGISTRO DEL ANIMAL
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
        'Animal F01',
        'Perro',
        '',
        'Macho',
        'Animal ficticio para prueba funcional',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'
            || v_general::text || '/'
            || v_animal::text
    );

    RESET ROLE;

    SELECT revision_administrativa, version_ficha
    INTO STRICT v_estado, v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    IF v_estado IS DISTINCT FROM 'pendiente' THEN
        RAISE EXCEPTION 'F01: estado inicial incorrecto';
    END IF;

    RAISE NOTICE 'F01-03 OK: ficha registrada como pendiente';

    -- ========================================================
    -- 04. VISIBILIDAD ANTES DE LA APROBACION
    -- ========================================================

    PERFORM set_config(
        'request.jwt.claim.role',
        'authenticated',
        true
    );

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
        RAISE EXCEPTION
            'F01: un usuario ajeno puede ver una ficha pendiente';
    END IF;

    RAISE NOTICE 'F01-04 OK: ficha pendiente protegida';

    -- ========================================================
    -- 05. TOMAR REVISION COMO PERSONAL AUTORIZADO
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

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND revision_administrativa = 'en_revision'
          AND revision_asignada_a = v_personal
    ) THEN
        RAISE EXCEPTION 'F01: asignacion incorrecta';
    END IF;

    RAISE NOTICE 'F01-05 OK: revision asignada';

    -- ========================================================
    -- 06. EDITAR DATOS
    -- ========================================================

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    SET LOCAL ROLE authenticated;

    PERFORM public.editar_datos_ficha_animal(
        v_animal,
        v_version,
        'Animal F01 actualizado',
        'Perro',
        'Mestizo',
        'Macho',
        'Pelaje cafe y blanco',
        'Informacion comprobada durante la revision',
        'Correccion de datos de prueba'
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND nombre = 'Animal F01 actualizado'
          AND version_ficha = v_version + 1
    ) THEN
        RAISE EXCEPTION 'F01: edicion incorrecta';
    END IF;

    RAISE NOTICE 'F01-06 OK: datos actualizados';

    -- ========================================================
    -- 07. ACTUALIZAR FOTOGRAFIA
    -- ========================================================

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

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

    PERFORM public.actualizar_fotografia_ficha_animal(
        v_personal,
        v_animal,
        v_version,
        v_fotografia,
        'https://res.cloudinary.com/prueba/image/upload/v1234567890/'
            || 'patitas_espoch/animales/'
            || v_animal::text || '/'
            || v_fotografia::text || '.jpg',
        'patitas_espoch/animales/'
            || v_animal::text || '/'
            || v_fotografia::text,
        'Actualizacion fotografica de prueba'
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND version_ficha = v_version + 1
    ) THEN
        RAISE EXCEPTION 'F01: fotografia no actualizada';
    END IF;

    RAISE NOTICE 'F01-07 OK: fotografia actualizada';

    -- ========================================================
    -- 08. VERIFICACION FISICA
    -- ========================================================

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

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

    PERFORM public.registrar_verificacion_fisica_animal(
        v_animal,
        v_version,
        'verificada',
        true,
        true,
        true,
        'Verificacion fisica ficticia satisfactoria'
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.verificaciones_fisicas_animales
        WHERE id_animal = v_animal
          AND resultado = 'verificada'
          AND version_ficha = v_version
          AND realizado_por = v_personal
    ) THEN
        RAISE EXCEPTION 'F01: verificacion no registrada';
    END IF;

    RAISE NOTICE 'F01-08 OK: verificacion fisica registrada';

    -- ========================================================
    -- 09. RECOMENDACION FAVORABLE
    -- ========================================================

    SET LOCAL ROLE authenticated;

    PERFORM public.emitir_recomendacion_revision_animal(
        v_animal,
        v_version,
        'favorable',
        'Datos y fotografia verificados correctamente',
        NULL
    );

    RESET ROLE;

    SELECT id_recomendacion
    INTO STRICT v_recomendacion
    FROM public.recomendaciones_revision_animales
    WHERE id_animal = v_animal
      AND recomendacion = 'favorable';

    SELECT revision_administrativa, version_ficha
    INTO STRICT v_estado, v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    IF v_estado IS DISTINCT FROM 'pendiente_decision' THEN
        RAISE EXCEPTION 'F01: recomendacion incorrecta';
    END IF;

    RAISE NOTICE 'F01-09 OK: recomendacion favorable emitida';

    -- ========================================================
    -- 10. APROBACION ADMINISTRATIVA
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
        'Ficha aprobada tras verificar la recomendacion',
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
          AND revision_asignada_a IS NULL
    ) THEN
        RAISE EXCEPTION 'F01: aprobacion incorrecta';
    END IF;

    RAISE NOTICE 'F01-10 OK: ficha aprobada';

    -- ========================================================
    -- 11. VISIBILIDAD DESPUES DE APROBAR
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
        RAISE EXCEPTION 'F01: ficha aprobada no visible';
    END IF;

    RAISE NOTICE 'F01-11 OK: ficha aprobada visible';

    -- ========================================================
    -- 12. HISTORIAL
    -- ========================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.historial_revision_animales
        WHERE id_animal = v_animal
          AND estado_nuevo = 'aprobada'
    ) THEN
        RAISE EXCEPTION 'F01: falta historial de aprobacion';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.decisiones_revision_animales
        WHERE id_animal = v_animal
          AND decision = 'aprobada'
          AND realizado_por = v_admin
    ) THEN
        RAISE EXCEPTION 'F01: falta decision administrativa';
    END IF;

    RAISE NOTICE 'F01-12 OK: historial conservado';

    -- ========================================================
    -- 13. NOTIFICACIONES INTERNAS
    -- ========================================================

    SELECT count(*)
    INTO v_total
    FROM public.notificaciones
    WHERE id_animal = v_animal;

    IF v_total = 0 THEN
        RAISE EXCEPTION 'F01: no se generaron notificaciones';
    END IF;

    RAISE NOTICE
        'F01-13 OK: % notificaciones internas generadas',
        v_total;

END;
$$;

-- Ejecutar tambien las restricciones diferidas.
SET CONSTRAINTS ALL IMMEDIATE;

ROLLBACK;

\echo '===================================================='
\echo 'F01: 13 BLOQUES FUNCIONALES SUPERADOS'
\echo 'ROLLBACK: datos ficticios descartados'
\echo '===================================================='