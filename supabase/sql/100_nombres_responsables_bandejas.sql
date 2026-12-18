-- Nombres de responsables actuales para las bandejas de revision.
-- Instalar despues de las funciones de permisos y del SQL 98.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE OR REPLACE FUNCTION public.obtener_responsables_bandeja_animal(
    p_ids_animales uuid[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $funcion$
DECLARE
    v_resultado jsonb;
BEGIN
    PERFORM privado.exigir_rol_animal(auth.uid(), ARRAY[2, 3]::smallint[]);
    IF p_ids_animales IS NULL OR cardinality(p_ids_animales) > 100 THEN
        RAISE EXCEPTION 'La consulta admite hasta 100 fichas.'
            USING ERRCODE = '22023';
    END IF;

    -- No admite IDs de usuarios como entrada. Solo devuelve los responsables
    -- actuales de las fichas visibles para el solicitante.
    SELECT coalesce(jsonb_object_agg(r.id_usuario::text, r.nombre), '{}'::jsonb)
      INTO v_resultado
      FROM (
        SELECT DISTINCT p.id_usuario,
               coalesce(nullif(btrim(p.nombre_completo), ''),
                        'Usuario sin nombre registrado') AS nombre
        FROM public.animales a
        JOIN public.perfiles_usuario p ON p.id_usuario = a.revision_asignada_a
        WHERE a.id_animal = ANY(p_ids_animales)
          AND privado.puede_ver_ficha_animal(a.id_animal)
      ) r;
    RETURN v_resultado;
END;
$funcion$;

REVOKE ALL ON FUNCTION public.obtener_responsables_bandeja_animal(uuid[])
    FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.obtener_responsables_bandeja_animal(uuid[])
    TO authenticated;

DO $verificacion$
BEGIN
    IF has_function_privilege('anon',
        'public.obtener_responsables_bandeja_animal(uuid[])', 'EXECUTE')
       OR has_function_privilege('service_role',
        'public.obtener_responsables_bandeja_animal(uuid[])', 'EXECUTE')
       OR NOT has_function_privilege('authenticated',
        'public.obtener_responsables_bandeja_animal(uuid[])', 'EXECUTE') THEN
        RAISE EXCEPTION 'Permisos incorrectos en RPC de responsables de bandeja.';
    END IF;
END;
$verificacion$;
COMMIT;
