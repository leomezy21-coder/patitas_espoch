-- =====================================================
-- PATITAS ESPOCH
-- 66_eliminar_ficha_animal.sql
-- Preparacion de la eliminacion logica de fichas.
-- Requiere los scripts 36 y 64.
--
-- IMPORTANTE:
-- La RPC permanece deshabilitada para authenticated
-- hasta completar la proteccion de los accesos.
-- =====================================================

BEGIN;

-- =====================================================
-- 1. AMPLIAR LA TABLA ANIMALES
-- =====================================================

ALTER TABLE public.animales
    ADD COLUMN eliminado boolean NOT NULL DEFAULT false,
    ADD COLUMN eliminado_por uuid
        REFERENCES public.perfiles_usuario(id_usuario),
    ADD COLUMN fecha_eliminacion timestamptz,
    ADD COLUMN motivo_eliminacion text;

-- =====================================================
-- 2. RESTRICCIONES DE CONSISTENCIA
-- =====================================================

ALTER TABLE public.animales
    ADD CONSTRAINT animales_eliminacion_consistente
    CHECK (
        (
            eliminado IS FALSE
            AND eliminado_por IS NULL
            AND fecha_eliminacion IS NULL
            AND motivo_eliminacion IS NULL
        )
        OR
        (
            eliminado IS TRUE
            AND activo IS FALSE
            AND eliminado_por IS NOT NULL
            AND fecha_eliminacion IS NOT NULL
            AND motivo_eliminacion IS NOT NULL
            AND motivo_eliminacion ~ '[^[:space:]]'
            AND char_length(motivo_eliminacion)
                BETWEEN 1 AND 500
        )
    );

-- =====================================================
-- 3. RPC DE ELIMINACION LOGICA
-- =====================================================

CREATE OR REPLACE FUNCTION public.eliminar_ficha_animal(
    p_id_animal uuid,
    p_motivo text,
    p_confirmacion text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$

DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

    v_archivo public.bitacora_archivo_animales%ROWTYPE;

    v_motivo text := btrim(p_motivo);

    v_fecha timestamptz;

BEGIN

    -- =================================================
    -- Validar cuenta activa y rol administrador.
    -- =================================================

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[3]::smallint[]
    );

    -- =================================================
    -- Validar los datos recibidos.
    -- =================================================

    IF p_id_animal IS NULL THEN

        RAISE EXCEPTION
            'Selecciona una ficha valida.'
            USING ERRCODE = '22023';

    END IF;

    IF p_confirmacion IS DISTINCT FROM 'ELIMINAR' THEN

        RAISE EXCEPTION
            'Escribe ELIMINAR para confirmar la operacion.'
            USING ERRCODE = '22023';

    END IF;

    IF v_motivo IS NULL
        OR v_motivo !~ '[^[:space:]]' THEN

        RAISE EXCEPTION
            'Debes ingresar el motivo de eliminacion.'
            USING ERRCODE = '22023';

    END IF;

    IF char_length(v_motivo) > 500 THEN

        RAISE EXCEPTION
            'El motivo no puede superar los 500 caracteres.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Bloquear la ficha durante la operacion.
    -- =================================================

    SELECT a.*
    INTO v_animal
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'Animal no encontrado.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Impedir eliminar una ficha ya eliminada.
    -- =================================================

    IF v_animal.eliminado IS TRUE THEN

        RAISE EXCEPTION
            'La ficha ya fue eliminada.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Impedir eliminar una ficha activa.
    -- =================================================

    IF v_animal.activo IS DISTINCT FROM FALSE THEN

        RAISE EXCEPTION
            'Debes archivar la ficha antes de eliminarla.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Verificar que existe un archivado valido.
    -- =================================================

    SELECT b.*
    INTO v_archivo
    FROM public.bitacora_archivo_animales b
    WHERE b.id_animal = p_id_animal
    ORDER BY b.id_registro DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha no tiene un registro de archivado.'
            USING ERRCODE = '22023';

    END IF;

    -- El ultimo archivado no debe estar restaurado.

    IF v_archivo.fecha_desarchivo IS NOT NULL
        OR v_archivo.desarchivado_por IS NOT NULL THEN

        RAISE EXCEPTION
            'La ficha no tiene un archivado valido pendiente.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Registrar la eliminacion logica definitiva.
    -- =================================================

    v_fecha := clock_timestamp();

    UPDATE public.animales
    SET
        activo = false,
        eliminado = true,
        eliminado_por = v_usuario,
        fecha_eliminacion = v_fecha,
        motivo_eliminacion = v_motivo
    WHERE id_animal = p_id_animal;

    -- No se eliminan registros relacionados.
    -- No se ejecuta DELETE sobre ninguna tabla.

    -- =================================================
    -- Devolver la confirmacion de la operacion.
    -- =================================================

    RETURN jsonb_build_object(
        'id_animal', p_id_animal,
        'eliminado', true,
        'activo', false,
        'fecha_eliminacion', v_fecha,
        'mensaje', 'Ficha eliminada correctamente.'
    );

END;

$function$;

-- =====================================================
-- 4. CONFIGURAR LOS PERMISOS
-- =====================================================

ALTER FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)
OWNER TO postgres;

REVOKE ALL
ON FUNCTION public.eliminar_ficha_animal(
    uuid,
    text,
    text
)
FROM PUBLIC, anon, authenticated, service_role;

-- IMPORTANTE:
-- No conceder EXECUTE a authenticated todavia.
-- Se habilitara despues de proteger los demas accesos.

-- =====================================================
-- 5. ACTUALIZAR CACHE DE POSTGREST
-- =====================================================

NOTIFY pgrst, 'reload schema';

COMMIT;