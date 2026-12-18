-- PATITAS ESPOCH - F07: integridad de solicitudes de correccion.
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

    v_solicitud_original jsonb;
    v_solicitud_final jsonb;
    v_id_alternativo uuid := gen_random_uuid();
    v_contenido_alterado jsonb;
    v_contenido_alternativo jsonb;
    v_huella_alternativa text;
    v_cambio record;
    v_restriccion text;
    v_mensaje_error text;
    v_rechazado boolean;

BEGIN

    -- Validaciones de la prueba.

    -- =====================================================
    -- F07-01. PROTEGER EL ENTORNO
    -- =====================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F07: base de datos incorrecta';
    END IF;

   IF EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id IN (v_admin, v_personal, v_general)
       OR email IN (
           'f07.admin@espoch.edu.ec',
           'f07.personal@espoch.edu.ec',
           'f07.general@espoch.edu.ec'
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
        'F07: conflicto con los identificadores de prueba';
END IF;

    RAISE NOTICE 'F07-01 OK: entorno protegido';

    -- =====================================================
    -- F07-02. CREAR USUARIOS FICTICIOS
    -- =====================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f07.admin@espoch.edu.ec'),
        (v_personal, 'f07.personal@espoch.edu.ec'),
        (v_general, 'f07.general@espoch.edu.ec');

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

    RAISE NOTICE 'F07-02 OK: usuarios preparados';

    -- =====================================================
    -- F07-03. REGISTRAR ANIMAL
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
        'Animal F07',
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

    RAISE NOTICE 'F07-03 OK: animal registrado';

    -- =====================================================
    -- F07-04. ASIGNAR REVISION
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

    RAISE NOTICE 'F07-04 OK: revision asignada';

       -- =====================================================
    -- F07-05. CONSERVAR DATOS Y FOTOGRAFIA ORIGINAL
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

    RAISE NOTICE 'F07-05 OK: evidencia original conservada';

    -- =====================================================
    -- F07-06. VERIFICACION CON OBSERVACIONES FOTOGRAFICAS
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
            'F07: no se registro la verificacion';
    END IF;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F07-06 OK: verificacion registrada';

    -- =====================================================
    -- F07-07. PREPARAR REFERENCIA FOTOGRAFICA FICTICIA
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

    RAISE NOTICE 'F07-07 OK: referencia preparada';

    -- =====================================================
    -- F07-08. INICIAR CORRECCION FOTOGRAFICA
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
            'F07: inicio incorrecto: %',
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
            'F07: solicitud incompleta';
    END IF;

    RAISE NOTICE 'F07-08 OK: solicitud iniciada';

    -- =====================================================
    -- F07-09. COMPROBAR CONTENIDO Y HUELLA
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
            'F07: contenido fotografico incorrecto';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE 'F07-09 OK: contenido persistido';

    -- =====================================================
    -- CONSERVAR ESTADO ORIGINAL
    -- =====================================================

    SELECT to_jsonb(s)
    INTO STRICT v_solicitud_original
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = v_solicitud;

    -- =====================================================
    -- F07-10 A F07-20. CAMPOS INMUTABLES
    -- =====================================================

    FOR v_cambio IN
        SELECT *
        FROM (
            VALUES
                (
                    '10',
                    'id_solicitud',
                    'gen_random_uuid()'
                ),
                (
                    '11',
                    'id_usuario',
                    'gen_random_uuid()'
                ),
                (
                    '12',
                    'id_animal',
                    'gen_random_uuid()'
                ),
                (
                    '13',
                    'id_verificacion',
                    'gen_random_uuid()'
                ),
                (
                    '14',
                    'ciclo_revision',
                    'ciclo_revision + 1'
                ),
                (
                    '15',
                    'version_esperada',
                    'version_esperada + 1'
                ),
                (
                    '16',
                    'corregir_datos',
                    'NOT corregir_datos'
                ),
                (
                    '17',
                    'corregir_fotografia',
                    'NOT corregir_fotografia'
                ),
                (
                    '18',
                    'huella_solicitud',
                    'repeat(''b'', 64)'
                ),
                (
                    '19',
                    'huella_fotografia',
                    'repeat(''c'', 64)'
                ),
                (
                    '20',
                    'contenido_solicitud',
                    'contenido_solicitud || '
                    || '''{"motivo":"Contenido alterado"}''::jsonb'
                )
        ) AS cambios(numero, campo, expresion)

    LOOP

        v_rechazado := false;

        BEGIN

            EXECUTE format(
                'UPDATE privado.solicitudes_correccion_animal
                 SET %I = %s
                 WHERE id_solicitud = $1',
                v_cambio.campo,
                v_cambio.expresion
            )
            USING v_solicitud;

        EXCEPTION
            WHEN SQLSTATE '42501' THEN

                GET STACKED DIAGNOSTICS
                    v_mensaje_error = MESSAGE_TEXT;

                IF v_mensaje_error IS DISTINCT FROM
                    'El contenido original de la solicitud es inmutable.'
                THEN
                    RAISE;
                END IF;

                v_rechazado := true;

        END;

        IF v_rechazado IS NOT TRUE THEN
            RAISE EXCEPTION
                'F07: se permitio modificar %',
                v_cambio.campo;
        END IF;

        RAISE NOTICE
            'F07-% OK: campo % protegido',
            v_cambio.numero,
            v_cambio.campo;

    END LOOP;

    -- =====================================================
    -- F07-21. IMPEDIR ELIMINAR EL CONTENIDO
    -- =====================================================

    v_rechazado := false;

    BEGIN

        UPDATE privado.solicitudes_correccion_animal
        SET contenido_solicitud = NULL
        WHERE id_solicitud = v_solicitud;

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    IF v_rechazado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F07: se permitio eliminar el contenido';
    END IF;

    RAISE NOTICE 'F07-21 OK: contenido obligatorio protegido';

    -- =====================================================
    -- F07-22. IMPEDIR ELIMINAR LA HUELLA FOTOGRAFICA
    -- =====================================================

    v_rechazado := false;

    BEGIN

        UPDATE privado.solicitudes_correccion_animal
        SET huella_fotografia = NULL
        WHERE id_solicitud = v_solicitud;

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    IF v_rechazado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F07: se permitio eliminar la huella fotografica';
    END IF;

    RAISE NOTICE 'F07-22 OK: huella fotografica protegida';

    -- =====================================================
    -- F07-23. COMPROBAR LA HUELLA ORIGINAL
    -- =====================================================

    PERFORM privado.validar_huella_correccion_animal(
        v_contenido,
        v_huella
    );

    IF privado.calcular_huella_correccion_animal(
        v_contenido
    ) IS DISTINCT FROM v_huella THEN

        RAISE EXCEPTION
            'F07: huella original incorrecta';

    END IF;

    RAISE NOTICE 'F07-23 OK: huella original valida';

    -- =====================================================
    -- F07-24. RECHAZAR CONTENIDO ALTERADO
    -- =====================================================

    v_contenido_alterado := jsonb_set(
        v_contenido,
        '{motivo}',
        to_jsonb('Motivo manipulado'::text)
    );

    v_rechazado := false;

    BEGIN

        PERFORM privado.validar_huella_correccion_animal(
            v_contenido_alterado,
            v_huella
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    IF v_rechazado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F07: se acepto contenido manipulado';
    END IF;

    RAISE NOTICE 'F07-24 OK: contenido manipulado rechazado';

    -- =====================================================
    -- F07-25. RECHAZAR HUELLA FOTOGRAFICA INVALIDA
    -- =====================================================

    v_rechazado := false;

    BEGIN

        PERFORM privado.contenido_correccion_animal(
            v_personal,
            v_id_alternativo,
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
            'Prueba de huella invalida',
            'huella-invalida'
        );

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            v_rechazado := true;
    END;

    IF v_rechazado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F07: se acepto una huella invalida';
    END IF;

    RAISE NOTICE 'F07-25 OK: formato de huella protegido';

    -- =====================================================
    -- F07-26. RECHAZAR SOLICITUD SIN CONTENIDO
    -- =====================================================

    v_rechazado := false;

    BEGIN

        INSERT INTO privado.solicitudes_correccion_animal (
            id_solicitud,
            id_animal,
            id_usuario,
            id_verificacion,
            ciclo_revision,
            version_esperada,
            corregir_datos,
            corregir_fotografia,
            huella_solicitud,
            contenido_solicitud
        )
        VALUES (
            v_id_alternativo,
            v_animal,
            v_personal,
            v_verificacion,
            v_ciclo,
            v_version,
            false,
            true,
            repeat('d', 64),
            NULL
        );

        SET CONSTRAINTS ALL IMMEDIATE;

    EXCEPTION
        WHEN SQLSTATE '23514' THEN

            GET STACKED DIAGNOSTICS
                v_mensaje_error = MESSAGE_TEXT;

            IF v_mensaje_error IS DISTINCT FROM
                'La solicitud debe conservar su contenido original.'
            THEN
                RAISE;
            END IF;

            v_rechazado := true;

    END;

    SET CONSTRAINTS ALL DEFERRED;

    IF v_rechazado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F07: se permitio una solicitud sin contenido';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_id_alternativo
    ) THEN
        RAISE EXCEPTION
            'F07: quedo registrada una solicitud incompleta';
    END IF;

    RAISE NOTICE 'F07-26 OK: restriccion diferida comprobada';

    -- =====================================================
    -- F07-27. RECHAZAR CONTENIDO DE OTRA SOLICITUD
    -- =====================================================

    v_contenido_alternativo := v_contenido;

    v_huella_alternativa :=
        privado.calcular_huella_correccion_animal(
            v_contenido_alternativo
        );

    v_rechazado := false;

    BEGIN

        INSERT INTO privado.solicitudes_correccion_animal (
            id_solicitud,
            id_animal,
            id_usuario,
            id_verificacion,
            ciclo_revision,
            version_esperada,
            corregir_datos,
            corregir_fotografia,
            huella_solicitud,
            contenido_solicitud,
            huella_fotografia
        )
        VALUES (
            v_id_alternativo,
            v_animal,
            v_personal,
            v_verificacion,
            v_ciclo,
            v_version,
            false,
            true,
            v_huella_alternativa,
            v_contenido_alternativo,
            v_huella_fotografia
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN

            GET STACKED DIAGNOSTICS
                v_mensaje_error = MESSAGE_TEXT;

            IF v_mensaje_error IS DISTINCT FROM
                'El contenido no corresponde a la solicitud.'
            THEN
                RAISE;
            END IF;

            v_rechazado := true;

    END;

    IF v_rechazado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F07: se acepto contenido de otra solicitud';
    END IF;

    RAISE NOTICE 'F07-27 OK: correspondencia del contenido protegida';

    -- =====================================================
    -- F07-28. RECHAZAR REINTENTO CON CONTENIDO DIFERENTE
    -- =====================================================

    v_rechazado := false;

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.iniciar_correccion_animal_con_contenido(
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
            'Motivo diferente al original',
            v_huella_fotografia
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    RESET ROLE;

    IF v_rechazado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F07: se permitio reutilizar la solicitud';
    END IF;

    RAISE NOTICE 'F07-28 OK: reintento diferente rechazado';

    -- =====================================================
    -- F07-29. COMPROBAR CONSERVACION DE LA SOLICITUD
    -- =====================================================

    SELECT to_jsonb(s)
    INTO STRICT v_solicitud_final
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = v_solicitud;

    IF v_solicitud_final IS DISTINCT FROM
        v_solicitud_original
    THEN
        RAISE EXCEPTION
            'F07: los intentos modificaron la solicitud original';
    END IF;

    RAISE NOTICE 'F07-29 OK: solicitud original intacta';

    -- =====================================================
    -- F07-30. REINTENTO CON CONTENIDO IDENTICO
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_reintento :=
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

    IF v_reintento ->> 'huella_solicitud'
        IS DISTINCT FROM v_huella
    THEN
        RAISE EXCEPTION
            'F07: el reintento cambio la huella';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND contenido_solicitud = v_contenido
          AND huella_solicitud = v_huella
          AND huella_fotografia = v_huella_fotografia
          AND id_verificacion = v_verificacion
    ) THEN
        RAISE EXCEPTION
            'F07: el reintento cambio el contenido original';
    END IF;

    SELECT count(*)
    INTO v_total
    FROM privado.solicitudes_correccion_animal
    WHERE id_animal = v_animal;

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'F07: se duplicaron las solicitudes';
    END IF;

    RAISE NOTICE 'F07-30 OK: reintento identico sin duplicacion';

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'F07: TODAS LAS PRUEBAS SUPERADAS';

END;
$$;

ROLLBACK;
