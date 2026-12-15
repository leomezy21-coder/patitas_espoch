-- =====================================================
-- PATITAS ESPOCH
-- AUT-07C: Proteccion de propiedad e identidad
-- Uso exclusivo en patitas_concurrencia.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

-- =====================================================
-- 01. Verificar entorno
-- =====================================================

DO $validacion$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN
        RAISE EXCEPTION 'Base de datos incorrecta.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.perfiles_usuario
        WHERE activo IS TRUE
          AND (
              (
                  id_usuario =
                      'a1000000-0000-4000-8000-000000000001'
                  AND id_rol = 3
              )
              OR
              (
                  id_usuario =
                      'a1000000-0000-4000-8000-000000000002'
                  AND id_rol = 2
              )
              OR
              (
                  id_usuario =
                      'a1000000-0000-4000-8000-000000000003'
                  AND id_rol = 1
              )
          )
    ) <> 3 THEN

        RAISE EXCEPTION 'Usuarios ficticios incorrectos.';

    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal =
            'a2000000-0000-4000-8000-000000000002'
          AND registrado_por =
            'a1000000-0000-4000-8000-000000000003'
          AND activo IS TRUE
          AND eliminado IS FALSE
          AND revision_administrativa = 'pendiente'
    ) THEN

        RAISE EXCEPTION 'Ficha activa incorrecta.';

    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal =
            '61588a39-46d8-46fa-83e0-a415fcd2d26d'
          AND registrado_por =
            'a1000000-0000-4000-8000-000000000003'
          AND activo IS FALSE
          AND eliminado IS FALSE
    ) THEN

        RAISE EXCEPTION 'Ficha archivada incorrecta.';

    END IF;

    IF (
        SELECT count(*)
        FROM public.fotografias
        WHERE id_animal =
            'a2000000-0000-4000-8000-000000000002'
    ) <> 1 THEN

        RAISE EXCEPTION 'Fotografia original incorrecta.';

    END IF;

    IF EXISTS (
        SELECT 1
        FROM auth.users
        WHERE id =
            'a1000000-0000-4000-8000-000000000099'
    ) OR EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE id_usuario =
            'a1000000-0000-4000-8000-000000000099'
    ) THEN

        RAISE EXCEPTION 'El usuario inexistente ya existe.';

    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal IN (
            'a2000000-0000-4000-8000-000000000081',
            'a2000000-0000-4000-8000-000000000082',
            'a2000000-0000-4000-8000-000000000083'
        )
    ) THEN

        RAISE EXCEPTION 'Identificadores de prueba ocupados.';

    END IF;

    RAISE NOTICE 'Entorno verificado';
    RAISE NOTICE 'Usuarios ficticios verificados';
    RAISE NOTICE 'Propietarios originales verificados';
    RAISE NOTICE 'Fotografia original verificada';

END;
$validacion$;

-- =====================================================
-- 02. Guardar estado inicial
-- =====================================================

CREATE TEMP TABLE aut07c_animales
ON COMMIT DROP AS
SELECT * FROM public.animales;

CREATE TEMP TABLE aut07c_fotografias
ON COMMIT DROP AS
SELECT * FROM public.fotografias;

CREATE TEMP TABLE aut07c_archivos
ON COMMIT DROP AS
SELECT * FROM public.bitacora_archivo_animales;

CREATE TEMP TABLE aut07c_perfiles
ON COMMIT DROP AS
SELECT * FROM public.perfiles_usuario;

-- =====================================================
-- 03. Pruebas de propiedad y registro
-- =====================================================

DO $registro$

DECLARE

    v_general uuid :=
        'a1000000-0000-4000-8000-000000000003';

    v_personal uuid :=
        'a1000000-0000-4000-8000-000000000002';

    v_admin uuid :=
        'a1000000-0000-4000-8000-000000000001';

    v_inexistente uuid :=
        'a1000000-0000-4000-8000-000000000099';

    v_animal uuid :=
        'a2000000-0000-4000-8000-000000000002';

    v_archivado uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

    v_nuevo uuid :=
        'a2000000-0000-4000-8000-000000000083';

    v_resultado uuid;

    v_prueba record;

    v_aprobadas integer := 0;
    v_fallidas integer := 0;

