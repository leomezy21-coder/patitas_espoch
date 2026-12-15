-- ============================================================
-- PATITAS ESPOCH
-- Preparacion de datos ficticios para pruebas de concurrencia
-- Uso exclusivo en patitas_concurrencia
-- ============================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
DECLARE
    v_admin uuid :=
        'a1000000-0000-4000-8000-000000000001';

    v_personal uuid :=
        'a1000000-0000-4000-8000-000000000002';

    v_general uuid :=
        'a1000000-0000-4000-8000-000000000003';

    v_animal_eliminacion uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

    v_animal_fcm uuid :=
        'a2000000-0000-4000-8000-000000000002';

    v_incidencia_eliminacion uuid :=
        'a3000000-0000-4000-8000-000000000001';

    v_incidencia_fcm uuid :=
        '9a6c193c-4b53-4e64-a1fd-ff44774060bd';

    v_notificacion_fcm uuid :=
        '007d4308-223d-47f4-bed1-af500d324862';

    v_notificacion_original uuid;
    v_reclamos jsonb;
    v_reclamo uuid;

BEGIN

    -- 1. PROTECCION DEL ENTORNO

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION
            'Ejecucion prohibida fuera de patitas_concurrencia';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM pg_extension
        WHERE extname = 'pg_cron'
    ) THEN
        RAISE EXCEPTION
            'El entorno de concurrencia no debe tener pg_cron';
    END IF;

    IF EXISTS (SELECT 1 FROM auth.users)
       OR EXISTS (SELECT 1 FROM public.animales)
       OR EXISTS (SELECT 1 FROM public.incidencias)
       OR EXISTS (SELECT 1 FROM public.notificaciones)
    THEN
        RAISE EXCEPTION
            'La base de pruebas debe estar vacia';
    END IF;

    RAISE NOTICE '01. Entorno verificado';

    -- 2. USUARIOS FICTICIOS

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'concurrencia.admin@espoch.edu.ec'),
        (v_personal, 'concurrencia.personal@espoch.edu.ec'),
        (v_general, 'concurrencia.general@espoch.edu.ec');

    -- 3. ASIGNACION DE ROLES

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

    RAISE NOTICE '02. Usuarios y roles preparados';

    -- 4. REGISTRO DE ANIMALES

    PERFORM public.registrar_animal_con_foto(
        v_general,
        v_animal_eliminacion,
        'Prueba Eliminacion',
        'Perro',
        '',
        'Macho',
        'Animal ficticio para concurrencia de eliminacion',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'
            || v_general::text || '/'
            || v_animal_eliminacion::text
    );

    PERFORM public.registrar_animal_con_foto(
        v_general,
        v_animal_fcm,
        'Prueba FCM',
        'Perro',
        '',
        'Macho',
        'Animal ficticio para concurrencia FCM',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'
            || v_general::text || '/'
            || v_animal_fcm::text
    );

    RAISE NOTICE '03. Animales registrados';

    -- 5. REGISTRAR INCIDENCIAS COMO USUARIO GENERAL

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_general::text,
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
            'sub', v_general,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_incidencia(
        v_incidencia_eliminacion,
        v_animal_eliminacion,
        'herido',
        'Incidencia ficticia para eliminacion',
        NULL,
        NULL,
        NULL
    );

    PERFORM public.registrar_incidencia(
        v_incidencia_fcm,
        v_animal_fcm,
        'herido',
        'Incidencia ficticia para FCM',
        NULL,
        NULL,
        NULL
    );

    RESET ROLE;

    RAISE NOTICE '04. Incidencias registradas';

    -- 6. RESOLVER INCIDENCIAS COMO PERSONAL AUTORIZADO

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
        v_incidencia_eliminacion,
        'reportada',
        'en_atencion'
    );

    PERFORM public.actualizar_estado_incidencia(
        v_incidencia_eliminacion,
        'en_atencion',
        'resuelta'
    );

    PERFORM public.actualizar_estado_incidencia(
        v_incidencia_fcm,
        'reportada',
        'en_atencion'
    );

    PERFORM public.actualizar_estado_incidencia(
        v_incidencia_fcm,
        'en_atencion',
        'resuelta'
    );

    RESET ROLE;

    RAISE NOTICE '05. Incidencias resueltas';

    -- 7. PREPARAR NOTIFICACION OBJETIVO

    SELECT id_notificacion
    INTO v_notificacion_original
    FROM public.notificaciones
    WHERE id_incidencia = v_incidencia_fcm
    ORDER BY id_notificacion
    LIMIT 1;

    IF v_notificacion_original IS NULL THEN
        RAISE EXCEPTION
            'No se genero la notificacion FCM esperada';
    END IF;

    UPDATE public.notificaciones
    SET id_notificacion = v_notificacion_fcm
    WHERE id_notificacion = v_notificacion_original;

    -- Las notificaciones adicionales no deben competir
    -- con la notificacion objetivo.

    UPDATE public.notificaciones
    SET estado_envio = 'sin_dispositivo'
    WHERE id_incidencia IN (
        v_incidencia_eliminacion,
        v_incidencia_fcm
    )
    AND id_notificacion <> v_notificacion_fcm;

    UPDATE public.notificaciones
    SET estado_envio = 'pendiente'
    WHERE id_notificacion = v_notificacion_fcm;

    RAISE NOTICE '06. Notificaciones preparadas';

    -- 8. GENERAR EL PRIMER RECLAMO FCM
    -- Solo se ejecutan RPC de base de datos.
    -- No se realiza ningun envio externo.

    SET LOCAL ROLE service_role;

    SELECT public.reclamar_notificaciones_fcm_v2(
        v_incidencia_fcm
    )
    INTO v_reclamos;

    SELECT (x->>'id_reclamo')::uuid
    INTO v_reclamo
    FROM jsonb_array_elements(v_reclamos) AS x
    WHERE (x->>'id_notificacion')::uuid
        = v_notificacion_fcm;

    IF v_reclamo IS NULL THEN
        RAISE EXCEPTION
            'No se genero el reclamo FCM inicial';
    END IF;

    PERFORM public.finalizar_notificacion_fcm(
        v_notificacion_fcm,
        v_reclamo,
        'enviado'
    );

    RESET ROLE;

    RAISE NOTICE '07. Reclamo FCM historico preparado';

    -- 9. ARCHIVAR ANIMAL DE PRUEBA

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

    PERFORM public.archivar_ficha_animal(
        v_animal_eliminacion
    );

    RESET ROLE;

    RAISE NOTICE '08. Animal archivado';

    -- 10. VALIDACIONES FINALES

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal_eliminacion
          AND activo IS FALSE
          AND eliminado IS FALSE
    ) THEN
        RAISE EXCEPTION
            'El animal de eliminacion no esta archivado';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.notificaciones
        WHERE id_notificacion = v_notificacion_fcm
          AND id_incidencia = v_incidencia_fcm
          AND estado_envio = 'enviado'
    ) THEN
        RAISE EXCEPTION
            'La notificacion FCM no tiene el estado esperado';
    END IF;

    IF (
        SELECT count(*)
        FROM public.sincronizaciones_incidencias
        WHERE id_incidencia = v_incidencia_fcm
          AND servicio = 'fcm'
          AND estado = 'reclamado'
          AND datos_enviados->>'id_notificacion'
              = v_notificacion_fcm::text
    ) <> 1 THEN
        RAISE EXCEPTION
            'Debe existir exactamente un reclamo historico';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.notificaciones n
        JOIN public.incidencias i
            ON i.id_incidencia = n.id_incidencia
        WHERE i.id_animal = v_animal_eliminacion
          AND n.estado_envio IN (
              'enviado',
              'sin_dispositivo'
          )
    ) THEN
        RAISE EXCEPTION
            'Falta la notificacion para probar eliminacion';
    END IF;

    RAISE NOTICE '09. Validaciones finales aprobadas';

END;
$$;

-- Preparacion validada correctamente.
-- Conservar los datos ficticios para las sesiones concurrentes.

COMMIT;