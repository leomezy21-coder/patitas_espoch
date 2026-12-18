-- PATITAS ESPOCH - F08: procesamiento y recuperacion de correcciones.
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

    v_token_anterior uuid;
    v_token_incorrecto uuid := gen_random_uuid();
    v_intentos integer;
    v_vencimiento timestamptz;
    v_respuesta jsonb;
    v_operacion record;
    v_rechazado boolean;
    v_solicitud_cancelada uuid := gen_random_uuid();
    v_token_cancelado uuid;
    v_huella_cancelada text;

BEGIN

    -- Validaciones de la prueba.

    -- =====================================================
    -- F08-01. PROTEGER EL ENTORNO
    -- =====================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F08: base de datos incorrecta';
    END IF;

   IF EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id IN (v_admin, v_personal, v_general)
       OR email IN (
           'f08.admin@espoch.edu.ec',
           'f08.personal@espoch.edu.ec',
           'f08.general@espoch.edu.ec'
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
        'F08: conflicto con los identificadores de prueba';
END IF;

    RAISE NOTICE 'F08-01 OK: entorno protegido';

    -- =====================================================
    -- F08-02. CREAR USUARIOS FICTICIOS
    -- =====================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f08.admin@espoch.edu.ec'),
        (v_personal, 'f08.personal@espoch.edu.ec'),
        (v_general, 'f08.general@espoch.edu.ec');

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

    RAISE NOTICE 'F08-02 OK: usuarios preparados';

    -- =====================================================
    -- F08-03. REGISTRAR ANIMAL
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
        'Animal F08',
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

    RAISE NOTICE 'F08-03 OK: animal registrado';

    -- =====================================================
    -- F08-04. ASIGNAR REVISION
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

    RAISE NOTICE 'F08-04 OK: revision asignada';

       -- =====================================================
    -- F08-05. CONSERVAR DATOS Y FOTOGRAFIA ORIGINAL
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

    RAISE NOTICE 'F08-05 OK: evidencia original conservada';

    -- =====================================================
    -- F08-06. VERIFICACION CON OBSERVACIONES FOTOGRAFICAS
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
            'F08: no se registro la verificacion';
    END IF;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F08-06 OK: verificacion registrada';

    -- =====================================================
    -- F08-07. PREPARAR REFERENCIA FOTOGRAFICA FICTICIA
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

    RAISE NOTICE 'F08-07 OK: referencia preparada';

    -- =====================================================
    -- F08-08. INICIAR CORRECCION FOTOGRAFICA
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
            'F08: inicio incorrecto: %',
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
            'F08: solicitud incompleta';
    END IF;

    RAISE NOTICE 'F08-08 OK: solicitud iniciada';

    -- =====================================================
    -- F08-09. COMPROBAR CONTENIDO Y HUELLA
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
            'F08: contenido fotografico incorrecto';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE 'F08-09 OK: contenido persistido';

    -- =====================================================
    -- F08-10. VIGENCIA INICIAL
    -- =====================================================

    SELECT intentos, procesamiento_hasta
    INTO STRICT v_intentos, v_vencimiento
    FROM privado.solicitudes_correccion_animal
    WHERE id_solicitud = v_solicitud;

    IF v_token IS NULL
        OR v_intentos IS DISTINCT FROM 1
        OR v_vencimiento IS NULL
        OR v_vencimiento <= clock_timestamp()
        OR v_vencimiento >
            clock_timestamp() + interval '5 minutes'
    THEN
        RAISE EXCEPTION
            'F08: procesamiento inicial incorrecto';
    END IF;

    RAISE NOTICE 'F08-10 OK: vigencia inicial correcta';

    -- =====================================================
    -- F08-11. PROCESAMIENTO OCUPADO
    -- =====================================================

    SET LOCAL ROLE service_role;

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

    RESET ROLE;

    IF v_respuesta ->> 'estado'
        IS DISTINCT FROM 'ocupada'
    THEN
        RAISE EXCEPTION
            'F08: se permitio otro procesamiento activo';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND token_procesamiento = v_token
          AND intentos = v_intentos
          AND procesamiento_hasta = v_vencimiento
    ) THEN
        RAISE EXCEPTION
            'F08: se altero el procesamiento activo';
    END IF;

    RAISE NOTICE 'F08-11 OK: procesamiento activo protegido';

    -- =====================================================
    -- F08-12 A F08-14. TOKEN INCORRECTO
    -- =====================================================

    SET LOCAL ROLE service_role;

    FOR v_operacion IN
        SELECT *
        FROM (
            VALUES
                ('12', 'fotografia'),
                ('13', 'guardado'),
                ('14', 'finalizacion')
        ) AS operaciones(numero, nombre)
    LOOP

        v_rechazado := false;

        BEGIN

            CASE v_operacion.nombre

                WHEN 'fotografia' THEN

                    PERFORM public.confirmar_fotografia_correccion_animal(
                        v_personal,
                        v_solicitud,
                        v_token_incorrecto,
                        v_huella,
                        v_public_id,
                        v_url_fotografia
                    );

                WHEN 'guardado' THEN

                    PERFORM public.confirmar_correccion_animal_persistida(
                        v_personal,
                        v_solicitud,
                        v_token_incorrecto,
                        v_huella
                    );

                WHEN 'finalizacion' THEN

                    PERFORM public.finalizar_solicitud_correccion_fallida(
                        v_personal,
                        v_solicitud,
                        v_token_incorrecto,
                        v_huella,
                        'ERROR_CONEXION',
                        false
                    );

            END CASE;

        EXCEPTION
            WHEN SQLSTATE '42501' THEN
                v_rechazado := true;
        END;

        IF v_rechazado IS NOT TRUE THEN
            RAISE EXCEPTION
                'F08: token incorrecto aceptado en %',
                v_operacion.nombre;
        END IF;

        RAISE NOTICE
            'F08-% OK: token incorrecto rechazado en %',
            v_operacion.numero,
            v_operacion.nombre;

    END LOOP;

    RESET ROLE;

    -- =====================================================
    -- F08-15. TOKEN NULO
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_rechazado := false;

    BEGIN

        PERFORM public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud,
            NULL::uuid,
            v_huella,
            v_public_id,
            v_url_fotografia
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    RESET ROLE;

    IF v_rechazado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F08: token nulo aceptado';
    END IF;

    RAISE NOTICE 'F08-15 OK: token nulo rechazado';

    -- =====================================================
    -- F08-16. SIMULAR VENCIMIENTO
    -- =====================================================

    v_token_anterior := v_token;

    UPDATE privado.solicitudes_correccion_animal
    SET procesamiento_hasta =
        clock_timestamp() - interval '1 second'
    WHERE id_solicitud = v_solicitud;

    RAISE NOTICE 'F08-16 OK: vencimiento simulado';

    -- =====================================================
    -- F08-17 A F08-19. TOKEN VENCIDO
    -- =====================================================

    SET LOCAL ROLE service_role;

    FOR v_operacion IN
        SELECT *
        FROM (
            VALUES
                ('17', 'fotografia'),
                ('18', 'guardado'),
                ('19', 'finalizacion')
        ) AS operaciones(numero, nombre)
    LOOP

        v_rechazado := false;

        BEGIN

            CASE v_operacion.nombre

                WHEN 'fotografia' THEN

                    PERFORM public.confirmar_fotografia_correccion_animal(
                        v_personal,
                        v_solicitud,
                        v_token_anterior,
                        v_huella,
                        v_public_id,
                        v_url_fotografia
                    );

                WHEN 'guardado' THEN

                    PERFORM public.confirmar_correccion_animal_persistida(
                        v_personal,
                        v_solicitud,
                        v_token_anterior,
                        v_huella
                    );

                WHEN 'finalizacion' THEN

                    PERFORM public.finalizar_solicitud_correccion_fallida(
                        v_personal,
                        v_solicitud,
                        v_token_anterior,
                        v_huella,
                        'ERROR_CONEXION',
                        false
                    );

            END CASE;

        EXCEPTION
            WHEN SQLSTATE '42501' THEN
                v_rechazado := true;
        END;

        IF v_rechazado IS NOT TRUE THEN
            RAISE EXCEPTION
                'F08: token vencido aceptado en %',
                v_operacion.nombre;
        END IF;

        RAISE NOTICE
            'F08-% OK: token vencido rechazado en %',
            v_operacion.numero,
            v_operacion.nombre;

    END LOOP;

    RESET ROLE;

    -- =====================================================
    -- F08-20. RECUPERAR SOLICITUD VENCIDA
    -- =====================================================

    SET LOCAL ROLE service_role;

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

    RESET ROLE;

    v_token :=
        (v_respuesta ->> 'token_procesamiento')::uuid;

    IF v_respuesta ->> 'estado'
        IS DISTINCT FROM 'procesando'
        OR v_token IS NULL
        OR v_token = v_token_anterior
    THEN
        RAISE EXCEPTION
            'F08: recuperacion incorrecta';
    END IF;

    RAISE NOTICE 'F08-20 OK: nuevo token generado';

    -- =====================================================
    -- F08-21. CONTADOR DE INTENTOS
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND token_procesamiento = v_token
          AND intentos = 2
          AND procesamiento_hasta > clock_timestamp()
          AND contenido_solicitud = v_contenido
          AND huella_solicitud = v_huella
    ) THEN
        RAISE EXCEPTION
            'F08: recuperacion no conservada correctamente';
    END IF;

    RAISE NOTICE 'F08-21 OK: intentos y contenido correctos';

    -- =====================================================
    -- F08-22. INVALIDAR TOKEN ANTERIOR
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_rechazado := false;

    BEGIN

        PERFORM public.finalizar_solicitud_correccion_fallida(
            v_personal,
            v_solicitud,
            v_token_anterior,
            v_huella,
            'ERROR_CONEXION',
            false
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    RESET ROLE;

    IF v_rechazado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F08: token anterior sigue vigente';
    END IF;

    RAISE NOTICE 'F08-22 OK: token anterior invalidado';

    -- =====================================================
    -- F08-23. CONFIRMAR FOTOGRAFIA
    -- =====================================================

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
        RAISE EXCEPTION
            'F08: fotografia no confirmada';
    END IF;

    RAISE NOTICE 'F08-23 OK: fotografia confirmada';

    -- =====================================================
    -- F08-24. REGISTRAR FALLO RECUPERABLE
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_respuesta :=
        public.finalizar_solicitud_correccion_fallida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            'ERROR_CONEXION',
            false
        );

    RESET ROLE;

    IF v_respuesta ->> 'estado'
        IS DISTINCT FROM 'fallida'
        OR v_respuesta ->> 'recuperable'
            IS DISTINCT FROM 'true'
    THEN
        RAISE EXCEPTION
            'F08: fallo no registrado correctamente';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND estado = 'fallida'
          AND codigo_error = 'ERROR_CONEXION'
          AND token_procesamiento IS NULL
          AND procesamiento_hasta IS NULL
          AND fecha_finalizacion IS NULL
          AND fotografia_public_id = v_public_id
          AND fotografia_url = v_url_fotografia
          AND contenido_solicitud = v_contenido
    ) THEN
        RAISE EXCEPTION
            'F08: fallo altero la evidencia original';
    END IF;

    RAISE NOTICE 'F08-24 OK: fallo recuperable registrado';

    -- =====================================================
    -- F08-25. RECUPERAR FOTOGRAFIA CONFIRMADA
    -- =====================================================

    v_token_anterior := v_token;

    SET LOCAL ROLE service_role;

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

    RESET ROLE;

    v_token :=
        (v_respuesta ->> 'token_procesamiento')::uuid;

    IF v_respuesta ->> 'estado'
        IS DISTINCT FROM 'fotografia_subida'
        OR v_token IS NULL
        OR v_token = v_token_anterior
        OR v_respuesta ->> 'fotografia_public_id'
            IS DISTINCT FROM v_public_id
        OR v_respuesta ->> 'fotografia_url'
            IS DISTINCT FROM v_url_fotografia
    THEN
        RAISE EXCEPTION
            'F08: recuperacion fotografica incorrecta';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND intentos = 3
          AND codigo_error IS NULL
          AND contenido_solicitud = v_contenido
          AND huella_solicitud = v_huella
          AND token_procesamiento = v_token
    ) THEN
        RAISE EXCEPTION
            'F08: estado recuperado incorrecto';
    END IF;

    RAISE NOTICE 'F08-25 OK: fotografia recuperada sin nueva subida';

    -- =====================================================
    -- F08-26. FINALIZAR CORRECCION RECUPERADA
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
            'F08: correccion recuperada no completada';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND estado = 'completada'
          AND token_procesamiento IS NULL
          AND procesamiento_hasta IS NULL
          AND intentos = 3
          AND resultado = v_resultado
          AND contenido_solicitud = v_contenido
    ) THEN
        RAISE EXCEPTION
            'F08: finalizacion incorrecta';
    END IF;

    RAISE NOTICE 'F08-26 OK: correccion recuperada completada';

    -- =====================================================
    -- F08-27. PROTEGER RESULTADO COMPLETADO
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_reintento :=
        public.finalizar_solicitud_correccion_fallida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            'ERROR_INTERNO',
            false
        );

    RESET ROLE;

    IF v_reintento IS DISTINCT FROM v_resultado THEN
        RAISE EXCEPTION
            'F08: resultado completado alterado';
    END IF;

    RAISE NOTICE 'F08-27 OK: resultado completado protegido';

    -- =====================================================
    -- F08-28. COMPROBAR AUSENCIA DE DUPLICADOS
    -- =====================================================

    SELECT count(*)
    INTO v_total
    FROM public.fotografias
    WHERE id_animal = v_animal
      AND id_avistamiento IS NULL;

    IF v_total <> 2 THEN
        RAISE EXCEPTION
            'F08: cantidad incorrecta de fotografias';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND version_ficha = v_version + 1
    ) THEN
        RAISE EXCEPTION
            'F08: version incorrecta';
    END IF;

    SELECT count(*)
    INTO v_total
    FROM public.historial_edicion_animales
    WHERE id_animal = v_animal
      AND tipo_edicion = 'fotografia'
      AND datos_nuevos ->> 'id_fotografia'
          = v_solicitud::text;

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'F08: historial duplicado';
    END IF;

    RAISE NOTICE 'F08-28 OK: recuperacion sin duplicaciones';

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'F08: TODAS LAS PRUEBAS SUPERADAS';

END;
$$;

ROLLBACK;