BEGIN

    -- Desactivar temporalmente al personal autorizado.

    UPDATE public.perfiles_usuario
    SET activo = false
    WHERE id_usuario = v_personal;

    IF NOT EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE id_usuario = v_personal
          AND activo IS FALSE
    ) THEN

        RAISE EXCEPTION
            'No se pudo desactivar al usuario ficticio.';

    END IF;

    PERFORM set_config(
        'request.jwt.claim.sub',
        '',
        true
    );

    PERFORM set_config(
        'request.jwt.claim.role',
        'service_role',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        '{"role":"service_role"}',
        true
    );

    -- =================================================
    -- C-01 a C-04: Operaciones prohibidas
    -- =================================================

    FOR v_prueba IN

        SELECT *
        FROM (
            VALUES

            (
                'C-01 Usuario inexistente',
                v_inexistente,
                'a2000000-0000-4000-8000-000000000081'::uuid,
                'No tienes permiso para esta operacion.'
            ),

            (
                'C-02 Usuario inactivo',
                v_personal,
                'a2000000-0000-4000-8000-000000000082'::uuid,
                'No tienes permiso para esta operacion.'
            ),

            (
                'C-03 Apropiacion de ficha activa ajena',
                v_admin,
                v_animal,
                'Identificador ya utilizado.'
            ),

            (
                'C-04 Apropiacion de ficha archivada ajena',
                v_admin,
                v_archivado,
                'Identificador ya utilizado.'
            )

        ) AS pruebas(
            nombre,
            usuario,
            animal,
            mensaje_esperado
        )

    LOOP

        SET LOCAL ROLE service_role;

        IF current_user <> 'service_role' THEN
            RAISE EXCEPTION 'Rol efectivo incorrecto.';
        END IF;

        BEGIN

            PERFORM public.registrar_animal_con_foto(
                v_prueba.usuario,
                v_prueba.animal,
                'Prueba propiedad',
                'Perro',
                '',
                'Macho',
                'Registro ficticio',
                'https://res.cloudinary.com/prueba/image/upload/ficha.png',
                'patitas_espoch/animales/'
                    || v_prueba.usuario::text
                    || '/'
                    || v_prueba.animal::text
            );

            RAISE EXCEPTION USING
                ERRCODE = 'P9001',
                MESSAGE = 'Operacion prohibida permitida';

        EXCEPTION

            WHEN SQLSTATE 'P9001' THEN

                v_fallidas := v_fallidas + 1;

                RAISE WARNING
                    '%: FALLIDA. Operacion permitida.',
                    v_prueba.nombre;

            WHEN insufficient_privilege THEN

                IF SQLERRM = v_prueba.mensaje_esperado THEN

                    v_aprobadas := v_aprobadas + 1;

                    RAISE NOTICE
                        '%: APROBADA. %',
                        v_prueba.nombre,
                        SQLERRM;

                ELSE

                    v_fallidas := v_fallidas + 1;

                    RAISE WARNING
                        '%: FALLIDA. Denegacion inesperada: %',
                        v_prueba.nombre,
                        SQLERRM;

                END IF;

            WHEN OTHERS THEN

                v_fallidas := v_fallidas + 1;

                RAISE WARNING
                    '%: FALLIDA. % - %',
                    v_prueba.nombre,
                    SQLSTATE,
                    SQLERRM;

        END;

        RESET ROLE;

    END LOOP;

    IF v_aprobadas <> 4 OR v_fallidas <> 0 THEN
        RAISE EXCEPTION 'C-01 a C-04 requieren revision.';
    END IF;

    -- Restaurar al usuario antes de continuar.

    UPDATE public.perfiles_usuario
    SET activo = true
    WHERE id_usuario = v_personal;

    -- =================================================
    -- C-05: Reintento propio sin duplicacion
    -- =================================================

    SET LOCAL ROLE service_role;

    v_resultado := public.registrar_animal_con_foto(
        v_general,
        v_animal,
        'Prueba FCM',
        'Perro',
        '',
        'Macho',
        'Animal ficticio para concurrencia FCM',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'
            || v_general::text
            || '/'
            || v_animal::text
    );

    RESET ROLE;

    IF v_resultado IS DISTINCT FROM v_animal THEN
        RAISE EXCEPTION 'C-05: Identificador incorrecto.';
    END IF;

    IF (
        SELECT count(*)
        FROM public.animales
        WHERE id_animal = v_animal
    ) <> 1 OR (
        SELECT count(*)
        FROM public.fotografias
        WHERE id_animal = v_animal
    ) <> 1 THEN

        RAISE EXCEPTION 'C-05: Registro duplicado.';

    END IF;

    RAISE NOTICE
        'C-05: APROBADA. Reintento sin duplicacion.';

    -- =================================================
    -- C-06: Reintento con datos diferentes
    -- =================================================

    SET LOCAL ROLE service_role;

    v_resultado := public.registrar_animal_con_foto(
        v_general,
        v_animal,
        'Nombre modificado indebidamente',
        'Gato',
        'Raza modificada',
        'Hembra',
        'Descripcion modificada',
        'https://res.cloudinary.com/prueba/image/upload/otra.png',
        'patitas_espoch/animales/'
            || v_general::text
            || '/'
            || v_animal::text
    );

    RESET ROLE;

    IF v_resultado IS DISTINCT FROM v_animal THEN
        RAISE EXCEPTION 'C-06: Identificador incorrecto.';
    END IF;

    IF EXISTS (
        SELECT *
        FROM public.animales
        WHERE id_animal = v_animal

        EXCEPT ALL

        SELECT *
        FROM aut07c_animales
        WHERE id_animal = v_animal
    ) OR EXISTS (
        SELECT *
        FROM aut07c_animales
        WHERE id_animal = v_animal

        EXCEPT ALL

        SELECT *
        FROM public.animales
        WHERE id_animal = v_animal
    ) THEN

        RAISE EXCEPTION 'C-06: Animal original modificado.';

    END IF;

    IF EXISTS (
        SELECT *
        FROM public.fotografias
        WHERE id_animal = v_animal

        EXCEPT ALL

        SELECT *
        FROM aut07c_fotografias
        WHERE id_animal = v_animal
    ) OR EXISTS (
        SELECT *
        FROM aut07c_fotografias
        WHERE id_animal = v_animal

        EXCEPT ALL

        SELECT *
        FROM public.fotografias
        WHERE id_animal = v_animal
    ) THEN

        RAISE EXCEPTION
            'C-06: Fotografia original modificada.';

    END IF;

    RAISE NOTICE
        'C-06: APROBADA. Datos originales conservados.';

    -- =================================================
    -- C-07 a C-09: Registro legitimo
    -- =================================================

    BEGIN

        SET LOCAL ROLE service_role;

        v_resultado := public.registrar_animal_con_foto(
            v_general,
            v_nuevo,
            'Prueba identidad legitima',
            'Perro',
            '',
            'Macho',
            'Animal ficticio de autorizacion',
            'https://res.cloudinary.com/prueba/image/upload/nueva.png',
            'patitas_espoch/animales/'
                || v_general::text
                || '/'
                || v_nuevo::text
        );

        RESET ROLE;

        IF v_resultado IS DISTINCT FROM v_nuevo THEN

            RAISE EXCEPTION
                'C-07: Identificador incorrecto.';

        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM public.animales
            WHERE id_animal = v_nuevo
              AND activo IS TRUE
              AND eliminado IS FALSE
              AND revision_administrativa = 'pendiente'
        ) THEN

            RAISE EXCEPTION
                'C-07: Registro nuevo incorrecto.';

        END IF;

        RAISE NOTICE
            'C-07: APROBADA. Registro legitimo creado.';

        IF NOT EXISTS (
            SELECT 1
            FROM public.animales
            WHERE id_animal = v_nuevo
              AND registrado_por = v_general
        ) THEN

            RAISE EXCEPTION
                'C-08: Identidad del registrante incorrecta.';

        END IF;

        RAISE NOTICE
            'C-08: APROBADA. Registrante correcto.';

        IF (
            SELECT count(*)
            FROM public.fotografias
            WHERE id_animal = v_nuevo
        ) <> 1 OR NOT EXISTS (
            SELECT 1
            FROM public.fotografias
            WHERE id_animal = v_nuevo
              AND subida_por = v_general
              AND id_avistamiento IS NULL
              AND public_id_cloudinary =
                  'patitas_espoch/animales/'
                  || v_general::text
                  || '/'
                  || v_nuevo::text
        ) THEN

            RAISE EXCEPTION
                'C-09: Identidad de fotografia incorrecta.';

        END IF;

        RAISE NOTICE
            'C-09: APROBADA. Responsable de fotografia correcto.';

        -- Revertir el registro ficticio y su fotografia.

        RAISE EXCEPTION USING
            ERRCODE = 'P9002',
            MESSAGE = 'Registro legitimo verificado';

    EXCEPTION

        WHEN SQLSTATE 'P9002' THEN

            RAISE NOTICE
                'Registro legitimo revertido correctamente';

    END;

    RESET ROLE;

    RAISE NOTICE 'C-01 a C-09: 9/9 APROBADAS';

