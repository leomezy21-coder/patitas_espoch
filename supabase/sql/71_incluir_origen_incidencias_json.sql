-- =====================================================
-- PATITAS ESPOCH
-- 71_incluir_origen_incidencias_json.sql
--
-- Incluir el origen manual o automatico de las
-- incidencias en las respuestas JSON.
--
-- Requiere el script 70.
-- =====================================================

BEGIN;

CREATE OR REPLACE FUNCTION privado.incidencia_json(
    p_id_incidencia uuid
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$

    SELECT jsonb_build_object(

        'id_incidencia', i.id_incidencia,

        'id_animal', i.id_animal,

        'nombre_animal', a.nombre,

        'identificador_animal', a.identificador,

        'especie_animal', a.especie,

        'id_avistamiento', i.id_avistamiento,

        -- Nuevo campo incorporado en el script 70.
        'generada_automaticamente',
            i.generada_automaticamente,

        'id_usuario_reporta', CASE

            WHEN (
                i.id_usuario_reporta = auth.uid()
                AND privado.es_usuario_activo()
            )
            OR privado.es_personal_autorizado()

            THEN i.id_usuario_reporta

            ELSE NULL

        END,

        'id_usuario_responsable', CASE

            WHEN i.id_usuario_responsable IS NULL
                THEN NULL

            WHEN privado.es_personal_autorizado()
                OR (
                    i.id_usuario_responsable = auth.uid()
                    AND privado.es_usuario_activo()
                )
                THEN i.id_usuario_responsable

            ELSE NULL

        END,

        'nombre_usuario_responsable', CASE

            WHEN i.id_usuario_responsable IS NULL
                THEN NULL

            WHEN privado.es_personal_autorizado()
                OR (
                    i.id_usuario_responsable = auth.uid()
                    AND privado.es_usuario_activo()
                )

                THEN coalesce(
                    nullif(btrim(pr.nombre_completo), ''),
                    'Personal autorizado'
                )

            ELSE 'Personal autorizado'

        END,

        'id_zona', i.id_zona,

        'zona', z.nombre,

        'tipo', i.tipo,

        'descripcion', i.descripcion,

        'latitud', CASE

            WHEN i.ubicacion IS NULL THEN NULL

            ELSE extensions.ST_Y(
                i.ubicacion::extensions.geometry
            )::double precision

        END,

        'longitud', CASE

            WHEN i.ubicacion IS NULL THEN NULL

            ELSE extensions.ST_X(
                i.ubicacion::extensions.geometry
            )::double precision

        END,

        'estado', i.estado,

        'fecha_registro', i.fecha_registro,

        'fecha_actualizacion', i.fecha_actualizacion,

        'fecha_resolucion', i.fecha_resolucion,

        'historial', coalesce(

            (

                SELECT jsonb_agg(

                    jsonb_build_object(

                        'id_historial',
                            h.id_historial,

                        'id_incidencia',
                            h.id_incidencia,

                        'estado_anterior',
                            h.estado_anterior,

                        'estado_nuevo',
                            h.estado_nuevo,

                        'cambiado_por', CASE

                            WHEN (
                                h.cambiado_por = auth.uid()
                                AND privado.es_usuario_activo()
                            )

                            OR privado.es_personal_autorizado()

                            THEN h.cambiado_por

                            ELSE NULL

                        END,

                        'nombre_cambiado_por', CASE

                            WHEN h.cambiado_por = auth.uid()

                                AND privado.es_usuario_activo()

                                THEN coalesce(
                                    nullif(
                                        btrim(pu.nombre_completo),
                                        ''
                                    ),
                                    'Tu cuenta'
                                )

                            WHEN privado.es_personal_autorizado()

                                THEN coalesce(
                                    nullif(
                                        btrim(pu.nombre_completo),
                                        ''
                                    ),
                                    'Usuario institucional'
                                )

                            WHEN h.estado_anterior IS NULL

                                THEN 'Reporte inicial'

                            ELSE 'Personal autorizado'

                        END,

                        'fecha_cambio',
                            h.fecha_cambio

                    )

                    ORDER BY
                        h.fecha_cambio ASC,
                        h.id_historial ASC

                )

                FROM public.historial_estados_incidencias h

                LEFT JOIN public.perfiles_usuario pu
                    ON pu.id_usuario = h.cambiado_por

                WHERE h.id_incidencia = i.id_incidencia

            ),

            '[]'::jsonb

        )

    )

    FROM public.incidencias i

    LEFT JOIN public.animales a
        ON a.id_animal = i.id_animal

    LEFT JOIN public.zonas z
        ON z.id_zona = i.id_zona

    LEFT JOIN public.perfiles_usuario pr
        ON pr.id_usuario = i.id_usuario_responsable

    WHERE i.id_incidencia = p_id_incidencia;

$function$;

-- Mantener deshabilitada la eliminacion de fichas.

REVOKE ALL
ON FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)
FROM PUBLIC, anon, authenticated, service_role;

NOTIFY pgrst, 'reload schema';

COMMIT;