-- ============================================================
-- PATITAS ESPOCH
-- F01B: Flujo funcional de revision y aprobacion de animales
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

    v_verificacion uuid;
    v_solicitud uuid;
    v_token uuid;
    v_huella text;
    v_huella_fotografia text;
    v_public_id text;
    v_url_fotografia text;
    v_inicio jsonb;
    v_resultado jsonb;
    v_continuidad jsonb;
    v_confirmacion_foto jsonb;
    v_version_original bigint;
    v_version bigint;
    v_estado text;
    v_total integer;

BEGIN

    -- ========================================================
    -- 01. PROTECCION DEL ENTORNO
    -- ========================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F01B: base de datos incorrecta';
    END IF;

    IF EXISTS (SELECT 1 FROM auth.users)
       OR EXISTS (SELECT 1 FROM public.animales)
       OR EXISTS (SELECT 1 FROM public.incidencias)
       OR EXISTS (SELECT 1 FROM public.notificaciones)
    THEN
        RAISE EXCEPTION 'F01B: se requiere una base local vacia';
    END IF;

    RAISE NOTICE 'F01B-01 OK: entorno preparado';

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

    RAISE NOTICE 'F01B-02 OK: usuarios y roles creados';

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
        RAISE EXCEPTION 'F01B: estado inicial incorrecto';
    END IF;

    RAISE NOTICE 'F01B-03 OK: ficha registrada como pendiente';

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
            'F01B: un usuario ajeno puede ver una ficha pendiente';
    END IF;

    RAISE NOTICE 'F01B-04 OK: ficha pendiente protegida';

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
        RAISE EXCEPTION 'F01B: asignacion incorrecta';
    END IF;

    RAISE NOTICE 'F01B-05 OK: revision asignada';

    -- 06. PROTEGER EDICION DIRECTA Y REGISTRAR VERIFICACION.

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    v_version_original := v_version;

    PERFORM set_config(
        'request.jwt.claim.role', 'authenticated', TRUE
    );

    SET LOCAL ROLE authenticated;

    BEGIN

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

        RAISE EXCEPTION
            'F01B: edicion directa permitida indebidamente';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            IF SQLERRM IS DISTINCT FROM
                'Debe utilizar el procedimiento de correccion unificada.'
            THEN
                RAISE;
            END IF;
    END;

    v_verificacion :=
        public.registrar_verificacion_fisica_animal(
            v_animal,
            v_version,
            'con_observaciones',
            TRUE,
            FALSE,
            FALSE,
            'Se requiere corregir datos y fotografia'
        );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.verificaciones_fisicas_animales
        WHERE id_verificacion = v_verificacion
          AND id_animal = v_animal
          AND version_ficha = v_version
          AND realizado_por = v_personal
          AND resultado = 'con_observaciones'
          AND coincide_caracteristicas IS FALSE
          AND coincide_fotografia IS FALSE
    ) THEN
        RAISE EXCEPTION
            'F01B: verificacion inicial incorrecta';
    END IF;

    RAISE NOTICE
        'F01B-06 OK: edicion directa protegida y visita registrada';

    -- 07. CORRECCION UNIFICADA DE DATOS.

    v_solicitud := gen_random_uuid();

    PERFORM set_config(
        'request.jwt.claim.role', 'service_role', TRUE
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_personal,
            'role', 'service_role'
        )::text,
        TRUE
    );

    SET LOCAL ROLE service_role;

    v_inicio :=
        public.iniciar_correccion_animal_con_contenido(
            v_personal,
            v_solicitud,
            v_animal,
            v_version,
            TRUE,
            FALSE,
            'Animal F01 actualizado',
            'Perro',
            'Mestizo',
            'Macho',
            'Pelaje cafe y blanco',
            'Informacion comprobada durante la revision',
            'Correccion de datos de prueba',
            NULL
        );

    RESET ROLE;

    IF v_inicio ->> 'estado'
        IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION
            'F01B: inicio de correccion incorrecto';
    END IF;

    SELECT token_procesamiento, huella_solicitud
    INTO STRICT v_token, v_huella
    FROM privado.solicitudes_correccion_animal
    WHERE id_solicitud = v_solicitud;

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
    OR NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND nombre = 'Animal F01 actualizado'
          AND version_ficha = v_version + 1
    ) THEN
        RAISE EXCEPTION
            'F01B: datos no actualizados';
    END IF;

    v_version := v_version + 1;

    RAISE NOTICE 'F01B-07 OK: datos actualizados';

    -- 08. CORRECCION UNIFICADA DE FOTOGRAFIA.

    v_solicitud := gen_random_uuid();

    v_public_id :=
        'patitas_espoch/animales/'
        || v_animal::text
        || '/'
        || v_solicitud::text;

    v_url_fotografia :=
        'https://res.cloudinary.com/prueba/image/upload/v1234567890/'
        || v_public_id
        || '.jpg';

    v_huella_fotografia := repeat('d', 64);

    SET LOCAL ROLE service_role;

    v_inicio :=
        public.iniciar_correccion_animal_con_contenido(
            v_personal,
            v_solicitud,
            v_animal,
            v_version,
            FALSE,
            TRUE,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            'Actualizacion fotografica de prueba',
            v_huella_fotografia
        );

    RESET ROLE;

    IF v_inicio ->> 'estado'
        IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION
            'F01B: inicio fotografico incorrecto';
    END IF;

    SELECT token_procesamiento, huella_solicitud
    INTO STRICT v_token, v_huella
    FROM privado.solicitudes_correccion_animal
    WHERE id_solicitud = v_solicitud;

    SET LOCAL ROLE service_role;

    v_confirmacion_foto :=
        public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            v_public_id,
            v_url_fotografia
        );

    IF v_confirmacion_foto ->> 'estado'
        IS DISTINCT FROM 'fotografia_subida'
    THEN
        RAISE EXCEPTION
            'F01B: confirmacion fotografica incorrecta';
    END IF;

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
    OR NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND version_ficha = v_version + 1
    ) OR NOT EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_solicitud
          AND id_animal = v_animal
          AND public_id_cloudinary = v_public_id
          AND url_fotografia = v_url_fotografia
    ) THEN
        RAISE EXCEPTION
            'F01B: fotografia no actualizada';
    END IF;

    v_version := v_version + 1;

    v_continuidad :=
        privado.evaluar_continuidad_verificacion_animal(
            v_animal
        );

    IF (v_continuidad ->> 'vigente')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'id_verificacion')::uuid
            IS DISTINCT FROM v_verificacion
        OR (v_continuidad ->> 'cantidad_correcciones')::integer
            IS DISTINCT FROM 2
        OR (v_continuidad ->> 'datos_pendientes')::boolean
            IS DISTINCT FROM FALSE
        OR (v_continuidad ->> 'fotografia_pendiente')::boolean
            IS DISTINCT FROM FALSE
        OR v_version IS DISTINCT FROM v_version_original + 2
    THEN
        RAISE EXCEPTION
            'F01B: continuidad incorrecta: %', v_continuidad;
    END IF;

    RAISE NOTICE
        'F01B-08 OK: fotografia actualizada y continuidad conservada';

    -- 09. RECOMENDACION FAVORABLE CON CONFIRMACION.

    PERFORM set_config(
        'request.jwt.claim.role', 'authenticated', TRUE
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

    v_recomendacion :=
        public.emitir_recomendacion_revision_animal(
            v_animal,
            v_version,
            'favorable',
            'Datos y fotografia corregidos y confirmados',
            NULL,
            TRUE
        );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.recomendaciones_revision_animales
        WHERE id_recomendacion = v_recomendacion
          AND id_animal = v_animal
          AND id_verificacion = v_verificacion
          AND realizado_por = v_personal
          AND recomendacion = 'favorable'
          AND version_ficha = v_version
          AND observaciones_resueltas_confirmadas IS TRUE
    ) THEN
        RAISE EXCEPTION
            'F01B: recomendacion incorrecta';
    END IF;

    SELECT revision_administrativa, version_ficha
    INTO STRICT v_estado, v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    IF v_estado IS DISTINCT FROM 'pendiente_decision' THEN
        RAISE EXCEPTION
            'F01B: estado de recomendacion incorrecto';
    END IF;

    SELECT count(*)
    INTO v_total
    FROM public.verificaciones_fisicas_animales
    WHERE id_animal = v_animal;

    IF v_total <> 1 OR NOT EXISTS (
        SELECT 1
        FROM public.verificaciones_fisicas_animales
        WHERE id_verificacion = v_verificacion
          AND version_ficha = v_version_original
          AND resultado = 'con_observaciones'
          AND coincide_caracteristicas IS FALSE
          AND coincide_fotografia IS FALSE
    ) THEN
        RAISE EXCEPTION
            'F01B: evidencia presencial original alterada';
    END IF;

    RAISE NOTICE
        'F01B-09 OK: recomendacion favorable sin repetir visita';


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
        RAISE EXCEPTION 'F01B: aprobacion incorrecta';
    END IF;

    RAISE NOTICE 'F01B-10 OK: ficha aprobada';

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
        RAISE EXCEPTION 'F01B: ficha aprobada no visible';
    END IF;

    RAISE NOTICE 'F01B-11 OK: ficha aprobada visible';

    -- ========================================================
    -- 12. HISTORIAL
    -- ========================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.historial_revision_animales
        WHERE id_animal = v_animal
          AND estado_nuevo = 'aprobada'
    ) THEN
        RAISE EXCEPTION 'F01B: falta historial de aprobacion';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.decisiones_revision_animales
        WHERE id_animal = v_animal
          AND decision = 'aprobada'
          AND realizado_por = v_admin
    ) THEN
        RAISE EXCEPTION 'F01B: falta decision administrativa';
    END IF;

    RAISE NOTICE 'F01B-12 OK: historial conservado';

    -- ========================================================
    -- 13. NOTIFICACIONES INTERNAS
    -- ========================================================

    SELECT count(*)
    INTO v_total
    FROM public.notificaciones
    WHERE id_animal = v_animal;

    IF v_total = 0 THEN
        RAISE EXCEPTION 'F01B: no se generaron notificaciones';
    END IF;

    RAISE NOTICE
        'F01B-13 OK: % notificaciones internas generadas',
        v_total;

END;
$$;

-- Ejecutar tambien las restricciones diferidas.
SET CONSTRAINTS ALL IMMEDIATE;

ROLLBACK;

\echo '===================================================='
\echo 'F01B: 13 BLOQUES FUNCIONALES SUPERADOS'
\echo 'ROLLBACK: datos ficticios descartados'
\echo '===================================================='