END;
$registro$;

-- =====================================================
-- 04. C-10 y C-11: Identidad administrativa
-- =====================================================

DO $administracion$

DECLARE

    v_admin uuid :=
        'a1000000-0000-4000-8000-000000000001';

    v_general uuid :=
        'a1000000-0000-4000-8000-000000000003';

    v_animal uuid :=
        'a2000000-0000-4000-8000-000000000002';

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

    -- =================================================
    -- C-10: Identidad del responsable de revision
    -- =================================================

    BEGIN

        SET LOCAL ROLE authenticated;

        IF auth.uid() IS DISTINCT FROM v_admin
           OR current_user <> 'authenticated' THEN

            RAISE EXCEPTION 'Identidad incorrecta.';

        END IF;

        PERFORM public.revisar_registro_animal(
            v_animal,
            'aprobada',
            'Prueba de identidad administrativa'
        );

        RESET ROLE;

        IF NOT EXISTS (
            SELECT 1
            FROM public.animales
            WHERE id_animal = v_animal
              AND registrado_por = v_general
              AND revisado_por = v_admin
              AND revision_administrativa = 'aprobada'
              AND fecha_revision IS NOT NULL
              AND observacion_revision =
                  'Prueba de identidad administrativa'
        ) THEN

            RAISE EXCEPTION
                'C-10: Identidad administrativa incorrecta.';

        END IF;

        RAISE NOTICE
            'C-10: APROBADA. Responsable de revision correcto.';

        RAISE EXCEPTION USING
            ERRCODE = 'P9002',
            MESSAGE = 'Revision verificada';

    EXCEPTION

        WHEN SQLSTATE 'P9002' THEN

            RAISE NOTICE
                'Revision administrativa revertida';

    END;

    RESET ROLE;

    -- =================================================
    -- C-11: Identidad del responsable de archivo
    -- =================================================

    BEGIN

        SET LOCAL ROLE authenticated;

        IF auth.uid() IS DISTINCT FROM v_admin
           OR current_user <> 'authenticated' THEN

            RAISE EXCEPTION 'Identidad incorrecta.';

        END IF;

        PERFORM public.archivar_ficha_animal(v_animal);

        RESET ROLE;

        IF NOT EXISTS (
            SELECT 1
            FROM public.animales
            WHERE id_animal = v_animal
              AND registrado_por = v_general
              AND activo IS FALSE
              AND eliminado IS FALSE
        ) THEN

            RAISE EXCEPTION
                'C-11: Estado de archivo incorrecto.';

        END IF;

        IF (
            SELECT count(*)
            FROM public.bitacora_archivo_animales
            WHERE id_animal = v_animal
        ) <> (
            SELECT count(*) + 1
            FROM aut07c_archivos
            WHERE id_animal = v_animal
        ) THEN

            RAISE EXCEPTION
                'C-11: Cantidad de registros de archivo incorrecta.';

        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM public.bitacora_archivo_animales b
            WHERE b.id_animal = v_animal
              AND b.archivado_por = v_admin
              AND b.fecha_archivo IS NOT NULL
              AND b.fecha_desarchivo IS NULL
              AND NOT EXISTS (
                  SELECT 1
                  FROM aut07c_archivos a
                  WHERE a.id_registro = b.id_registro
              )
        ) THEN

            RAISE EXCEPTION
                'C-11: Responsable de archivo incorrecto.';

        END IF;

        RAISE NOTICE
            'C-11: APROBADA. Responsable de archivo correcto.';

        RAISE EXCEPTION USING
            ERRCODE = 'P9002',
            MESSAGE = 'Archivo verificado';

    EXCEPTION

        WHEN SQLSTATE 'P9002' THEN

            RAISE NOTICE
                'Archivo administrativo revertido';

    END;

    RESET ROLE;

