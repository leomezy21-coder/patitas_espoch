-- ============================================================
-- PATITAS ESPOCH
-- 114a: Proteccion de correcciones completadas
-- ============================================================

BEGIN;

CREATE OR REPLACE FUNCTION
    privado.proteger_correccion_animal_completada()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $funcion$
BEGIN
    IF TG_OP = 'TRUNCATE' THEN
        RAISE EXCEPTION
            USING
                ERRCODE = '42501',
                MESSAGE = 'No se permite vaciar el historial de correcciones.';
    END IF;

    IF TG_OP = 'DELETE' THEN
        IF OLD.estado = 'completada' THEN
            RAISE EXCEPTION
                USING
                    ERRCODE = '42501',
                    MESSAGE = 'No se puede eliminar una correccion completada.';
        END IF;

        RETURN OLD;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        IF OLD.estado = 'completada'
           AND NEW IS DISTINCT FROM OLD THEN
            RAISE EXCEPTION
                USING
                    ERRCODE = '42501',
                    MESSAGE = 'No se puede modificar una correccion completada.';
        END IF;

        RETURN NEW;
    END IF;

    RAISE EXCEPTION
        USING
            ERRCODE = '42501',
            MESSAGE = 'Operacion no autorizada sobre correcciones.';
END;
$funcion$;

REVOKE ALL ON FUNCTION
    privado.proteger_correccion_animal_completada()
FROM PUBLIC, anon, authenticated, service_role;

-- Proteccion individual de solicitudes completadas.

DROP TRIGGER IF EXISTS
    proteger_correccion_animal_completada
ON privado.solicitudes_correccion_animal;

CREATE TRIGGER proteger_correccion_animal_completada
BEFORE UPDATE OR DELETE
ON privado.solicitudes_correccion_animal
FOR EACH ROW
EXECUTE FUNCTION
    privado.proteger_correccion_animal_completada();

-- Proteccion contra el vaciado completo de la tabla.

DROP TRIGGER IF EXISTS
    proteger_truncado_correcciones_animales
ON privado.solicitudes_correccion_animal;

CREATE TRIGGER proteger_truncado_correcciones_animales
BEFORE TRUNCATE
ON privado.solicitudes_correccion_animal
FOR EACH STATEMENT
EXECUTE FUNCTION
    privado.proteger_correccion_animal_completada();

COMMIT;