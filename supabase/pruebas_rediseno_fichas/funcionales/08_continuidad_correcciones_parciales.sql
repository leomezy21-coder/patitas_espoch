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



    -- COR-114C-16. Estado inicial de las observaciones.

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
            'COR-114C-16 FALLIDA: %', v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-16 OK: observaciones iniciales';

    -- COR-114C-17. Corregir solamente los datos.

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
            'Animal F08 corregido',
            'Perro',
            '',
            'Macho',
            'Caracteristicas F08 corregidas',
            'Observaciones F08 corregidas',
            'Primera correccion parcial de datos',
            NULL
        );

    RESET ROLE;

    IF v_inicio ->> 'estado'
        IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION
            'COR-114C-17 FALLIDA: %', v_inicio;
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
    THEN
        RAISE EXCEPTION
            'COR-114C-17 FALLIDA: %', v_resultado;
    END IF;

    RAISE NOTICE 'COR-114C-17 OK: datos corregidos';

    -- COR-114C-18. Mantener la verificacion original.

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
            'COR-114C-18 FALLIDA: %', v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-18 OK: continuidad conservada';

    -- COR-114C-19. Detectar la fotografia pendiente.

    IF (v_continuidad ->> 'datos_corregidos')::boolean
            IS DISTINCT FROM TRUE
        OR (v_continuidad ->> 'datos_pendientes')::boolean
            IS DISTINCT FROM FALSE
        OR (v_continuidad ->> 'fotografia_corregida')::boolean
            IS DISTINCT FROM FALSE
        OR (v_continuidad ->> 'fotografia_pendiente')::boolean
            IS DISTINCT FROM TRUE
    THEN
        RAISE EXCEPTION
            'COR-114C-19 FALLIDA: %', v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-19 OK: fotografia pendiente';

    -- COR-114D-31. Impedir recomendacion favorable prematura.

    IF privado.puede_recomendar_favorablemente_animal(
        v_animal,
        v_verificacion,
        TRUE
    ) IS DISTINCT FROM FALSE
    THEN
        RAISE EXCEPTION
            'COR-114D-31 FALLIDA: recomendacion prematura';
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
            'COR-114D-31 FALLIDA: recomendacion permitida';

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            IF SQLERRM IS DISTINCT FROM
                'La verificacion fisica debe ser favorable.'
            THEN
                RAISE;
            END IF;
    END;

    RESET ROLE;

    RAISE NOTICE 'COR-114D-31 OK: recomendacion prematura bloqueada';

    -- COR-114C-20. Impedir repetir una categoria resuelta.

    BEGIN

        PERFORM privado.exigir_correccion_ficha_animal(
            v_personal,
            v_animal,
            v_version + 1,
            TRUE,
            FALSE,
            v_verificacion
        );

        RAISE EXCEPTION
            'COR-114C-20 FALLIDA: correccion duplicada permitida';

    EXCEPTION
        WHEN SQLSTATE 'PT409' THEN
            IF SQLERRM IS DISTINCT FROM
                'No existen observaciones de datos pendientes de correccion.'
            THEN
                RAISE;
            END IF;
    END;

    RAISE NOTICE 'COR-114C-20 OK: categoria resuelta protegida';

    -- COR-114C-21. Iniciar la correccion fotografica pendiente.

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

    v_huella_fotografia := repeat('b', 64);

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
            FALSE,
            TRUE,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            NULL,
            'Segunda correccion parcial de fotografia',
            v_huella_fotografia
        );

    RESET ROLE;

    IF v_inicio ->> 'estado'
        IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION
            'COR-114C-21 FALLIDA: %', v_inicio;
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
          AND corregir_datos IS FALSE
          AND corregir_fotografia IS TRUE
    ) THEN
        RAISE EXCEPTION
            'COR-114C-21 FALLIDA: vinculacion incorrecta';
    END IF;

    RAISE NOTICE 'COR-114C-21 OK: segunda solicitud vinculada';

    -- COR-114C-22. Confirmar y guardar la fotografia.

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
            'COR-114C-22 FALLIDA: %', v_confirmacion_foto;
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
            'COR-114C-22 FALLIDA: %', v_resultado;
    END IF;

    RAISE NOTICE 'COR-114C-22 OK: fotografia corregida';

    -- COR-114C-23. Comprobar la cadena completa.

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
            'COR-114C-23 FALLIDA: %', v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-23 OK: cadena completa de correcciones';

    -- COR-114C-24. Conservar datos, fotografia y responsable.

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND nombre = 'Animal F08 corregido'
          AND caracteristicas_fisicas =
              'Caracteristicas F08 corregidas'
          AND observaciones = 'Observaciones F08 corregidas'
          AND version_ficha = v_version + 2
          AND ciclo_revision = v_ciclo
          AND revision_asignada_a = v_personal
          AND revision_administrativa = 'en_revision'
    ) THEN
        RAISE EXCEPTION
            'COR-114C-24 FALLIDA: ficha incorrecta';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_foto_original
          AND id_animal = v_animal
    ) OR NOT EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_solicitud
          AND id_animal = v_animal
          AND public_id_cloudinary = v_public_id
          AND url_fotografia = v_url_fotografia
    ) THEN
        RAISE EXCEPTION
            'COR-114C-24 FALLIDA: evidencia fotografica';
    END IF;

    RAISE NOTICE 'COR-114C-24 OK: ficha y evidencias conservadas';

    -- COR-114D-32. Exigir confirmacion de observaciones.

    IF privado.puede_recomendar_favorablemente_animal(
        v_animal, v_verificacion, FALSE
    ) IS DISTINCT FROM FALSE
    OR privado.puede_recomendar_favorablemente_animal(
        v_animal, v_verificacion, TRUE
    ) IS DISTINCT FROM TRUE
    THEN
        RAISE EXCEPTION
            'COR-114D-32 FALLIDA: confirmacion incorrecta';
    END IF;

    RAISE NOTICE 'COR-114D-32 OK: confirmacion obligatoria';

    -- COR-114D-33. Emitir recomendacion sin repetir visita.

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
            'Ambas correcciones parciales completadas y confirmadas',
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
            'COR-114D-33 FALLIDA: recomendacion incorrecta';
    END IF;

    RAISE NOTICE 'COR-114D-33 OK: recomendacion emitida';

    -- COR-114D-34. Conservar la visita presencial original.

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
            'COR-114D-34 FALLIDA: verificacion original alterada';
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
            'COR-114D-34 FALLIDA: estado final incorrecto';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'COR-114D-34 OK: visita original y estado final';

    RAISE NOTICE 'F08-A: TODAS LAS PRUEBAS SUPERADAS';


END;
$$;

ROLLBACK;