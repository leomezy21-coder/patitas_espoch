-- PATITAS ESPOCH - F07: continuidad de correccion combinada.
-- SOLO en una base local. Datos ficticios con ROLLBACK.
-- Requiere los SQL 99 al 114d instalados en una base local.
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
    v_fallo_controlado boolean := false;
    v_ficha_previa jsonb;
    v_solicitud_previa jsonb;
    v_historial_previo bigint;

    v_continuidad jsonb;
    v_consulta jsonb;
    v_id_recomendacion uuid;

BEGIN

    -- Validaciones de la prueba.

    -- =====================================================
    -- F06-01. PROTEGER EL ENTORNO
    -- =====================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F06: base de datos incorrecta';
    END IF;

   IF EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id IN (v_admin, v_personal, v_general)
       OR email IN (
           'f06.admin@espoch.edu.ec',
           'f06.personal@espoch.edu.ec',
           'f06.general@espoch.edu.ec'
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
        'F06: conflicto con los identificadores de prueba';
END IF;

    RAISE NOTICE 'F06-01 OK: entorno protegido';

    -- =====================================================
    -- F06-02. CREAR USUARIOS FICTICIOS
    -- =====================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f06.admin@espoch.edu.ec'),
        (v_personal, 'f06.personal@espoch.edu.ec'),
        (v_general, 'f06.general@espoch.edu.ec');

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

    RAISE NOTICE 'F06-02 OK: usuarios preparados';

    -- =====================================================
    -- F06-03. REGISTRAR ANIMAL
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
        'Animal F06',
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

    RAISE NOTICE 'F06-03 OK: animal registrado';

    -- =====================================================
    -- F06-04. ASIGNAR REVISION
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

    RAISE NOTICE 'F06-04 OK: revision asignada';

       -- =====================================================
    -- F06-05. CONSERVAR DATOS Y FOTOGRAFIA ORIGINAL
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

    RAISE NOTICE 'F06-05 OK: evidencia original conservada';

    -- =====================================================
    -- F06-06. VERIFICACION CON OBSERVACIONES FOTOGRAFICAS
    -- =====================================================

    SET LOCAL ROLE authenticated;

    v_verificacion :=
        public.registrar_verificacion_fisica_animal(
            v_animal,
            v_version,
            'con_observaciones', true, false, false,
            'Se requiere corregir los datos y la fotografia'
        );

    RESET ROLE;

    IF v_verificacion IS NULL THEN
        RAISE EXCEPTION
            'F06: no se registro la verificacion';
    END IF;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F06-06 OK: verificacion registrada';



    -- COR-114C-25. Comprobar observaciones iniciales.

    v_continuidad :=
        privado.evaluar_continuidad_verificacion_animal(v_animal);

    IF (v_continuidad ->> 'vigente')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'datos_pendientes')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'fotografia_pendiente')::boolean
            IS DISTINCT FROM TRUE
    THEN
        RAISE EXCEPTION
            'COR-114C-25 FALLIDA: %', v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-25 OK: observaciones iniciales';

    -- COR-114C-26. Preparar correccion fotografica.

    v_public_id :=
        'patitas_espoch/animales/'
        || v_animal::text
        || '/'
        || v_solicitud::text;

    v_url_fotografia :=
        'https://res.cloudinary.com/prueba/image/upload/v1234567890/'
        || v_public_id
        || '.jpg';

    v_huella_fotografia := repeat('c', 64);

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
            FALSE,
            TRUE,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            'Primera correccion parcial fotografica',
            v_huella_fotografia
        );

    RESET ROLE;

    IF v_inicio ->> 'estado'
        IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION
            'COR-114C-26 FALLIDA: %', v_inicio;
    END IF;

    SELECT token_procesamiento, huella_solicitud
    INTO STRICT v_token, v_huella
    FROM privado.solicitudes_correccion_animal
    WHERE id_solicitud = v_solicitud;

    RAISE NOTICE 'COR-114C-26 OK: solicitud fotografica iniciada';

    -- COR-114C-27. Guardar fotografia.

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
            'COR-114C-27 FALLIDA: %', v_confirmacion_foto;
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
    THEN
        RAISE EXCEPTION
            'COR-114C-27 FALLIDA: %', v_resultado;
    END IF;

    RAISE NOTICE 'COR-114C-27 OK: fotografia corregida';

    -- COR-114C-28. Comprobar continuidad.

    v_continuidad :=
        privado.evaluar_continuidad_verificacion_animal(v_animal);

    IF (v_continuidad ->> 'vigente')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'id_verificacion')::uuid
            IS DISTINCT FROM v_verificacion
        OR (v_continuidad ->> 'version_actual')::bigint
            IS DISTINCT FROM (v_version + 1)
        OR (v_continuidad ->> 'cantidad_correcciones')::integer
            IS DISTINCT FROM 1
    THEN
        RAISE EXCEPTION
            'COR-114C-28 FALLIDA: %', v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-28 OK: continuidad conservada';

    -- COR-114C-29. Comprobar datos pendientes.

    IF (v_continuidad ->> 'datos_corregidos')::boolean
            IS DISTINCT FROM FALSE
        OR (v_continuidad ->> 'datos_pendientes')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'fotografia_corregida')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'fotografia_pendiente')::boolean
            IS DISTINCT FROM FALSE
    THEN
        RAISE EXCEPTION
            'COR-114C-29 FALLIDA: %', v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-29 OK: datos pendientes';

    -- COR-114D-35. Bloquear recomendacion prematura.

    IF privado.puede_recomendar_favorablemente_animal(
        v_animal, v_verificacion, TRUE
    ) IS DISTINCT FROM FALSE
    THEN
        RAISE EXCEPTION
            'COR-114D-35 FALLIDA: recomendacion prematura';
    END IF;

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

    BEGIN

        PERFORM public.emitir_recomendacion_revision_animal(
            v_animal,
            v_version + 1,
            'favorable',
            'Intento de recomendacion prematura',
            NULL,
            TRUE
        );

        RAISE EXCEPTION
            'COR-114D-35 FALLIDA: recomendacion permitida';

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            IF SQLERRM IS DISTINCT FROM
                'La verificacion fisica debe ser favorable.'
            THEN
                RAISE;
            END IF;
    END;

    RESET ROLE;

    RAISE NOTICE 'COR-114D-35 OK: recomendacion prematura bloqueada';

    -- COR-114C-30. Impedir repetir correccion fotografica.

    BEGIN

        PERFORM privado.exigir_correccion_ficha_animal(
            v_personal,
            v_animal,
            v_version + 1,
            FALSE,
            TRUE,
            v_verificacion
        );

        RAISE EXCEPTION
            'COR-114C-30 FALLIDA: correccion duplicada';

    EXCEPTION
        WHEN SQLSTATE 'PT409' THEN
            IF SQLERRM IS DISTINCT FROM
                'No existen observaciones de fotografia pendientes de correccion.'
            THEN
                RAISE;
            END IF;
    END;

    RAISE NOTICE 'COR-114C-30 OK: fotografia resuelta protegida';

    -- COR-114C-31. Iniciar segunda correccion.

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
            v_version + 1,
            TRUE,
            FALSE,
            'Animal F08B corregido',
            'Perro',
            '',
            'Macho',
            'Caracteristicas F08B corregidas',
            'Observaciones F08B corregidas',
            'Segunda correccion parcial de datos',
            NULL
        );

    RESET ROLE;

    IF v_inicio ->> 'estado'
        IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION
            'COR-114C-31 FALLIDA: %', v_inicio;
    END IF;

    SELECT token_procesamiento, huella_solicitud
    INTO STRICT v_token, v_huella
    FROM privado.solicitudes_correccion_animal
    WHERE id_solicitud = v_solicitud;

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND id_verificacion = v_verificacion
          AND version_esperada = v_version + 1
          AND corregir_datos IS TRUE
          AND corregir_fotografia IS FALSE
    ) THEN
        RAISE EXCEPTION
            'COR-114C-31 FALLIDA: vinculacion incorrecta';
    END IF;

    RAISE NOTICE 'COR-114C-31 OK: segunda solicitud vinculada';

    -- COR-114C-32. Guardar datos.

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
            'COR-114C-32 FALLIDA: %', v_resultado;
    END IF;

    RAISE NOTICE 'COR-114C-32 OK: datos corregidos';

    -- COR-114C-33. Validar cadena completa.

    v_continuidad :=
        privado.evaluar_continuidad_verificacion_animal(v_animal);

    IF (v_continuidad ->> 'vigente')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'id_verificacion')::uuid
            IS DISTINCT FROM v_verificacion
        OR (v_continuidad ->> 'version_verificacion')::bigint
            IS DISTINCT FROM v_version
        OR (v_continuidad ->> 'version_actual')::bigint
            IS DISTINCT FROM (v_version + 2)
        OR (v_continuidad ->> 'cantidad_correcciones')::integer
            IS DISTINCT FROM 2
        OR (v_continuidad ->> 'datos_corregidos')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'fotografia_corregida')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'datos_pendientes')::boolean
            IS DISTINCT FROM FALSE
        OR (v_continuidad ->> 'fotografia_pendiente')::boolean
            IS DISTINCT FROM FALSE
        OR (v_continuidad ->> 'requiere_confirmacion_observaciones')::boolean
            IS DISTINCT FROM TRUE
    THEN
        RAISE EXCEPTION
            'COR-114C-33 FALLIDA: %', v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-33 OK: cadena inversa completa';

    -- COR-114C-34. Conservar ficha y fotografias.

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND nombre = 'Animal F08B corregido'
          AND caracteristicas_fisicas =
              'Caracteristicas F08B corregidas'
          AND observaciones = 'Observaciones F08B corregidas'
          AND version_ficha = v_version + 2
          AND ciclo_revision = v_ciclo
          AND revision_asignada_a = v_personal
          AND revision_administrativa = 'en_revision'
    ) THEN
        RAISE EXCEPTION
            'COR-114C-34 FALLIDA: ficha incorrecta';
    END IF;

    SELECT count(*)
    INTO v_total
    FROM public.fotografias
    WHERE id_animal = v_animal
      AND id_avistamiento IS NULL;

    IF v_total <> 2
        OR NOT EXISTS (
            SELECT 1
            FROM public.fotografias
            WHERE id_fotografia = v_foto_original
              AND id_animal = v_animal
        )
        OR NOT EXISTS (
            SELECT 1
            FROM public.fotografias
            WHERE id_animal = v_animal
              AND public_id_cloudinary = v_public_id
              AND url_fotografia = v_url_fotografia
        )
    THEN
        RAISE EXCEPTION
            'COR-114C-34 FALLIDA: fotografias incorrectas';
    END IF;

    RAISE NOTICE 'COR-114C-34 OK: ficha y evidencias conservadas';

    -- COR-114C-35. Validar historial de ambas correcciones.

    IF NOT EXISTS (
        SELECT 1
        FROM public.historial_edicion_animales
        WHERE id_animal = v_animal
          AND realizado_por = v_personal
          AND ciclo_revision = v_ciclo
          AND tipo_edicion = 'fotografia'
          AND version_anterior = v_version
          AND version_nueva = v_version + 1
    ) OR NOT EXISTS (
        SELECT 1
        FROM public.historial_edicion_animales
        WHERE id_animal = v_animal
          AND realizado_por = v_personal
          AND ciclo_revision = v_ciclo
          AND tipo_edicion = 'datos'
          AND version_anterior = v_version + 1
          AND version_nueva = v_version + 2
    ) THEN
        RAISE EXCEPTION
            'COR-114C-35 FALLIDA: historial incompleto';
    END IF;

    RAISE NOTICE 'COR-114C-35 OK: trazabilidad conservada';

    -- COR-114D-36. Exigir confirmacion.

    IF privado.puede_recomendar_favorablemente_animal(
        v_animal, v_verificacion, FALSE
    ) IS DISTINCT FROM FALSE
    OR privado.puede_recomendar_favorablemente_animal(
        v_animal, v_verificacion, TRUE
    ) IS DISTINCT FROM TRUE
    THEN
        RAISE EXCEPTION
            'COR-114D-36 FALLIDA: confirmacion incorrecta';
    END IF;

    RAISE NOTICE 'COR-114D-36 OK: confirmacion obligatoria';

    -- COR-114D-37. Emitir recomendacion.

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

    v_id_recomendacion :=
        public.emitir_recomendacion_revision_animal(
            v_animal,
            v_version + 2,
            'favorable',
            'Correcciones inversas completadas y confirmadas',
            NULL,
            TRUE
        );

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1
        FROM public.recomendaciones_revision_animales
        WHERE id_recomendacion = v_id_recomendacion
          AND id_animal = v_animal
          AND id_verificacion = v_verificacion
          AND realizado_por = v_personal
          AND version_ficha = v_version + 2
          AND observaciones_resueltas_confirmadas IS TRUE
          AND recomendacion = 'favorable'
    ) THEN
        RAISE EXCEPTION
            'COR-114D-37 FALLIDA: recomendacion incorrecta';
    END IF;

    RAISE NOTICE 'COR-114D-37 OK: recomendacion emitida';

    -- COR-114D-38. Comprobar estado final.

    SELECT count(*)
    INTO v_total
    FROM public.verificaciones_fisicas_animales
    WHERE id_animal = v_animal;

    IF v_total <> 1 OR NOT EXISTS (
        SELECT 1
        FROM public.verificaciones_fisicas_animales
        WHERE id_verificacion = v_verificacion
          AND resultado = 'con_observaciones'
          AND coincide_caracteristicas IS FALSE
          AND coincide_fotografia IS FALSE
          AND version_ficha = v_version
          AND realizado_por = v_personal
    ) THEN
        RAISE EXCEPTION
            'COR-114D-38 FALLIDA: visita original alterada';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND revision_administrativa = 'pendiente_decision'
          AND version_ficha = v_version + 2
          AND revision_asignada_a = v_personal
          AND ciclo_revision = v_ciclo
    ) THEN
        RAISE EXCEPTION
            'COR-114D-38 FALLIDA: estado final incorrecto';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'COR-114D-38 OK: visita original y estado final';

    RAISE NOTICE 'F08-B: TODAS LAS PRUEBAS SUPERADAS';


END;
$$;

ROLLBACK;