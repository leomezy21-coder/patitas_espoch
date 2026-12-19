-- Extiende el flujo de 97c sin cambiar la firma de registrar_incidencia.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

DO $$
BEGIN
    IF to_regprocedure('public.registrar_incidencia(uuid,uuid,text,text,double precision,double precision,uuid)') IS NULL
      OR to_regclass('public.idx_incidencia_automatica_animal_activa') IS NULL
      OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='public.incidencias'::regclass
            AND tgname='trg_notificar_nueva_incidencia' AND tgenabled IN ('O','A'))
      OR NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgrelid='public.fotografias'::regclass
            AND tgname='trg_generar_incidencia_automatica_fuera_zona' AND tgenabled IN ('O','A'))
    THEN RAISE EXCEPTION 'Comprueba la versión de incidencias y los triggers de 97c antes de aplicar 119.'; END IF;
END $$;

ALTER TABLE public.incidencias
    ADD COLUMN id_incidencia_origen uuid REFERENCES public.incidencias(id_incidencia),
    DROP CONSTRAINT incidencias_automaticas_consistentes,
    ADD CONSTRAINT incidencias_automaticas_consistentes CHECK (
       (NOT generada_automaticamente AND id_incidencia_origen IS NULL)
       OR (generada_automaticamente AND tipo='fuera_zona' AND id_animal IS NOT NULL
         AND num_nonnulls(id_avistamiento,id_incidencia_origen)=1
         AND id_incidencia_origen IS DISTINCT FROM id_incidencia));
CREATE UNIQUE INDEX idx_alerta_por_incidencia_origen
    ON public.incidencias(id_incidencia_origen) WHERE id_incidencia_origen IS NOT NULL;

-- Un reporte directo de fuera de zona participa del mismo bloqueo que los
-- avistamientos. El origen automático queda fijado en el alta.
CREATE FUNCTION privado.comprobar_origen_incidencia()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
    IF TG_OP='UPDATE' THEN
        IF NEW.id_incidencia_origen IS DISTINCT FROM OLD.id_incidencia_origen OR
           NEW.generada_automaticamente IS DISTINCT FROM OLD.generada_automaticamente THEN
            RAISE EXCEPTION 'El origen de una incidencia no es editable.' USING ERRCODE='22023';
        END IF;
        RETURN NEW;
    END IF;
    IF NEW.tipo='fuera_zona' AND NEW.id_animal IS NOT NULL THEN
        PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
          'patitas:incidencia_fuera_zona:'||NEW.id_animal::text,0));
    END IF;
    IF NEW.id_incidencia_origen IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.incidencias base
        WHERE base.id_incidencia=NEW.id_incidencia_origen AND NOT base.generada_automaticamente
          AND base.tipo<>'fuera_zona' AND base.id_animal=NEW.id_animal
          AND base.id_usuario_reporta=NEW.id_usuario_reporta
          AND base.ubicacion IS NOT NULL AND extensions.ST_Equals(base.ubicacion,NEW.ubicacion)
    ) THEN RAISE EXCEPTION 'Origen de alerta inválido.' USING ERRCODE='22023'; END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION privado.comprobar_origen_incidencia() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER trg_comprobar_origen_incidencia
BEFORE INSERT OR UPDATE OF id_incidencia_origen,generada_automaticamente ON public.incidencias
FOR EACH ROW EXECUTE FUNCTION privado.comprobar_origen_incidencia();

CREATE FUNCTION privado.alerta_fuera_zona_desde_incidencia()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    v_geo record; v_sector text; v_poligono extensions.geometry;
    v_destino uuid; v_nombre text; v_alerta uuid; v_instante timestamptz; v_tipo text;
