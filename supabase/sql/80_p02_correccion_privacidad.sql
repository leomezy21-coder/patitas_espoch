BEGIN;
-- P02 E25: proteger identificadores sin modificar datos historicos.
-- Mantener la estructura JSON y la visibilidad de datos propios y del personal autorizado.
DO $p02$
DECLARE
  definicion text;
  campo text;
BEGIN
  SELECT pg_get_functiondef('privado.ficha_animal_json(uuid)'::regprocedure) INTO definicion;
  FOREACH campo IN ARRAY ARRAY[
    'a.registrado_por', 'a.revisado_por', 'a.vacunacion_validada_por',
    'c.actualizado_por', 'v.registrado_por', 'v.actualizado_por'
  ] LOOP
    IF (length(definicion)-length(replace(definicion,campo,'')))/length(campo) <> 1 THEN
      RAISE EXCEPTION 'Definicion inesperada para %, revisar SQL antes de continuar', campo;
    END IF;
    definicion := replace(definicion,campo,format(
      '(CASE WHEN privado.es_personal_autorizado() OR (%1$s = auth.uid() AND privado.es_usuario_activo()) THEN %1$s ELSE NULL END)',campo));
  END LOOP;
  EXECUTE definicion;
END;
$p02$;

-- Consultas propias sin aceptar un UUID de usuario enviado por el cliente.
CREATE FUNCTION public.obtener_estadisticas_perfil_seguras()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $p02$
DECLARE u uuid := auth.uid();
BEGIN
  PERFORM privado.exigir_rol_animal(u, ARRAY[1,2,3]::smallint[]);
  RETURN jsonb_build_object(
    'avistamientos', (SELECT count(*) FROM public.avistamientos v WHERE v.id_usuario=u AND privado.referencia_animal_no_eliminada(v.id_animal)),
    'incidencias', (SELECT count(*) FROM public.incidencias i WHERE i.id_usuario_reporta=u AND privado.referencia_animal_no_eliminada(i.id_animal) AND privado.referencia_avistamiento_no_eliminada(i.id_avistamiento)),
    'animales', (SELECT count(*) FROM public.animales a WHERE a.registrado_por=u AND a.activo IS TRUE AND a.eliminado IS FALSE)
  );
END;
$p02$;

CREATE FUNCTION public.listar_mis_incidencias_seguras(p_limite integer DEFAULT 100, p_desplazamiento integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $p02$
DECLARE u uuid := auth.uid();
BEGIN
  PERFORM privado.exigir_rol_animal(u, ARRAY[1,2,3]::smallint[]);
  RETURN (SELECT coalesce(jsonb_agg(privado.incidencia_json(s.id_incidencia) ORDER BY s.fecha_registro DESC,s.id_incidencia DESC),'[]'::jsonb)
    FROM (SELECT i.id_incidencia,i.fecha_registro FROM public.incidencias i
      WHERE i.id_usuario_reporta=u
        AND privado.referencia_animal_no_eliminada(i.id_animal)
        AND privado.referencia_avistamiento_no_eliminada(i.id_avistamiento)
      ORDER BY i.fecha_registro DESC,i.id_incidencia DESC
      LIMIT least(greatest(coalesce(p_limite,100),1),100)
      OFFSET greatest(coalesce(p_desplazamiento,0),0)) s);
END;
$p02$;
REVOKE ALL ON FUNCTION public.obtener_estadisticas_perfil_seguras() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.listar_mis_incidencias_seguras(integer,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.obtener_estadisticas_perfil_seguras() TO authenticated;
GRANT EXECUTE ON FUNCTION public.listar_mis_incidencias_seguras(integer,integer) TO authenticated;

-- Revocar SELECT de tabla y restaurar solo las columnas permitidas previamente.
-- Se conservan el resto de permisos y las politicas RLS existentes.
DO $p02$
DECLARE r record; rol text; permitidas text; bloqueadas text; c text;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('animales',ARRAY['registrado_por','revisado_por','vacunacion_validada_por']),
    ('comportamientos',ARRAY['actualizado_por']),
    ('vacunaciones',ARRAY['registrado_por','actualizado_por']),
    ('incidencias',ARRAY['id_usuario_responsable']),
    ('historial_estados_incidencias',ARRAY['cambiado_por'])
  ) AS t(tabla,campos) LOOP
    FOREACH rol IN ARRAY ARRAY['anon','authenticated'] LOOP
      SELECT string_agg(format('%I',a.attname),', ' ORDER BY a.attnum)
        INTO permitidas FROM pg_attribute a
        WHERE a.attrelid=format('public.%I',r.tabla)::regclass AND a.attnum>0 AND NOT a.attisdropped
          AND NOT (a.attname=ANY(r.campos))
          AND has_column_privilege(rol,a.attrelid,a.attname,'SELECT');
      SELECT string_agg(format('%I',x),', ') INTO bloqueadas FROM unnest(r.campos) x;
      EXECUTE format('REVOKE SELECT ON TABLE public.%I FROM %I',r.tabla,rol);
      EXECUTE format('REVOKE SELECT (%s) ON TABLE public.%I FROM %I',bloqueadas,r.tabla,rol);
      IF permitidas IS NOT NULL THEN
        EXECUTE format('GRANT SELECT (%s) ON TABLE public.%I TO %I',permitidas,r.tabla,rol);
      END IF;
      FOREACH c IN ARRAY r.campos LOOP
        IF has_column_privilege(rol,format('public.%I',r.tabla),c,'SELECT') THEN
          RAISE EXCEPTION 'Acceso directo persistente: %.% (%)',r.tabla,c,rol;
        END IF;
      END LOOP;
    END LOOP;
  END LOOP;
  RAISE NOTICE 'E25 | 8 columnas sensibles restringidas para anon y authenticated';
END;
$p02$;
COMMIT;
