-- PATITAS ESPOCH - F09: autorizacion de correcciones.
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
    v_caso record;
    v_funcion record;
    v_rol text;
    v_permitido boolean;
    v_solicitud_original jsonb;
    v_ficha_original jsonb;
    v_respuesta jsonb;
    v_id_alternativo uuid := gen_random_uuid();

BEGIN

    -- Validaciones de la prueba.

    -- =====================================================
    -- F09-01. PROTEGER EL ENTORNO
    -- =====================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F09: base de datos incorrecta';
    END IF;

   IF EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id IN (v_admin, v_personal, v_general)
       OR email IN (
           'f09.admin@espoch.edu.ec',
           'f09.personal@espoch.edu.ec',
           'f09.general@espoch.edu.ec'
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
        'F09: conflicto con los identificadores de prueba';
END IF;

    RAISE NOTICE 'F09-01 OK: entorno protegido';

    -- =====================================================
    -- F09-02. CREAR USUARIOS FICTICIOS
    -- =====================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f09.admin@espoch.edu.ec'),
        (v_personal, 'f09.personal@espoch.edu.ec'),
        (v_general, 'f09.general@espoch.edu.ec');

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

    RAISE NOTICE 'F09-02 OK: usuarios preparados';

    -- =====================================================
    -- F09-03. REGISTRAR ANIMAL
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
        'Animal F09',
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

    RAISE NOTICE 'F09-03 OK: animal registrado';

    -- =====================================================
    -- F09-04. ASIGNAR REVISION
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

    RAISE NOTICE 'F09-04 OK: revision asignada';

       -- =====================================================
    -- F09-05. CONSERVAR DATOS Y FOTOGRAFIA ORIGINAL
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

    RAISE NOTICE 'F09-05 OK: evidencia original conservada';

    -- =====================================================
    -- F09-06. VERIFICACION CON OBSERVACIONES FOTOGRAFICAS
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
            'F09: no se registro la verificacion';
    END IF;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F09-06 OK: verificacion registrada';

    -- =====================================================
    -- F09-07. PREPARAR REFERENCIA FOTOGRAFICA FICTICIA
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

    RAISE NOTICE 'F09-07 OK: referencia preparada';

    -- =====================================================
    -- F09-08. INICIAR CORRECCION FOTOGRAFICA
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
            'F09: inicio incorrecto: %',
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
            'F09: solicitud incompleta';
    END IF;

    RAISE NOTICE 'F09-08 OK: solicitud iniciada';

    -- =====================================================
    -- F09-09. COMPROBAR CONTENIDO Y HUELLA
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
            'F09: contenido fotografico incorrecto';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE 'F09-09 OK: contenido persistido';

    -- CONSERVAR EL ESTADO ORIGINAL.

    SELECT to_jsonb(s)
    INTO STRICT v_solicitud_original
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = v_solicitud;

    SELECT to_jsonb(a)
    INTO STRICT v_ficha_original
    FROM public.animales a
    WHERE a.id_animal = v_animal;

    -- F09-10. ROL GENERAL NO AUTORIZADO.

    v_rechazado := false;

    BEGIN

        PERFORM privado.exigir_rol_animal(
            v_general,
            ARRAY[2, 3]::smallint[]
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: usuario general autorizado indebidamente';
    END IF;

    RAISE NOTICE 'F09-10 OK: rol general rechazado';

    -- F09-11. USUARIO INEXISTENTE.

    v_rechazado := false;

    BEGIN

        PERFORM privado.exigir_rol_animal(
            gen_random_uuid(),
            ARRAY[2, 3]::smallint[]
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: usuario inexistente autorizado';
    END IF;

    RAISE NOTICE 'F09-11 OK: usuario inexistente rechazado';

    -- F09-12. USUARIO NULO.

    v_rechazado := false;

    BEGIN

        PERFORM privado.exigir_rol_animal(
            NULL::uuid,
            ARRAY[2, 3]::smallint[]
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F09: usuario nulo autorizado';
    END IF;

    RAISE NOTICE 'F09-12 OK: usuario nulo rechazado';

    -- F09-13. PERSONAL AUTORIZADO.

    IF privado.exigir_rol_animal(
        v_personal,
        ARRAY[2, 3]::smallint[]
    ) IS DISTINCT FROM 2::smallint THEN

        RAISE EXCEPTION
            'F09: rol del personal incorrecto';

    END IF;

    RAISE NOTICE 'F09-13 OK: personal autorizado';

    -- F09-14. ADMINISTRADOR AUTORIZADO POR ROL.

    IF privado.exigir_rol_animal(
        v_admin,
        ARRAY[2, 3]::smallint[]
    ) IS DISTINCT FROM 3::smallint THEN

        RAISE EXCEPTION
            'F09: rol administrativo incorrecto';

    END IF;

    RAISE NOTICE 'F09-14 OK: rol administrativo reconocido';

    -- F09-15. PERFIL INACTIVO.

    v_rechazado := false;

    BEGIN

        UPDATE public.perfiles_usuario
        SET activo = false
        WHERE id_usuario = v_personal;

        BEGIN

            PERFORM privado.exigir_rol_animal(
                v_personal,
                ARRAY[2, 3]::smallint[]
            );

        EXCEPTION
            WHEN SQLSTATE '42501' THEN
                v_rechazado := true;
        END;

        RAISE EXCEPTION
            'F09_RESTAURAR_PERFIL'
            USING ERRCODE = 'P0901';

    EXCEPTION
        WHEN SQLSTATE 'P0901' THEN
            NULL;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION 'F09: perfil inactivo autorizado';
    END IF;

    RAISE NOTICE 'F09-15 OK: perfil inactivo rechazado';

    -- F09-16. ADMINISTRADOR NO RESPONSABLE.

    v_rechazado := false;

    BEGIN

        PERFORM privado.exigir_correccion_ficha_animal(
            v_admin,
            v_animal,
            v_version,
            false,
            true,
            v_verificacion
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: administrador no responsable autorizado';
    END IF;

    RAISE NOTICE 'F09-16 OK: responsable obligatorio';

    -- F09-17. VERSION DESACTUALIZADA.

    v_rechazado := false;

    BEGIN

        PERFORM privado.exigir_correccion_ficha_animal(
            v_personal,
            v_animal,
            v_version - 1,
            false,
            true,
            v_verificacion
        );

    EXCEPTION
        WHEN SQLSTATE 'PT409' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: version desactualizada aceptada';
    END IF;

    RAISE NOTICE 'F09-17 OK: version desactualizada rechazada';

    -- F09-18. VERIFICACION INCORRECTA.

    v_rechazado := false;

    BEGIN

        PERFORM privado.exigir_correccion_ficha_animal(
            v_personal,
            v_animal,
            v_version,
            false,
            true,
            gen_random_uuid()
        );

    EXCEPTION
        WHEN SQLSTATE 'PT409' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: verificacion diferente aceptada';
    END IF;

    RAISE NOTICE 'F09-18 OK: identidad de verificacion protegida';

    -- F09-19. CORRECCION DE DATOS NO JUSTIFICADA.

    v_rechazado := false;

    BEGIN

        PERFORM privado.exigir_correccion_ficha_animal(
            v_personal,
            v_animal,
            v_version,
            true,
            false,
            v_verificacion
        );

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: correccion de datos no justificada aceptada';
    END IF;

    RAISE NOTICE 'F09-19 OK: modalidad de datos rechazada';

    -- F09-20. CORRECCION COMBINADA NO JUSTIFICADA.

    v_rechazado := false;

    BEGIN

        PERFORM privado.exigir_correccion_ficha_animal(
            v_personal,
            v_animal,
            v_version,
            true,
            true,
            v_verificacion
        );

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: correccion combinada no justificada';
    END IF;

    RAISE NOTICE 'F09-20 OK: modalidad combinada rechazada';

    -- F09-21. SOLICITUD SIN MODALIDAD.

    v_rechazado := false;

    BEGIN

        PERFORM privado.exigir_correccion_ficha_animal(
            v_personal,
            v_animal,
            v_version,
            false,
            false,
            v_verificacion
        );

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            v_rechazado := true;
    END;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: solicitud sin modalidad aceptada';
    END IF;

    RAISE NOTICE 'F09-21 OK: modalidad obligatoria';

    -- F09-22. CORRECCION FOTOGRAFICA AUTORIZADA.

    PERFORM privado.exigir_correccion_ficha_animal(
        v_personal,
        v_animal,
        v_version,
        false,
        true,
        v_verificacion
    );

    RAISE NOTICE 'F09-22 OK: correccion justificada autorizada';

    -- F09-23. PROTEGER PROPIETARIO DE LA SOLICITUD.

    SET LOCAL ROLE service_role;

    v_rechazado := false;

    BEGIN

        PERFORM public.confirmar_correccion_animal_persistida(
            v_admin,
            v_solicitud,
            v_token,
            v_huella
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            v_rechazado := true;
    END;

    RESET ROLE;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: otro usuario pudo confirmar la solicitud';
    END IF;

    RAISE NOTICE 'F09-23 OK: propietario protegido';

    -- F09-24. RPC EXCLUSIVAS DEL SERVIDOR.

    FOR v_funcion IN
        SELECT *
        FROM (
            VALUES
                (
                    'public.iniciar_correccion_animal_con_contenido(uuid,uuid,uuid,bigint,boolean,boolean,text,text,text,text,text,text,text,text)'
                ),
                (
                    'public.confirmar_correccion_animal_persistida(uuid,uuid,uuid,text)'
                ),
                (
                    'public.confirmar_fotografia_correccion_animal(uuid,uuid,uuid,text,text,text)'
                ),
                (
                    'public.finalizar_solicitud_correccion_fallida(uuid,uuid,uuid,text,text,boolean)'
                )
        ) AS funciones(firma)
    LOOP

        FOREACH v_rol IN ARRAY
            ARRAY['anon', 'authenticated', 'service_role']
        LOOP

            v_permitido := has_function_privilege(
                v_rol,
                v_funcion.firma,
                'EXECUTE'
            );

            IF v_permitido IS DISTINCT FROM
                (v_rol = 'service_role')
            THEN

                RAISE EXCEPTION
                    'F09: permiso incorrecto: %, %',
                    v_rol,
                    v_funcion.firma;

            END IF;

        END LOOP;

    END LOOP;

    RAISE NOTICE 'F09-24 OK: RPC exclusivas del servidor';

    -- F09-25. FUNCIONES INTERNAS Y ANTERIORES PROTEGIDAS.

    FOR v_funcion IN
        SELECT *
        FROM (
            VALUES
                (
                    'privado.exigir_rol_animal(uuid,smallint[])'
                ),
                (
                    'privado.exigir_correccion_ficha_animal(uuid,uuid,bigint,boolean,boolean,uuid)'
                ),
                (
                    'privado.editar_datos_ficha_animal_interno(uuid,uuid,bigint,text,text,text,text,text,text,text)'
                ),
                (
                    'privado.actualizar_fotografia_ficha_animal_interno(uuid,uuid,bigint,uuid,text,text,text)'
                ),
                (
                    'public.iniciar_solicitud_correccion_animal(uuid,uuid,uuid,bigint,boolean,boolean,text)'
                ),
                (
                    'public.confirmar_correccion_ficha_animal(uuid,uuid,uuid,text,text,text,text,text,text,text,text)'
                ),
                (
                    'public.actualizar_fotografia_ficha_animal(uuid,uuid,bigint,uuid,text,text,text)'
                )
        ) AS funciones(firma)
    LOOP

        FOREACH v_rol IN ARRAY
            ARRAY['anon', 'authenticated', 'service_role']
        LOOP

            IF has_function_privilege(
                v_rol,
                v_funcion.firma,
                'EXECUTE'
            ) THEN

                RAISE EXCEPTION
                    'F09: funcion protegida accesible: %, %',
                    v_rol,
                    v_funcion.firma;

            END IF;

        END LOOP;

    END LOOP;

    RAISE NOTICE 'F09-25 OK: funciones internas protegidas';

    -- F09-26. IMPEDIR EDICION ANTERIOR DURANTE REVISION.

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

    v_rechazado := false;

    BEGIN

        PERFORM public.editar_datos_ficha_animal(
            v_animal,
            v_version,
            'Animal modificado indebidamente',
            'Perro',
            '',
            'Macho',
            'Caracteristicas modificadas',
            'Observaciones modificadas',
            'Intento de evitar correccion unificada'
        );

    EXCEPTION
        WHEN SQLSTATE '42501' THEN

            IF SQLERRM IS DISTINCT FROM
                'Debe utilizar el procedimiento de correccion unificada.'
            THEN
                RAISE;
            END IF;

            v_rechazado := true;

    END;

    RESET ROLE;

    IF NOT v_rechazado THEN
        RAISE EXCEPTION
            'F09: se permitio evitar la correccion unificada';
    END IF;

    RAISE NOTICE 'F09-26 OK: edicion anterior bloqueada';

    -- F09-27. CONSERVACION DE LA SOLICITUD.

    IF (
        SELECT to_jsonb(s)
        FROM privado.solicitudes_correccion_animal s
        WHERE s.id_solicitud = v_solicitud
    ) IS DISTINCT FROM v_solicitud_original THEN

        RAISE EXCEPTION
            'F09: solicitud modificada por intento rechazado';

    END IF;

    RAISE NOTICE 'F09-27 OK: solicitud original intacta';

    -- F09-28. CONSERVACION DE LA FICHA.

    IF (
        SELECT to_jsonb(a)
        FROM public.animales a
        WHERE a.id_animal = v_animal
    ) IS DISTINCT FROM v_ficha_original THEN

        RAISE EXCEPTION
            'F09: ficha modificada por intento rechazado';

    END IF;

    SELECT count(*)
    INTO v_total
    FROM public.fotografias
    WHERE id_animal = v_animal
      AND id_avistamiento IS NULL;

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'F09: fotografias modificadas indebidamente';
    END IF;

    RAISE NOTICE 'F09-28 OK: ficha y fotografia conservadas';

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'F09: TODAS LAS PRUEBAS SUPERADAS';

END;
$$;

ROLLBACK;
