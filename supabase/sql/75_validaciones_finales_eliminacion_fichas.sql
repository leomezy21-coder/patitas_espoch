-- =====================================================
-- PATITAS ESPOCH
-- 75_validaciones_finales_eliminacion_fichas.sql
--
-- Validaciones finales de eliminacion logica.
-- Proteccion contra operaciones concurrentes.
--
-- Requiere los scripts 66 al 74.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. VALIDAR OPERACIONES PENDIENTES ANTES DE ELIMINAR
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.validar_eliminacion_sin_operaciones_pendientes()

RETURNS trigger

LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''

AS $function$

DECLARE

    v_incidencias_activas boolean;

    v_reevaluaciones_pendientes boolean;

    v_fcm_procesando boolean;

    v_telegram_procesando boolean;

    v_gemini_procesando boolean;

BEGIN

    -- Solo aplicar durante el cambio a eliminado.

    IF OLD.eliminado IS DISTINCT FROM FALSE
        OR NEW.eliminado IS DISTINCT FROM TRUE THEN

        RETURN NEW;

    END IF;


    -- La ficha debe estar archivada.

    IF OLD.activo IS DISTINCT FROM FALSE THEN

        RAISE EXCEPTION
            'Debes archivar la ficha antes de eliminarla.'
            USING ERRCODE = '22023';

    END IF;


    -- Compartir el bloqueo utilizado por la reserva
    -- de analisis fotograficos de Gemini.
    --
    -- Evita que una reserva concurrente quede fuera
    -- de las comprobaciones de eliminacion.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        71313001
    );


    -- Identificar referencias directas e indirectas
    -- relacionadas con la ficha.

    WITH avistamientos_ficha AS (

        SELECT v.id_avistamiento

        FROM public.avistamientos v

        WHERE v.id_animal = OLD.id_animal

    ),

    incidencias_ficha AS (

        SELECT
            i.id_incidencia,
            i.estado

        FROM public.incidencias i

        WHERE i.id_animal = OLD.id_animal

           OR i.id_avistamiento IN (

               SELECT id_avistamiento

               FROM avistamientos_ficha

           )

    )

    SELECT

        -- Incidencias que necesitan atencion.

        EXISTS (

            SELECT 1

            FROM incidencias_ficha i

            WHERE i.estado IN (
                'reportada',
                'en_atencion'
            )

        ),

        -- Reevaluaciones que no han terminado.

        EXISTS (

            SELECT 1

            FROM public.reevaluaciones_comportamiento r

            WHERE (

                r.id_animal = OLD.id_animal

                OR r.id_incidencia IN (

                    SELECT id_incidencia

                    FROM incidencias_ficha

                )

            )

            AND r.estado IN (
                'pendiente',
                'en_revision'
            )

        ),

        -- Notificaciones Firebase en procesamiento.

        EXISTS (

            SELECT 1

            FROM public.notificaciones n

            WHERE n.estado_envio = 'procesando'

              AND (

                  n.id_incidencia IN (

                      SELECT id_incidencia

                      FROM incidencias_ficha

                  )

                  OR n.id_avistamiento IN (

                      SELECT id_avistamiento

                      FROM avistamientos_ficha

                  )

              )

        ),

        -- Avisos Telegram reclamados pero sin finalizar.

        EXISTS (

            SELECT 1

            FROM public.sincronizaciones_incidencias s

            WHERE s.servicio = 'telegram'

              AND s.estado = 'reclamado'

              AND s.id_incidencia IN (

                  SELECT id_incidencia

                  FROM incidencias_ficha

              )

        ),

        -- Bloqueo conservador de analisis Gemini.
        --
        -- Los analisis pueden incluir fotografias de
        -- varios animales candidatos. Actualmente no
        -- se almacena la lista completa de candidatos
        -- entregada al proveedor externo.

        EXISTS (

            SELECT 1

            FROM public.registros_interoperabilidad r

            WHERE r.servicio = 'Gemini'

              AND r.operacion =
                  'identificar_fotografia'

              AND r.resultado = 'en_curso'

        )

    INTO

        v_incidencias_activas,

        v_reevaluaciones_pendientes,

        v_fcm_procesando,

        v_telegram_procesando,

        v_gemini_procesando;


    -- =================================================
    -- Rechazar operaciones pendientes.
    -- =================================================

    IF v_incidencias_activas THEN

        RAISE EXCEPTION
            'No se puede eliminar la ficha porque tiene incidencias activas.'
            USING ERRCODE = '22023';

    END IF;


    IF v_reevaluaciones_pendientes THEN

        RAISE EXCEPTION
            'No se puede eliminar la ficha porque tiene reevaluaciones pendientes.'
            USING ERRCODE = '22023';

    END IF;


    IF v_fcm_procesando THEN

        RAISE EXCEPTION
            'Existen notificaciones Firebase en procesamiento.'
            USING ERRCODE = '55000';

    END IF;


    IF v_telegram_procesando THEN

        RAISE EXCEPTION
            'Existen avisos de Telegram en procesamiento.'
            USING ERRCODE = '55000';

    END IF;


    IF v_gemini_procesando THEN

        RAISE EXCEPTION
            'Existe un analisis fotografico en curso. Intenta eliminar la ficha cuando finalice.'
            USING ERRCODE = '55000';

    END IF;


    RETURN NEW;