BEGIN
    IF NEW.generada_automaticamente OR NEW.tipo='fuera_zona' OR NEW.ubicacion IS NULL
       OR NEW.estado<>'reportada' OR NEW.id_animal IS NULL OR NEW.id_incidencia_origen IS NOT NULL
    THEN RETURN NEW; END IF;

    SELECT s.nombre, s.geometria INTO v_sector,v_poligono
      FROM public.animales a
      JOIN public.zonas s ON s.id_zona=a.id_zona_habitual AND s.activa
      JOIN privado.geocercas_rf11 gs ON gs.id_zona=s.id_zona AND gs.nivel='sector'
      JOIN public.zonas c ON c.id_zona=s.id_zona_padre AND c.activa
      JOIN privado.geocercas_rf11 gc ON gc.id_zona=c.id_zona AND gc.nivel='campus'
      JOIN public.perfiles_usuario p ON p.id_usuario=NEW.id_usuario_reporta AND p.activo
      WHERE a.id_animal=NEW.id_animal AND a.activo AND a.eliminado IS FALSE
        AND a.revision_administrativa='aprobada'
        AND a.zona_habitual_asignada_en<=NEW.fecha_registro
      FOR SHARE OF a,s,c,p;
    IF NOT FOUND OR v_poligono IS NULL OR extensions.ST_IsEmpty(v_poligono)
       OR NOT extensions.ST_IsValid(v_poligono) THEN RETURN NEW; END IF;
    SELECT * INTO v_geo FROM privado.clasificar_geocercas_rf11(NEW.ubicacion);
    -- NULL indica catálogo incompleto o punto no clasificable. Un límite está cubierto.
    IF v_geo.dentro IS NULL OR extensions.ST_Covers(v_poligono,NEW.ubicacion) IS NOT FALSE
       THEN RETURN NEW; END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
      'patitas:incidencia_fuera_zona:'||NEW.id_animal::text,0));
    IF EXISTS (SELECT 1 FROM public.incidencias i
        WHERE i.id_animal=NEW.id_animal AND i.tipo='fuera_zona'
          AND (i.estado IN ('reportada','en_atencion')
            OR i.id_incidencia_origen=NEW.id_incidencia
            OR (NEW.id_avistamiento IS NOT NULL AND i.id_avistamiento=NEW.id_avistamiento)))
    THEN RETURN NEW; END IF;

    v_destino := coalesce(v_geo.id_sector,v_geo.id_campus);
    SELECT nombre INTO v_nombre FROM public.zonas WHERE id_zona=v_destino;
    v_tipo := CASE NEW.tipo WHEN 'herido' THEN 'animal herido'
        WHEN 'desorientado' THEN 'animal desorientado'
        WHEN 'atencion' THEN 'solicitud de atención'
        WHEN 'comportamiento' THEN 'comportamiento' ELSE 'reporte' END;
    v_instante := clock_timestamp();
    INSERT INTO public.incidencias(
        id_incidencia,id_animal,id_avistamiento,id_incidencia_origen,id_usuario_reporta,
        id_zona,tipo,descripcion,ubicacion,estado,fecha_registro,fecha_actualizacion,generada_automaticamente)
    VALUES (
        gen_random_uuid(),NEW.id_animal,NULL,NEW.id_incidencia,NEW.id_usuario_reporta,v_destino,
        'fuera_zona',left('Alerta automática de geocerca. Animal reportado fuera de su zona habitual. '
          || 'Zona habitual: '||coalesce(v_sector,'Sin nombre')||'. Lugar del reporte: '
          || CASE WHEN v_geo.dentro IS FALSE THEN 'Fuera del campus'
                  ELSE coalesce(v_nombre,'Sin sector identificado') END
          || '. Origen: '||v_tipo||'.',2000),
        NEW.ubicacion,'reportada',v_instante,v_instante,true)
    ON CONFLICT (id_animal) WHERE generada_automaticamente IS TRUE AND estado IN ('reportada','en_atencion')
      DO NOTHING RETURNING id_incidencia INTO v_alerta;
    IF v_alerta IS NOT NULL THEN
        INSERT INTO public.historial_estados_incidencias(
            id_incidencia,estado_anterior,estado_nuevo,cambiado_por,fecha_cambio)
        VALUES(v_alerta,NULL,'reportada',NEW.id_usuario_reporta,v_instante);
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION privado.alerta_fuera_zona_desde_incidencia() FROM PUBLIC,anon,authenticated,service_role;
-- Después de la notificación normal. La alerta usa el mismo trigger de notificaciones.
CREATE TRIGGER trg_z_alerta_geocerca_incidencia
AFTER INSERT ON public.incidencias FOR EACH ROW
WHEN (NOT NEW.generada_automaticamente AND NEW.tipo<>'fuera_zona' AND NEW.ubicacion IS NOT NULL)
EXECUTE FUNCTION privado.alerta_fuera_zona_desde_incidencia();

-- Solo el reportante puede solicitar el intento inmediato de FCM para esta alerta.
-- Las colas y el despachador Telegram existentes conservan el control de reintentos.
CREATE FUNCTION public.alerta_de_mi_incidencia(p_origen uuid)
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
    SELECT a.id_incidencia FROM public.incidencias a
    JOIN public.incidencias o ON a.id_incidencia_origen=o.id_incidencia
    WHERE o.id_incidencia=p_origen AND o.id_usuario_reporta=auth.uid()
       AND a.id_usuario_reporta=auth.uid() AND a.generada_automaticamente
       AND a.estado='reportada' AND privado.es_usuario_activo()
       AND privado.notificacion_referencia_vigente(a.id_incidencia,NULL);
$$;
REVOKE ALL ON FUNCTION public.alerta_de_mi_incidencia(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.alerta_de_mi_incidencia(uuid) TO authenticated;
COMMIT;
