-- =====================================================
-- PATITAS ESPOCH
-- 64_desarchivar_ficha_animal.sql
-- Restauracion administrativa de fichas archivadas.
-- Requiere los scripts 02 y 36.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. AMPLIAR LA BITACORA DE ARCHIVADO
-- =====================================================

ALTER TABLE public.bitacora_archivo_animales
    ADD COLUMN desarchivado_por uuid
        REFERENCES public.perfiles_usuario(id_usuario),
    ADD COLUMN fecha_desarchivo timestamptz;

-- El responsable y la fecha deben registrarse juntos.

ALTER TABLE public.bitacora_archivo_animales
    ADD CONSTRAINT bitacora_desarchivo_consistente
    CHECK (
        (
            desarchivado_por IS NULL
            AND fecha_desarchivo IS NULL
        )
        OR
        (
            desarchivado_por IS NOT NULL
            AND fecha_desarchivo IS NOT NULL
        )
    );

-- =====================================================
-- 2. RPC PARA DESARCHIVAR FICHAS
-- =====================================================

CREATE OR REPLACE FUNCTION public.desarchivar_ficha_animal(
    p_id_animal uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE
    v_usuario uuid := auth.uid();
    v_activo boolean;
    v_archivo public.bitacora_archivo_animales%ROWTYPE;

BEGIN

    -- Verificar cuenta activa y rol administrador.
    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[3]::smallint[]
    );

    -- Validar el identificador recibido.
    IF p_id_animal IS NULL THEN
        RAISE EXCEPTION 'Selecciona una ficha valida.'
            USING ERRCODE = '22023';
    END IF;

    -- Bloquear la ficha durante la operacion.
    SELECT a.activo
    INTO v_activo
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Animal no encontrado.'
            USING ERRCODE = '22023';
    END IF;

    -- Obtener el ultimo registro de archivado.
    SELECT b.*
    INTO v_archivo
    FROM public.bitacora_archivo_animales b
    WHERE b.id_animal = p_id_animal
    ORDER BY b.id_registro DESC
    LIMIT 1
    FOR UPDATE;

    -- No restaurar fichas inactivas sin archivado.
    IF NOT FOUND THEN
        RAISE EXCEPTION
            'La ficha no tiene un registro de archivado.'
            USING ERRCODE = '22023';
    END IF;

    -- Evitar duplicar una restauracion ya realizada.
    IF v_activo IS TRUE
        AND v_archivo.fecha_desarchivo IS NOT NULL THEN

        RETURN privado.ficha_animal_json(p_id_animal);

    END IF;

    -- Validar el estado antes de restaurar.
    IF v_activo IS DISTINCT FROM FALSE
        OR v_archivo.fecha_desarchivo IS NOT NULL THEN

        RAISE EXCEPTION
            'La ficha no tiene un archivado pendiente de restaurar.'
            USING ERRCODE = '22023';

    END IF;

    -- Reactivar sin modificar otros datos del animal.
    UPDATE public.animales
    SET activo = true
    WHERE id_animal = p_id_animal;

    -- Registrar la restauracion en la bitacora.
    UPDATE public.bitacora_archivo_animales
    SET
        desarchivado_por = v_usuario,
        fecha_desarchivo = clock_timestamp()
    WHERE id_registro = v_archivo.id_registro;

    -- Devolver la ficha actualizada.
    RETURN privado.ficha_animal_json(p_id_animal);

END;

$function$;

-- =====================================================
-- 3. PERMISOS DE SEGURIDAD
-- =====================================================

ALTER FUNCTION public.desarchivar_ficha_animal(uuid)
    OWNER TO postgres;

REVOKE ALL
ON FUNCTION public.desarchivar_ficha_animal(uuid)
FROM PUBLIC, anon, authenticated, service_role;

GRANT EXECUTE
ON FUNCTION public.desarchivar_ficha_animal(uuid)
TO authenticated;

-- =====================================================
-- 4. ACTUALIZAR CACHE DE POSTGREST
-- =====================================================

NOTIFY pgrst, 'reload schema';

COMMIT;