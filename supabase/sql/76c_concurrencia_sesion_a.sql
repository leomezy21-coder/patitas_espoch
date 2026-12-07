-- =====================================================
-- PATITAS ESPOCH
-- 76c_concurrencia_sesion_a.sql
--
-- Sesion que adquiere el primer bloqueo.
-- Ejecutar conjuntamente con la sesion B.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '90s';

-- Modos disponibles:
-- reclamo
-- eliminacion

SET LOCAL patitas.prueba_modo = 'eliminacion';


DO $prueba$

DECLARE

    v_animal uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

    v_admin uuid;

    v_notificacion uuid;

    v_resultado jsonb;

    v_modo text :=
        current_setting('patitas.prueba_modo');

    v_marcador integer;

BEGIN

    SELECT id_usuario
    INTO v_admin
    FROM public.perfiles_usuario
    WHERE id_rol = 3
      AND activo IS TRUE
    ORDER BY id_usuario
    LIMIT 1;


    IF v_admin IS NULL THEN
        RAISE EXCEPTION
            'No existe administrador activo.';
    END IF;


    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND activo IS FALSE
          AND eliminado IS FALSE
    ) THEN

        RAISE EXCEPTION
            'Copito debe estar archivado y disponible.';

    END IF;


    SELECT n.id_notificacion
    INTO v_notificacion
    FROM public.notificaciones n
    JOIN public.incidencias i
        ON i.id_incidencia = n.id_incidencia
    WHERE i.id_animal = v_animal
      AND n.estado_envio IN (
          'enviado',
          'sin_dispositivo'
      )
    ORDER BY n.id_notificacion
    LIMIT 1;


    IF v_notificacion IS NULL THEN

        RAISE EXCEPTION
            'No existe una notificacion compatible.';

    END IF;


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


    IF v_modo = 'reclamo' THEN

        -- Simular una reclamacion FCM.
        -- El trigger adquiere el bloqueo compartido.

        UPDATE public.notificaciones
        SET estado_envio = 'procesando'
        WHERE id_notificacion = v_notificacion;

        IF NOT FOUND THEN
            RAISE EXCEPTION
                'No se pudo simular el reclamo.';
        END IF;

        v_marcador := 1;

    ELSIF v_modo = 'eliminacion' THEN

        -- Eliminar temporalmente mediante la RPC.
        -- La ficha queda bloqueada hasta el rollback.

        v_resultado := public.eliminar_ficha_animal(
            v_animal,
            'Prueba de concurrencia SQL 76c',
            'ELIMINAR'
        );

        IF v_resultado->>'eliminado'
            IS DISTINCT FROM 'true' THEN

            RAISE EXCEPTION
                'No se pudo simular la eliminacion.';

        END IF;

        v_marcador := 2;

    ELSE

        RAISE EXCEPTION
            'Modo de prueba desconocido.';

    END IF;


    -- Marcador auxiliar para que la sesion B
    -- confirme que esta transaccion sigue activa.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        760076,
        v_marcador
    );


    RAISE NOTICE
        'Sesion A preparada. Modo: %',
        v_modo;

END;

$prueba$;


-- Mantener temporalmente el bloqueo para que
-- la sesion B pueda ejecutar su comprobacion.

SELECT pg_sleep(45);


SELECT
    current_setting('patitas.prueba_modo') AS modo,
    pg_backend_pid() AS sesion,
    'BLOQUEO MANTENIDO' AS resultado;


ROLLBACK;