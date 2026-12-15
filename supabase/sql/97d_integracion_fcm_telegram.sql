-- 97D: proteccion de referencias directas; revision interna, FCM/Telegram de incidencias.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE OR REPLACE FUNCTION privado.validar_archivado_animal(p_id_animal uuid)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$
 BEGIN

     -- Compartir el bloqueo de las operaciones Gemini.

     PERFORM pg_catalog.pg_advisory_xact_lock(
         71313001
     );

     -- Incidencias activas.

     IF EXISTS (
         SELECT 1
         FROM public.incidencias i
         WHERE i.estado IN (
             'reportada',
             'en_atencion'
         )
         AND (
             i.id_animal = p_id_animal
             OR EXISTS (
                 SELECT 1
                 FROM public.avistamientos a
                 WHERE a.id_avistamiento = i.id_avistamiento
                   AND a.id_animal = p_id_animal
             )
         )
     ) THEN

         RAISE EXCEPTION
             'No se puede archivar la ficha porque tiene incidencias activas.'
             USING ERRCODE = '22023';

     END IF;


     -- Reevaluaciones pendientes.

     IF EXISTS (
         SELECT 1
         FROM public.reevaluaciones_comportamiento r
         WHERE r.estado IN (
             'pendiente',
             'en_revision'
         )
         AND (
             r.id_animal = p_id_animal
             OR EXISTS (
                 SELECT 1
                 FROM public.incidencias i
                 WHERE i.id_incidencia = r.id_incidencia
                 AND (
                     i.id_animal = p_id_animal
                     OR EXISTS (
                         SELECT 1
                         FROM public.avistamientos a
                         WHERE a.id_avistamiento = i.id_avistamiento
                           AND a.id_animal = p_id_animal
                     )
                 )
             )
         )
     ) THEN

         RAISE EXCEPTION
             'No se puede archivar la ficha porque tiene reevaluaciones pendientes.'
             USING ERRCODE = '22023';

     END IF;


     -- Notificaciones Firebase en procesamiento.

     IF EXISTS (
         SELECT 1
         FROM public.notificaciones n
         WHERE n.estado_envio = 'procesando'
         AND (
             n.id_animal = p_id_animal OR
             EXISTS (
                 SELECT 1
                 FROM public.avistamientos a
                 WHERE a.id_avistamiento = n.id_avistamiento
                   AND a.id_animal = p_id_animal
             )
             OR EXISTS (
                 SELECT 1
                 FROM public.incidencias i
                 WHERE i.id_incidencia = n.id_incidencia
                 AND (
                     i.id_animal = p_id_animal
                     OR EXISTS (
                         SELECT 1
                         FROM public.avistamientos a
                         WHERE a.id_avistamiento = i.id_avistamiento
                           AND a.id_animal = p_id_animal
                     )
                 )
             )
         )
     ) THEN

         RAISE EXCEPTION
             'Existen notificaciones Firebase en procesamiento.'
             USING ERRCODE = '55000';

     END IF;


     -- Sincronizaciones Telegram pendientes.

     IF EXISTS (
         SELECT 1
         FROM public.sincronizaciones_incidencias s
         JOIN public.incidencias i
           ON i.id_incidencia = s.id_incidencia
         WHERE s.servicio = 'telegram'
           AND s.estado = 'reclamado'
           AND (
               i.id_animal = p_id_animal
               OR EXISTS (
                   SELECT 1
                   FROM public.avistamientos a
                   WHERE a.id_avistamiento = i.id_avistamiento
                     AND a.id_animal = p_id_animal
               )
           )
     ) THEN

         RAISE EXCEPTION
             'Existen avisos Telegram en procesamiento.'
             USING ERRCODE = '55000';

     END IF;


     -- Proteccion conservadora de Gemini.
     -- Se mantiene hasta disponer de candidatos individuales.

     IF EXISTS (
         SELECT 1
         FROM public.registros_interoperabilidad r
         WHERE r.servicio = 'Gemini'
           AND r.operacion = 'identificar_fotografia'
           AND r.resultado = 'en_curso'
     ) THEN

         RAISE EXCEPTION
             'Existe un analisis fotografico en curso. Intenta nuevamente cuando finalice.'
             USING ERRCODE = '55000';

     END IF;

 END;
 $function$;

