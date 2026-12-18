BEGIN;

-- =====================================================
-- 1. PROTEGER EL CONTENIDO PERSISTIDO
-- =====================================================

CREATE OR REPLACE FUNCTION privado.proteger_contenido_correccion_animal()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $$
BEGIN

    IF TG_OP = 'UPDATE' THEN

        IF NEW.id_solicitud IS DISTINCT FROM OLD.id_solicitud

            OR NEW.id_usuario IS DISTINCT FROM OLD.id_usuario

            OR NEW.id_verificacion IS DISTINCT FROM OLD.id_verificacion

            OR NEW.id_animal IS DISTINCT FROM OLD.id_animal

            OR NEW.ciclo_revision IS DISTINCT FROM OLD.ciclo_revision

            OR NEW.version_esperada IS DISTINCT FROM OLD.version_esperada

            OR NEW.corregir_datos IS DISTINCT FROM OLD.corregir_datos

            OR NEW.corregir_fotografia IS DISTINCT FROM OLD.corregir_fotografia

            OR NEW.huella_solicitud IS DISTINCT FROM OLD.huella_solicitud

            OR (
                OLD.contenido_solicitud IS NOT NULL
                AND NEW.contenido_solicitud
                    IS DISTINCT FROM OLD.contenido_solicitud
            )

            OR (
                OLD.huella_fotografia IS NOT NULL
                AND NEW.huella_fotografia
                    IS DISTINCT FROM OLD.huella_fotografia
            )

        THEN

            RAISE EXCEPTION
                'El contenido original de la solicitud es inmutable.'
                USING ERRCODE = '42501';

        END IF;

    END IF;

    IF NEW.contenido_solicitud IS NOT NULL THEN

        PERFORM privado.validar_huella_correccion_animal(
            NEW.contenido_solicitud,
            NEW.huella_solicitud
        );

        IF NEW.contenido_solicitud IS DISTINCT FROM
            privado.contenido_correccion_animal(
                NEW.id_usuario,
                NEW.id_solicitud,
                NEW.id_animal,
                NEW.version_esperada,
                NEW.corregir_datos,
                NEW.corregir_fotografia,
                NEW.contenido_solicitud #>> '{datos,nombre}',
                NEW.contenido_solicitud #>> '{datos,especie}',
                NEW.contenido_solicitud #>> '{datos,raza}',
                NEW.contenido_solicitud #>> '{datos,sexo}',
                NEW.contenido_solicitud #>> '{datos,caracteristicas_fisicas}',
                NEW.contenido_solicitud #>> '{datos,observaciones}',
                NEW.contenido_solicitud ->> 'motivo',
                NEW.huella_fotografia
            )
        THEN

            RAISE EXCEPTION
                'El contenido no corresponde a la solicitud.'
                USING ERRCODE = '42501';

        END IF;

    END IF;

    RETURN NEW;

END;
$$;


DROP TRIGGER IF EXISTS proteger_contenido_correccion_animal
ON privado.solicitudes_correccion_animal;


CREATE TRIGGER proteger_contenido_correccion_animal

BEFORE INSERT OR UPDATE

ON privado.solicitudes_correccion_animal

FOR EACH ROW

EXECUTE FUNCTION privado.proteger_contenido_correccion_animal();


-- =====================================================
-- 2. REGISTRAR SOLICITUD CON CONTENIDO COMPLETO
-- =====================================================

