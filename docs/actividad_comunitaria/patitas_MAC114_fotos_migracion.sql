-- MAC-11.4: acceso a evidencia fotografica de avistamientos propios.
-- Ejecutar una sola vez, preferiblemente primero en un entorno de pruebas.
-- No modifica tablas, datos, politicas RLS ni RPC existentes.
BEGIN;
CREATE FUNCTION public.patitas_fotos_mis_avistamientos(p_ids uuid[])
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
    v_usuario uuid := auth.uid();
    v_rol smallint;
    v_resultado jsonb;
BEGIN
    IF v_usuario IS NULL THEN
        RAISE EXCEPTION 'Se requiere una sesion autenticada.' USING ERRCODE = '42501';
    END IF;
    -- Mismo control de rol que obtener_avistamiento y listar_avistamientos_recientes.
    v_rol := privado.exigir_rol_animal(v_usuario, ARRAY[1,2,3]::smallint[]);
    IF p_ids IS NULL OR cardinality(p_ids) > 100 THEN
        RAISE EXCEPTION 'Se requiere un lote de hasta 100 identificadores.' USING ERRCODE = '22023';
    END IF;
    IF cardinality(p_ids) = 0 THEN
        RETURN '{}'::jsonb;
    END IF;
    SELECT coalesce(jsonb_object_agg(
        v.id_avistamiento::text,
        privado.avistamiento_json(v.id_avistamiento)->'url_fotografia'
    ), '{}'::jsonb)
    INTO v_resultado
    FROM public.avistamientos v
    JOIN public.animales a ON a.id_animal = v.id_animal
    WHERE v.id_usuario = v_usuario
      AND v.id_avistamiento = ANY(p_ids)
      AND a.eliminado IS FALSE
      AND (a.activo OR a.registrado_por = v_usuario OR v_rol IN (2,3));
    RETURN v_resultado;
END;
$function$;
REVOKE ALL ON FUNCTION public.patitas_fotos_mis_avistamientos(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.patitas_fotos_mis_avistamientos(uuid[]) TO authenticated;
DO $verificar$
BEGIN
    IF has_function_privilege('anon', 'public.patitas_fotos_mis_avistamientos(uuid[])', 'EXECUTE')
       OR NOT has_function_privilege('authenticated', 'public.patitas_fotos_mis_avistamientos(uuid[])', 'EXECUTE') THEN
        RAISE EXCEPTION 'Permisos de ejecucion inesperados.';
    END IF;
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.fotografias'::regclass) THEN
        RAISE EXCEPTION 'RLS de fotografias no esta activo.';
    END IF;
END;
$verificar$;
NOTIFY pgrst, 'reload schema';
COMMIT;
