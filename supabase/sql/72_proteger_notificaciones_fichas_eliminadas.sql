-- =====================================================
-- PATITAS ESPOCH
-- 72_proteger_notificaciones_fichas_eliminadas.sql
--
-- Proteccion de notificaciones y cola FCM.
-- Requiere los scripts 66 al 71.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. Verificar referencias de incidencias y avistamientos
-- =====================================================

CREATE OR REPLACE FUNCTION privado.notificacion_referencia_vigente(
    p_id_incidencia uuid,
    p_id_avistamiento uuid
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$

    SELECT
        (
            p_id_incidencia IS NULL

            OR EXISTS (
                SELECT 1
                FROM public.incidencias i
                WHERE i.id_incidencia = p_id_incidencia

                  AND privado.referencia_animal_no_eliminada(
                      i.id_animal
                  )

                  AND privado.referencia_avistamiento_no_eliminada(
                      i.id_avistamiento
                  )
            )
        )

        AND privado.referencia_avistamiento_no_eliminada(
            p_id_avistamiento
        );

$function$;

ALTER FUNCTION privado.notificacion_referencia_vigente(
    uuid, uuid
)
OWNER TO postgres;

REVOKE ALL
ON FUNCTION privado.notificacion_referencia_vigente(
    uuid, uuid
)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE
ON FUNCTION privado.notificacion_referencia_vigente(
    uuid, uuid
)
TO authenticated;


-- =====================================================
-- 2. Ocultar notificaciones de fichas eliminadas
-- =====================================================

DO $validacion$
BEGIN

    IF NOT EXISTS (
        SELECT 1
        FROM pg_class c
        JOIN pg_namespace n
            ON n.oid = c.relnamespace
        WHERE n.nspname = 'public'
          AND c.relname = 'notificaciones'
          AND c.relrowsecurity IS TRUE
    ) THEN

        RAISE EXCEPTION
            'La tabla notificaciones debe tener RLS habilitado.';

    END IF;

END;
$validacion$;


DROP POLICY IF EXISTS
    excluir_notificaciones_animales_eliminados
ON public.notificaciones;

CREATE POLICY
    excluir_notificaciones_animales_eliminados
ON public.notificaciones
AS RESTRICTIVE
FOR SELECT
TO authenticated
USING (
    privado.notificacion_referencia_vigente(
        id_incidencia,
        id_avistamiento
    )
);


-- =====================================================
-- 3. Impedir nuevas notificaciones de fichas eliminadas
-- =====================================================

CREATE OR REPLACE FUNCTION
    privado.proteger_referencias_notificacion()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

BEGIN

    IF NOT privado.notificacion_referencia_vigente(
        NEW.id_incidencia,
        NEW.id_avistamiento
    ) THEN

        RAISE EXCEPTION
            'La notificacion esta relacionada con una ficha no disponible.'
            USING ERRCODE = '42501';

    END IF;

    RETURN NEW;

END;

$function$;

ALTER FUNCTION
    privado.proteger_referencias_notificacion()
OWNER TO postgres;

REVOKE ALL
ON FUNCTION privado.proteger_referencias_notificacion()
FROM PUBLIC, anon, authenticated, service_role;


DROP TRIGGER IF EXISTS
    trg_proteger_referencias_notificacion
ON public.notificaciones;

CREATE TRIGGER trg_proteger_referencias_notificacion

BEFORE INSERT OR UPDATE OF
    id_incidencia,
    id_avistamiento

ON public.notificaciones

FOR EACH ROW

EXECUTE FUNCTION
    privado.proteger_referencias_notificacion();


-- =====================================================
-- 4. Actualizar las funciones existentes
--
-- Se conservan:
--   - Los limites de reintentos.
--   - La recuperacion por expiracion del lease.
--   - Los bloqueos SKIP LOCKED.
--   - La bitacora de reclamaciones.
--   - Los permisos del usuario.
--   - Las firmas de las RPC.
-- =====================================================

DO $patch$

DECLARE

    r record;
    v_oid regprocedure;
    v_definicion text;
    v_coincidencias integer;
    v_patron text;

BEGIN

    FOR r IN

        SELECT *
        FROM (
            VALUES

            -- 4.1. Reclamacion atomica de notificaciones FCM.

            (
                'privado.reclamar_notificaciones_fcm_pendientes(uuid,integer,integer)',

$old$WHERE n.id_incidencia = p_id_incidencia
      AND n.estado_envio IN ('pendiente', 'error', 'procesando')$old$,

$new$WHERE n.id_incidencia = p_id_incidencia
      AND privado.notificacion_referencia_vigente(
          n.id_incidencia,
          n.id_avistamiento
      )
      AND n.estado_envio IN ('pendiente', 'error', 'procesando')$new$
            ),

            -- 4.2. Recuperacion de intentos agotados.

            (
                'public.listar_incidencias_fcm_elegibles(integer,integer,integer)',

$old$WHERE n.id_incidencia IS NOT NULL
     AND n.estado_envio IN ('error', 'procesando')$old$,

$new$WHERE n.id_incidencia IS NOT NULL
     AND privado.notificacion_referencia_vigente(
         n.id_incidencia,
         n.id_avistamiento
     )
     AND n.estado_envio IN ('error', 'procesando')$new$
            ),

            -- 4.3. Listado de incidencias para Cron.

            (
                'public.listar_incidencias_fcm_elegibles(integer,integer,integer)',

$old$WHERE n.id_incidencia IS NOT NULL
      AND n.estado_envio IN ('pendiente', 'error', 'procesando')$old$,

$new$WHERE n.id_incidencia IS NOT NULL
      AND privado.notificacion_referencia_vigente(
          n.id_incidencia,
          n.id_avistamiento
      )
      AND n.estado_envio IN ('pendiente', 'error', 'procesando')$new$
            ),

            -- 4.4. Marcar una notificacion como leida.

            (
                'public.patitas_marcar_notificacion_leida(uuid)',

$old$AND leida = false;$old$,

$new$AND leida = false
      AND privado.notificacion_referencia_vigente(
          id_incidencia,
          id_avistamiento
      );$new$
            ),

            -- 4.5. Marcar todas las notificaciones como leidas.

            (
                'public.patitas_marcar_todas_leidas()',

$old$AND leida = false;$old$,

$new$AND leida = false
      AND privado.notificacion_referencia_vigente(
          id_incidencia,
          id_avistamiento
      );$new$
            )

        ) AS cambios(firma, anterior, nuevo)

    LOOP

        v_oid := to_regprocedure(r.firma);

        IF v_oid IS NULL THEN

            RAISE EXCEPTION
                'No se encontro la funcion: %',
                r.firma;

        END IF;

               v_definicion := replace(
            pg_get_functiondef(v_oid),
            chr(13),
            ''
        );

        -- Comprobar si la proteccion ya fue instalada,
        -- ignorando diferencias de espacios y saltos de linea.

        IF strpos(
            regexp_replace(
                v_definicion,
                '[[:space:]]+',
                ' ',
                'g'
            ),
            regexp_replace(
                r.nuevo,
                '[[:space:]]+',
                ' ',
                'g'
            )
        ) > 0 THEN

            RAISE NOTICE
                'Proteccion ya aplicada: %',
                r.firma;

            CONTINUE;

        END IF;

        -- Convertir el fragmento original en un patron.
        -- Los puntos y parentesis se interpretan literalmente.

        v_patron := replace(
            replace(
                replace(
                    r.anterior,
                    '.',
                    '[.]'
                ),
                '(',
                '[(]'
            ),
            ')',
            '[)]'
        );

        -- Admitir espacios, tabulaciones y saltos de linea.

        v_patron := regexp_replace(
            v_patron,
            '[[:space:]]+',
            '[[:space:]]+',
            'g'
        );

        -- Contar las coincidencias del fragmento.

        SELECT count(*)::integer
        INTO v_coincidencias
        FROM regexp_matches(
            v_definicion,
            v_patron,
            'g'
        );

        -- Mantener la proteccion contra cambios inesperados.

        IF v_coincidencias <> 1 THEN

            RAISE EXCEPTION
                'Definicion inesperada en %. Coincidencias: %',
                r.firma,
                v_coincidencias;

        END IF;

        -- Aplicar la modificacion sin alterar el resto
        -- de la definicion de la funcion.

        v_definicion := regexp_replace(
            v_definicion,
            v_patron,
            r.nuevo
        );

        EXECUTE v_definicion;
        EXECUTE v_definicion;

        RAISE NOTICE
            'Proteccion aplicada: %',
            r.firma;

    END LOOP;

END;

$patch$;


-- =====================================================
-- 5. RPC de comprobacion previa al despacho FCM
--
-- Esta funcion sera utilizada posteriormente por la
-- Edge Function para comprobar el estado de la ficha
-- antes de enviar una notificacion a Firebase.
-- =====================================================

CREATE OR REPLACE FUNCTION public.incidencia_fcm_disponible(
    p_id_incidencia uuid,
    p_id_notificacion uuid DEFAULT NULL
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$

    SELECT EXISTS (

        SELECT 1

        FROM public.incidencias i

        WHERE i.id_incidencia = p_id_incidencia

          AND privado.notificacion_referencia_vigente(
              i.id_incidencia,
              i.id_avistamiento
          )

          AND (
              p_id_notificacion IS NULL

              OR EXISTS (

                  SELECT 1

                  FROM public.notificaciones n

                  WHERE n.id_notificacion =
                      p_id_notificacion

                    AND n.id_incidencia =
                        i.id_incidencia

                    AND n.estado_envio = 'procesando'

                    AND privado.notificacion_referencia_vigente(
                        n.id_incidencia,
                        n.id_avistamiento
                    )

              )
          )
    );

$function$;

ALTER FUNCTION public.incidencia_fcm_disponible(
    uuid, uuid
)
OWNER TO postgres;

REVOKE ALL
ON FUNCTION public.incidencia_fcm_disponible(
    uuid, uuid
)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE
ON FUNCTION public.incidencia_fcm_disponible(
    uuid, uuid
)
TO service_role;


-- =====================================================
-- 6. Restringir las RPC de despacho al servidor
-- =====================================================

REVOKE ALL
ON FUNCTION public.reclamar_notificaciones_fcm_pendientes(
    uuid, integer, integer
)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.reclamar_notificaciones_fcm_pendientes(
    uuid, integer, integer
)
TO service_role;


REVOKE ALL
ON FUNCTION public.listar_incidencias_fcm_elegibles(
    integer, integer, integer
)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE
ON FUNCTION public.listar_incidencias_fcm_elegibles(
    integer, integer, integer
)
TO service_role;


-- =====================================================
-- 7. Mantener deshabilitada la eliminacion de fichas
-- =====================================================

REVOKE ALL
ON FUNCTION public.eliminar_ficha_animal(
    uuid, text, text
)
FROM PUBLIC, anon, authenticated, service_role;


NOTIFY pgrst, 'reload schema';

COMMIT;