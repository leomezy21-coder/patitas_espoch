-- PATITAS ESPOCH - F03R: reapertura formal de verificacion.
-- SOLO en una base de pruebas local vacia con SQL 99 instalado.
-- Datos ficticios; no usa Cloudinary ni aplica cambios persistentes.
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

    v_verificacion uuid;
    v_verificacion_nueva uuid;
    v_ciclo integer;
    v_respuesta jsonb;
    v_antes jsonb;
    v_version bigint;
    v_estado text;
    v_total integer;

BEGIN

    -- ========================================================
    -- 01. PROTECCION DEL ENTORNO
    -- ========================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F03R: base de datos incorrecta';
    END IF;

    IF EXISTS (SELECT 1 FROM auth.users)
       OR EXISTS (SELECT 1 FROM public.animales)
       OR EXISTS (SELECT 1 FROM public.incidencias)
       OR EXISTS (SELECT 1 FROM public.notificaciones)
    THEN
        RAISE EXCEPTION 'F03R: se requiere una base local vacia';
    END IF;

    RAISE NOTICE 'F03R-01 OK: entorno preparado';

    -- ========================================================
    -- 02. USUARIOS FICTICIOS
    -- ========================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f03r.admin@espoch.edu.ec'),
        (v_personal, 'f03r.personal@espoch.edu.ec'),
        (v_general, 'f03r.general@espoch.edu.ec'),
        (v_visitante, 'f03r.visitante@espoch.edu.ec');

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

    RAISE NOTICE 'F03R-02 OK: usuarios y roles creados';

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
        'Animal F03R',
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
        RAISE EXCEPTION 'F03R: estado inicial incorrecto';
    END IF;

    RAISE NOTICE 'F03R-03 OK: ficha registrada como pendiente';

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
            'F03R: un usuario ajeno puede ver una ficha pendiente';
    END IF;

    RAISE NOTICE 'F03R-04 OK: ficha pendiente protegida';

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
        RAISE EXCEPTION 'F03R: asignacion incorrecta';
    END IF;

    RAISE NOTICE 'F03R-05 OK: revision asignada';

    SELECT version_ficha, ciclo_revision, jsonb_build_object(
        'nombre', nombre, 'especie', especie, 'raza', raza, 'sexo', sexo,
        'caracteristicas_fisicas', caracteristicas_fisicas, 'observaciones', observaciones)
    INTO STRICT v_version, v_ciclo, v_antes
    FROM public.animales WHERE id_animal = v_animal;

    -- Sin verificacion vigente: rechazar.
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM public.reabrir_verificacion_fisica_animal(
            v_animal, v_version, gen_random_uuid(), 'Prueba sin evidencia');
        RAISE EXCEPTION 'F03R: se acepto reapertura sin verificacion';
    EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
    END;

    v_verificacion := public.registrar_verificacion_fisica_animal(
        v_animal, v_version, 'verificada', true, true, true,
        'Verificacion ficticia satisfactoria');

    -- Motivo vacio o ID incorrecto: rechazar sin modificar nada.
    BEGIN
        PERFORM public.reabrir_verificacion_fisica_animal(
            v_animal, v_version, v_verificacion, '   ');
        RAISE EXCEPTION 'F03R: se acepto motivo vacio';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;
    BEGIN
        PERFORM public.reabrir_verificacion_fisica_animal(
            v_animal, v_version, gen_random_uuid(), 'Evidencia antigua');
        RAISE EXCEPTION 'F03R: se acepto ID incorrecto';
    EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
    END;
    RESET ROLE;

    -- El administrador ajeno a la revision no puede reabrirla.
    PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object(
        'sub', v_admin, 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM public.reabrir_verificacion_fisica_animal(
            v_animal, v_version, v_verificacion, 'No soy el responsable');
        RAISE EXCEPTION 'F03R: administrador ajeno pudo reabrir';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;
    RESET ROLE;

    -- Tampoco el usuario general que registro la ficha.
    PERFORM set_config('request.jwt.claim.sub', v_general::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object(
        'sub', v_general, 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;
    BEGIN
        PERFORM public.reabrir_verificacion_fisica_animal(
            v_animal, v_version, v_verificacion, 'Sin rol de revision');
        RAISE EXCEPTION 'F03R: usuario general pudo reabrir';
    EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
    END;
    RESET ROLE;

    IF EXISTS (SELECT 1 FROM public.historial_revision_animales
        WHERE id_animal = v_animal AND accion = 'reapertura_verificacion')
        OR NOT EXISTS (SELECT 1 FROM public.animales
        WHERE id_animal = v_animal AND version_ficha = v_version) THEN
        RAISE EXCEPTION 'F03R: un rechazo modifico la ficha';
    END IF;
    RAISE NOTICE 'F03R-06 OK: permisos y entradas invalidas';

    PERFORM set_config('request.jwt.claim.sub', v_personal::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object(
        'sub', v_personal, 'role', 'authenticated')::text, true);
    SET LOCAL ROLE authenticated;
    v_respuesta := public.reabrir_verificacion_fisica_animal(
        v_animal, v_version, v_verificacion, 'La evidencia requiere otra comprobacion');
    IF (v_respuesta->>'version_actual')::bigint IS DISTINCT FROM v_version + 1
        OR v_respuesta->>'id_verificacion_invalidada' IS DISTINCT FROM v_verificacion::text
        OR v_respuesta->'vigente' IS DISTINCT FROM 'false'::jsonb THEN
        RAISE EXCEPTION 'F03R: respuesta de reapertura incorrecta';
    END IF;
    v_respuesta := public.obtener_verificacion_fisica_animal(v_animal);
    IF v_respuesta->'vigente' IS DISTINCT FROM 'false'::jsonb
        OR v_respuesta->>'id_verificacion' IS DISTINCT FROM v_verificacion::text THEN
        RAISE EXCEPTION 'F03R: evidencia anterior no invalidada o perdida';
    END IF;
    RESET ROLE;

    IF NOT EXISTS (SELECT 1 FROM public.animales a WHERE id_animal = v_animal
        AND version_ficha = v_version + 1 AND ciclo_revision = v_ciclo
        AND revision_asignada_a = v_personal AND revision_administrativa = 'en_revision'
        AND jsonb_build_object('nombre', a.nombre, 'especie', a.especie,
            'raza', a.raza, 'sexo', a.sexo, 'caracteristicas_fisicas', a.caracteristicas_fisicas,
            'observaciones', a.observaciones) = v_antes) THEN
        RAISE EXCEPTION 'F03R: reapertura modifico datos, ciclo o responsable';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.verificaciones_fisicas_animales
        WHERE id_verificacion = v_verificacion AND resultado = 'verificada'
        AND version_ficha = v_version) THEN
        RAISE EXCEPTION 'F03R: se altero el historial de verificacion';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.historial_revision_animales
        WHERE id_animal = v_animal AND accion = 'reapertura_verificacion'
        AND realizado_por = v_personal AND motivo = 'La evidencia requiere otra comprobacion'
        AND detalles->>'id_verificacion_invalidada' = v_verificacion::text
        AND (detalles->>'version_nueva')::bigint = v_version + 1) THEN
        RAISE EXCEPTION 'F03R: falta trazabilidad de reapertura';
    END IF;
    RAISE NOTICE 'F03R-07 OK: invalidacion inmediata e historial';

    SET LOCAL ROLE authenticated;
    -- No se puede reabrir dos veces la misma evidencia ni recomendar sin verificar.
    BEGIN
        PERFORM public.reabrir_verificacion_fisica_animal(
            v_animal, v_version, v_verificacion, 'Reintento de solicitud antigua');
        RAISE EXCEPTION 'F03R: se acepto version antigua';
    EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
    END;
    BEGIN
        PERFORM public.reabrir_verificacion_fisica_animal(
            v_animal, v_version + 1, v_verificacion, 'Reapertura duplicada');
        RAISE EXCEPTION 'F03R: se reabrio una verificacion invalidada';
    EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
    END;
    BEGIN
        PERFORM public.emitir_recomendacion_revision_animal(
            v_animal, v_version + 1, 'favorable', 'Sin comprobar', NULL);
        RAISE EXCEPTION 'F03R: se permitio recomendar sin nueva verificacion';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;
    BEGIN
        PERFORM public.registrar_verificacion_fisica_animal(
            v_animal, v_version, 'verificada', true, true, true, 'Formulario antiguo');
        RAISE EXCEPTION 'F03R: se acepto un formulario antiguo';
    EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL;
    END;
    RESET ROLE;
    IF (SELECT count(*) FROM public.historial_revision_animales
        WHERE id_animal = v_animal AND accion = 'reapertura_verificacion') <> 1 THEN
        RAISE EXCEPTION 'F03R: evento de reapertura duplicado';
    END IF;
    RAISE NOTICE 'F03R-08 OK: reintentos y formularios obsoletos bloqueados';

    SET LOCAL ROLE authenticated;
    v_verificacion_nueva := public.registrar_verificacion_fisica_animal(
        v_animal, v_version + 1, 'verificada', true, true, true, 'Nueva evidencia');
    v_respuesta := public.obtener_verificacion_fisica_animal(v_animal);
    IF v_respuesta->'vigente' IS DISTINCT FROM 'true'::jsonb
        OR v_respuesta->>'id_verificacion' IS DISTINCT FROM v_verificacion_nueva::text THEN
        RAISE EXCEPTION 'F03R: la nueva verificacion no quedo vigente';
    END IF;
    PERFORM public.emitir_recomendacion_revision_animal(
        v_animal, v_version + 1, 'favorable', 'Nueva evidencia confirmada', NULL);
    -- Una vez enviada la recomendacion se requiere decision administrativa.
    BEGIN
        PERFORM public.reabrir_verificacion_fisica_animal(
            v_animal, v_version + 1, v_verificacion_nueva, 'Ya enviada');
        RAISE EXCEPTION 'F03R: se reabrio una ficha pendiente de decision';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;
    RESET ROLE;
    IF NOT EXISTS (SELECT 1 FROM public.recomendaciones_revision_animales
        WHERE id_animal = v_animal AND id_verificacion = v_verificacion_nueva
        AND version_ficha = v_version + 1) THEN
        RAISE EXCEPTION 'F03R: la recomendacion no referencia la evidencia nueva';
    END IF;
    RAISE NOTICE 'F03R-09 OK: nueva verificacion y recomendacion';

    IF has_function_privilege('anon',
        'public.reabrir_verificacion_fisica_animal(uuid,bigint,uuid,text)', 'EXECUTE')
        OR has_function_privilege('service_role',
        'public.reabrir_verificacion_fisica_animal(uuid,bigint,uuid,text)', 'EXECUTE')
        OR NOT has_function_privilege('authenticated',
        'public.reabrir_verificacion_fisica_animal(uuid,bigint,uuid,text)', 'EXECUTE') THEN
        RAISE EXCEPTION 'F03R: permisos de ejecucion incorrectos';
    END IF;
    RAISE NOTICE 'F03R-10 OK: permisos RPC; pruebas completadas';
END;
$$;
ROLLBACK;
