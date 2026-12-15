BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
 CREATE OR REPLACE FUNCTION public.reabrir_ficha_animal(p_id_animal uuid, p_version_esperada bigint, p_motivo text, p_instrucciones text, p_aspectos_revision text)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
 AS $function$
 DECLARE
     v_usuario uuid := auth.uid();
     v_animal public.animales%ROWTYPE;
     v_animal_nuevo public.animales%ROWTYPE;
     v_id_decision_anterior uuid;
     v_id_reapertura uuid;
    v_archivo public.bitacora_archivo_animales%ROWTYPE;
 BEGIN
     -- Exclusivamente administradores activos.
     PERFORM privado.exigir_rol_animal(
         v_usuario,
         ARRAY[3]::smallint[]
     );
     -- Bloquear la ficha para evitar operaciones simultaneas.
     SELECT a.*
     INTO v_animal
     FROM public.animales a
     WHERE a.id_animal = p_id_animal
     FOR UPDATE;
     IF NOT FOUND
         OR v_animal.eliminado IS TRUE
     THEN
         RAISE EXCEPTION
             'La ficha no esta disponible.'
             USING ERRCODE = '42501';
     END IF;
     IF v_animal.revision_administrativa <> 'rechazada'
     THEN
         RAISE EXCEPTION
             'Solo se pueden reabrir fichas rechazadas.'
             USING ERRCODE = '22023';
     END IF;
     IF v_animal.activo IS TRUE THEN
         RAISE EXCEPTION
             'La ficha rechazada debe estar archivada.'
             USING ERRCODE = '22023';
     END IF;
     IF p_version_esperada IS NULL
         OR v_animal.version_ficha
             IS DISTINCT FROM p_version_esperada
     THEN
         RAISE EXCEPTION
             'La ficha fue modificada. Actualiza los datos.'
             USING ERRCODE = '40001';
     END IF;
     -- Validar la justificacion de reapertura.
     IF p_motivo IS NULL
         OR length(btrim(p_motivo))
             NOT BETWEEN 1 AND 2000
         OR p_instrucciones IS NULL
         OR length(btrim(p_instrucciones))
             NOT BETWEEN 1 AND 2000
         OR p_aspectos_revision IS NULL
         OR length(btrim(p_aspectos_revision))
             NOT BETWEEN 1 AND 2000
     THEN
         RAISE EXCEPTION
             'Completa el motivo, las instrucciones y los aspectos de revision.'
             USING ERRCODE = '22023';
     END IF;
     -- Recuperar la decision de rechazo anterior.
     -- Puede ser NULL para fichas anteriores al SQL 93.
     SELECT d.id_decision
     INTO v_id_decision_anterior
     FROM public.decisiones_revision_animales d
     WHERE d.id_animal = p_id_animal
         AND d.ciclo_revision = v_animal.ciclo_revision
         AND d.decision = 'rechazada'
     ORDER BY
         d.fecha_decision DESC,
         d.id_decision DESC
     LIMIT 1;
     -- Bloquear el ultimo registro de archivado.
     -- La activacion y el nuevo ciclo se realizan en una sola actualizacion.
     SELECT b.* INTO v_archivo
    FROM public.bitacora_archivo_animales b
    WHERE b.id_animal = p_id_animal
    ORDER BY b.id_registro DESC LIMIT 1 FOR UPDATE;
    IF NOT FOUND OR v_archivo.fecha_desarchivo IS NOT NULL
        OR v_archivo.desarchivado_por IS NOT NULL THEN
        RAISE EXCEPTION 'No existe un archivado pendiente de restaurar.' USING ERRCODE = '22023';
    END IF;
     -- Iniciar un nuevo ciclo de revision.
     UPDATE public.animales
     SET
         activo = TRUE,
        revision_administrativa = 'pendiente',
         ciclo_revision = ciclo_revision + 1,
         version_ficha = version_ficha + 1,
         revision_asignada_a = NULL,
         revision_asignada_en = NULL,
         revision_iniciada_en = NULL,
         revision_actualizada_en = clock_timestamp(),
         revisado_por = NULL,
         fecha_revision = NULL,
         observacion_revision = NULL
     WHERE id_animal = p_id_animal
         AND activo IS FALSE
         AND eliminado IS FALSE
     RETURNING *
     INTO v_animal_nuevo;
     IF NOT FOUND THEN
         RAISE EXCEPTION
             'No se pudo iniciar el nuevo ciclo de revision.';
     END IF;
     UPDATE public.bitacora_archivo_animales
    SET desarchivado_por = v_usuario, fecha_desarchivo = clock_timestamp()
    WHERE id_registro = v_archivo.id_registro;
    -- Registrar la reapertura.
     INSERT INTO public.reaperturas_revision_animales (
         id_animal,
         id_decision_anterior,
         realizado_por,
         ciclo_anterior,
         ciclo_nuevo,
         version_anterior,
         version_nueva,
         motivo,
         instrucciones,
         aspectos_revision
     )
     VALUES (
         p_id_animal,
         v_id_decision_anterior,
         v_usuario,
         v_animal.ciclo_revision,
         v_animal_nuevo.ciclo_revision,
         v_animal.version_ficha,
         v_animal_nuevo.version_ficha,
         btrim(p_motivo),
         btrim(p_instrucciones),
         btrim(p_aspectos_revision)
     )
     RETURNING id_reapertura
     INTO v_id_reapertura;
     -- Devolver la ficha actualizada.
     RETURN jsonb_build_object(
         'id_reapertura',
             v_id_reapertura,
         'ciclo_anterior',
             v_animal.ciclo_revision,
         'ciclo_nuevo',
             v_animal_nuevo.ciclo_revision,
         'version_nueva',
             v_animal_nuevo.version_ficha,
         'ficha',
             privado.ficha_animal_json(
                 p_id_animal
             )
     );
 END;
 $function$
;
REVOKE ALL ON FUNCTION public.reabrir_ficha_animal(uuid,bigint,text,text,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.reabrir_ficha_animal(uuid,bigint,text,text,text) TO authenticated;
COMMIT;
