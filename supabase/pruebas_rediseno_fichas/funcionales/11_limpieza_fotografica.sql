-- PATITAS ESPOCH - F07L: procesamiento y recuperacion de correcciones.
-- SOLO en una base local. Datos ficticios con ROLLBACK.
-- Requiere los SQL 99 al 107 instalados.
-- Datos ficticios. No utiliza Cloudinary.

\set ON_ERROR_STOP on

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
DECLARE
    v_limpieza uuid;
    v_reserva jsonb;
    v_token_limpieza uuid;
    v_token_limpieza_anterior uuid;
    v_cancelacion timestamptz;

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
    -- F07L-01. PROTEGER EL ENTORNO
    -- =====================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F07L: base de datos incorrecta';
    END IF;

   IF EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id IN (v_admin, v_personal, v_general)
       OR email IN (
           'f07l.admin@espoch.edu.ec',
           'f07l.personal@espoch.edu.ec',
           'f07l.general@espoch.edu.ec'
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
        'F07L: conflicto con los identificadores de prueba';
END IF;

    RAISE NOTICE 'F07L-01 OK: entorno protegido';

    -- =====================================================
    -- F07L-02. CREAR USUARIOS FICTICIOS
    -- =====================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f07l.admin@espoch.edu.ec'),
        (v_personal, 'f07l.personal@espoch.edu.ec'),
        (v_general, 'f07l.general@espoch.edu.ec');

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

    RAISE NOTICE 'F07L-02 OK: usuarios preparados';

    -- =====================================================
    -- F07L-03. REGISTRAR ANIMAL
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
        'Animal F07L',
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

    RAISE NOTICE 'F07L-03 OK: animal registrado';

    -- =====================================================
    -- F07L-04. ASIGNAR REVISION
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

    RAISE NOTICE 'F07L-04 OK: revision asignada';

       -- =====================================================
    -- F07L-05. CONSERVAR DATOS Y FOTOGRAFIA ORIGINAL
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

    RAISE NOTICE 'F07L-05 OK: evidencia original conservada';

    -- =====================================================
    -- F07L-06. VERIFICACION CON OBSERVACIONES FOTOGRAFICAS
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
            'F07L: no se registro la verificacion';
    END IF;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F07L-06 OK: verificacion registrada';

    -- =====================================================
    -- F07L-07. PREPARAR REFERENCIA FOTOGRAFICA FICTICIA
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

    RAISE NOTICE 'F07L-07 OK: referencia preparada';

    -- =====================================================
    -- F07L-08. INICIAR CORRECCION FOTOGRAFICA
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
            'F07L: inicio incorrecto: %',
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
            'F07L: solicitud incompleta';
    END IF;

    RAISE NOTICE 'F07L-08 OK: solicitud iniciada';

    -- F07-SQL-01: fallo recuperable excluido.

    SET LOCAL ROLE service_role;

    PERFORM public.confirmar_fotografia_correccion_animal(
        v_personal,
        v_solicitud,
        v_token,
        v_huella,
        v_public_id,
        v_url_fotografia
    );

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

    IF v_respuesta ->> 'estado' IS DISTINCT FROM 'fallida'
       OR EXISTS (
           SELECT 1
           FROM privado.cola_limpieza_fotografica
           WHERE id_solicitud = v_solicitud
       )
    THEN
        RAISE EXCEPTION 'F07-SQL-01: fallo recuperable incorrecto';
    END IF;

    RAISE NOTICE 'F07-SQL-01: OK';

    -- F07-SQL-02: cancelacion definitiva.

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

    v_token :=
        (v_respuesta ->> 'token_procesamiento')::uuid;

    v_cancelacion := clock_timestamp();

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

    SELECT id_limpieza
    INTO STRICT v_limpieza
    FROM privado.cola_limpieza_fotografica
    WHERE id_solicitud = v_solicitud
      AND public_id = v_public_id
      AND estado = 'pendiente';

    IF v_respuesta ->> 'estado'
        IS DISTINCT FROM 'cancelada'
    THEN
        RAISE EXCEPTION 'F07-SQL-02: cancelacion incorrecta';
    END IF;

    RAISE NOTICE 'F07-SQL-02: OK';

    -- F07-SQL-03: no duplicar la cola.

    UPDATE privado.solicitudes_correccion_animal
    SET estado = 'cancelada'
    WHERE id_solicitud = v_solicitud;

    IF (
        SELECT count(*)
        FROM privado.cola_limpieza_fotografica
        WHERE id_solicitud = v_solicitud
    ) <> 1 THEN
        RAISE EXCEPTION 'F07-SQL-03: cola duplicada';
    END IF;

    RAISE NOTICE 'F07-SQL-03: OK';

    -- F07-SQL-04: respetar las 24 horas.

    IF NOT EXISTS (
        SELECT 1
        FROM privado.cola_limpieza_fotografica
        WHERE id_limpieza = v_limpieza
          AND disponible_desde >=
              v_cancelacion + interval '24 hours'
          AND disponible_desde <=
              clock_timestamp() + interval '24 hours'
    ) THEN
        RAISE EXCEPTION 'F07-SQL-04: plazo incorrecto';
    END IF;

    SET LOCAL ROLE service_role;

    v_reserva := public.reservar_limpieza_fotografica();

    RESET ROLE;

    IF v_reserva IS NOT NULL THEN
        RAISE EXCEPTION 'F07-SQL-04: reserva anticipada';
    END IF;

    RAISE NOTICE 'F07-SQL-04: OK';

    -- Simular el transcurso de las 24 horas.

    UPDATE privado.cola_limpieza_fotografica
    SET disponible_desde =
        clock_timestamp() - interval '1 second'
    WHERE id_limpieza = v_limpieza;

    -- F07-SQL-05: conservar recurso referenciado.
    -- El subbloque revierte exclusivamente este escenario.

    BEGIN

        UPDATE public.fotografias
        SET public_id_cloudinary = v_public_id,
            url_fotografia = v_url_fotografia
        WHERE id_fotografia = v_foto_original;

        SET LOCAL ROLE service_role;

        v_reserva :=
            public.reservar_limpieza_fotografica();

        RESET ROLE;

        IF v_reserva ->> 'estado'
            IS DISTINCT FROM 'conservada'
        THEN
            RAISE EXCEPTION
                'F07-SQL-05: referencia no protegida';
        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM privado.cola_limpieza_fotografica
            WHERE id_limpieza = v_limpieza
              AND estado = 'conservada'
        ) THEN
            RAISE EXCEPTION
                'F07-SQL-05: estado no conservado';
        END IF;

        RAISE SQLSTATE 'P7705'
            USING MESSAGE = 'Revertir escenario conservado';

    EXCEPTION
        WHEN SQLSTATE 'P7705' THEN
            NULL;
    END;

    RAISE NOTICE 'F07-SQL-05: OK';

    -- F07-SQL-06: reservar recurso sin referencias.

    SET LOCAL ROLE service_role;

    v_reserva := public.reservar_limpieza_fotografica();

    RESET ROLE;

    v_token_limpieza :=
        (v_reserva ->> 'token_procesamiento')::uuid;

    IF v_reserva ->> 'estado'
        IS DISTINCT FROM 'procesando'
       OR v_token_limpieza IS NULL
       OR v_reserva ->> 'id_limpieza'
           IS DISTINCT FROM v_limpieza::text
       OR v_reserva ->> 'public_id'
           IS DISTINCT FROM v_public_id
    THEN
        RAISE EXCEPTION 'F07-SQL-06: reserva incorrecta';
    END IF;

    RAISE NOTICE 'F07-SQL-06: OK';

    -- F07-SQL-07: reserva vigente exclusiva.

    SET LOCAL ROLE service_role;

    v_reserva := public.reservar_limpieza_fotografica();

    RESET ROLE;

    IF v_reserva IS NOT NULL THEN
        RAISE EXCEPTION 'F07-SQL-07: reserva duplicada';
    END IF;

    RAISE NOTICE 'F07-SQL-07: OK';

    -- F07-SQL-08: token incorrecto rechazado.

    v_rechazado := false;

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.finalizar_limpieza_fotografica(
            v_limpieza,
            gen_random_uuid(),
            'eliminada'
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    RESET ROLE;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F07-SQL-08: token incorrecto aceptado';
    END IF;

    RAISE NOTICE 'F07-SQL-08: OK';

    -- F07-SQL-09: recuperar reserva vencida.

    v_token_limpieza_anterior := v_token_limpieza;

    UPDATE privado.cola_limpieza_fotografica
    SET procesamiento_hasta =
        clock_timestamp() - interval '1 second'
    WHERE id_limpieza = v_limpieza;

    SET LOCAL ROLE service_role;

    v_reserva := public.reservar_limpieza_fotografica();

    RESET ROLE;

    v_token_limpieza :=
        (v_reserva ->> 'token_procesamiento')::uuid;

    IF v_token_limpieza IS NULL
       OR v_token_limpieza = v_token_limpieza_anterior
       OR v_reserva ->> 'estado'
           IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION 'F07-SQL-09: recuperacion incorrecta';
    END IF;

    v_rechazado := false;

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.finalizar_limpieza_fotografica(
            v_limpieza,
            v_token_limpieza_anterior,
            'eliminada'
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    RESET ROLE;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F07-SQL-09: token anterior aceptado';
    END IF;

    RAISE NOTICE 'F07-SQL-09: OK';

    -- F07-SQL-10: fallo y reintento diferido.

    SET LOCAL ROLE service_role;

    PERFORM public.finalizar_limpieza_fotografica(
        v_limpieza,
        v_token_limpieza,
        'fallida'
    );

    v_reserva := public.reservar_limpieza_fotografica();

    RESET ROLE;

    IF v_reserva IS NOT NULL
       OR NOT EXISTS (
           SELECT 1
           FROM privado.cola_limpieza_fotografica
           WHERE id_limpieza = v_limpieza
             AND estado = 'fallida'
             AND token_procesamiento IS NULL
             AND disponible_desde > clock_timestamp()
       )
    THEN
        RAISE EXCEPTION 'F07-SQL-10: reintento anticipado';
    END IF;

    UPDATE privado.cola_limpieza_fotografica
    SET disponible_desde =
        clock_timestamp() - interval '1 second'
    WHERE id_limpieza = v_limpieza;

    SET LOCAL ROLE service_role;

    v_reserva := public.reservar_limpieza_fotografica();

    RESET ROLE;

    v_token_limpieza :=
        (v_reserva ->> 'token_procesamiento')::uuid;

    IF v_token_limpieza IS NULL
       OR v_reserva ->> 'estado'
           IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION 'F07-SQL-10: reintento incorrecto';
    END IF;

    RAISE NOTICE 'F07-SQL-10: OK';

    -- F07-SQL-11: impedir reutilizacion del recurso.

    SET LOCAL ROLE service_role;

    PERFORM public.finalizar_limpieza_fotografica(
        v_limpieza,
        v_token_limpieza,
        'eliminada'
    );

    RESET ROLE;

    v_rechazado := false;

    BEGIN

        UPDATE public.fotografias
        SET public_id_cloudinary = v_public_id,
            url_fotografia = v_url_fotografia
        WHERE id_fotografia = v_foto_original;

    EXCEPTION
        WHEN SQLSTATE 'PT409' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F07-SQL-11: recurso retirado reutilizado';
    END IF;

    RAISE NOTICE 'F07-SQL-11: OK';

    -- F07-SQL-12: cancelacion irreversible.

    v_rechazado := false;

    BEGIN

        UPDATE privado.solicitudes_correccion_animal
        SET estado = 'fallida'
        WHERE id_solicitud = v_solicitud;

    EXCEPTION
        WHEN SQLSTATE 'PT409' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F07-SQL-12: solicitud reactivada';
    END IF;

    RAISE NOTICE 'F07-SQL-12: OK';

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'F07L: 12 PRUEBAS SUPERADAS';

END;
$$;

ROLLBACK;