BEGIN;

CREATE OR REPLACE FUNCTION public.obtener_resumen_incidencias_sheets()
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
    v_resultado jsonb;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE insufficient_privilege;
    END IF;

    PERFORM privado.exigir_rol_animal(
        auth.uid(),
        ARRAY[3]::smallint[]
    );

    SELECT coalesce(
        jsonb_agg(
            jsonb_build_object(
                'id', i.id_incidencia,
                'animal', coalesce(a.nombre, 'Sin nombre'),
                'tipo', i.tipo,
                'zona', coalesce(z.nombre, 'Sin zona'),
                'fecha', to_char(
                    i.fecha_registro AT TIME ZONE 'America/Guayaquil',
                    'DD/MM/YYYY HH24:MI'
                ),
                'estado', i.estado
            )
            ORDER BY i.fecha_registro DESC, i.id_incidencia
        ),
        '[]'::jsonb
    )
    INTO v_resultado
    FROM public.incidencias i
    LEFT JOIN public.animales a
        ON a.id_animal = i.id_animal
    LEFT JOIN public.zonas z
        ON z.id_zona = i.id_zona
    WHERE privado.referencia_animal_no_eliminada(i.id_animal)
      AND privado.referencia_avistamiento_no_eliminada(i.id_avistamiento);

    RETURN v_resultado;
END;
$$;

REVOKE ALL ON FUNCTION
    public.obtener_resumen_incidencias_sheets()
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE ON FUNCTION
    public.obtener_resumen_incidencias_sheets()
TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
