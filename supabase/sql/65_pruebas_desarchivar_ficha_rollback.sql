-- =====================================================
-- PATITAS ESPOCH
-- 65_pruebas_desarchivar_ficha_rollback.sql
-- Pruebas de seguridad y restauracion de fichas.
-- Requiere el script 64.
-- Ejecutar como postgres.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. PREPARAR LOS DATOS DE PRUEBA
-- =====================================================

DO $$
DECLARE
    v_animal uuid := gen_random_uuid();
    u_general uuid := gen_random_uuid();
    u_personal uuid := gen_random_uuid();
    u_admin uuid := gen_random_uuid();

    v_usuario uuid;
    v_rol integer;
    v_registro bigint;
    v_total bigint;

BEGIN

    -- P08: Preparar cuentas y ficha exclusivamente temporales.
    INSERT INTO auth.users(id,email) VALUES
      (u_general,'p08-general-'||u_general::text||'@espoch.edu.ec'),
      (u_personal,'p08-personal-'||u_personal::text||'@espoch.edu.ec'),
      (u_admin,'p08-admin-'||u_admin::text||'@espoch.edu.ec');

    INSERT INTO public.usuario_roles
      (id_usuario,id_rol,asignado_por,activo)
    VALUES
      (u_personal,2,u_admin,true),
      (u_admin,3,u_admin,true)
    ON CONFLICT (id_usuario,id_rol)
    DO UPDATE SET activo=true;

    UPDATE public.perfiles_usuario
    SET id_rol=1,activo=true WHERE id_usuario=u_general;

    UPDATE public.perfiles_usuario
    SET id_rol=2,activo=true WHERE id_usuario=u_personal;

    UPDATE public.perfiles_usuario
    SET id_rol=3,activo=true WHERE id_usuario=u_admin;

    PERFORM public.registrar_animal_con_foto(
      u_general,v_animal,'Canela P08 Restauracion',
      'Perro','Mestizo','Hembra',
      'Ficha temporal para prueba 65',
      'https://res.cloudinary.com/prueba/image/upload/restauracion.png',
      'patitas_espoch/animales/'||u_general::text||'/'||v_animal::text
    );

    PERFORM set_config('request.jwt.claim.sub',u_admin::text,true);

    PERFORM set_config(
      'request.jwt.claims',
      jsonb_build_object(
        'sub',u_admin,'role','authenticated'
      )::text,true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.archivar_ficha_animal(v_animal);

    RESET ROLE;

    -- Verificar que la ficha de prueba sigue archivada.
    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
        AND activo IS FALSE
    ) THEN
        RAISE EXCEPTION
            'La ficha de prueba no existe o no esta archivada.';
    END IF;

    -- Obtener el registro de archivado mas reciente.
    SELECT id_registro
    INTO v_registro
    FROM public.bitacora_archivo_animales
    WHERE id_animal = v_animal
    ORDER BY id_registro DESC
    LIMIT 1;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'La ficha no tiene registro de archivado.';
    END IF;

    -- Verificar que el archivado sigue pendiente.
    IF EXISTS (
        SELECT 1
        FROM public.bitacora_archivo_animales
        WHERE id_registro = v_registro
        AND fecha_desarchivo IS NOT NULL
    ) THEN
        RAISE EXCEPTION
            'El registro de archivado ya fue restaurado.';
    END IF;

    -- Contar los registros originales de auditoria.
    SELECT COUNT(*)
    INTO v_total
    FROM public.bitacora_archivo_animales
    WHERE id_animal = v_animal;

    -- Guardar los datos iniciales.
    PERFORM set_config(
        'patitas_test.animal',
        v_animal::text,
        true
    );

    PERFORM set_config(
        'patitas_test.registro',
        v_registro::text,
        true
    );

    PERFORM set_config(
        'patitas_test.total',
        v_total::text,
        true
    );

    -- Inicializar resultados de las pruebas de permisos.
    PERFORM set_config(
        'patitas_test.resultado_rol_1',
        'PENDIENTE',
        true
    );

    PERFORM set_config(
        'patitas_test.resultado_rol_2',
        'PENDIENTE',
        true
    );

    -- Localizar una cuenta activa por cada rol.
    FOR v_rol IN 1..3 LOOP

        SELECT id_usuario
        INTO v_usuario
        FROM public.perfiles_usuario
        WHERE id_rol = v_rol
        AND id_usuario = CASE v_rol WHEN 1 THEN u_general WHEN 2 THEN u_personal ELSE u_admin END
        AND activo IS TRUE
        ORDER BY id_usuario
        LIMIT 1;

        -- Permitir continuar si no existe una cuenta
        -- activa de usuario general o personal autorizado.
        IF NOT FOUND THEN

            -- El administrador es obligatorio.
            IF v_rol = 3 THEN

                RAISE EXCEPTION
                    'No existe una cuenta activa de administrador.';

            END IF;

            PERFORM set_config(
                'patitas_test.rol_' || v_rol,
                '',
                true
            );

            PERFORM set_config(
                'patitas_test.resultado_rol_' || v_rol,
                'OMITIDA',
                true
            );

            RAISE NOTICE
                'PRUEBA OMITIDA: No existe una cuenta activa para el rol %.',
                v_rol;

            CONTINUE;

        END IF;

        -- Guardar el usuario encontrado.
        PERFORM set_config(
            'patitas_test.rol_' || v_rol,
            v_usuario::text,
            true
        );

    END LOOP;

    RAISE NOTICE
        'OK: Datos de prueba preparados.';