CREATE OR REPLACE FUNCTION privado.validar_eliminacion_sin_operaciones_pendientes()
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

                   n.id_animal = OLD.id_animal OR n.id_incidencia IN (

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

CREATE OR REPLACE FUNCTION privado.proteger_reclamo_notificacion_fcm()
  RETURNS trigger
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$

 BEGIN

     IF NEW.estado_envio = 'procesando' THEN
         IF NEW.tipo_evento_revision IS NOT NULL THEN
             RAISE EXCEPTION 'Las notificaciones de revision son internas.' USING ERRCODE = '22023';
         END IF;
         IF NEW.id_animal IS NOT NULL THEN
             PERFORM 1 FROM public.animales a
             WHERE a.id_animal = NEW.id_animal AND NOT a.eliminado AND a.activo
             FOR SHARE;
             IF NOT FOUND THEN
                 RAISE EXCEPTION 'Ficha no disponible para envio FCM.' USING ERRCODE = '42501';
             END IF;
         END IF;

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

CREATE OR REPLACE FUNCTION privado.proteger_actualizacion_notificacion()
  RETURNS trigger
  LANGUAGE plpgsql
  SET search_path TO ''
 AS $function$
 BEGIN
   IF current_user = 'authenticated' THEN
     IF OLD.id_usuario IS DISTINCT FROM auth.uid() THEN
       RAISE EXCEPTION 'Solo puedes actualizar tus propias notificaciones.'
         USING ERRCODE = '42501';
     END IF;

     IF NEW.id_notificacion IS DISTINCT FROM OLD.id_notificacion
        OR NEW.id_usuario IS DISTINCT FROM OLD.id_usuario
        OR NEW.id_animal IS DISTINCT FROM OLD.id_animal
        OR NEW.tipo_evento_revision IS DISTINCT FROM OLD.tipo_evento_revision
        OR NEW.ciclo_revision IS DISTINCT FROM OLD.ciclo_revision
        OR NEW.version_ficha IS DISTINCT FROM OLD.version_ficha
        OR NEW.id_incidencia IS DISTINCT FROM OLD.id_incidencia
        OR NEW.id_avistamiento IS DISTINCT FROM OLD.id_avistamiento
        OR NEW.titulo IS DISTINCT FROM OLD.titulo
        OR NEW.mensaje IS DISTINCT FROM OLD.mensaje
        OR NEW.estado_envio IS DISTINCT FROM OLD.estado_envio
        OR NEW.fecha_envio IS DISTINCT FROM OLD.fecha_envio THEN
       RAISE EXCEPTION 'Solo se permite actualizar el estado de lectura (leida) de la notificacion.'
         USING ERRCODE = '42501';
     END IF;
   END IF;

   RETURN NEW;
 END $function$;

CREATE OR REPLACE FUNCTION public.incidencia_fcm_disponible(p_id_incidencia uuid, p_id_notificacion uuid DEFAULT NULL::uuid)
  RETURNS boolean
  LANGUAGE sql
  STABLE SECURITY DEFINER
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
                     AND n.tipo_evento_revision IS NULL
                     AND (n.id_animal IS NULL OR EXISTS (
                         SELECT 1 FROM public.animales a
                         WHERE a.id_animal = n.id_animal AND a.activo AND NOT a.eliminado
                     ))

                     AND privado.notificacion_referencia_vigente(
                         n.id_incidencia,
                         n.id_avistamiento
                     )

               )
           )
     );

 $function$;

REVOKE ALL ON FUNCTION privado.validar_archivado_animal(uuid), privado.validar_eliminacion_sin_operaciones_pendientes(), privado.proteger_reclamo_notificacion_fcm(), privado.proteger_actualizacion_notificacion() FROM PUBLIC, anon, authenticated, service_role;
COMMIT;
