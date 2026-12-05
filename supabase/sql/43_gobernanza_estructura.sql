-- R08-R11 | Estructura inicial de gobernanza administrativa (Patitas ESPOCH).
-- Solo crea tablas e indices cerrados a la API. NO asigna ni retira roles,
-- NO programa destituciones y NO envia notificaciones. Validar primero en Docker.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $$
BEGIN
  IF to_regclass('public.usuario_roles') IS NULL
     OR to_regclass('public.bitacora_cambio_roles') IS NULL
     OR to_regprocedure('privado.bloquear_administradores_activos(uuid)') IS NULL
     OR to_regprocedure('public.obtener_mis_roles_asignados()') IS NULL THEN
    RAISE EXCEPTION 'Falta el backend multirrol (SQL 38).';
  END IF;
END $$;

CREATE TABLE public.solicitudes_administrativas (
  id_solicitud uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tipo text NOT NULL CHECK (tipo IN ('renuncia','destitucion','nombramiento')),
  mecanismo text NOT NULL CHECK (mecanismo IN ('voluntario','oposicion_12h','votacion','administrador_unico')),
  estado text NOT NULL DEFAULT 'pendiente' CHECK (estado IN ('pendiente','aprobada','rechazada','cancelada','expirada','ejecutada')),
  id_solicitante uuid NOT NULL REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT,
  id_afectado uuid NOT NULL REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT,
  motivo text NOT NULL CHECK (char_length(btrim(motivo)) BETWEEN 1 AND 2000),
  fecha_creacion timestamptz NOT NULL DEFAULT clock_timestamp(),
  fecha_inicio_plazo timestamptz,
  fecha_limite timestamptz,
  fecha_resolucion timestamptz,
  fecha_ejecucion timestamptz,
  fecha_verificacion_identidad timestamptz,
  administradores_al_crear uuid[] NOT NULL,
  total_electores integer NOT NULL CHECK (total_electores >= 0),
  votos_requeridos integer NOT NULL CHECK (votos_requeridos >= 0 AND votos_requeridos <= total_electores),
  roles_anteriores smallint[] NOT NULL CHECK (1::smallint = ANY(roles_anteriores)),
  roles_posteriores smallint[],
  motivo_resolucion text,
  CHECK (cardinality(administradores_al_crear) >= 1),
  CHECK ((tipo = 'renuncia' AND mecanismo = 'voluntario' AND id_solicitante = id_afectado)
      OR (tipo = 'destitucion' AND mecanismo IN ('oposicion_12h','votacion') AND id_solicitante <> id_afectado)
      OR (tipo = 'nombramiento' AND mecanismo IN ('administrador_unico','votacion') AND id_solicitante <> id_afectado)),
  CHECK ((mecanismo = 'votacion' AND total_electores >= 2
      AND votos_requeridos = greatest(2, ceil(total_electores * 0.75)::integer))
      OR (mecanismo <> 'votacion' AND total_electores = 0 AND votos_requeridos = 0)),
  CHECK ((fecha_inicio_plazo IS NULL AND fecha_limite IS NULL)
      OR (fecha_inicio_plazo IS NOT NULL AND fecha_limite IS NOT NULL
          AND fecha_inicio_plazo >= fecha_creacion AND fecha_limite > fecha_inicio_plazo)),
  CHECK (mecanismo <> 'oposicion_12h' OR fecha_limite IS NULL
      OR fecha_limite = fecha_inicio_plazo + interval '12 hours'),
  CHECK ((estado IN ('pendiente','aprobada') AND fecha_resolucion IS NULL)
      OR (estado IN ('rechazada','cancelada','expirada','ejecutada') AND fecha_resolucion IS NOT NULL)),
  CHECK ((estado = 'ejecutada' AND fecha_ejecucion IS NOT NULL AND roles_posteriores IS NOT NULL)
      OR (estado <> 'ejecutada' AND fecha_ejecucion IS NULL)),
  CHECK (fecha_resolucion IS NULL OR fecha_resolucion >= fecha_creacion),
  CHECK (fecha_ejecucion IS NULL OR fecha_ejecucion >= fecha_creacion),
  CHECK (roles_posteriores IS NULL OR 1::smallint = ANY(roles_posteriores))
);

-- Serializa procedimientos abiertos, no solo destituciones (RN-08 y RN-10).
CREATE UNIQUE INDEX idx_gobernanza_solicitud_abierta
  ON public.solicitudes_administrativas ((1))
  WHERE estado IN ('pendiente','aprobada');