END;
$$;

-- =====================================================
-- 2. PROBAR LOS PERMISOS COMO USUARIO AUTENTICADO
-- =====================================================

SET LOCAL ROLE authenticated;

DO $$
DECLARE
    v_animal uuid :=
        current_setting('patitas_test.animal')::uuid;

    v_usuario text;
    v_rol integer;

BEGIN

    -- Probar usuario general y personal autorizado.
    FOR v_rol IN 1..2 LOOP

        v_usuario :=
            current_setting(
                'patitas_test.rol_' || v_rol,
                true
            );

        -- Omitir la prueba cuando no existe una cuenta.
        IF v_usuario IS NULL OR v_usuario = '' THEN

            RAISE NOTICE
                'PRUEBA OMITIDA: Permisos del rol % pendientes de verificar.',
                v_rol;

            CONTINUE;

        END IF;

        -- Simular la identidad del usuario.
        PERFORM set_config(
            'request.jwt.claim.sub',
            v_usuario,
            true
        );

        PERFORM set_config(
            'request.jwt.claims',
            jsonb_build_object(
                'sub', v_usuario,
                'role', 'authenticated'
            )::text,
            true
        );

        BEGIN

            -- Intentar restaurar sin permisos.
            PERFORM public.desarchivar_ficha_animal(
                v_animal
            );

            -- Si llega aqui existe un fallo de seguridad.
            RAISE EXCEPTION
                'ERROR: El rol % pudo desarchivar.',
                v_rol;

        EXCEPTION

            WHEN insufficient_privilege THEN

                PERFORM set_config(
                    'patitas_test.resultado_rol_' || v_rol,
                    'APROBADA',
                    true
                );

                RAISE NOTICE
                    'OK: Desarchivado bloqueado para rol %.',
                    v_rol;

        END;

    END LOOP;

END;
$$;

-- =====================================================
-- 3. PROBAR EL DESARCHIVADO COMO ADMINISTRADOR
-- =====================================================

DO $$
DECLARE
    v_animal uuid :=
        current_setting('patitas_test.animal')::uuid;

    v_admin text :=
        current_setting('patitas_test.rol_3');

    v_original jsonb;
    v_restaurada jsonb;

