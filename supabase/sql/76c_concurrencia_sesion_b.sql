-- =====================================================
-- PATITAS ESPOCH
-- 76c_concurrencia_sesion_b.sql
--
-- Sesion que intenta ejecutar una operacion
-- concurrente sobre el mismo animal.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '2s';
SET LOCAL statement_timeout = '20s';

-- Debe coincidir con el modo de la sesion A.

SET LOCAL patitas.prueba_modo = 'eliminacion';


DO $prueba$

DECLARE

    v_animal uuid :=
        '61588a39-46d8-46fa-83e0-a415fcd2d26d';

    v_admin uuid;

    v_notificacion uuid;

    v_modo text :=
        current_setting('patitas.prueba_modo');

    v_marcador integer;

    v_bloqueado boolean := false;

    v_error text;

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

        v_marcador := 1;

    ELSIF v_modo = 'eliminacion' THEN

        v_marcador := 2;

    ELSE

        RAISE EXCEPTION
            'Modo de prueba desconocido.';

    END IF;


    -- Confirmar que existe concurrencia real.
    -- Si se obtiene este bloqueo, la sesion A
    -- no esta preparada o ya termino.

   -- Esperar hasta 10 segundos a que la sesion A
-- adquiera el bloqueo, sin adquirirlo nosotros.

FOR intento IN 1..40 LOOP

    EXIT WHEN EXISTS (
        SELECT 1
        FROM pg_catalog.pg_locks l
        WHERE l.locktype = 'advisory'
          AND l.database = (
              SELECT oid
              FROM pg_catalog.pg_database
              WHERE datname = current_database()
          )
          AND l.classid = 760076::oid
          AND l.objid = v_marcador::oid
          AND l.objsubid = 2
          AND l.granted IS TRUE
          AND l.pid <> pg_backend_pid()
    );

    PERFORM pg_catalog.pg_sleep(0.25);

END LOOP;

IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_locks l
    WHERE l.locktype = 'advisory'
      AND l.database = (
          SELECT oid
          FROM pg_catalog.pg_database
          WHERE datname = current_database()
      )
      AND l.classid = 760076::oid
      AND l.objid = v_marcador::oid
      AND l.objsubid = 2
      AND l.granted IS TRUE
      AND l.pid <> pg_backend_pid()
) THEN

    RAISE EXCEPTION
        'PRUEBA NO CONCLUYENTE: no se encontro el bloqueo de A.';

END IF;


    -- Intentar ejecutar la operacion contraria.

    BEGIN

        IF v_modo = 'reclamo' THEN

            PERFORM public.eliminar_ficha_animal(
                v_animal,
                'Prueba concurrente SQL 76c',
                'ELIMINAR'
            );

        ELSE

            UPDATE public.notificaciones
            SET estado_envio = 'procesando'
            WHERE id_notificacion = v_notificacion;

            IF NOT FOUND THEN

                RAISE EXCEPTION
                    'No se encontro la notificacion.';

            END IF;

        END IF;

    EXCEPTION

        WHEN lock_not_available THEN

            v_bloqueado := true;

            GET STACKED DIAGNOSTICS
                v_error = MESSAGE_TEXT;

    END;


    IF NOT v_bloqueado THEN

        RAISE EXCEPTION
            'PRUEBA NO APROBADA: no se obtuvo el bloqueo esperado.';

    END IF;


    PERFORM set_config(
        'patitas.prueba_resultado',
        'APROBADO',
        true
    );

    PERFORM set_config(
        'patitas.prueba_detalle',
        coalesce(v_error, 'Bloqueo confirmado.'),
        true
    );

END;

$prueba$;


SELECT
    current_setting('patitas.prueba_modo') AS modo,
    pg_backend_pid() AS sesion,
    current_setting('patitas.prueba_resultado') AS resultado,
    '55P03' AS codigo_esperado,
    current_setting('patitas.prueba_detalle') AS detalle;


ROLLBACK;