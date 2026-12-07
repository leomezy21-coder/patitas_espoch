-- =====================================================
-- PATITAS ESPOCH
-- 73_proteger_telegram_fichas_eliminadas.sql
--
-- Proteccion de avisos y acciones de Telegram.
-- Requiere los scripts 66 al 72.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. Proteger la reclamacion general de avisos
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.reclamar_aviso_telegram_general()

RETURNS TABLE (
    id_sincronizacion uuid,
    id_incidencia uuid,
    animal text,
    tipo text,
    descripcion text,
    fecha_registro timestamp with time zone
)

LANGUAGE sql
SECURITY DEFINER
SET search_path TO ''

AS $function$

    WITH reclamo AS (

        INSERT INTO public.sincronizaciones_incidencias AS s (
            id_incidencia,
            servicio,
            estado,
            datos_enviados,
            fecha_envio,
            reintentos
        )

        SELECT
            i.id_incidencia,
            'telegram',
            'reclamado',

            jsonb_build_object(
                'operacion', 'aviso_prueba_i04',
                'modalidad', 'general'
            ),

            now(),
            0

        FROM public.incidencias i

        JOIN public.perfiles_usuario p
            ON p.id_usuario = i.id_usuario_reporta

        JOIN privado.configuracion_envio_telegram c
            ON c.id = 1

        WHERE c.habilitado

          AND i.fecha_registro >= c.desde

          AND p.activo

          AND i.estado = 'reportada'

          -- Excluir incidencias de fichas eliminadas.

          AND privado.notificacion_referencia_vigente(
              i.id_incidencia,
              i.id_avistamiento
          )

          AND NOT EXISTS (

              SELECT 1

              FROM public.sincronizaciones_incidencias x

              WHERE x.id_incidencia = i.id_incidencia

                AND x.servicio = 'telegram'

                AND x.datos_enviados ->> 'operacion'
                    = 'aviso_prueba_i04'

          )

        ORDER BY
            i.fecha_registro,
            i.id_incidencia

        LIMIT 1

        FOR UPDATE OF i SKIP LOCKED

        ON CONFLICT (id_incidencia)

        WHERE servicio = 'telegram'

          AND datos_enviados ->> 'operacion'
              = 'aviso_prueba_i04'

        DO NOTHING

        RETURNING
            s.id_sincronizacion,
            s.id_incidencia

    )

    SELECT

        r.id_sincronizacion,

        r.id_incidencia,

        coalesce(
            nullif(btrim(a.nombre), ''),
            nullif(btrim(a.identificador), ''),
            'Sin identificar'
        )::text,

        i.tipo::text,

        i.descripcion::text,

        i.fecha_registro

    FROM reclamo r

    JOIN public.incidencias i
        ON i.id_incidencia = r.id_incidencia

    LEFT JOIN public.animales a
        ON a.id_animal = i.id_animal;

$function$;


-- =====================================================
-- 2. Proteger la reclamacion del piloto anterior
--
-- Se conserva por compatibilidad con I04.
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.reclamar_aviso_telegram_piloto(
        p_id_reportante uuid
    )

RETURNS TABLE (
    id_sincronizacion uuid,
    id_incidencia uuid
)

LANGUAGE sql
SECURITY DEFINER
SET search_path TO ''

