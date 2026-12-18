-- PATITAS ESPOCH - F10: validaciones complementarias de correccion.
-- SOLO en una base local. Datos ficticios con ROLLBACK.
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

    v_foto_original uuid;
    v_public_id text;
    v_url_fotografia text;
    v_huella_fotografia text;
    v_confirmacion_foto jsonb;
    v_datos_originales jsonb;
    v_datos_finales jsonb;

    v_rechazado boolean;
    v_respuesta jsonb;
    v_cancelacion jsonb;
    v_nueva_verificacion uuid;
    v_caso record;
    v_ficha_original jsonb;
    v_solicitud_original jsonb;
    v_solicitud_nueva uuid := gen_random_uuid();
    v_token_nuevo uuid;
    v_huella_nueva text;

BEGIN

    -- Validaciones de la prueba.

    -- =====================================================
    -- F10-01. PROTEGER EL ENTORNO
    -- =====================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F10: base de datos incorrecta';
    END IF;

   IF EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id IN (v_admin, v_personal, v_general)
       OR email IN (
           'f10.admin@espoch.edu.ec',
           'f10.personal@espoch.edu.ec',
           'f10.general@espoch.edu.ec'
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
        'F10: conflicto con los identificadores de prueba';
END IF;

    RAISE NOTICE 'F10-01 OK: entorno protegido';

    -- =====================================================
    -- F10-02. CREAR USUARIOS FICTICIOS
    -- =====================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f10.admin@espoch.edu.ec'),
        (v_personal, 'f10.personal@espoch.edu.ec'),
        (v_general, 'f10.general@espoch.edu.ec');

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

    RAISE NOTICE 'F10-02 OK: usuarios preparados';

    -- =====================================================
    -- F10-03. REGISTRAR ANIMAL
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
        'Animal F10',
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

    RAISE NOTICE 'F10-03 OK: animal registrado';

    -- =====================================================
    -- F10-04. ASIGNAR REVISION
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

    RAISE NOTICE 'F10-04 OK: revision asignada';

       -- =====================================================
    -- F10-05. CONSERVAR DATOS Y FOTOGRAFIA ORIGINAL
    -- =====================================================

    SELECT id_fotografia
    INTO STRICT v_foto_original
    FROM public.fotografias
    WHERE id_animal = v_animal
      AND id_avistamiento IS NULL;

    SELECT jsonb_build_object(
        'nombre', nombre,
        'especie', especie,
        'raza', raza,
        'sexo', sexo,
        'caracteristicas_fisicas', caracteristicas_fisicas,
        'observaciones', observaciones
    )
    INTO STRICT v_datos_originales
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F10-05 OK: evidencia original conservada';

    -- =====================================================
    -- F10-06. VERIFICACION CON OBSERVACIONES FOTOGRAFICAS
    -- =====================================================

    SET LOCAL ROLE authenticated;

    v_verificacion :=
        public.registrar_verificacion_fisica_animal(
            v_animal,
            v_version,
            'con_observaciones',
            true,
            true,
            false,
            'Se requiere actualizar la fotografia del animal'
        );

    RESET ROLE;

    IF v_verificacion IS NULL THEN
        RAISE EXCEPTION
            'F10: no se registro la verificacion';
    END IF;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F10-06 OK: verificacion registrada';

    -- =====================================================
    -- F10-07. PREPARAR REFERENCIA FOTOGRAFICA FICTICIA
    -- =====================================================

    v_public_id :=
        'patitas_espoch/animales/'
        || v_animal::text
        || '/'
        || v_solicitud::text;

    v_url_fotografia :=
        'https://res.cloudinary.com/prueba/image/upload/v1234567890/'
        || v_public_id
        || '.jpg';

    -- Huella ficticia con formato SHA-256.
    v_huella_fotografia := repeat('a', 64);

    RAISE NOTICE 'F10-07 OK: referencia preparada';

    -- =====================================================
    -- F10-08. INICIAR CORRECCION FOTOGRAFICA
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
            false,
            true,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            'Actualizacion de fotografia verificada',
            v_huella_fotografia
        );

    RESET ROLE;

    IF v_inicio ->> 'estado'
        IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION
            'F10: inicio incorrecto: %',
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
            'F10: solicitud incompleta';
    END IF;

    RAISE NOTICE 'F10-08 OK: solicitud iniciada';

    -- =====================================================
    -- F10-09. COMPROBAR CONTENIDO Y HUELLA
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND id_verificacion = v_verificacion
          AND id_animal = v_animal
          AND id_usuario = v_personal
          AND corregir_datos IS FALSE
          AND corregir_fotografia IS TRUE
          AND huella_fotografia = v_huella_fotografia
    ) THEN
        RAISE EXCEPTION
            'F10: contenido fotografico incorrecto';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE 'F10-09 OK: contenido persistido';

    -- F10-10. CONSERVAR ESTADO ORIGINAL.

    SELECT to_jsonb(a)
    INTO STRICT v_ficha_original
    FROM public.animales a
    WHERE a.id_animal = v_animal;

    RAISE NOTICE 'F10-10 OK: estado original conservado';

    -- F10-11. CONFIRMAR REFERENCIA FOTOGRAFICA.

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

    RESET ROLE;

    IF v_confirmacion_foto ->> 'estado'
        IS DISTINCT FROM 'fotografia_subida'
    THEN
        RAISE EXCEPTION 'F10: fotografia no confirmada';
    END IF;

    RAISE NOTICE 'F10-11 OK: referencia fotografica confirmada';

    -- F10-12. CANCELACION DEFINITIVA.

    SET LOCAL ROLE service_role;

    v_cancelacion :=
        public.finalizar_solicitud_correccion_fallida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            'CANCELADA_USUARIO',
            true
        );

    RESET ROLE;

    IF v_cancelacion ->> 'estado'
        IS DISTINCT FROM 'cancelada'
    THEN
        RAISE EXCEPTION 'F10: cancelacion incorrecta';
    END IF;

    RAISE NOTICE 'F10-12 OK: solicitud cancelada';

    -- F10-13. LIBERACION DEL PROCESAMIENTO.

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND estado = 'cancelada'
          AND token_procesamiento IS NULL
          AND procesamiento_hasta IS NULL
          AND fecha_finalizacion IS NOT NULL
    ) THEN
        RAISE EXCEPTION 'F10: procesamiento no liberado';
    END IF;

    RAISE NOTICE 'F10-13 OK: token liberado';

    -- F10-14. CONSERVACION DE REFERENCIAS.

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND fotografia_public_id = v_public_id
          AND fotografia_url = v_url_fotografia
          AND contenido_solicitud = v_contenido
          AND huella_solicitud = v_huella
    ) THEN
        RAISE EXCEPTION 'F10: referencias perdidas';
    END IF;

    RAISE NOTICE 'F10-14 OK: referencias conservadas';

    -- F10-15. IMPEDIR RECUPERACION DE CANCELADA.

    v_rechazado := false;

    SET LOCAL ROLE service_role;

    BEGIN

        v_respuesta :=
            public.iniciar_correccion_animal_con_contenido(
                v_personal,
                v_solicitud,
                v_animal,
                v_version,
                false,
                true,
                NULL,
                NULL,
                NULL,
                NULL,
                NULL,
                NULL,
                'Actualizacion de fotografia verificada',
                v_huella_fotografia
            );

        IF v_respuesta ->> 'estado' = 'cancelada' THEN
            v_rechazado := true;
        END IF;

    EXCEPTION
        WHEN SQLSTATE '22023' THEN

            IF SQLERRM IS DISTINCT FROM
                'La solicitud fue cancelada.'
            THEN
                RAISE;
            END IF;

            v_rechazado := true;
    END;

    RESET ROLE;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F10: solicitud cancelada recuperada';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND estado = 'cancelada'
          AND token_procesamiento IS NULL
    ) THEN
        RAISE EXCEPTION 'F10: estado cancelado alterado';
    END IF;

    RAISE NOTICE 'F10-15 OK: recuperacion de cancelada impedida';

    -- F10-16. REINTENTO DE CANCELACION.

    SELECT to_jsonb(s)
    INTO STRICT v_solicitud_original
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = v_solicitud;

    SET LOCAL ROLE service_role;

    v_respuesta :=
        public.finalizar_solicitud_correccion_fallida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            'CANCELADA_USUARIO',
            true
        );

    RESET ROLE;

    IF v_respuesta ->> 'estado'
        IS DISTINCT FROM 'cancelada'
    THEN
        RAISE EXCEPTION 'F10: reintento de cancelacion incorrecto';
    END IF;

    IF (
        SELECT to_jsonb(s)
        FROM privado.solicitudes_correccion_animal s
        WHERE s.id_solicitud = v_solicitud
    ) IS DISTINCT FROM v_solicitud_original THEN
        RAISE EXCEPTION 'F10: cancelacion original modificada';
    END IF;

    RAISE NOTICE 'F10-16 OK: cancelacion idempotente';

    -- F10-17. CREAR NUEVA SOLICITUD INDEPENDIENTE.

    SET LOCAL ROLE service_role;

    v_respuesta :=
        public.iniciar_correccion_animal_con_contenido(
            v_personal,
            v_solicitud_nueva,
            v_animal,
            v_version,
            false,
            true,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            'Nueva solicitud para validar autorizacion',
            v_huella_fotografia
        );

    RESET ROLE;

    v_token_nuevo :=
        (v_respuesta ->> 'token_procesamiento')::uuid;

    v_huella_nueva :=
        v_respuesta ->> 'huella_solicitud';

    IF v_respuesta ->> 'estado'
        IS DISTINCT FROM 'procesando'
        OR v_token_nuevo IS NULL
        OR v_huella_nueva IS NULL
    THEN
        RAISE EXCEPTION 'F10: nueva solicitud incorrecta';
    END IF;

    RAISE NOTICE 'F10-17 OK: nueva solicitud independiente';

    -- F10-18. CAMBIO DEL ROL SELECCIONADO.

    v_rechazado := false;

    BEGIN

        UPDATE public.perfiles_usuario
        SET id_rol = 1
        WHERE id_usuario = v_personal;

        SET LOCAL ROLE service_role;

        BEGIN

            PERFORM public.confirmar_correccion_animal_persistida(
                v_personal,
                v_solicitud_nueva,
                v_token_nuevo,
                v_huella_nueva
            );

        EXCEPTION
            WHEN SQLSTATE '42501' THEN
                v_rechazado := true;
        END;

        RESET ROLE;

        RAISE EXCEPTION 'F10_RESTAURAR_ROL'
            USING ERRCODE = 'P1001';

    EXCEPTION
        WHEN SQLSTATE 'P1001' THEN
            NULL;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F10: rol seleccionado no comprobado';
    END IF;

    RAISE NOTICE 'F10-18 OK: cambio de rol detectado';

    -- F10-19. RETIRADA DE ROL DURANTE PROCESAMIENTO.

    v_rechazado := false;

    BEGIN

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_admin::text,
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
                'sub', v_admin,
                'role', 'authenticated'
            )::text,
            true
        );

        SET LOCAL ROLE authenticated;

        PERFORM public.retirar_rol_usuario(
            v_personal,
            2::smallint
        );

        RESET ROLE;

        IF EXISTS (
            SELECT 1
            FROM public.usuario_roles
            WHERE id_usuario = v_personal
              AND id_rol = 2
              AND activo IS TRUE
        ) THEN
            RAISE EXCEPTION 'F10: rol no retirado';
        END IF;

        SET LOCAL ROLE service_role;

        BEGIN

            PERFORM public.confirmar_correccion_animal_persistida(
                v_personal,
                v_solicitud_nueva,
                v_token_nuevo,
                v_huella_nueva
            );

        EXCEPTION
            WHEN SQLSTATE '42501' THEN
                v_rechazado := true;
        END;

        RESET ROLE;

        RAISE EXCEPTION 'F10_RESTAURAR_ASIGNACION'
            USING ERRCODE = 'P1002';

    EXCEPTION
        WHEN SQLSTATE 'P1002' THEN
            NULL;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F10: permiso retirado no detectado';
    END IF;

    RAISE NOTICE 'F10-19 OK: retirada de rol detectada';

    -- F10-20 A F10-22. RESULTADOS NO AUTORIZADOS.

    FOR v_caso IN
        SELECT *
        FROM (
            VALUES
                ('20', 'verificada', true, true, true),
                ('21', 'no_localizada', false, NULL::boolean, NULL::boolean),
                ('22', 'no_coincide', true, false, false)
        ) AS casos(
            numero,
            resultado,
            localizado,
            caracteristicas,
            fotografia
        )
    LOOP

        v_rechazado := false;

        BEGIN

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

            v_nueva_verificacion :=
                public.registrar_verificacion_fisica_animal(
                    v_animal,
                    v_version,
                    v_caso.resultado,
                    v_caso.localizado,
                    v_caso.caracteristicas,
                    v_caso.fotografia,
                    'Verificacion complementaria de prueba'
                );

            RESET ROLE;

            IF (
                privado.ultima_verificacion_fisica_animal(
                    v_animal
                )
            ).id_verificacion IS DISTINCT FROM
                v_nueva_verificacion
            THEN
                RAISE EXCEPTION 'F10: verificacion no sustituida';
            END IF;

            BEGIN

                PERFORM privado.exigir_correccion_ficha_animal(
                    v_personal,
                    v_animal,
                    v_version,
                    false,
                    true,
                    v_nueva_verificacion
                );

            EXCEPTION
                WHEN SQLSTATE '22023' THEN

                    IF SQLERRM IS DISTINCT FROM
                        'La verificacion no autoriza correcciones.'
                    THEN
                        RAISE;
                    END IF;

                    v_rechazado := true;

            END;

            RAISE EXCEPTION 'F10_RESTAURAR_VERIFICACION'
                USING ERRCODE = 'P1003';

        EXCEPTION
            WHEN SQLSTATE 'P1003' THEN
                NULL;
        END;

        IF NOT v_rechazado THEN
            RAISE EXCEPTION
                'F10: resultado no autorizado aceptado: %',
                v_caso.resultado;
        END IF;

        RAISE NOTICE
            'F10-% OK: resultado % rechazado',
            v_caso.numero,
            v_caso.resultado;

    END LOOP;

    -- F10-23. SUSTITUCION REAL DE VERIFICACION.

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

    v_nueva_verificacion :=
        public.registrar_verificacion_fisica_animal(
            v_animal,
            v_version,
            'con_observaciones',
            true,
            true,
            false,
            'Nueva verificacion que sustituye a la original'
        );

    RESET ROLE;

    IF v_nueva_verificacion = v_verificacion
        OR (
            privado.ultima_verificacion_fisica_animal(
                v_animal
            )
        ).id_verificacion IS DISTINCT FROM
            v_nueva_verificacion
    THEN
        RAISE EXCEPTION 'F10: sustitucion incorrecta';
    END IF;

    RAISE NOTICE 'F10-23 OK: verificacion original sustituida';

    -- F10-24. IMPEDIR CONTINUAR CON VERIFICACION ANTERIOR.

    v_rechazado := false;

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud_nueva,
            v_token_nuevo,
            v_huella_nueva,
            'patitas_espoch/animales/'
                || v_animal::text || '/'
                || v_solicitud_nueva::text,
            'https://res.cloudinary.com/prueba/image/upload/v1234567890/patitas_espoch/animales/'
                || v_animal::text || '/'
                || v_solicitud_nueva::text || '.jpg'
        );

    EXCEPTION
        WHEN SQLSTATE 'PT409' THEN

            IF SQLERRM IS DISTINCT FROM
                'La verificacion original ha cambiado.'
            THEN
                RAISE;
            END IF;

            v_rechazado := true;

    END;

    RESET ROLE;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F10: verificacion anterior aceptada';
    END IF;

    RAISE NOTICE 'F10-24 OK: solicitud vinculada a evidencia anterior rechazada';

    -- F10-25. CONSERVACION DE LA FICHA.

    IF (
        SELECT to_jsonb(a)
        FROM public.animales a
        WHERE a.id_animal = v_animal
    ) IS DISTINCT FROM v_ficha_original THEN
        RAISE EXCEPTION 'F10: ficha modificada indebidamente';
    END IF;

    SELECT count(*)
    INTO v_total
    FROM public.fotografias
    WHERE id_animal = v_animal
      AND id_avistamiento IS NULL;

    IF v_total <> 1 THEN
        RAISE EXCEPTION 'F10: fotografia registrada indebidamente';
    END IF;

    RAISE NOTICE 'F10-25 OK: ficha y fotografia conservadas';

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'F10: TODAS LAS PRUEBAS SUPERADAS';

END;
$$;

ROLLBACK;
