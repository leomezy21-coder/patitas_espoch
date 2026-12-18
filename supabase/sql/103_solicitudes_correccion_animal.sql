BEGIN;

-- =========================================================
-- REGISTRO DE SOLICITUDES DE CORRECCION DE FICHAS
-- =========================================================

CREATE TABLE privado.solicitudes_correccion_animal (
    id_solicitud uuid PRIMARY KEY,

    id_animal uuid NOT NULL
        REFERENCES public.animales(id_animal)
        ON DELETE RESTRICT,

    id_usuario uuid NOT NULL,

    id_verificacion uuid NOT NULL
        REFERENCES public.verificaciones_fisicas_animales(id_verificacion)
        ON DELETE RESTRICT,

    ciclo_revision bigint NOT NULL,

    version_esperada bigint NOT NULL,

    corregir_datos boolean NOT NULL DEFAULT FALSE,

    corregir_fotografia boolean NOT NULL DEFAULT FALSE,

    huella_solicitud text NOT NULL,

    estado text NOT NULL DEFAULT 'pendiente',

    fotografia_public_id text,

    fotografia_url text,

    version_resultante bigint,

    resultado jsonb,

    codigo_error text,

    intentos integer NOT NULL DEFAULT 0,

    token_procesamiento uuid,

    procesamiento_hasta timestamptz,

    fecha_creacion timestamptz NOT NULL DEFAULT now(),

    fecha_actualizacion timestamptz NOT NULL DEFAULT now(),

    fecha_finalizacion timestamptz,

    CONSTRAINT correccion_accion_valida
        CHECK (
            corregir_datos OR corregir_fotografia
        ),

    CONSTRAINT correccion_estado_valido
        CHECK (
            estado IN (
                'pendiente',
                'procesando',
                'fotografia_subida',
                'completada',
                'fallida',
                'cancelada'
            )
        ),

    CONSTRAINT correccion_version_valida
        CHECK (version_esperada >= 0),

    CONSTRAINT correccion_ciclo_valido
        CHECK (ciclo_revision >= 0),

    CONSTRAINT correccion_intentos_validos
        CHECK (intentos >= 0),

    CONSTRAINT correccion_huella_valida
        CHECK (
            huella_solicitud ~ '^[a-f0-9]{64}$'
        ),

    CONSTRAINT correccion_fotografia_consistente
        CHECK (
            (
                fotografia_public_id IS NULL
                AND fotografia_url IS NULL
            )
            OR
            (
                corregir_fotografia IS TRUE
                AND fotografia_public_id IS NOT NULL
                AND fotografia_url IS NOT NULL
            )
        ),

    CONSTRAINT correccion_procesamiento_consistente
        CHECK (
            (
                token_procesamiento IS NULL
                AND procesamiento_hasta IS NULL
            )
            OR
            (
                token_procesamiento IS NOT NULL
                AND procesamiento_hasta IS NOT NULL
            )
        ),

    CONSTRAINT correccion_resultado_consistente
        CHECK (
            estado <> 'completada'
            OR (
                version_resultante IS NOT NULL
                AND version_resultante > version_esperada
                AND resultado IS NOT NULL
                AND fecha_finalizacion IS NOT NULL
                AND token_procesamiento IS NULL
                AND procesamiento_hasta IS NULL
            )
        )
);

-- =========================================================
-- INDICES
-- =========================================================

CREATE INDEX idx_correccion_animal
ON privado.solicitudes_correccion_animal (
    id_animal,
    fecha_creacion DESC
);

CREATE INDEX idx_correccion_usuario
ON privado.solicitudes_correccion_animal (
    id_usuario,
    fecha_creacion DESC
);

CREATE INDEX idx_correccion_recuperacion
ON privado.solicitudes_correccion_animal (
    estado,
    procesamiento_hasta,
    fecha_actualizacion
)
WHERE estado IN (
    'pendiente',
    'procesando',
    'fotografia_subida',
    'fallida'
);

-- Evitar que una misma fotografia quede asociada
-- a diferentes solicitudes.

CREATE UNIQUE INDEX idx_correccion_fotografia_unica
ON privado.solicitudes_correccion_animal (
    fotografia_public_id
)
WHERE fotografia_public_id IS NOT NULL;

-- =========================================================
-- SEGURIDAD
-- =========================================================

ALTER TABLE privado.solicitudes_correccion_animal
ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
    privado.solicitudes_correccion_animal
FROM PUBLIC, anon, authenticated, service_role;

COMMENT ON TABLE
    privado.solicitudes_correccion_animal
IS
    'Registro interno de solicitudes de correccion, '
    'idempotencia y recuperacion de operaciones.';

COMMIT;