AS $function$

    INSERT INTO public.sincronizaciones_incidencias
        AS sincronizacion (
            id_incidencia,
            servicio,
            estado,
            datos_enviados,
            fecha_envio,
            reintentos
        )

    SELECT

        i.id_incidencia,

        'telegram',

        'reclamado',

        jsonb_build_object(
            'operacion', 'aviso_prueba_i04'
        ),

        now(),

        0

    FROM public.incidencias i

    JOIN public.perfiles_usuario p
        ON p.id_usuario = i.id_usuario_reporta

    WHERE i.id_usuario_reporta = p_id_reportante

      AND p.activo

      AND i.fecha_registro >=
          '2026-12-04 14:16:08.196305+00'::timestamptz

      AND i.estado = 'reportada'

      AND i.fecha_registro >=
          now() - interval '15 minutes'

      -- Excluir incidencias de fichas eliminadas.

      AND privado.notificacion_referencia_vigente(
          i.id_incidencia,
          i.id_avistamiento
      )

      AND NOT EXISTS (

          SELECT 1

          FROM public.sincronizaciones_incidencias s

          WHERE s.id_incidencia = i.id_incidencia

            AND s.servicio = 'telegram'

            AND s.datos_enviados ->> 'operacion'
                = 'aviso_prueba_i04'

      )

    ORDER BY
        i.fecha_registro,
        i.id_incidencia

    LIMIT 1

    ON CONFLICT (id_incidencia)

    WHERE servicio = 'telegram'

      AND datos_enviados ->> 'operacion'
          = 'aviso_prueba_i04'

    DO NOTHING

    RETURNING
        sincronizacion.id_sincronizacion,
        sincronizacion.id_incidencia;

$function$;


-- =====================================================
-- 3. Proteger las acciones de mensajes de Telegram
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.actualizar_incidencia_desde_telegram(
        p_id_incidencia uuid,
        p_id_mensaje bigint,
        p_telegram_user_id bigint,
        p_estado_esperado text,
        p_nuevo_estado text
    )

RETURNS text

LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''

AS $function$

DECLARE

    v_usuario uuid;

    v_estado text;

BEGIN

    -- Validar los parametros originales.

    IF p_id_incidencia IS NULL

       OR coalesce(p_id_mensaje, 0) <= 0

       OR coalesce(p_telegram_user_id, 0) <= 0

       OR NOT coalesce(

           (
               p_estado_esperado = 'reportada'

               AND p_nuevo_estado = 'en_atencion'
           )

           OR

           (
               p_estado_esperado = 'en_atencion'

               AND p_nuevo_estado = 'resuelta'
           ),

           false

       )

    THEN

        RAISE EXCEPTION
            'Accion de Telegram invalida.'
            USING ERRCODE = '22023';

    END IF;


    -- Verificar vinculacion activa de Telegram.

    BEGIN

        SELECT id_usuario

        INTO STRICT v_usuario

        FROM public.vinculaciones_telegram

        WHERE telegram_user_id = p_telegram_user_id

          AND activo

        FOR SHARE;

    EXCEPTION

        WHEN no_data_found OR too_many_rows THEN

            RAISE EXCEPTION
                'Vinculacion de Telegram no disponible.'
                USING ERRCODE = '42501';

    END;


    -- Conservar los permisos originales de I04.

    PERFORM privado.exigir_rol_asignado(
        v_usuario,
        ARRAY[2]::smallint[]
    );


    -- Verificar que el mensaje corresponda
    -- a la incidencia indicada.

    IF NOT EXISTS (

        SELECT 1

        FROM public.sincronizaciones_incidencias

        WHERE id_incidencia = p_id_incidencia

          AND servicio = 'telegram'

          AND datos_enviados ->> 'operacion'
              = 'aviso_prueba_i04'

          AND estado = 'enviado'

          AND respuesta =
              'id_mensaje=' || p_id_mensaje::text

    ) THEN

        RAISE EXCEPTION
            'El mensaje no corresponde a una incidencia valida.'
            USING ERRCODE = '42501';

    END IF;


    -- Bloquear la incidencia durante la transicion.

    PERFORM 1

    FROM public.incidencias i

    WHERE i.id_incidencia = p_id_incidencia

      AND privado.notificacion_referencia_vigente(
          i.id_incidencia,
          i.id_avistamiento
      )

    FOR UPDATE OF i;


    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La incidencia ya no esta disponible.'
            USING ERRCODE = '42501';

    END IF;


    -- Reutilizar los bloqueos y protecciones
    -- de escritura instalados en el SQL 69.

    PERFORM privado.proteger_incidencia_escritura(
        p_id_incidencia
    );


    -- Conservar la transicion original de estados.

    BEGIN

        PERFORM privado.aplicar_transicion_incidencia(
            v_usuario,
            p_id_incidencia,
            p_estado_esperado,
            p_nuevo_estado,
            true
        );

    EXCEPTION

        WHEN serialization_failure THEN

            SELECT i.estado

            INTO v_estado

            FROM public.incidencias i

            WHERE i.id_incidencia = p_id_incidencia

              AND privado.notificacion_referencia_vigente(
                  i.id_incidencia,
                  i.id_avistamiento
              );


            IF NOT FOUND THEN

                RAISE EXCEPTION
                    'La incidencia ya no esta disponible.'
                    USING ERRCODE = '42501';

            END IF;


            IF v_estado IS DISTINCT FROM p_nuevo_estado

               AND v_estado IS DISTINCT FROM 'resuelta'

            THEN

                RAISE;

            END IF;

            RETURN v_estado;

    END;


    RETURN p_nuevo_estado;

