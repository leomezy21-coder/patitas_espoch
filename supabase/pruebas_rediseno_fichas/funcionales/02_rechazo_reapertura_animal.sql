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

    v_recomendacion uuid;
    v_version bigint;
    v_version_anterior bigint;
    v_ciclo integer;
    v_total integer;

BEGIN

    -- 01. PROTEGER EL ENTORNO

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F02: base de datos incorrecta';
    END IF;

    IF EXISTS (SELECT 1 FROM auth.users)
       OR EXISTS (SELECT 1 FROM public.animales)
       OR EXISTS (SELECT 1 FROM public.incidencias)
       OR EXISTS (SELECT 1 FROM public.notificaciones)
    THEN
        RAISE EXCEPTION 'F02: se requiere una base local vacia';
    END IF;

    RAISE NOTICE 'F02-01 OK: entorno preparado';

    -- 02. CREAR USUARIOS FICTICIOS

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f02.admin@espoch.edu.ec'),
        (v_personal, 'f02.personal@espoch.edu.ec'),
        (v_general, 'f02.general@espoch.edu.ec');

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
    WHERE id_usuario = v_general;

    RAISE NOTICE 'F02-02 OK: usuarios preparados';

    -- 03. REGISTRAR ANIMAL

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
        'Animal F02',
        'Perro',
        '',
        'Macho',
        'Animal ficticio para rechazo y reapertura',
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

    RAISE NOTICE 'F02-03 OK: animal registrado';

    -- 04. TOMAR REVISION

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

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND revision_administrativa = 'en_revision'
          AND revision_asignada_a = v_personal
    ) THEN
        RAISE EXCEPTION 'F02: asignacion incorrecta';
    END IF;

    RAISE NOTICE 'F02-04 OK: revision asignada';

    -- 05. VERIFICACION DESFAVORABLE

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_verificacion_fisica_animal(
        v_animal,
        v_version,
        'no_localizada',
        false,
        NULL,
        NULL,
        'No fue posible localizar al animal'
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.verificaciones_fisicas_animales
        WHERE id_animal = v_animal
          AND resultado = 'no_localizada'
    ) THEN
        RAISE EXCEPTION 'F02: falta verificacion';
    END IF;

    RAISE NOTICE 'F02-05 OK: verificacion desfavorable';

    -- 06. EMITIR RECOMENDACION DESFAVORABLE

    SET LOCAL ROLE authenticated;

    PERFORM public.emitir_recomendacion_revision_animal(
        v_animal,
        v_version,
        'desfavorable',
        'No se pudo confirmar la identidad del animal',
        'Localizar nuevamente al animal'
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

    RAISE NOTICE 'F02-06 OK: recomendacion desfavorable';

    -- 07. DEVOLVER PARA CORRECCIONES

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

    v_version_anterior := v_version;

    SET LOCAL ROLE authenticated;

    PERFORM public.decidir_revision_animal(
        v_animal,
        v_version,
        v_recomendacion,
        'devuelta',
        'Se requiere una nueva comprobacion',
        NULL,
        'Realizar una nueva busqueda del animal'
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND revision_administrativa = 'devuelta'
          AND activo IS TRUE
          AND revision_asignada_a = v_personal
          AND version_ficha > v_version_anterior
    ) THEN
        RAISE EXCEPTION 'F02: devolucion incorrecta';
    END IF;

    RAISE NOTICE 'F02-07 OK: ficha devuelta sin archivar';

    -- 08. REALIZAR NUEVA VERIFICACION

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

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

    PERFORM public.registrar_verificacion_fisica_animal(
        v_animal,
        v_version,
        'no_localizada',
        false,
        NULL,
        NULL,
        'Segunda busqueda sin resultados'
    );

    RESET ROLE;

    SELECT count(*)
    INTO v_total
    FROM public.verificaciones_fisicas_animales
    WHERE id_animal = v_animal;

    IF v_total <> 2 THEN
        RAISE EXCEPTION 'F02: historial de verificaciones incorrecto';
    END IF;

    RAISE NOTICE 'F02-08 OK: segunda verificacion registrada';

    -- 09. NUEVA RECOMENDACION

    SET LOCAL ROLE authenticated;

    PERFORM public.emitir_recomendacion_revision_animal(
        v_animal,
        v_version,
        'desfavorable',
        'El animal sigue sin ser localizado',
        'No existe evidencia suficiente para aprobar'
    );

    RESET ROLE;

    SELECT id_recomendacion
    INTO STRICT v_recomendacion
    FROM public.recomendaciones_revision_animales
    WHERE id_animal = v_animal
    ORDER BY fecha_recomendacion DESC
    LIMIT 1;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F02-09 OK: segunda recomendacion emitida';

    -- 10. RECHAZAR Y ARCHIVAR AUTOMATICAMENTE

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
        'rechazada',
        'No fue posible localizar al animal',
        'animal_no_localizado',
        NULL
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND revision_administrativa = 'rechazada'
          AND activo IS FALSE
          AND eliminado IS FALSE
          AND revision_asignada_a IS NULL
    ) THEN
        RAISE EXCEPTION 'F02: rechazo o archivado incorrecto';
    END IF;

    RAISE NOTICE 'F02-10 OK: rechazo y archivado automatico';

    -- 11. COMPROBAR BITACORA DE ARCHIVO

    IF NOT EXISTS (
        SELECT 1
        FROM public.bitacora_archivo_animales
        WHERE id_animal = v_animal
          AND archivado_por = v_admin
          AND fecha_desarchivo IS NULL
    ) THEN
        RAISE EXCEPTION 'F02: falta bitacora de archivado';
    END IF;

    RAISE NOTICE 'F02-11 OK: bitacora de archivo registrada';

    -- 12. IMPEDIR DESARCHIVADO ORDINARIO

    SET LOCAL ROLE authenticated;

    BEGIN

        PERFORM public.desarchivar_ficha_animal(v_animal);

        RAISE EXCEPTION USING
            ERRCODE = 'ZX001',
            MESSAGE = 'F02: se permitio desarchivar una ficha rechazada';

    EXCEPTION
        WHEN SQLSTATE 'ZX001' THEN
            RAISE;
        WHEN OTHERS THEN
            RAISE NOTICE
                'F02-12 OK: desarchivado ordinario bloqueado: %',
                SQLERRM;
    END;

    RESET ROLE;

    -- 13. REABRIR LA FICHA

    SELECT version_ficha, ciclo_revision
    INTO STRICT v_version, v_ciclo
    FROM public.animales
    WHERE id_animal = v_animal;

    SET LOCAL ROLE authenticated;

    PERFORM public.reabrir_ficha_animal(
        v_animal,
        v_version,
        'Se recibio nueva informacion sobre el animal',
        'Realizar nuevamente la verificacion fisica',
        'Confirmar identidad, ubicacion y fotografia'
    );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND revision_administrativa = 'pendiente'
          AND activo IS TRUE
          AND eliminado IS FALSE
          AND ciclo_revision = v_ciclo + 1
          AND version_ficha = v_version + 1
          AND revision_asignada_a IS NULL
    ) THEN
        RAISE EXCEPTION 'F02: reapertura incorrecta';
    END IF;

    RAISE NOTICE 'F02-13 OK: ficha reabierta en nuevo ciclo';

    -- 14. COMPROBAR CIERRE DE ARCHIVADO

    IF NOT EXISTS (
        SELECT 1
        FROM public.bitacora_archivo_animales
        WHERE id_animal = v_animal
          AND desarchivado_por = v_admin
          AND fecha_desarchivo IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'F02: bitacora de archivo sin cerrar';
    END IF;

    RAISE NOTICE 'F02-14 OK: bitacora de archivo cerrada';

    -- 15. CONSERVAR HISTORIAL

    SELECT count(*)
    INTO v_total
    FROM public.decisiones_revision_animales
    WHERE id_animal = v_animal;

    IF v_total <> 2 THEN
        RAISE EXCEPTION 'F02: historial de decisiones incompleto';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.reaperturas_revision_animales
        WHERE id_animal = v_animal
          AND ciclo_anterior = v_ciclo
          AND ciclo_nuevo = v_ciclo + 1
    ) THEN
        RAISE EXCEPTION 'F02: falta historial de reapertura';
    END IF;

    RAISE NOTICE 'F02-15 OK: historial conservado';

    -- 16. INVALIDAR VERIFICACIONES DEL CICLO ANTERIOR

    IF EXISTS (
        SELECT 1
        FROM public.verificaciones_fisicas_animales
        WHERE id_animal = v_animal
          AND ciclo_revision = v_ciclo + 1
    ) THEN
        RAISE EXCEPTION 'F02: verificacion heredada incorrectamente';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.recomendaciones_revision_animales
        WHERE id_animal = v_animal
          AND ciclo_revision = v_ciclo + 1
    ) THEN
        RAISE EXCEPTION 'F02: recomendacion heredada incorrectamente';
    END IF;

    RAISE NOTICE 'F02-16 OK: nuevo ciclo sin verificaciones heredadas';

    -- 17. COMPROBAR NOTIFICACIONES

    SELECT count(*)
    INTO v_total
    FROM public.notificaciones
    WHERE id_animal = v_animal;

    IF v_total = 0 THEN
        RAISE EXCEPTION 'F02: no se generaron notificaciones';
    END IF;

    RAISE NOTICE
        'F02-17 OK: % notificaciones internas generadas',
        v_total;

END;
$$;

SET CONSTRAINTS ALL IMMEDIATE;

ROLLBACK;

\echo '===================================================='
\echo 'F02: 17 BLOQUES FUNCIONALES SUPERADOS'
\echo 'ROLLBACK: datos ficticios descartados'
\echo '===================================================='