CREATE OR REPLACE FUNCTION public.iniciar_correccion_animal_con_contenido(
    p_usuario uuid,
    p_id_solicitud uuid,
    p_id_animal uuid,
    p_version_esperada bigint,
    p_corregir_datos boolean,
    p_corregir_fotografia boolean,
    p_nombre text,
    p_especie text,
    p_raza text,
    p_sexo text,
    p_caracteristicas_fisicas text,
    p_observaciones text,
    p_motivo text,
    p_huella_fotografia text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE

    v_contenido jsonb;

    v_huella text;

    v_resultado jsonb;

    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

BEGIN

    -- Construir el contenido original.

    v_contenido := privado.contenido_correccion_animal(
        p_usuario,
        p_id_solicitud,
        p_id_animal,
        p_version_esperada,
        p_corregir_datos,
        p_corregir_fotografia,
        p_nombre,
        p_especie,
        p_raza,
        p_sexo,
        p_caracteristicas_fisicas,
        p_observaciones,
        p_motivo,
        p_huella_fotografia
    );

    -- Calcular la huella desde PostgreSQL.

    v_huella := privado.calcular_huella_correccion_animal(
        v_contenido
    );

    -- Reutilizar el registro y reclamacion del SQL 104C.

    v_resultado := public.iniciar_solicitud_correccion_animal(
        p_usuario,
        p_id_solicitud,
        p_id_animal,
        p_version_esperada,
        p_corregir_datos,
        p_corregir_fotografia,
        v_huella
    );

    SELECT s.*
    INTO STRICT v_solicitud
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = p_id_solicitud
    FOR UPDATE;

    -- Persistir el contenido durante el primer registro.

    IF v_solicitud.contenido_solicitud IS NULL THEN

        IF v_resultado ->> 'estado' <> 'procesando' THEN

            RAISE EXCEPTION
                'No se puede inicializar el contenido.'
                USING ERRCODE = '42501';

        END IF;

        UPDATE privado.solicitudes_correccion_animal
        SET

            contenido_solicitud = v_contenido,

            huella_fotografia = p_huella_fotografia,

            fecha_actualizacion = clock_timestamp()

        WHERE id_solicitud = p_id_solicitud;

    ELSE

        -- Comprobar que el reintento sea identico.

        IF v_solicitud.contenido_solicitud
            IS DISTINCT FROM v_contenido

            OR v_solicitud.huella_fotografia
                IS DISTINCT FROM p_huella_fotografia

        THEN

            RAISE EXCEPTION
                'El contenido del reintento ha cambiado.'
                USING ERRCODE = '42501';

        END IF;

    END IF;

    RETURN v_resultado || jsonb_build_object(
        'huella_solicitud', v_huella
    );

END;
$$;


-- =====================================================
-- 3. GUARDAR EXCLUSIVAMENTE EL CONTENIDO PERSISTIDO
-- =====================================================

CREATE OR REPLACE FUNCTION public.confirmar_correccion_animal_persistida(
    p_usuario uuid,
    p_id_solicitud uuid,
    p_token_procesamiento uuid,
    p_huella_solicitud text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE

    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

    v_contenido jsonb;

BEGIN

    -- Mantener el orden de bloqueos.

    PERFORM privado.exigir_rol_animal(
        p_usuario,
        ARRAY[2, 3]::smallint[]
    );

    SELECT s.*
    INTO v_solicitud
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = p_id_solicitud
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'Solicitud no encontrada.'
            USING ERRCODE = '22023';

    END IF;

    IF v_solicitud.id_usuario
        IS DISTINCT FROM p_usuario

        OR v_solicitud.huella_solicitud
            IS DISTINCT FROM p_huella_solicitud

    THEN

        RAISE EXCEPTION
            'La solicitud no corresponde a esta operacion.'
            USING ERRCODE = '42501';

    END IF;

    v_contenido := v_solicitud.contenido_solicitud;

    IF v_contenido IS NULL THEN

        RAISE EXCEPTION
            'La solicitud no tiene contenido persistido.'
            USING ERRCODE = '22023';

    END IF;

    PERFORM privado.validar_huella_correccion_animal(
        v_contenido,
        p_huella_solicitud
    );

    -- Reutilizar el guardado transaccional del SQL 104B.

    RETURN public.confirmar_correccion_ficha_animal(
        p_usuario,
        p_id_solicitud,
        p_token_procesamiento,
        p_huella_solicitud,
        v_contenido #>> '{datos,nombre}',
        v_contenido #>> '{datos,especie}',
        v_contenido #>> '{datos,raza}',
        v_contenido #>> '{datos,sexo}',
        v_contenido #>> '{datos,caracteristicas_fisicas}',
        v_contenido #>> '{datos,observaciones}',
        v_contenido ->> 'motivo'
    );

END;
$$;


-- =====================================================
-- 4. RESTRINGIR LOS PUNTOS DE ACCESO ANTERIORES
-- =====================================================

REVOKE ALL ON FUNCTION
    public.iniciar_solicitud_correccion_animal(
        uuid,
        uuid,
        uuid,
        bigint,
        boolean,
        boolean,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;


REVOKE ALL ON FUNCTION
    public.confirmar_correccion_ficha_animal(
        uuid,
        uuid,
        uuid,
        text,
        text,
        text,
        text,
        text,
        text,
        text,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;


REVOKE ALL ON FUNCTION
    privado.proteger_contenido_correccion_animal()
FROM PUBLIC, anon, authenticated, service_role;


-- =====================================================
-- 5. HABILITAR LOS NUEVOS PUNTOS DE ACCESO
-- =====================================================

REVOKE ALL ON FUNCTION
    public.iniciar_correccion_animal_con_contenido(
        uuid,
        uuid,
        uuid,
        bigint,
        boolean,
        boolean,
        text,
        text,
        text,
        text,
        text,
        text,
        text,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;


GRANT EXECUTE ON FUNCTION
    public.iniciar_correccion_animal_con_contenido(
        uuid,
        uuid,
        uuid,
        bigint,
        boolean,
        boolean,
        text,
        text,
        text,
        text,
        text,
        text,
        text,
        text
    )
TO service_role;


REVOKE ALL ON FUNCTION
    public.confirmar_correccion_animal_persistida(
        uuid,
        uuid,
        uuid,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;


GRANT EXECUTE ON FUNCTION
    public.confirmar_correccion_animal_persistida(
        uuid,
        uuid,
        uuid,
        text
    )
TO service_role;

-- =====================================================
-- 6. GARANTIZAR LA PERSISTENCIA DEL CONTENIDO
-- =====================================================

CREATE OR REPLACE FUNCTION privado.exigir_contenido_correccion_persistido()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN

    IF EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal s
        WHERE s.id_solicitud = NEW.id_solicitud
          AND s.contenido_solicitud IS NULL
    ) THEN

        RAISE EXCEPTION
            'La solicitud debe conservar su contenido original.'
            USING ERRCODE = '23514';

    END IF;

    RETURN NULL;

END;
$$;


DROP TRIGGER IF EXISTS exigir_contenido_correccion_persistido
ON privado.solicitudes_correccion_animal;


CREATE CONSTRAINT TRIGGER exigir_contenido_correccion_persistido

AFTER INSERT OR UPDATE

ON privado.solicitudes_correccion_animal

DEFERRABLE INITIALLY DEFERRED

FOR EACH ROW

EXECUTE FUNCTION privado.exigir_contenido_correccion_persistido();


REVOKE ALL ON FUNCTION
    privado.exigir_contenido_correccion_persistido()
FROM PUBLIC, anon, authenticated, service_role;

COMMIT;