END;
$administracion$;

-- =====================================================
-- 05. C-12: Integridad de registros originales
-- =====================================================

RESET ROLE;

DO $integridad$

BEGIN

    IF EXISTS (
        SELECT * FROM public.animales
        EXCEPT ALL
        SELECT * FROM aut07c_animales
    ) OR EXISTS (
        SELECT * FROM aut07c_animales
        EXCEPT ALL
        SELECT * FROM public.animales
    ) THEN

        RAISE EXCEPTION 'Los animales fueron modificados.';

    END IF;

    IF EXISTS (
        SELECT * FROM public.fotografias
        EXCEPT ALL
        SELECT * FROM aut07c_fotografias
    ) OR EXISTS (
        SELECT * FROM aut07c_fotografias
        EXCEPT ALL
        SELECT * FROM public.fotografias
    ) THEN

        RAISE EXCEPTION 'Las fotografias fueron modificadas.';

    END IF;

    IF EXISTS (
        SELECT * FROM public.bitacora_archivo_animales
        EXCEPT ALL
        SELECT * FROM aut07c_archivos
    ) OR EXISTS (
        SELECT * FROM aut07c_archivos
        EXCEPT ALL
        SELECT * FROM public.bitacora_archivo_animales
    ) THEN

        RAISE EXCEPTION 'La bitacora fue modificada.';

    END IF;

    IF EXISTS (
        SELECT * FROM public.perfiles_usuario
        EXCEPT ALL
        SELECT * FROM aut07c_perfiles
    ) OR EXISTS (
        SELECT * FROM aut07c_perfiles
        EXCEPT ALL
        SELECT * FROM public.perfiles_usuario
    ) THEN

        RAISE EXCEPTION 'Los perfiles fueron modificados.';

    END IF;

    RAISE NOTICE 'Integridad de animales verificada';
    RAISE NOTICE 'Integridad de fotografias verificada';
    RAISE NOTICE 'Integridad de bitacora verificada';
    RAISE NOTICE 'Integridad de perfiles verificada';

    RAISE NOTICE
        'C-12: APROBADA. Registros originales conservados.';

    RAISE NOTICE '====================================';
    RAISE NOTICE 'AUT-07C: RESULTADOS';
    RAISE NOTICE 'Pruebas ejecutadas: 12';
    RAISE NOTICE 'Pruebas aprobadas: 12';
    RAISE NOTICE 'Pruebas fallidas: 0';
    RAISE NOTICE 'AUT-07C: 12/12 APROBADAS';
    RAISE NOTICE '====================================';

END;
$integridad$;

ROLLBACK;