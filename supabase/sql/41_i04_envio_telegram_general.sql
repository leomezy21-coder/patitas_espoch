-- I04 / RF-18: envío general de alertas. Requiere SQL 31, 33 y 38.
-- Instalar primero en local. No programa tareas ni realiza solicitudes HTTP.
-- El envío general queda deshabilitado hasta que se autorice expresamente.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

DO $$
BEGIN
  IF to_regprocedure('public.finalizar_aviso_telegram_piloto(uuid,bigint,text)') IS NULL
     OR to_regprocedure('public.actualizar_incidencia_desde_telegram(uuid,bigint,bigint,text,text)') IS NULL
     OR to_regclass('public.idx_sincronizaciones_aviso_piloto_telegram') IS NULL
     OR to_regclass('public.usuario_roles') IS NULL THEN
    RAISE EXCEPTION 'Faltan dependencias de I04 o multirrol. Revisar SQL 31, 33 y 38.';
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS privado.configuracion_envio_telegram (
  id smallint PRIMARY KEY CHECK (id = 1),
  habilitado boolean NOT NULL DEFAULT false,
  desde timestamptz,
  CHECK (NOT habilitado OR desde IS NOT NULL)
);
ALTER TABLE privado.configuracion_envio_telegram ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE privado.configuracion_envio_telegram
FROM PUBLIC, anon, authenticated, service_role;
INSERT INTO privado.configuracion_envio_telegram (id, habilitado, desde)
VALUES (1, false, NULL) ON CONFLICT (id) DO NOTHING;

CREATE OR REPLACE FUNCTION privado.reclamar_aviso_telegram_general()
RETURNS TABLE (
  id_sincronizacion uuid,
  id_incidencia uuid,
  animal text,
  tipo text,
  descripcion text,
  fecha_registro timestamptz
)
LANGUAGE sql SECURITY DEFINER SET search_path = ''
AS $$
  WITH reclamo AS (
    INSERT INTO public.sincronizaciones_incidencias AS s (
      id_incidencia, servicio, estado, datos_enviados, fecha_envio, reintentos
    )
    SELECT i.id_incidencia, 'telegram', 'reclamado',
      -- Clave interna histórica: mantiene el índice único, finalizador y webhook.
      jsonb_build_object('operacion', 'aviso_prueba_i04', 'modalidad', 'general'),
      now(), 0
    FROM public.incidencias i
    JOIN public.perfiles_usuario p ON p.id_usuario = i.id_usuario_reporta
    JOIN privado.configuracion_envio_telegram c ON c.id = 1
    WHERE c.habilitado
      AND i.fecha_registro >= c.desde
      AND p.activo
      AND i.estado = 'reportada'
      AND NOT EXISTS (
        SELECT 1 FROM public.sincronizaciones_incidencias x
        WHERE x.id_incidencia = i.id_incidencia
          AND x.servicio = 'telegram'
          AND x.datos_enviados ->> 'operacion' = 'aviso_prueba_i04'
      )
    ORDER BY i.fecha_registro, i.id_incidencia
    LIMIT 1
    FOR UPDATE OF i SKIP LOCKED
    ON CONFLICT (id_incidencia)
      WHERE servicio = 'telegram' AND datos_enviados ->> 'operacion' = 'aviso_prueba_i04'
    DO NOTHING
    RETURNING s.id_sincronizacion, s.id_incidencia
  )
  SELECT r.id_sincronizacion, r.id_incidencia,
    coalesce(nullif(btrim(a.nombre), ''), nullif(btrim(a.identificador), ''), 'Sin identificar')::text,
    i.tipo::text, i.descripcion::text, i.fecha_registro
  FROM reclamo r
  JOIN public.incidencias i ON i.id_incidencia = r.id_incidencia
  LEFT JOIN public.animales a ON a.id_animal = i.id_animal;
$$;

CREATE OR REPLACE FUNCTION public.reclamar_aviso_telegram_general()
RETURNS TABLE (
  id_sincronizacion uuid,
  id_incidencia uuid,
  animal text,
  tipo text,
  descripcion text,
  fecha_registro timestamptz
)
LANGUAGE sql SECURITY INVOKER SET search_path = ''
AS $$
  SELECT * FROM privado.reclamar_aviso_telegram_general();
$$;

REVOKE ALL ON FUNCTION privado.reclamar_aviso_telegram_general(),
  public.reclamar_aviso_telegram_general()
FROM PUBLIC, anon, authenticated, service_role;
GRANT USAGE ON SCHEMA privado TO service_role;
GRANT EXECUTE ON FUNCTION privado.reclamar_aviso_telegram_general(),
  public.reclamar_aviso_telegram_general() TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;