BEGIN

    -- Simular la identidad del administrador.
    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin,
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

    -- Obtener la informacion original.
    v_original :=
        public.obtener_ficha_animal(v_animal);

    -- Confirmar que la ficha sigue archivada.
    IF (v_original->>'activo')::boolean
        IS DISTINCT FROM FALSE THEN

        RAISE EXCEPTION
            'La ficha deberia estar archivada.';

    END IF;

    -- Ejecutar el desarchivado.
    v_restaurada :=
        public.desarchivar_ficha_animal(v_animal);

    -- Verificar el nuevo estado.
    IF (v_restaurada->>'activo')::boolean
        IS DISTINCT FROM TRUE THEN

        RAISE EXCEPTION
            'ERROR: La ficha no fue restaurada.';

    END IF;

    RAISE NOTICE
        'OK: El administrador pudo desarchivar.';

    -- Comparar todos los campos excepto activo.
    IF (v_original - 'activo')
        IS DISTINCT FROM (v_restaurada - 'activo') THEN

        RAISE EXCEPTION
            'ERROR: Se modificaron otros datos de la ficha.';

    END IF;

    RAISE NOTICE
        'OK: Se conservaron todos los datos devueltos por la ficha.';

    -- Guardar la ficha original.
    PERFORM set_config(
        'patitas_test.ficha_original',
        v_original::text,
        true
    );

END;
$$;

-- =====================================================
-- 4. COMPROBAR LA AUDITORIA
-- =====================================================

RESET ROLE;

DO $$
DECLARE
    v_registro bigint :=
        current_setting('patitas_test.registro')::bigint;

    v_animal uuid :=
        current_setting('patitas_test.animal')::uuid;

    v_admin uuid :=
        current_setting('patitas_test.rol_3')::uuid;

    v_auditoria jsonb;
    v_total bigint;

BEGIN

    -- Comprobar el responsable y la fecha.
    SELECT to_jsonb(b)
    INTO v_auditoria
    FROM public.bitacora_archivo_animales b
    WHERE b.id_registro = v_registro
    AND b.desarchivado_por = v_admin
    AND b.fecha_desarchivo IS NOT NULL;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'ERROR: No se registro la auditoria de restauracion.';

    END IF;

    -- Comprobar la cantidad de registros.
    SELECT COUNT(*)
    INTO v_total
    FROM public.bitacora_archivo_animales
    WHERE id_animal = v_animal;

    IF v_total <>
        current_setting('patitas_test.total')::bigint THEN

        RAISE EXCEPTION
            'ERROR: Se altero la cantidad de registros de auditoria.';

    END IF;

    -- Guardar la auditoria para comparar posteriormente.
    PERFORM set_config(
        'patitas_test.auditoria',
        v_auditoria::text,
        true
    );

    RAISE NOTICE
        'OK: Responsable y fecha de restauracion registrados.';

END;
$$;

-- =====================================================
-- 5. PROBAR RESTAURACION REPETIDA Y UN NUEVO CICLO
-- =====================================================

SET LOCAL ROLE authenticated;

DO $$
DECLARE
    v_animal uuid :=
        current_setting('patitas_test.animal')::uuid;

    v_admin text :=
        current_setting('patitas_test.rol_3');

    v_original jsonb :=
        current_setting('patitas_test.ficha_original')::jsonb;

    v_ficha jsonb;

BEGIN

    -- Confirmar nuevamente la identidad administrativa.
    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin,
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

    -- Repetir el desarchivado.
    v_ficha :=
        public.desarchivar_ficha_animal(v_animal);

    IF (v_ficha->>'activo')::boolean
        IS DISTINCT FROM TRUE THEN

        RAISE EXCEPTION
            'ERROR: Fallo la restauracion repetida.';

    END IF;

    RAISE NOTICE
        'OK: Restauracion repetida sin cambiar el estado.';

    -- Archivar nuevamente.
    v_ficha :=
        public.archivar_ficha_animal(v_animal);

    IF (v_ficha->>'activo')::boolean
        IS DISTINCT FROM FALSE THEN

        RAISE EXCEPTION
            'ERROR: No se pudo archivar nuevamente.';

    END IF;

    RAISE NOTICE
        'OK: La ficha pudo archivarse nuevamente.';

    -- Desarchivar por segunda vez.
    v_ficha :=
        public.desarchivar_ficha_animal(v_animal);

    IF (v_ficha->>'activo')::boolean
        IS DISTINCT FROM TRUE THEN

        RAISE EXCEPTION
            'ERROR: Fallo el segundo desarchivado.';

    END IF;

    -- Verificar que los datos no se modificaron.
    IF (v_ficha - 'activo')
        IS DISTINCT FROM (v_original - 'activo') THEN

        RAISE EXCEPTION
            'ERROR: El nuevo ciclo modifico datos de la ficha.';

    END IF;

    RAISE NOTICE
        'OK: Segundo ciclo completado conservando la ficha.';

