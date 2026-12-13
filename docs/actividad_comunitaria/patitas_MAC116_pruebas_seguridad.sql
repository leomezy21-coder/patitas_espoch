-- MAC-11.6.1: prueba de aislamiento con usuarios existentes, sin exponer sus IDs.
-- Ejecutar todo el bloque como administrador SQL, preferiblemente en pruebas.
BEGIN;
DO $seleccion$
DECLARE
    usuario_a uuid;
    usuario_b uuid;
    reporte_a uuid;
BEGIN
    SELECT v.id_usuario, v.id_avistamiento INTO usuario_a, reporte_a
    FROM public.avistamientos v
    JOIN public.animales a ON a.id_animal = v.id_animal
    JOIN public.perfiles_usuario p ON p.id_usuario = v.id_usuario
    WHERE p.activo IS TRUE AND p.id_rol IN (1,2,3)
      AND a.eliminado IS FALSE
      AND (a.activo IS TRUE OR a.registrado_por = v.id_usuario OR p.id_rol IN (2,3))
      AND EXISTS (SELECT 1 FROM public.fotografias f
                  WHERE f.id_avistamiento = v.id_avistamiento AND trim(f.url_fotografia) <> '')
    ORDER BY (p.id_rol = 1) DESC, v.fecha_avistamiento DESC LIMIT 1;
    IF usuario_a IS NULL THEN
        RAISE EXCEPTION 'No se encontro un avistamiento fotografiado disponible.';
    END IF;
    SELECT p.id_usuario INTO usuario_b FROM public.perfiles_usuario p
    WHERE p.activo IS TRUE AND p.id_rol IN (1,2,3) AND p.id_usuario <> usuario_a
    ORDER BY (p.id_rol = 1) DESC LIMIT 1;
    IF usuario_b IS NULL THEN
        RAISE EXCEPTION 'No se encontro un segundo usuario activo.';
    END IF;
    PERFORM set_config('mac.usuario_a', usuario_a::text, true);
    PERFORM set_config('mac.usuario_b', usuario_b::text, true);
    PERFORM set_config('mac.reporte_a', reporte_a::text, true);
END;
$seleccion$;
SET LOCAL ROLE authenticated;
DO $pruebas$
DECLARE
    usuario_a uuid := current_setting('mac.usuario_a')::uuid;
    usuario_b uuid := current_setting('mac.usuario_b')::uuid;
    reporte_a uuid := current_setting('mac.reporte_a')::uuid;
    resultado jsonb;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', usuario_a::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', usuario_a, 'role', 'authenticated')::text, true);
    resultado := public.patitas_fotos_mis_avistamientos(ARRAY[reporte_a]);
    IF coalesce(resultado ->> reporte_a::text, '') = '' THEN
        RAISE EXCEPTION 'PRUEBA 1 FALLIDA: el propietario no recupera su fotografia.';
    END IF;
    RAISE NOTICE 'PRUEBA 1 SUPERADA: fotografia propia disponible.';
    PERFORM set_config('request.jwt.claim.sub', usuario_b::text, true);
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', usuario_b, 'role', 'authenticated')::text, true);
    resultado := public.patitas_fotos_mis_avistamientos(ARRAY[reporte_a]);
    IF resultado IS DISTINCT FROM '{}'::jsonb THEN
        RAISE EXCEPTION 'PRUEBA 2 FALLIDA: acceso a fotografia ajena.';
    END IF;
    RAISE NOTICE 'PRUEBA 2 SUPERADA: aislamiento entre usuarios.';
    resultado := public.patitas_fotos_mis_avistamientos(ARRAY[]::uuid[]);
    IF resultado IS DISTINCT FROM '{}'::jsonb THEN
        RAISE EXCEPTION 'PRUEBA 3 FALLIDA: respuesta vacia incorrecta.';
    END IF;
    RAISE NOTICE 'PRUEBA 3 SUPERADA: lista vacia controlada.';
    BEGIN
        PERFORM public.patitas_fotos_mis_avistamientos(array_fill(reporte_a, ARRAY[101]));
        RAISE EXCEPTION 'PRUEBA 4 FALLIDA: lote superior al limite permitido.';
    EXCEPTION WHEN SQLSTATE '22023' THEN
        RAISE NOTICE 'PRUEBA 4 SUPERADA: limite de identificadores protegido.';
    END;
    RAISE NOTICE 'MAC-11: TODAS LAS PRUEBAS SUPERADAS.';
END;
$pruebas$;
RESET ROLE;
ROLLBACK;