CREATE INDEX idx_gobernanza_bloqueo_destitucion
  ON public.solicitudes_administrativas (id_afectado, fecha_resolucion DESC)
  WHERE tipo = 'destitucion' AND estado = 'rechazada';
CREATE INDEX idx_gobernanza_plazo
  ON public.solicitudes_administrativas (fecha_limite)
  WHERE estado = 'pendiente';

CREATE TABLE public.electores_administrativos (
  id_solicitud uuid NOT NULL REFERENCES public.solicitudes_administrativas(id_solicitud) ON DELETE RESTRICT,
  id_usuario uuid NOT NULL REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT,
  fecha_registro timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (id_solicitud,id_usuario)
);

CREATE TABLE public.votos_administrativos (
  id_solicitud uuid NOT NULL,
  id_usuario uuid NOT NULL,
  voto text NOT NULL CHECK (voto IN ('a_favor','en_contra')),
  fecha_voto timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (id_solicitud,id_usuario),
  FOREIGN KEY (id_solicitud,id_usuario)
    REFERENCES public.electores_administrativos(id_solicitud,id_usuario) ON DELETE RESTRICT
);

CREATE TABLE public.eventos_gobernanza (
  id_evento uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  id_solicitud uuid NOT NULL REFERENCES public.solicitudes_administrativas(id_solicitud) ON DELETE RESTRICT,
  id_actor uuid REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT,
  tipo_evento text NOT NULL CHECK (char_length(btrim(tipo_evento)) BETWEEN 1 AND 100),
  fecha_evento timestamptz NOT NULL DEFAULT clock_timestamp(),
  detalles jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(detalles) = 'object')
);
CREATE INDEX idx_eventos_gobernanza_solicitud ON public.eventos_gobernanza (id_solicitud,fecha_evento);

CREATE TABLE public.envios_gobernanza (
  id_envio uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  id_evento uuid NOT NULL REFERENCES public.eventos_gobernanza(id_evento) ON DELETE RESTRICT,
  id_destinatario uuid NOT NULL REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT,
  canal text NOT NULL CHECK (canal IN ('aplicacion','push','correo')),
  estado text NOT NULL DEFAULT 'pendiente' CHECK (estado IN ('pendiente','procesando','enviado','error','omitido')),
  intentos integer NOT NULL DEFAULT 0 CHECK (intentos >= 0),
  fecha_creacion timestamptz NOT NULL DEFAULT clock_timestamp(),
  proximo_intento timestamptz DEFAULT clock_timestamp(),
  fecha_ultimo_intento timestamptz,
  fecha_envio timestamptz,
  referencia_externa text,
  ultimo_error text,
  UNIQUE (id_evento,id_destinatario,canal),
  CHECK (estado <> 'enviado' OR fecha_envio IS NOT NULL)
);
CREATE INDEX idx_envios_gobernanza_pendientes ON public.envios_gobernanza (proximo_intento)
  WHERE estado IN ('pendiente','error');

-- No se habilitan politicas de acceso directo. El siguiente bloque implementara
-- RPC con autorizacion, auditoria y transiciones controladas desde el servidor.
ALTER TABLE public.solicitudes_administrativas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.electores_administrativos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.votos_administrativos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.eventos_gobernanza ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.envios_gobernanza ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.solicitudes_administrativas, public.electores_administrativos,
  public.votos_administrativos, public.eventos_gobernanza, public.envios_gobernanza
FROM PUBLIC, anon, authenticated, service_role;

-- Comprobaciones de estructura y permisos, sin crear solicitudes reales.
DO $$
DECLARE
  t text;
  r text;
  permiso text;
BEGIN
  FOREACH t IN ARRAY ARRAY['solicitudes_administrativas','electores_administrativos','votos_administrativos','eventos_gobernanza','envios_gobernanza'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_class c
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname='public' AND c.relname=t AND c.relrowsecurity) THEN
      RAISE EXCEPTION 'RLS no habilitado: %', t;
    END IF;
    FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
      FOREACH permiso IN ARRAY ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER'] LOOP
        IF has_table_privilege(r, 'public.' || t, permiso) THEN
          RAISE EXCEPTION 'Privilegio directo inesperado: % % %', r, t, permiso;
        END IF;
      END LOOP;
    END LOOP;
    RAISE NOTICE 'OK: estructura y acceso directo bloqueado: %', t;
  END LOOP;
END $$;
NOTIFY pgrst, 'reload schema';
COMMIT;