END;
$$;

-- =====================================================
-- 6. VERIFICAR EL HISTORIAL DE AUDITORIA
-- =====================================================

RESET ROLE;

DO $$
DECLARE
    v_animal uuid :=
        current_setting('patitas_test.animal')::uuid;

    v_registro bigint :=
        current_setting('patitas_test.registro')::bigint;

    v_admin uuid :=
        current_setting('patitas_test.rol_3')::uuid;

    v_total bigint;
    v_auditoria jsonb;

BEGIN

    -- Verificar que la auditoria anterior no se modifico.
    SELECT to_jsonb(b)
    INTO v_auditoria
    FROM public.bitacora_archivo_animales b
    WHERE b.id_registro = v_registro;

    IF v_auditoria IS DISTINCT FROM
        current_setting('patitas_test.auditoria')::jsonb THEN

        RAISE EXCEPTION
            'ERROR: Se modifico la auditoria anterior.';

    END IF;

    -- Debe existir un unico registro adicional.
    SELECT COUNT(*)
    INTO v_total
    FROM public.bitacora_archivo_animales
    WHERE id_animal = v_animal;

    IF v_total <>
        current_setting('patitas_test.total')::bigint + 1 THEN

        RAISE EXCEPTION
            'ERROR: Cantidad incorrecta de registros de auditoria.';

    END IF;

    -- Verificar la auditoria del nuevo ciclo.
    IF NOT EXISTS (
        SELECT 1
        FROM public.bitacora_archivo_animales
        WHERE id_animal = v_animal
        AND id_registro > v_registro
        AND archivado_por = v_admin
        AND desarchivado_por = v_admin
        AND fecha_desarchivo IS NOT NULL
    ) THEN

        RAISE EXCEPTION
            'ERROR: El nuevo ciclo no quedo registrado.';

    END IF;

    RAISE NOTICE
        'OK: No se duplico ni modifico la auditoria anterior.';

    RAISE NOTICE
        'OK: Historial de archivado y restauracion correcto.';

END;
$$;

-- =====================================================
-- 7. RESUMEN DE LOS RESULTADOS
-- =====================================================

DO $$
BEGIN

    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'RESULTADOS DE LAS PRUEBAS';

    RAISE NOTICE
        '========================================';

    RAISE NOTICE
        'Permisos usuario general: %',
        current_setting('patitas_test.resultado_rol_1');

    RAISE NOTICE
        'Permisos personal autorizado: %',
        current_setting('patitas_test.resultado_rol_2');

    RAISE NOTICE
        'Desarchivado por administrador: APROBADA';

    RAISE NOTICE
        'Conservacion de la ficha: APROBADA';

    RAISE NOTICE
        'Auditoria de restauracion: APROBADA';

    RAISE NOTICE
        'Restauracion repetida: APROBADA';

    RAISE NOTICE
        'Nuevo ciclo de archivado: APROBADA';

    RAISE NOTICE
        'Historial de auditoria: APROBADA';

    IF current_setting('patitas_test.resultado_rol_1')
        = 'APROBADA'
        AND
        current_setting('patitas_test.resultado_rol_2')
        = 'APROBADA' THEN

        RAISE NOTICE
            'TODAS LAS PRUEBAS FINALIZARON CORRECTAMENTE.';

    ELSE

        RAISE NOTICE
            'LAS PRUEBAS EJECUTADAS FINALIZARON CORRECTAMENTE.';

        RAISE NOTICE
            'Existen pruebas de permisos omitidas que deben verificarse posteriormente.';

    END IF;

    RAISE NOTICE
        'Se revertiran los cambios de prueba mediante ROLLBACK.';

    RAISE NOTICE
        '========================================';

END;
$$;

-- =====================================================
-- 8. REVERTIR LOS CAMBIOS DE PRUEBA
-- =====================================================

ROLLBACK;