END;

$function$;


-- =====================================================
-- 4. RPC de validacion previa al envio
--
-- Comprueba:
--   - Existencia de la sincronizacion.
--   - Correspondencia con la incidencia.
--   - Servicio Telegram.
--   - Estado reclamado.
--   - Operacion original I04.
--   - Incidencia todavia reportada.
--   - Ficha no eliminada.
-- =====================================================

CREATE OR REPLACE FUNCTION
    public.aviso_telegram_disponible(
        p_id_sincronizacion uuid,
        p_id_incidencia uuid
    )

RETURNS boolean

LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''

AS $function$

    SELECT EXISTS (

        SELECT 1

        FROM public.sincronizaciones_incidencias s

        JOIN public.incidencias i
            ON i.id_incidencia = s.id_incidencia

        WHERE s.id_sincronizacion =
              p_id_sincronizacion

          AND s.id_incidencia = p_id_incidencia

          AND s.servicio = 'telegram'

          AND s.estado = 'reclamado'

          AND s.datos_enviados ->> 'operacion'
              = 'aviso_prueba_i04'

          AND i.estado = 'reportada'

          AND privado.notificacion_referencia_vigente(
              i.id_incidencia,
              i.id_avistamiento
          )

    );

$function$;

ALTER FUNCTION public.aviso_telegram_disponible(
    uuid, uuid
)
OWNER TO postgres;


-- =====================================================
-- 5. Restringir funciones al servidor
--
-- Se mantienen los wrappers publicos originales.
-- =====================================================

DO $permisos$

DECLARE

    v_firma text;

BEGIN

    FOREACH v_firma IN ARRAY ARRAY[

        'privado.reclamar_aviso_telegram_general()',

        'privado.reclamar_aviso_telegram_piloto(uuid)',

        'privado.actualizar_incidencia_desde_telegram(uuid,bigint,bigint,text,text)',

        'privado.finalizar_aviso_telegram_piloto(uuid,bigint,text)',

        'public.reclamar_aviso_telegram_general()',

        'public.reclamar_aviso_telegram_piloto(uuid)',

        'public.actualizar_incidencia_desde_telegram(uuid,bigint,bigint,text,text)',

        'public.finalizar_aviso_telegram_piloto(uuid,bigint,text)',

        'public.aviso_telegram_disponible(uuid,uuid)'

    ]

    LOOP

        IF to_regprocedure(v_firma) IS NULL THEN

            RAISE EXCEPTION
                'Funcion requerida no encontrada: %',
                v_firma;

        END IF;


        EXECUTE format(
            'REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated, service_role',
            v_firma
        );


        EXECUTE format(
            'GRANT EXECUTE ON FUNCTION %s TO service_role',
            v_firma
        );

    END LOOP;

END;

$permisos$;


-- =====================================================
-- 6. Mantener deshabilitada la eliminacion
-- =====================================================

REVOKE ALL

ON FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)

FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 7. Actualizar cache de PostgREST
-- =====================================================

NOTIFY pgrst, 'reload schema';

COMMIT;