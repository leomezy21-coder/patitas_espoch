-- PATITAS ESPOCH - F05: correccion fotografica del animal.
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

BEGIN

    -- Validaciones de la prueba.

    -- =====================================================
    -- F05-01. PROTEGER EL ENTORNO
    -- =====================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F05: base de datos incorrecta';
    END IF;

   IF EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id IN (v_admin, v_personal, v_general)
       OR email IN (
           'f05.admin@espoch.edu.ec',
           'f05.personal@espoch.edu.ec',
           'f05.general@espoch.edu.ec'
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
        'F05: conflicto con los identificadores de prueba';
END IF;

    RAISE NOTICE 'F05-01 OK: entorno protegido';

    -- =====================================================
    -- F05-02. CREAR USUARIOS FICTICIOS
    -- =====================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f05.admin@espoch.edu.ec'),
        (v_personal, 'f05.personal@espoch.edu.ec'),
        (v_general, 'f05.general@espoch.edu.ec');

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

    RAISE NOTICE 'F05-02 OK: usuarios preparados';

    -- =====================================================
    -- F05-03. REGISTRAR ANIMAL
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
        'Animal F05',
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

    RAISE NOTICE 'F05-03 OK: animal registrado';

    -- =====================================================
    -- F05-04. ASIGNAR REVISION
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

    RAISE NOTICE 'F05-04 OK: revision asignada';

       -- =====================================================
    -- F05-05. CONSERVAR DATOS Y FOTOGRAFIA ORIGINAL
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

    RAISE NOTICE 'F05-05 OK: evidencia original conservada';

    -- =====================================================
    -- F05-06. VERIFICACION CON OBSERVACIONES FOTOGRAFICAS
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
            'F05: no se registro la verificacion';
    END IF;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F05-06 OK: verificacion registrada';

    -- =====================================================
    -- F05-07. PREPARAR REFERENCIA FOTOGRAFICA FICTICIA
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

    RAISE NOTICE 'F05-07 OK: referencia preparada';

    -- =====================================================
    -- F05-08. INICIAR CORRECCION FOTOGRAFICA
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
            'F05: inicio incorrecto: %',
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
            'F05: solicitud incompleta';
    END IF;

    RAISE NOTICE 'F05-08 OK: solicitud iniciada';

    -- =====================================================
    -- F05-09. COMPROBAR CONTENIDO Y HUELLA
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
            'F05: contenido fotografico incorrecto';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE 'F05-09 OK: contenido persistido';

    -- =====================================================
    -- F05-10. IMPEDIR GUARDADO SIN FOTOGRAFIA CONFIRMADA
    -- =====================================================

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.confirmar_correccion_animal_persistida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella
        );

        RAISE EXCEPTION
            'F05: se guardo sin confirmar la fotografia';

    EXCEPTION
        WHEN SQLSTATE '22023' OR SQLSTATE '42501' THEN
            NULL;
    END;

    RESET ROLE;

    IF EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_solicitud
    ) THEN
        RAISE EXCEPTION
            'F05: se registro una fotografia prematuramente';
    END IF;

    RAISE NOTICE 'F05-10 OK: guardado prematuro bloqueado';

    -- =====================================================
    -- F05-11. RECHAZAR IDENTIFICADOR INCORRECTO
    -- =====================================================

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            'patitas_espoch/fotografia_incorrecta',
            v_url_fotografia
        );

        RAISE EXCEPTION
            'F05: se acepto una referencia incorrecta';

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            NULL;
    END;

    RESET ROLE;

    RAISE NOTICE 'F05-11 OK: referencia incorrecta rechazada';

    -- =====================================================
    -- F05-12. CONFIRMAR FOTOGRAFIA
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
            'F05: confirmacion incorrecta: %',
            v_confirmacion_foto;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND estado = 'fotografia_subida'
          AND fotografia_public_id = v_public_id
          AND fotografia_url = v_url_fotografia
    ) THEN
        RAISE EXCEPTION
            'F05: referencia no persistida';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_solicitud
    ) THEN
        RAISE EXCEPTION
            'F05: fotografia registrada antes del guardado';
    END IF;

    RAISE NOTICE 'F05-12 OK: fotografia confirmada';

    -- =====================================================
    -- F05-13. IMPEDIR SUSTITUCION DE REFERENCIA
    -- =====================================================

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            v_public_id,
            replace(
                v_url_fotografia,
                '/v1234567890/',
                '/v9999999999/'
            )
        );

        RAISE EXCEPTION
            'F05: se permitio sustituir la fotografia';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            NULL;
    END;

    RESET ROLE;

    RAISE NOTICE 'F05-13 OK: referencia protegida';

    -- =====================================================
    -- F05-14. GUARDADO TRANSACCIONAL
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
            'F05: guardado incorrecto: %',
            v_resultado;
    END IF;

    RAISE NOTICE 'F05-14 OK: correccion completada';

    -- =====================================================
    -- F05-15. COMPROBAR FOTOGRAFIA REGISTRADA
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_solicitud
          AND id_animal = v_animal
          AND id_avistamiento IS NULL
          AND subida_por = v_personal
          AND public_id_cloudinary = v_public_id
          AND url_fotografia = v_url_fotografia
    ) THEN
        RAISE EXCEPTION
            'F05: fotografia nueva incorrecta';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_foto_original
          AND id_animal = v_animal
    ) THEN
        RAISE EXCEPTION
            'F05: se perdio la fotografia anterior';
    END IF;

    RAISE NOTICE 'F05-15 OK: ambas fotografias conservadas';

    -- =====================================================
    -- F05-16. COMPROBAR VERSION Y DATOS
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND version_ficha = v_version + 1
          AND ciclo_revision = v_ciclo
          AND revision_asignada_a = v_personal
          AND revision_administrativa = 'en_revision'
    ) THEN
        RAISE EXCEPTION
            'F05: version o estado incorrectos';
    END IF;

    SELECT jsonb_build_object(
        'nombre', nombre,
        'especie', especie,
        'raza', raza,
        'sexo', sexo,
        'caracteristicas_fisicas', caracteristicas_fisicas,
        'observaciones', observaciones
    )
    INTO STRICT v_datos_finales
    FROM public.animales
    WHERE id_animal = v_animal;

    IF v_datos_finales IS DISTINCT FROM v_datos_originales
    THEN
        RAISE EXCEPTION
            'F05: se modificaron datos no autorizados';
    END IF;

    RAISE NOTICE 'F05-16 OK: version y datos correctos';

    -- =====================================================
    -- F05-17. COMPROBAR HISTORIAL FOTOGRAFICO
    -- =====================================================

    SELECT count(*)
    INTO v_total
    FROM public.historial_edicion_animales
    WHERE id_animal = v_animal
      AND realizado_por = v_personal
      AND ciclo_revision = v_ciclo
      AND tipo_edicion = 'fotografia'
      AND version_anterior = v_version
      AND version_nueva = v_version + 1
      AND datos_anteriores ->> 'id_fotografia'
          = v_foto_original::text
      AND datos_nuevos ->> 'id_fotografia'
          = v_solicitud::text;

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'F05: historial fotografico incorrecto';
    END IF;

    RAISE NOTICE 'F05-17 OK: trazabilidad fotografica';

    -- =====================================================
    -- F05-18. COMPROBAR SOLICITUD FINALIZADA
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND estado = 'completada'
          AND token_procesamiento IS NULL
          AND procesamiento_hasta IS NULL
          AND contenido_solicitud = v_contenido
          AND resultado = v_resultado
          AND huella_fotografia = v_huella_fotografia
    ) THEN
        RAISE EXCEPTION
            'F05: solicitud final incorrecta';
    END IF;

    RAISE NOTICE 'F05-18 OK: resultado persistido';

    -- =====================================================
    -- F05-19. COMPROBAR REINTENTOS IDEMPOTENTES
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_reintento :=
        public.confirmar_correccion_animal_persistida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella
        );

    IF v_reintento IS DISTINCT FROM v_resultado THEN
        RAISE EXCEPTION
            'F05: reintento de guardado incorrecto';
    END IF;

    v_reintento :=
        public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            v_public_id,
            v_url_fotografia
        );

    RESET ROLE;

    IF v_reintento IS DISTINCT FROM v_resultado THEN
        RAISE EXCEPTION
            'F05: reintento fotografico incorrecto';
    END IF;

    SELECT count(*)
    INTO v_total
    FROM public.fotografias
    WHERE id_animal = v_animal
      AND id_avistamiento IS NULL;

    IF v_total <> 2 THEN
        RAISE EXCEPTION
            'F05: fotografias duplicadas o perdidas';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND version_ficha = v_version + 1
    ) THEN
        RAISE EXCEPTION
            'F05: el reintento modifico la version';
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
            'F05: historial fotografico duplicado';
    END IF;

    RAISE NOTICE 'F05-19 OK: reintentos sin duplicacion';

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'F05: TODAS LAS PRUEBAS SUPERADAS';

END;
$$;

ROLLBACK;