END;

$function$;


ALTER FUNCTION
    privado.validar_eliminacion_sin_operaciones_pendientes()
OWNER TO postgres;


REVOKE ALL

ON FUNCTION
    privado.validar_eliminacion_sin_operaciones_pendientes()

FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 2. INSTALAR TRIGGER DE VALIDACION DE ELIMINACION
-- =====================================================

DROP TRIGGER IF EXISTS
    trg_validar_eliminacion_sin_operaciones_pendientes
ON public.animales;


CREATE TRIGGER
    trg_validar_eliminacion_sin_operaciones_pendientes

BEFORE UPDATE OF eliminado

ON public.animales

FOR EACH ROW

WHEN (

    OLD.eliminado IS FALSE

    AND NEW.eliminado IS TRUE

)

EXECUTE FUNCTION
    privado.validar_eliminacion_sin_operaciones_pendientes();


-- =====================================================
-- 3. PROTEGER RECLAMACIONES DE NOTIFICACIONES FCM
--
-- Adquirir los bloqueos de las fichas relacionadas
-- antes de iniciar o recuperar un procesamiento.
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.proteger_reclamo_notificacion_fcm()

RETURNS trigger

LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''

AS $function$

BEGIN

    IF NEW.estado_envio = 'procesando' THEN

        PERFORM privado.proteger_incidencia_escritura(
            NEW.id_incidencia
        );

        PERFORM privado.proteger_avistamiento_escritura(
            NEW.id_avistamiento
        );

    END IF;

    RETURN NEW;

END;

$function$;


ALTER FUNCTION
    privado.proteger_reclamo_notificacion_fcm()
OWNER TO postgres;


REVOKE ALL

ON FUNCTION
    privado.proteger_reclamo_notificacion_fcm()

FROM PUBLIC, anon, authenticated, service_role;


DROP TRIGGER IF EXISTS
    trg_proteger_reclamo_notificacion_fcm
ON public.notificaciones;


CREATE TRIGGER
    trg_proteger_reclamo_notificacion_fcm

BEFORE INSERT OR UPDATE OF

    estado_envio,

    id_incidencia,

    id_avistamiento

ON public.notificaciones

FOR EACH ROW

EXECUTE FUNCTION
    privado.proteger_reclamo_notificacion_fcm();


-- =====================================================
-- 4. PROTEGER RECLAMACIONES DE SERVICIOS EXTERNOS
--
-- Solo protege nuevas reclamaciones.
--
-- Los resultados de envios ya realizados pueden
-- seguir registrandose para conservar la auditoria.
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.proteger_reclamo_sincronizacion_incidencia()

RETURNS trigger

LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''

AS $function$

BEGIN

    IF NEW.servicio IN ('telegram', 'fcm')

       AND NEW.estado = 'reclamado' THEN

        PERFORM privado.proteger_incidencia_escritura(
            NEW.id_incidencia
        );

    END IF;

    RETURN NEW;

END;

$function$;


ALTER FUNCTION
    privado.proteger_reclamo_sincronizacion_incidencia()
OWNER TO postgres;


REVOKE ALL

ON FUNCTION
    privado.proteger_reclamo_sincronizacion_incidencia()

FROM PUBLIC, anon, authenticated, service_role;


DROP TRIGGER IF EXISTS
    trg_proteger_reclamo_sincronizacion_incidencia
ON public.sincronizaciones_incidencias;


CREATE TRIGGER
    trg_proteger_reclamo_sincronizacion_incidencia

BEFORE INSERT OR UPDATE OF

    estado,

    servicio,

    id_incidencia

ON public.sincronizaciones_incidencias

FOR EACH ROW

EXECUTE FUNCTION
    privado.proteger_reclamo_sincronizacion_incidencia();


-- =====================================================
-- 5. MANTENER DESHABILITADA LA ELIMINACION
--
-- Se habilitara despues de aprobar las pruebas
-- especificas de eliminacion.
-- =====================================================

REVOKE ALL

ON FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)

FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 6. ACTUALIZAR CACHE DE POSTGREST
-- =====================================================

NOTIFY pgrst, 'reload schema';

COMMIT;