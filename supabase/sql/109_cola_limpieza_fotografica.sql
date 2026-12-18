BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

-- Cola persistente de limpieza fotografica.
-- Las solicitudes recuperables no se incorporan.

CREATE TABLE privado.cola_limpieza_fotografica (
    id_limpieza uuid PRIMARY KEY
        DEFAULT gen_random_uuid(),

    id_solicitud uuid NOT NULL UNIQUE
        REFERENCES privado.solicitudes_correccion_animal(
            id_solicitud
        ) ON DELETE RESTRICT,

    id_animal uuid NOT NULL,

    public_id text NOT NULL UNIQUE,

    huella_fotografia text,

    estado text NOT NULL DEFAULT 'pendiente',

    intentos integer NOT NULL DEFAULT 0,

    disponible_desde timestamptz NOT NULL,

    fecha_creacion timestamptz NOT NULL
        DEFAULT clock_timestamp(),

    fecha_actualizacion timestamptz NOT NULL
        DEFAULT clock_timestamp(),

    fecha_finalizacion timestamptz,

    ultimo_error text,

    CONSTRAINT limpieza_estado_valido
        CHECK (
            estado IN (
                'pendiente',
                'procesando',
                'eliminada',
                'conservada',
                'fallida'
            )
        ),

    CONSTRAINT limpieza_intentos_validos
        CHECK (intentos >= 0),

    CONSTRAINT limpieza_identificador_valido
        CHECK (
            public_id =
                'patitas_espoch/animales/'
                || id_animal::text
                || '/'
                || id_solicitud::text
        ),

    CONSTRAINT limpieza_huella_valida
        CHECK (
            huella_fotografia IS NULL
            OR huella_fotografia ~ '^[0-9a-f]{64}$'
        )
);

CREATE INDEX idx_cola_limpieza_disponibilidad
ON privado.cola_limpieza_fotografica (
    estado,
    disponible_desde
);

ALTER TABLE privado.cola_limpieza_fotografica
ENABLE ROW LEVEL SECURITY;

REVOKE ALL
ON TABLE privado.cola_limpieza_fotografica
FROM PUBLIC, anon, authenticated, service_role;


-- Registrar exclusivamente cancelaciones definitivas.

CREATE OR REPLACE FUNCTION
privado.encolar_limpieza_correccion_animal()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN

    IF NEW.estado <> 'cancelada'
        OR NEW.corregir_fotografia IS NOT TRUE
    THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE' THEN

        IF OLD.estado = 'cancelada' THEN
            RETURN NEW;
        END IF;

    END IF;

    INSERT INTO privado.cola_limpieza_fotografica (
        id_solicitud,
        id_animal,
        public_id,
        huella_fotografia,
        disponible_desde
    )
    VALUES (
        NEW.id_solicitud,
        NEW.id_animal,
        'patitas_espoch/animales/'
            || NEW.id_animal::text
            || '/'
            || NEW.id_solicitud::text,
        NEW.huella_fotografia,
        clock_timestamp() + interval '24 hours'
    )
    ON CONFLICT (id_solicitud)
    DO NOTHING;

    RETURN NEW;

END;
$function$;

REVOKE ALL
ON FUNCTION privado.encolar_limpieza_correccion_animal()
FROM PUBLIC, anon, authenticated, service_role;


CREATE TRIGGER trg_encolar_limpieza_correccion
AFTER INSERT OR UPDATE OF estado
ON privado.solicitudes_correccion_animal
FOR EACH ROW
EXECUTE FUNCTION
    privado.encolar_limpieza_correccion_animal();


-- Incorporar cancelaciones definitivas anteriores.
-- No realizar eliminaciones ni llamadas externas.

INSERT INTO privado.cola_limpieza_fotografica (
    id_solicitud,
    id_animal,
    public_id,
    huella_fotografia,
    disponible_desde
)
SELECT
    s.id_solicitud,
    s.id_animal,
    'patitas_espoch/animales/'
        || s.id_animal::text
        || '/'
        || s.id_solicitud::text,
    s.huella_fotografia,
    clock_timestamp() + interval '24 hours'
FROM privado.solicitudes_correccion_animal s
WHERE s.estado = 'cancelada'
AND s.corregir_fotografia IS TRUE
ON CONFLICT (id_solicitud)
DO NOTHING;

COMMIT;