-- Patitas ESPOCH
-- SQL 108: Separacion de conflictos funcionales.
-- Auditoria AUD-07.
-- PT409: conflicto funcional.
-- 40001: fallo real de serializacion.

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';
SET LOCAL check_function_bodies = on;

CREATE TEMP TABLE patitas_control_sql108 (
    firma text PRIMARY KEY,
    hash_original text NOT NULL,
    hash_nuevo text NOT NULL,
    oid_original oid,
    metadatos_originales jsonb
) ON COMMIT DROP;

INSERT INTO patitas_control_sql108 (
    firma,
    hash_original,
    hash_nuevo
)
VALUES
    ('privado.aplicar_transicion_incidencia(uuid,uuid,text,text,boolean)', '82b2600d6ad3e862f0a92654f06ae25f', 'bccdf41a4cc5c737991e299a56dfa1ab'),
    ('privado.asignar_rol_usuario(uuid,smallint,smallint)', '7358ac25562e6ac0cc1921196467026c', '0c2b282f27eb3b6800115023616d681d'),
    ('privado.asignar_zona_habitual_rf11(uuid,uuid,uuid)', '911318617d6f13bb3c3dbd70d379cd93', '419e0b832e2d0d2dd438792be63bdb0e'),
    ('privado.bloquear_ficha_revision(uuid,bigint)', '62b386d57f81fd5e39297e2e242e5680', '44c687f94dc07366119a058f39031e66'),
    ('privado.exigir_correccion_ficha_animal(uuid,uuid,bigint,boolean,boolean,uuid)', '318f5d1df9949eb8528954867f0d61fe', 'a0019691fd801738b489c60a472eeed9'),
    ('privado.exigir_edicion_ficha_animal(uuid,uuid,bigint)', '9af367a30e6f6acefe42e2e379c2bde5', '811930b7903278c3bbf46d793fc5746f'),
    ('privado.gobernanza_ejecutar_colectiva(uuid)', 'ced376e8f4df3875568048cd6fbf1fe0', '7f22d49f0745c0f434567ae5beda8692'),
    ('public.confirmar_correccion_ficha_animal(uuid,uuid,uuid,text,text,text,text,text,text,text,text)', '8cf20ea19d17b648d74bb57efc9c9b15', '4ed6b7b95be1dcfc869ccf96b1b26358'),
    ('public.confirmar_fotografia_correccion_animal(uuid,uuid,uuid,text,text,text)', 'fefd5a2768f88007b429b76095c391d4', '3446b51d108c97d7d149df871b01efb1'),
    ('public.decidir_revision_animal(uuid,bigint,uuid,text,text,text,text)', '6548b0882ad1fee377beac67b7c9d048', '9accf16f92d9de82cc92b2b9db870ba9'),
    ('public.iniciar_solicitud_correccion_animal(uuid,uuid,uuid,bigint,boolean,boolean,text)', '11b21656087ff6781e8a8f62db3c1e74', 'a0904b5d4fc42faecc980ca3c7dae969'),
    ('public.reabrir_ficha_animal(uuid,bigint,text,text,text)', 'a8e6c23bd1066062a515c168fc4c8d3d', '584afb0108c487d9f04a6687801e03c2'),
    ('public.reabrir_verificacion_fisica_animal(uuid,bigint,uuid,text)', 'ff7750d7a27250e41834d7fef9423ea5', '59b64d8e9f18ea3035e57b3edfc3c533'),
    ('privado.actualizar_incidencia_desde_telegram(uuid,bigint,bigint,text,text)', '228d1bcd733ac071c5349b7942fef3a1', '0cc63a263475b5b790529a46fd159fb0')
;

DO $precondiciones$
DECLARE
    v_control record;
    v_oid oid;
    v_hash text;
BEGIN
    IF (
        SELECT count(*)
        FROM pg_temp.patitas_control_sql108
    ) <> 14 THEN
        RAISE EXCEPTION 'SQL108: inventario incorrecto.';
    END IF;

    FOR v_control IN
        SELECT *
        FROM pg_temp.patitas_control_sql108
        ORDER BY firma
    LOOP
        v_oid := to_regprocedure(v_control.firma);

        IF v_oid IS NULL THEN
            RAISE EXCEPTION
                'SQL108: funcion inexistente: %',
                v_control.firma;
        END IF;

        v_hash := md5(pg_get_functiondef(v_oid));

        IF v_hash IS DISTINCT FROM
            v_control.hash_original
        THEN
            RAISE EXCEPTION
                'SQL108: definicion original inesperada: %',
                v_control.firma;
        END IF;

        UPDATE pg_temp.patitas_control_sql108
        SET oid_original = v_oid,
            metadatos_originales = (
                SELECT to_jsonb(p) - 'prosrc'
                FROM pg_proc p
                WHERE p.oid = v_oid
            )
        WHERE firma = v_control.firma;
    END LOOP;

    RAISE NOTICE
        'SQL108: 14 definiciones originales verificadas.';
END;
$precondiciones$;

-- Inicio de las 14 definiciones actualizadas.

CREATE OR REPLACE FUNCTION privado.aplicar_transicion_incidencia(p_id_usuario uuid, p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text, p_validar_por_asignacion boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_usuario uuid := p_id_usuario;
  v_estado_esperado text := lower(btrim(coalesce(p_estado_esperado, '')));
  v_nuevo_estado text := lower(btrim(coalesce(p_nuevo_estado, '')));
  v_ahora timestamptz := clock_timestamp();
  v_actual public.incidencias%ROWTYPE;
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Debes iniciar sesion para gestionar incidencias.'
      USING ERRCODE = '42501';
  END IF;

  IF coalesce(p_validar_por_asignacion, false) THEN
    PERFORM privado.exigir_rol_asignado(v_usuario, ARRAY[2]::smallint[]);
  ELSE
    PERFORM privado.exigir_rol_animal(v_usuario, ARRAY[2, 3]::smallint[]);
  END IF;

  IF p_id_incidencia IS NULL THEN
    RAISE EXCEPTION 'Identificador de incidencia obligatorio.'
      USING ERRCODE = '22023';
  END IF;

  IF v_estado_esperado NOT IN ('reportada', 'en_atencion', 'resuelta')
     OR v_nuevo_estado NOT IN ('en_atencion', 'resuelta') THEN
    RAISE EXCEPTION 'Transicion de estado no permitida: solo se permite avanzar de reportada a en_atencion y de en_atencion a resuelta.'
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_actual
  FROM public.incidencias
  WHERE id_incidencia = p_id_incidencia
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'La incidencia seleccionada no existe.'
      USING ERRCODE = '22023';
  END IF;

  IF v_actual.estado IS DISTINCT FROM v_estado_esperado THEN
    RAISE EXCEPTION 'El estado de la incidencia cambio recientemente. Recarga la informacion antes de continuar.'
      USING ERRCODE = 'PT409';
  END IF;

  IF NOT (
    (v_actual.estado = 'reportada' AND v_nuevo_estado = 'en_atencion')
    OR (v_actual.estado = 'en_atencion' AND v_nuevo_estado = 'resuelta')
  ) THEN
    RAISE EXCEPTION 'Transicion de estado no permitida: solo se permite avanzar de reportada a en_atencion y de en_atencion a resuelta.'
      USING ERRCODE = '22023';
  END IF;

  UPDATE public.incidencias
  SET
    estado = v_nuevo_estado,
    id_usuario_responsable = coalesce(v_actual.id_usuario_responsable, v_usuario),
    fecha_actualizacion = v_ahora,
    fecha_resolucion = CASE
      WHEN v_nuevo_estado = 'resuelta' THEN v_ahora
      ELSE NULL
    END
  WHERE id_incidencia = p_id_incidencia;

  INSERT INTO public.historial_estados_incidencias (
    id_incidencia, estado_anterior, estado_nuevo, cambiado_por, fecha_cambio
  ) VALUES (
    p_id_incidencia, v_actual.estado, v_nuevo_estado, v_usuario, v_ahora
  );
END;
$function$
;
CREATE OR REPLACE FUNCTION privado.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_rol_actor smallint;
  v_rol_actual smallint;
  v_activo boolean;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  PERFORM p.id_usuario FROM public.perfiles_usuario p
    WHERE p.id_usuario IN (v_actor, p_id_usuario)
    ORDER BY p.id_usuario FOR UPDATE;

  SELECT p.id_rol INTO v_rol_actor FROM public.perfiles_usuario p
    WHERE p.id_usuario = v_actor AND p.activo IS TRUE;
  IF v_rol_actor IS DISTINCT FROM 3::smallint THEN
    RAISE EXCEPTION 'Solo un administrador activo puede gestionar roles.' USING ERRCODE = '42501';
  END IF;

  IF p_id_usuario IS NULL OR p_id_usuario = v_actor OR
     p_id_rol IS NULL OR p_id_rol NOT IN (1, 2, 3) OR
     p_rol_esperado IS NULL OR p_rol_esperado NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'No se puede modificar el propio rol o el rol solicitado no es valido.' USING ERRCODE = '22023';
  END IF;

  IF p_id_rol = 3::smallint OR p_rol_esperado = 3::smallint THEN
    RAISE EXCEPTION 'Los cambios del rol administrador requieren el procedimiento de gobernanza administrativa.'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.id_rol, p.activo INTO v_rol_actual, v_activo
    FROM public.perfiles_usuario p WHERE p.id_usuario = p_id_usuario;

  IF v_rol_actual IS NULL OR v_activo IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE = '22023';
  END IF;

  IF v_rol_actual <> p_rol_esperado THEN
    RAISE EXCEPTION 'El rol actual cambio. Actualiza la lista.' USING ERRCODE = 'PT409';
  END IF;

  IF p_id_rol = 2::smallint THEN
    RETURN public.agregar_rol_usuario(p_id_usuario, 2::smallint);
  END IF;

  RETURN public.retirar_rol_usuario(p_id_usuario, 2::smallint);
END;
$function$
;
CREATE OR REPLACE FUNCTION privado.asignar_zona_habitual_rf11(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_anterior uuid;
BEGIN
 PERFORM privado.exigir_rol_animal(auth.uid(),ARRAY[3]::smallint[]);
 SELECT id_zona_habitual INTO v_anterior FROM public.animales
 WHERE id_animal=p_id_animal AND activo FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Animal no disponible' USING ERRCODE='22023'; END IF;
 IF v_anterior IS DISTINCT FROM p_zona_esperada THEN
  RAISE EXCEPTION 'La zona cambio. Actualiza la ficha.' USING ERRCODE='PT409'; END IF;
 IF p_id_zona IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.zonas z
 JOIN privado.geocercas_rf11 g USING(id_zona) JOIN public.zonas padre ON padre.id_zona=z.id_zona_padre
 WHERE z.id_zona=p_id_zona AND z.activa AND padre.activa AND g.nivel='sector') THEN
  RAISE EXCEPTION 'Selecciona un sector activo' USING ERRCODE='22023'; END IF;
 IF v_anterior IS DISTINCT FROM p_id_zona THEN
  UPDATE public.animales SET id_zona_habitual=p_id_zona,zona_habitual_asignada_en=clock_timestamp(),
  zona_habitual_asignada_por=auth.uid() WHERE id_animal=p_id_animal;
 END IF;
 RETURN privado.ficha_animal_json(p_id_animal);
END $function$
;
CREATE OR REPLACE FUNCTION privado.bloquear_ficha_revision(p_id_animal uuid, p_version_esperada bigint)
 RETURNS animales
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

DECLARE

    v_animal public.animales%ROWTYPE;

BEGIN

    PERFORM privado.exigir_rol_animal(

        auth.uid(),

        ARRAY[2, 3]::smallint[]

    );

    SELECT a.*

    INTO v_animal

    FROM public.animales a

    WHERE a.id_animal = p_id_animal

    FOR UPDATE;

    IF NOT FOUND

        OR v_animal.eliminado IS TRUE

        OR v_animal.activo IS FALSE

    THEN

        RAISE EXCEPTION

            'La ficha no esta disponible.'

            USING ERRCODE = '42501';

    END IF;

    IF p_version_esperada IS NULL

        OR v_animal.version_ficha
            IS DISTINCT FROM p_version_esperada

    THEN

        RAISE EXCEPTION

            'La ficha fue modificada. Actualiza los datos.'

            USING ERRCODE = 'PT409';

    END IF;

    RETURN v_animal;

END;

$function$
;
CREATE OR REPLACE FUNCTION privado.exigir_correccion_ficha_animal(p_usuario uuid, p_id_animal uuid, p_version_esperada bigint, p_corregir_datos boolean, p_corregir_fotografia boolean, p_id_verificacion uuid DEFAULT NULL::uuid)
 RETURNS animales
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_animal public.animales%ROWTYPE;
    v_verificacion public.verificaciones_fisicas_animales%ROWTYPE;
BEGIN

    -- 1. Validar la solicitud de correccion.

    IF p_corregir_datos IS NULL
        OR p_corregir_fotografia IS NULL
        OR NOT (
            p_corregir_datos
            OR p_corregir_fotografia
        )
    THEN
        RAISE EXCEPTION
            'Debe seleccionar una correccion.'
            USING ERRCODE = '22023';
    END IF;

    -- 2. Reutilizar las validaciones existentes:
    -- permisos, estado, responsable y version.

    v_animal := privado.exigir_edicion_ficha_animal(
        p_usuario,
        p_id_animal,
        p_version_esperada
    );

    -- 3. Exigir una revision activa.

    IF v_animal.revision_administrativa NOT IN (
        'en_revision',
        'devuelta'
    ) THEN
        RAISE EXCEPTION
            'Debe iniciar o retomar la revision.'
            USING ERRCODE = '22023';
    END IF;

    -- 4. Comprobar el responsable actual.

    IF v_animal.revision_asignada_a
        IS DISTINCT FROM p_usuario
    THEN
        RAISE EXCEPTION
            'Solo el responsable puede corregir la ficha.'
            USING ERRCODE = '42501';
    END IF;

    -- 5. Obtener la ultima verificacion del ciclo.

    v_verificacion :=
        privado.ultima_verificacion_fisica_animal(
            p_id_animal
        );

    IF v_verificacion.id_verificacion IS NULL THEN
        RAISE EXCEPTION
            'Debe realizar primero la verificacion fisica.'
            USING ERRCODE = '22023';
    END IF;

    IF p_id_verificacion IS NOT NULL
        AND v_verificacion.id_verificacion IS DISTINCT FROM p_id_verificacion
    THEN
        RAISE EXCEPTION 'La verificacion original ha cambiado.'
            USING ERRCODE = 'PT409';
    END IF;

    -- 6. Comprobar que la evidencia siga vigente.

    IF v_verificacion.ciclo_revision
        IS DISTINCT FROM v_animal.ciclo_revision
        OR v_verificacion.version_ficha
            IS DISTINCT FROM v_animal.version_ficha
        OR v_verificacion.realizado_por
            IS DISTINCT FROM p_usuario
    THEN
        RAISE EXCEPTION
            'Debe realizar una nueva verificacion fisica.'
            USING ERRCODE = 'PT409';
    END IF;

    -- 7. Exigir que el animal haya sido localizado
    -- y que la verificacion justifique correcciones.

    IF v_verificacion.animal_localizado IS NOT TRUE
        OR v_verificacion.resultado
            IS DISTINCT FROM 'con_observaciones'
    THEN
        RAISE EXCEPTION
            'La verificacion no autoriza correcciones.'
            USING ERRCODE = '22023';
    END IF;

    -- 8. Autorizar la correccion de datos.

    IF p_corregir_datos IS TRUE
        AND v_verificacion.coincide_caracteristicas
            IS DISTINCT FROM FALSE
    THEN
        RAISE EXCEPTION
            'La verificacion no justifica corregir los datos.'
            USING ERRCODE = '22023';
    END IF;

    -- 9. Autorizar la correccion de fotografia.

    IF p_corregir_fotografia IS TRUE
        AND v_verificacion.coincide_fotografia
            IS DISTINCT FROM FALSE
    THEN
        RAISE EXCEPTION
            'La verificacion no justifica corregir la fotografia.'
            USING ERRCODE = '22023';
    END IF;

    RETURN v_animal;

END;
$function$
;
CREATE OR REPLACE FUNCTION privado.exigir_edicion_ficha_animal(p_usuario uuid, p_id_animal uuid, p_version_esperada bigint)
 RETURNS animales
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

DECLARE

    v_animal public.animales%ROWTYPE;

BEGIN

    PERFORM privado.exigir_rol_animal(
        p_usuario,
        ARRAY[2, 3]::smallint[]
    );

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

    IF v_animal.activo IS FALSE THEN

        RAISE EXCEPTION
            'No se puede editar una ficha archivada.'
            USING ERRCODE = '22023';

    END IF;

    IF v_animal.revision_administrativa NOT IN (
        'pendiente',
        'en_revision',
        'devuelta',
        'aprobada'
    ) THEN

        RAISE EXCEPTION
            'El estado actual no permite editar la ficha.'
            USING ERRCODE = '22023';

    END IF;

    IF v_animal.revision_administrativa IN (
        'en_revision',
        'devuelta'
    )
    AND v_animal.revision_asignada_a
        IS DISTINCT FROM p_usuario
    THEN

        RAISE EXCEPTION
            'La ficha debe estar asignada al responsable.'
            USING ERRCODE = '42501';

    END IF;

    IF v_animal.revision_administrativa = 'pendiente'
        AND v_animal.revision_asignada_a IS NOT NULL
        AND v_animal.revision_asignada_a
            IS DISTINCT FROM p_usuario
    THEN

        RAISE EXCEPTION
            'La ficha esta asignada a otra persona.'
            USING ERRCODE = '42501';

    END IF;

    IF p_version_esperada IS NULL
        OR v_animal.version_ficha
            IS DISTINCT FROM p_version_esperada
    THEN

        RAISE EXCEPTION
            'La ficha fue modificada. Actualiza los datos.'
            USING ERRCODE = 'PT409';

    END IF;

    RETURN v_animal;

END;
$function$
;
CREATE OR REPLACE FUNCTION privado.gobernanza_ejecutar_colectiva(p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  s public.solicitudes_administrativas%ROWTYPE;
  v_roles smallint[]; v_posteriores smallint[];
  v_electores uuid[]; v_esperados uuid[]; v_favor integer;
  v_ahora timestamptz; v_activo smallint; v_cuenta_activa boolean;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  IF s.estado <> 'aprobada' THEN RETURN s.estado; END IF;
  IF s.tipo NOT IN ('nombramiento','destitucion') OR s.mecanismo NOT IN ('oposicion_12h','votacion') THEN
    RAISE EXCEPTION 'Procedimiento requiere otra vía de verificación.' USING ERRCODE='42501';
  END IF;
  -- Bloqueo del perfil afectado antes de releer sus asignaciones y selección.
  SELECT p.id_rol,p.activo INTO v_activo,v_cuenta_activa
  FROM public.perfiles_usuario p WHERE p.id_usuario=s.id_afectado FOR UPDATE;
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN 'cancelada'; END IF;
  v_roles:=privado.gobernanza_roles(s.id_afectado);
  IF v_cuenta_activa IS DISTINCT FROM true OR v_roles IS DISTINCT FROM s.roles_anteriores
      OR NOT (s.id_solicitante=ANY(s.administradores_al_crear))
      OR NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id=s.id_afectado AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$') THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Cuenta, roles o participantes cambiaron.');
    RETURN 'cancelada';
  END IF;
  IF s.fecha_inicio_plazo IS NULL OR s.fecha_limite IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.eventos_gobernanza WHERE id_solicitud=p_id AND tipo_evento='aprobada'
  ) THEN RAISE EXCEPTION 'No existe decisión verificable.' USING ERRCODE='42501'; END IF;
  IF clock_timestamp()<s.fecha_inicio_plazo OR NOT privado.gobernanza_aviso_plazo_confirmado(p_id) THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Avisos de plazo no confirmados antes del inicio.');
    RETURN 'cancelada';
  END IF;
  -- Confirma entregas obligatorias; no acepta una aprobación prematura.
  IF EXISTS (
    SELECT 1 FROM (SELECT s.id_afectado AS id UNION SELECT id_usuario FROM public.electores_administrativos WHERE id_solicitud=p_id) d
    CROSS JOIN (VALUES('aplicacion'),('correo')) c(canal)
    WHERE NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza e USING(id_evento)
      WHERE e.id_solicitud=p_id AND e.tipo_evento='creada' AND en.id_destinatario=d.id AND en.canal=c.canal AND en.estado='enviado')
  ) THEN RAISE EXCEPTION 'Faltan avisos iniciales obligatorios.' USING ERRCODE='42501'; END IF;
  IF s.mecanismo='oposicion_12h' THEN
    IF s.tipo<>'destitucion' OR cardinality(s.administradores_al_crear)<>2
       OR clock_timestamp()<s.fecha_limite OR s.fecha_limite-s.fecha_inicio_plazo<>interval '12 hours' THEN
      RAISE EXCEPTION 'No ha concluido un plazo válido de oposición.' USING ERRCODE='42501';
    END IF;
  ELSE
    v_esperados:=CASE WHEN s.tipo='destitucion' THEN array_remove(s.administradores_al_crear,s.id_afectado) ELSE s.administradores_al_crear END;
    SELECT coalesce(array_agg(id_usuario ORDER BY id_usuario),ARRAY[]::uuid[]) INTO v_electores
      FROM public.electores_administrativos WHERE id_solicitud=p_id;
    SELECT count(*)::integer INTO v_favor FROM public.votos_administrativos
      WHERE id_solicitud=p_id AND voto='a_favor' AND fecha_voto>=s.fecha_inicio_plazo AND fecha_voto<s.fecha_limite;
    IF v_electores IS DISTINCT FROM v_esperados OR cardinality(v_electores)<>s.total_electores
       OR s.total_electores<2 OR s.votos_requeridos<>greatest(2,ceil(s.total_electores*0.75)::integer)
       OR v_favor<s.votos_requeridos OR s.id_afectado=ANY(v_electores) THEN
      RAISE EXCEPTION 'Electorado o votos insuficientes.' USING ERRCODE='42501';
    END IF;
  END IF;
  IF s.tipo='destitucion' THEN
    IF NOT (3::smallint=ANY(v_roles)) OR NOT (s.id_afectado=ANY(s.administradores_al_crear))
       OR privado.bloquear_administradores_activos(s.id_afectado)<1 THEN
      PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Retiro incompatible con protección administrativa.'); RETURN 'cancelada';
    END IF;
    v_posteriores:=array_remove(v_roles,3::smallint);
  ELSE
    IF 3::smallint=ANY(v_roles) THEN
      PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','El candidato ya posee rol administrador.'); RETURN 'cancelada';
    END IF;
    v_posteriores:=ARRAY[1,2,3]::smallint[];
  END IF;
  v_ahora:=clock_timestamp();
  -- Cierra la solicitud ANTES del cambio para que el trigger de congelación
  -- no lo bloquee. El bloqueo común sigue adquirido; todo es atómico y no
  -- hay excepción capturada que permita confirmar un cambio incompleto.
  UPDATE public.solicitudes_administrativas SET estado='ejecutada',fecha_resolucion=v_ahora,
    fecha_ejecucion=v_ahora,roles_posteriores=v_posteriores WHERE id_solicitud=p_id AND estado='aprobada';
  IF NOT FOUND THEN RAISE EXCEPTION 'La decisión cambió.' USING ERRCODE='PT409'; END IF;
  IF s.tipo='destitucion' THEN
    IF v_activo=3 THEN UPDATE public.perfiles_usuario SET id_rol=1 WHERE id_usuario=s.id_afectado; END IF;
    UPDATE public.usuario_roles SET activo=false WHERE id_usuario=s.id_afectado AND id_rol=3 AND activo IS TRUE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Asignación no disponible.'; END IF;
  ELSE
    PERFORM privado.gobernanza_asignar_personal_base(s.id_solicitante,s.id_afectado,v_ahora);
    INSERT INTO public.usuario_roles(id_usuario,id_rol,activo,asignado_por,fecha_asignacion)
    VALUES(s.id_afectado,3,true,s.id_solicitante,v_ahora)
    ON CONFLICT(id_usuario,id_rol) DO UPDATE SET activo=true,asignado_por=excluded.asignado_por,fecha_asignacion=excluded.fecha_asignacion;
  END IF;
  IF privado.gobernanza_roles(s.id_afectado) IS DISTINCT FROM v_posteriores THEN
    RAISE EXCEPTION 'Resultado de roles inesperado.';
  END IF;
  INSERT INTO public.bitacora_cambio_roles(id_administrador,id_usuario_afectado,rol_anterior,rol_nuevo,fecha_cambio,accion)
  VALUES(s.id_solicitante,s.id_afectado,CASE WHEN s.tipo='destitucion' THEN 3 ELSE 1 END,
    CASE WHEN s.tipo='destitucion' THEN 1 ELSE 3 END,v_ahora,CASE WHEN s.tipo='destitucion' THEN 'retiro' ELSE 'asignacion' END);
  PERFORM privado.gobernanza_evento(p_id,NULL,'ejecutada',jsonb_build_object('tipo',s.tipo,'roles_anteriores',v_roles,
    'roles_posteriores',v_posteriores,'motivo',s.motivo,'fecha_ejecucion',v_ahora),
    ARRAY[s.id_solicitante,s.id_afectado] || s.administradores_al_crear);
  RETURN 'ejecutada';
END $function$
;
CREATE OR REPLACE FUNCTION public.confirmar_correccion_ficha_animal(p_usuario uuid, p_id_solicitud uuid, p_token_procesamiento uuid, p_huella_solicitud text, p_nombre text, p_especie text, p_raza text, p_sexo text, p_caracteristicas_fisicas text, p_observaciones text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

    v_animal public.animales%ROWTYPE;

    v_version_actual bigint;

    v_id_fotografia uuid;
    v_id_fotografia_guardada uuid;

v_version_antes_fotografia bigint;

v_version_despues_fotografia bigint;

    v_resultado jsonb;

BEGIN

    -- 1. Validar los permisos actuales.

    PERFORM privado.exigir_rol_animal(
        p_usuario,
        ARRAY[2, 3]::smallint[]
    );

    -- 2. Bloquear la solicitud.

    SELECT s.*
    INTO v_solicitud
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = p_id_solicitud
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION
            'Solicitud de correccion no encontrada.'
            USING ERRCODE = '22023';
    END IF;

    -- 3. Validar propietario y huella.

    IF v_solicitud.id_usuario
        IS DISTINCT FROM p_usuario
        OR v_solicitud.huella_solicitud
            IS DISTINCT FROM p_huella_solicitud
    THEN
        RAISE EXCEPTION
            'La solicitud no corresponde a esta operacion.'
            USING ERRCODE = '42501';
    END IF;

    -- 4. Recuperar una operacion ya completada.

    IF v_solicitud.estado = 'completada' THEN
        RETURN v_solicitud.resultado;
    END IF;

    -- 5. Validar el procesamiento exclusivo.

    IF v_solicitud.estado NOT IN (
        'procesando',
        'fotografia_subida'
    )
        OR p_token_procesamiento IS NULL
        OR v_solicitud.token_procesamiento
            IS DISTINCT FROM p_token_procesamiento
        OR v_solicitud.procesamiento_hasta IS NULL
        OR v_solicitud.procesamiento_hasta
            <= clock_timestamp()
    THEN
        RAISE EXCEPTION
            'La solicitud no tiene procesamiento vigente.'
            USING ERRCODE = '42501';
    END IF;

    -- 6. Validar el motivo.

    IF p_motivo IS NULL
        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000
    THEN
        RAISE EXCEPTION
            'El motivo de correccion no es valido.'
            USING ERRCODE = '22023';
    END IF;

    -- 7. Validar la fotografia y adquirir su bloqueo.

    IF v_solicitud.corregir_fotografia THEN

        IF v_solicitud.estado <> 'fotografia_subida'
            OR v_solicitud.fotografia_public_id IS NULL
            OR v_solicitud.fotografia_url IS NULL
        THEN
            RAISE EXCEPTION
                'La fotografia no ha sido confirmada.'
                USING ERRCODE = '22023';
        END IF;

        v_id_fotografia := p_id_solicitud;

        IF v_solicitud.fotografia_public_id
            IS DISTINCT FROM (
                'patitas_espoch/animales/'
                || v_solicitud.id_animal::text
                || '/'
                || v_id_fotografia::text
            )
        THEN
            RAISE EXCEPTION
                'Identificador de fotografia incorrecto.'
                USING ERRCODE = '22023';
        END IF;

        PERFORM pg_catalog.pg_advisory_xact_lock(
            pg_catalog.hashtextextended(
                'patitas:foto:'
                || v_id_fotografia::text,
                0
            )
        );

    END IF;

    -- 8. Validar la autorizacion de correccion.

    v_animal := privado.exigir_correccion_ficha_animal(
        p_usuario,
        v_solicitud.id_animal,
        v_solicitud.version_esperada,
        v_solicitud.corregir_datos,
        v_solicitud.corregir_fotografia,
        v_solicitud.id_verificacion
    );

    IF v_animal.ciclo_revision
        IS DISTINCT FROM v_solicitud.ciclo_revision
    THEN
        RAISE EXCEPTION
            'El ciclo de revision ha cambiado.'
            USING ERRCODE = 'PT409';
    END IF;

    -- Revalidar el token despues de adquirir los bloqueos.

    IF v_solicitud.estado NOT IN (
        'procesando',
        'fotografia_subida'
    )
        OR p_token_procesamiento IS NULL
        OR v_solicitud.token_procesamiento
            IS DISTINCT FROM p_token_procesamiento
        OR v_solicitud.procesamiento_hasta IS NULL
        OR v_solicitud.procesamiento_hasta
            <= clock_timestamp()
    THEN
        RAISE EXCEPTION
            'El procesamiento perdio vigencia durante la espera de bloqueos.'
            USING ERRCODE = '42501';
    END IF;

    v_version_actual := v_animal.version_ficha;

    -- 9. Aplicar los cambios de datos.

    IF v_solicitud.corregir_datos THEN

        PERFORM privado.editar_datos_ficha_animal_interno(
            p_usuario,
            v_solicitud.id_animal,
            v_version_actual,
            p_nombre,
            p_especie,
            p_raza,
            p_sexo,
            p_caracteristicas_fisicas,
            p_observaciones,
            p_motivo
        );

        SELECT a.version_ficha
        INTO STRICT v_version_actual
        FROM public.animales a
        WHERE a.id_animal = v_solicitud.id_animal;

    END IF;

    -- 10. Aplicar y comprobar la nueva fotografia.

IF v_solicitud.corregir_fotografia THEN

    v_version_antes_fotografia := v_version_actual;

    v_id_fotografia_guardada :=
        privado.actualizar_fotografia_ficha_animal_interno(
            p_usuario,
            v_solicitud.id_animal,
            v_version_actual,
            v_id_fotografia,
            v_solicitud.fotografia_url,
            v_solicitud.fotografia_public_id,
            p_motivo
        );

    -- Comprobar el identificador devuelto.

    IF v_id_fotografia_guardada
        IS DISTINCT FROM v_id_fotografia
    THEN

        RAISE EXCEPTION
            'La fotografia guardada no corresponde a la solicitud.'
            USING ERRCODE = '23514';

    END IF;

    -- Comprobar la persistencia de la fotografia.

    IF NOT EXISTS (
        SELECT 1
        FROM public.fotografias f
        WHERE f.id_fotografia = v_id_fotografia
          AND f.id_animal = v_solicitud.id_animal
          AND f.id_avistamiento IS NULL
          AND f.subida_por = p_usuario
          AND f.public_id_cloudinary =
              v_solicitud.fotografia_public_id
          AND f.url_fotografia =
              v_solicitud.fotografia_url
    ) THEN

        RAISE EXCEPTION
            'No se pudo comprobar el guardado de la fotografia.'
            USING ERRCODE = '23514';

    END IF;

    -- Comprobar el incremento exclusivo de la version.

    SELECT a.version_ficha
    INTO STRICT v_version_despues_fotografia
    FROM public.animales a
    WHERE a.id_animal = v_solicitud.id_animal;

    IF v_version_despues_fotografia
        IS DISTINCT FROM (v_version_antes_fotografia + 1)
    THEN

        RAISE EXCEPTION
            'La fotografia no genero la version esperada.'
            USING ERRCODE = '23514';

    END IF;

    -- Comprobar el historial de la operacion.

    IF NOT EXISTS (
        SELECT 1
        FROM public.historial_edicion_animales h
        WHERE h.id_animal = v_solicitud.id_animal
          AND h.realizado_por = p_usuario
          AND h.ciclo_revision = v_solicitud.ciclo_revision
          AND h.tipo_edicion = 'fotografia'
          AND h.version_anterior = v_version_antes_fotografia
          AND h.version_nueva = v_version_despues_fotografia
          AND h.datos_nuevos ->> 'id_fotografia' =
              v_id_fotografia::text
    ) THEN

        RAISE EXCEPTION
            'No se registro el historial de la fotografia.'
            USING ERRCODE = '23514';

    END IF;

    v_version_actual := v_version_despues_fotografia;

END IF;



    -- 11. Recuperar la version definitiva.

    SELECT a.version_ficha
    INTO STRICT v_version_actual
    FROM public.animales a
    WHERE a.id_animal = v_solicitud.id_animal;

    IF v_version_actual
        <= v_solicitud.version_esperada
    THEN
        RAISE EXCEPTION
            'No se realizaron cambios efectivos.'
            USING ERRCODE = '22023';
    END IF;

    -- 12. Construir el resultado persistente.

    v_resultado := jsonb_build_object(
        'id_solicitud', p_id_solicitud,
        'id_animal', v_solicitud.id_animal,
        'estado', 'completada',
        'version_anterior', v_solicitud.version_esperada,
        'version_resultante', v_version_actual,
        'id_fotografia', v_id_fotografia,
        'requiere_verificacion', TRUE
    );

    -- 13. Confirmar la solicitud.

    UPDATE privado.solicitudes_correccion_animal
    SET
        estado = 'completada',
        version_resultante = v_version_actual,
        resultado = v_resultado,
        codigo_error = NULL,
        token_procesamiento = NULL,
        procesamiento_hasta = NULL,
        fecha_actualizacion = clock_timestamp(),
        fecha_finalizacion = clock_timestamp()
    WHERE id_solicitud = p_id_solicitud;

    RETURN v_resultado;

END;
$function$
;
CREATE OR REPLACE FUNCTION public.confirmar_fotografia_correccion_animal(p_usuario uuid, p_id_solicitud uuid, p_token_procesamiento uuid, p_huella_solicitud text, p_public_id text, p_url_fotografia text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

    v_animal public.animales%ROWTYPE;

    v_public_id_esperado text;

BEGIN

    -- 1. Validar permisos actuales.

    PERFORM privado.exigir_rol_animal(
        p_usuario,
        ARRAY[2, 3]::smallint[]
    );

    -- 2. Bloquear la solicitud.

    SELECT s.*
    INTO v_solicitud
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = p_id_solicitud
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'Solicitud de correccion no encontrada.'
            USING ERRCODE = '22023';

    END IF;

    -- 3. Validar propietario y huella.

    IF v_solicitud.id_usuario
        IS DISTINCT FROM p_usuario

        OR v_solicitud.huella_solicitud
            IS DISTINCT FROM p_huella_solicitud

    THEN

        RAISE EXCEPTION
            'La solicitud no corresponde a esta operacion.'
            USING ERRCODE = '42501';

    END IF;

    -- 4. Comprobar que requiere fotografia.

    IF v_solicitud.corregir_fotografia IS NOT TRUE THEN

        RAISE EXCEPTION
            'La solicitud no requiere fotografia.'
            USING ERRCODE = '22023';

    END IF;

    -- 5. Validar el identificador determinista.

    v_public_id_esperado :=
        'patitas_espoch/animales/'
        || v_solicitud.id_animal::text
        || '/'
        || p_id_solicitud::text;

    IF p_public_id
        IS DISTINCT FROM v_public_id_esperado

        OR p_url_fotografia IS NULL

        OR length(p_url_fotografia) > 2048

        OR p_url_fotografia !~
            '^https://res\.cloudinary\.com/[A-Za-z0-9_-]+/image/upload/v[0-9]+/patitas_espoch/animales/[0-9a-f-]+/[0-9a-f-]+\.(jpg|jpeg|png|webp)$'

        OR p_url_fotografia !~
            (
                '/' || v_public_id_esperado
                || '\.(jpg|jpeg|png|webp)$'
            )

    THEN

        RAISE EXCEPTION
            'La referencia de fotografia no es valida.'
            USING ERRCODE = '22023';

    END IF;

    -- 6. Recuperar una operacion completada.

    IF v_solicitud.estado = 'completada' THEN

        IF v_solicitud.fotografia_public_id
            IS DISTINCT FROM p_public_id

            OR v_solicitud.fotografia_url
                IS DISTINCT FROM p_url_fotografia

        THEN

            RAISE EXCEPTION
                'La fotografia no coincide con la registrada.'
                USING ERRCODE = '42501';

        END IF;

        RETURN v_solicitud.resultado;

    END IF;

    -- 7. Validar el token de procesamiento.

    IF v_solicitud.estado NOT IN (
        'procesando',
        'fotografia_subida'
    )

        OR p_token_procesamiento IS NULL

        OR v_solicitud.token_procesamiento
            IS DISTINCT FROM p_token_procesamiento

        OR v_solicitud.procesamiento_hasta IS NULL

        OR v_solicitud.procesamiento_hasta
            <= clock_timestamp()

    THEN

        RAISE EXCEPTION
            'El procesamiento no se encuentra vigente.'
            USING ERRCODE = '42501';

    END IF;

    -- 8. Mantener el orden de bloqueos.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            'patitas:foto:' || p_id_solicitud::text,
            0
        )
    );

    -- 9. Validar nuevamente la autorizacion.

    v_animal := privado.exigir_correccion_ficha_animal(
        p_usuario,
        v_solicitud.id_animal,
        v_solicitud.version_esperada,
        v_solicitud.corregir_datos,
        v_solicitud.corregir_fotografia,
        v_solicitud.id_verificacion
    );

    IF v_animal.ciclo_revision
        IS DISTINCT FROM v_solicitud.ciclo_revision
    THEN

        RAISE EXCEPTION
            'El ciclo de revision ha cambiado.'
            USING ERRCODE = 'PT409';

    END IF;
    -- Revalidar el token despues de adquirir los bloqueos.

    IF v_solicitud.estado NOT IN (
        'procesando',
        'fotografia_subida'
    )
        OR p_token_procesamiento IS NULL
        OR v_solicitud.token_procesamiento
            IS DISTINCT FROM p_token_procesamiento
        OR v_solicitud.procesamiento_hasta IS NULL
        OR v_solicitud.procesamiento_hasta
            <= clock_timestamp()
    THEN
        RAISE EXCEPTION
            'El procesamiento perdio vigencia durante la espera de bloqueos.'
            USING ERRCODE = '42501';
    END IF;
    -- 10. Impedir sustituir una fotografia confirmada.

    IF v_solicitud.fotografia_public_id IS NOT NULL
        OR v_solicitud.fotografia_url IS NOT NULL
    THEN

        IF v_solicitud.fotografia_public_id
            IS DISTINCT FROM p_public_id

            OR v_solicitud.fotografia_url
                IS DISTINCT FROM p_url_fotografia

        THEN

            RAISE EXCEPTION
                'La solicitud ya contiene otra fotografia.'
                USING ERRCODE = '42501';

        END IF;

    END IF;

    -- 11. Impedir reutilizar una fotografia registrada.

    IF EXISTS (
        SELECT 1
        FROM public.fotografias f
        WHERE f.id_fotografia = p_id_solicitud
            OR f.public_id_cloudinary = p_public_id
    ) THEN

        RAISE EXCEPTION
            'La fotografia ya se encuentra registrada.'
            USING ERRCODE = '42501';

    END IF;

    -- 12. Registrar la referencia de Cloudinary.

    UPDATE privado.solicitudes_correccion_animal
    SET

        estado = 'fotografia_subida',

        fotografia_public_id = p_public_id,

        fotografia_url = p_url_fotografia,

        fecha_actualizacion = clock_timestamp()

    WHERE id_solicitud = p_id_solicitud

    RETURNING *
    INTO v_solicitud;

    -- 13. Devolver el resultado al servidor.

    RETURN jsonb_build_object(
        'id_solicitud', v_solicitud.id_solicitud,
        'id_animal', v_solicitud.id_animal,
        'estado', v_solicitud.estado,
        'fotografia_public_id',
            v_solicitud.fotografia_public_id,
        'fotografia_url',
            v_solicitud.fotografia_url,
        'procesamiento_hasta',
            v_solicitud.procesamiento_hasta
    );

END;
$function$
;
CREATE OR REPLACE FUNCTION public.decidir_revision_animal(p_id_animal uuid, p_version_esperada bigint, p_id_recomendacion uuid, p_decision text, p_motivo text, p_categoria_rechazo text, p_instrucciones_correccion text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

    v_recomendacion
        public.recomendaciones_revision_animales%ROWTYPE;

    v_verificacion
        public.verificaciones_fisicas_animales%ROWTYPE;

    v_id_decision uuid;

BEGIN

    -- Exclusivamente administradores activos.

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[3]::smallint[]
    );

    -- Bloquear la ficha y comprobar su version.

    v_animal := privado.bloquear_ficha_revision(
        p_id_animal,
        p_version_esperada
    );

    IF v_animal.revision_administrativa
        <> 'pendiente_decision'
    THEN

        RAISE EXCEPTION
            'La ficha no esta pendiente de decision.'
            USING ERRCODE = '22023';

    END IF;

    -- Validar formulario administrativo.

    IF p_decision IS NULL

        OR p_decision NOT IN (
            'aprobada',
            'devuelta',
            'rechazada'
        )

        OR p_motivo IS NULL

        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000

        OR length(
            coalesce(p_instrucciones_correccion, '')
        ) > 2000

    THEN

        RAISE EXCEPTION
            'Completa correctamente la decision.'
            USING ERRCODE = '22023';

    END IF;

    IF p_decision = 'devuelta'

        AND nullif(
            btrim(p_instrucciones_correccion), ''
        ) IS NULL

    THEN

        RAISE EXCEPTION
            'Indica las correcciones que deben realizarse.'
            USING ERRCODE = '22023';

    END IF;

    IF p_decision = 'rechazada'

        AND (
            p_categoria_rechazo IS NULL

            OR p_categoria_rechazo NOT IN (
                'animal_no_localizado',
                'identidad_no_confirmada',
                'datos_incorrectos',
                'registro_duplicado',
                'fuera_del_alcance',
                'evidencia_insuficiente',
                'otro'
            )
        )

    THEN

        RAISE EXCEPTION
            'Selecciona una categoria de rechazo.'
            USING ERRCODE = '22023';

    END IF;

    IF p_decision <> 'rechazada'
        AND p_categoria_rechazo IS NOT NULL
    THEN

        RAISE EXCEPTION
            'La categoria solo corresponde a un rechazo.'
            USING ERRCODE = '22023';

    END IF;

    -- Recuperar la recomendacion vigente.

    v_recomendacion :=
        privado.ultima_recomendacion_revision_animal(
            p_id_animal
        );

    IF v_recomendacion.id_recomendacion IS NULL

        OR v_recomendacion.id_recomendacion
            IS DISTINCT FROM p_id_recomendacion

        OR v_recomendacion.version_ficha
            IS DISTINCT FROM v_animal.version_ficha

        OR v_recomendacion.ciclo_revision
            IS DISTINCT FROM v_animal.ciclo_revision

        OR v_recomendacion.realizado_por
            IS DISTINCT FROM v_animal.revision_asignada_a

    THEN

        RAISE EXCEPTION
            'La recomendacion ya no esta vigente.'
            USING ERRCODE = 'PT409';

    END IF;

    -- Evitar decisiones duplicadas.

    IF EXISTS (

        SELECT 1

        FROM public.decisiones_revision_animales d

        WHERE d.id_recomendacion =
            v_recomendacion.id_recomendacion

    ) THEN

        RAISE EXCEPTION
            'Esta recomendacion ya tiene una decision.'
            USING ERRCODE = '22023';

    END IF;

    -- Recuperar la verificacion asociada.

    SELECT v.*

    INTO v_verificacion

    FROM public.verificaciones_fisicas_animales v

    WHERE v.id_verificacion =
        v_recomendacion.id_verificacion

        AND v.id_animal = p_id_animal

        AND v.ciclo_revision =
            v_animal.ciclo_revision

        AND v.version_ficha =
            v_animal.version_ficha

        AND v.realizado_por =
            v_recomendacion.realizado_por;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La verificacion asociada no es valida.'
            USING ERRCODE = '22023';

    END IF;

    -- La aprobacion requiere recomendacion y
    -- verificacion fisica favorables.

    IF p_decision = 'aprobada'

        AND (

            v_recomendacion.recomendacion
                <> 'favorable'

            OR v_verificacion.resultado
                <> 'verificada'

        )

    THEN

        RAISE EXCEPTION
            'No se puede aprobar sin una revision favorable.'
            USING ERRCODE = '22023';

    END IF;

    -- Registrar la decision administrativa.

    INSERT INTO public.decisiones_revision_animales (

        id_animal,

        id_recomendacion,

        realizado_por,

        ciclo_revision,

        version_ficha,

        decision,

        motivo,

        categoria_rechazo,

        instrucciones_correccion

    )

    VALUES (

        p_id_animal,

        v_recomendacion.id_recomendacion,

        v_usuario,

        v_animal.ciclo_revision,

        v_animal.version_ficha,

        p_decision,

        btrim(p_motivo),

        p_categoria_rechazo,

        nullif(
            btrim(p_instrucciones_correccion), ''
        )

    )

    RETURNING id_decision

    INTO v_id_decision;

    -- ========================================================
    -- APROBACION
    -- ========================================================

    IF p_decision = 'aprobada' THEN

        UPDATE public.animales

        SET

            revision_administrativa = 'aprobada',

            revisado_por = v_usuario,

            fecha_revision = clock_timestamp(),

            observacion_revision = btrim(p_motivo),

            revision_asignada_a = NULL,

            revision_asignada_en = NULL,

            revision_actualizada_en = clock_timestamp()

        WHERE id_animal = p_id_animal;

    -- ========================================================
    -- DEVOLUCION PARA CORRECCIONES
    -- ========================================================

    ELSIF p_decision = 'devuelta' THEN

        UPDATE public.animales

        SET

            revision_administrativa = 'devuelta',

            revisado_por = v_usuario,

            fecha_revision = clock_timestamp(),

            observacion_revision = btrim(p_motivo),

            revision_actualizada_en = clock_timestamp(),

            version_ficha = version_ficha + 1

        WHERE id_animal = p_id_animal;

    -- ========================================================
    -- RECHAZO Y ARCHIVADO AUTOMATICO
    -- ========================================================

    ELSIF p_decision = 'rechazada' THEN

        UPDATE public.animales

        SET

            revision_administrativa = 'rechazada',

            revisado_por = v_usuario,

            fecha_revision = clock_timestamp(),

            observacion_revision = btrim(p_motivo),

            revision_asignada_a = NULL,

            revision_asignada_en = NULL,

            revision_actualizada_en = clock_timestamp()

        WHERE id_animal = p_id_animal;

        -- Reutilizar el procedimiento existente de archivado.
        -- Si falla, se revierte toda la decision.

        PERFORM public.archivar_ficha_animal(
            p_id_animal
        );

        IF EXISTS (

            SELECT 1

            FROM public.animales a

            WHERE a.id_animal = p_id_animal

                AND a.activo IS TRUE

        ) THEN

            RAISE EXCEPTION
                'No se pudo archivar la ficha rechazada.';

        END IF;

    END IF;

    RETURN jsonb_build_object(

        'id_decision', v_id_decision,

        'decision', p_decision,

        'ficha',

            privado.ficha_animal_json(
                p_id_animal
            )

    );

END;

$function$
;
CREATE OR REPLACE FUNCTION public.iniciar_solicitud_correccion_animal(p_usuario uuid, p_id_solicitud uuid, p_id_animal uuid, p_version_esperada bigint, p_corregir_datos boolean, p_corregir_fotografia boolean, p_huella_solicitud text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE

    v_solicitud privado.solicitudes_correccion_animal%ROWTYPE;

    v_animal public.animales%ROWTYPE;

    v_token uuid;

BEGIN

    -- 1. Validar permisos actuales.

    PERFORM privado.exigir_rol_animal(
        p_usuario,
        ARRAY[2, 3]::smallint[]
    );

    -- 2. Validar los parametros.

    IF p_id_solicitud IS NULL
        OR p_id_animal IS NULL
        OR p_version_esperada IS NULL
        OR p_version_esperada < 0
        OR p_corregir_datos IS NULL
        OR p_corregir_fotografia IS NULL
        OR NOT (
            p_corregir_datos
            OR p_corregir_fotografia
        )
        OR p_huella_solicitud IS NULL
        OR p_huella_solicitud !~ '^[a-f0-9]{64}$'
    THEN

        RAISE EXCEPTION
            'Solicitud de correccion invalida.'
            USING ERRCODE = '22023';

    END IF;

    -- 3. Serializar el registro de la misma solicitud.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            'patitas:correccion:'
            || p_id_solicitud::text,
            0
        )
    );

    -- 4. Buscar una solicitud anterior.

    SELECT s.*
    INTO v_solicitud
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = p_id_solicitud
    FOR UPDATE;

    IF FOUND THEN

        -- Impedir reutilizar el identificador
        -- con parametros diferentes.

        IF v_solicitud.id_usuario
            IS DISTINCT FROM p_usuario

            OR v_solicitud.id_animal
                IS DISTINCT FROM p_id_animal

            OR v_solicitud.version_esperada
                IS DISTINCT FROM p_version_esperada

            OR v_solicitud.corregir_datos
                IS DISTINCT FROM p_corregir_datos

            OR v_solicitud.corregir_fotografia
                IS DISTINCT FROM p_corregir_fotografia

            OR v_solicitud.huella_solicitud
                IS DISTINCT FROM p_huella_solicitud

        THEN

            RAISE EXCEPTION
                'Identificador de solicitud ya utilizado.'
                USING ERRCODE = '42501';

        END IF;

        -- Recuperar una correccion completada.

        IF v_solicitud.estado = 'completada' THEN

            RETURN v_solicitud.resultado;

        END IF;

        -- No recuperar solicitudes canceladas.

        IF v_solicitud.estado = 'cancelada' THEN

            RAISE EXCEPTION
                'La solicitud fue cancelada.'
                USING ERRCODE = '22023';

        END IF;

        -- Impedir procesamiento simultaneo.

        IF v_solicitud.token_procesamiento IS NOT NULL
            AND v_solicitud.procesamiento_hasta
                > clock_timestamp()
        THEN

            RETURN jsonb_build_object(
                'id_solicitud', p_id_solicitud,
                'estado', 'ocupada',
                'reintentar_despues',
                    v_solicitud.procesamiento_hasta
            );

        END IF;

        -- Validar nuevamente la autorizacion.

        v_animal := privado.exigir_correccion_ficha_animal(
            p_usuario,
            p_id_animal,
            p_version_esperada,
            p_corregir_datos,
            p_corregir_fotografia,
            v_solicitud.id_verificacion
        );

        IF v_animal.ciclo_revision
            IS DISTINCT FROM v_solicitud.ciclo_revision
        THEN

            RAISE EXCEPTION
                'El ciclo de revision ha cambiado.'
                USING ERRCODE = 'PT409';

        END IF;

    ELSE

        -- 5. Autorizar una nueva solicitud.

        v_animal := privado.exigir_correccion_ficha_animal(
            p_usuario,
            p_id_animal,
            p_version_esperada,
            p_corregir_datos,
            p_corregir_fotografia
        );

        INSERT INTO privado.solicitudes_correccion_animal (
            id_solicitud,
            id_animal,
            id_usuario,
            id_verificacion,
            ciclo_revision,
            version_esperada,
            corregir_datos,
            corregir_fotografia,
            huella_solicitud,
            estado
        )
        VALUES (
            p_id_solicitud,
            p_id_animal,
            p_usuario,
            (privado.ultima_verificacion_fisica_animal(p_id_animal)).id_verificacion,
            v_animal.ciclo_revision,
            p_version_esperada,
            p_corregir_datos,
            p_corregir_fotografia,
            p_huella_solicitud,
            'pendiente'
        );

    END IF;

    -- 6. Generar un token exclusivo de procesamiento.

    v_token := pg_catalog.gen_random_uuid();

    UPDATE privado.solicitudes_correccion_animal
    SET

        estado = CASE
            WHEN fotografia_public_id IS NOT NULL
                AND fotografia_url IS NOT NULL
            THEN 'fotografia_subida'
            ELSE 'procesando'
        END,

        token_procesamiento = v_token,

        procesamiento_hasta =
            clock_timestamp() + interval '5 minutes',

        intentos = intentos + 1,

        codigo_error = NULL,

        fecha_actualizacion = clock_timestamp()

    WHERE id_solicitud = p_id_solicitud

    RETURNING *
    INTO v_solicitud;

    -- 7. Devolver informacion al servidor.

    RETURN jsonb_build_object(
        'id_solicitud', v_solicitud.id_solicitud,
        'id_animal', v_solicitud.id_animal,
        'estado', v_solicitud.estado,
        'token_procesamiento', v_token,
        'procesamiento_hasta',
            v_solicitud.procesamiento_hasta,
        'corregir_datos',
            v_solicitud.corregir_datos,
        'corregir_fotografia',
            v_solicitud.corregir_fotografia,
        'fotografia_public_id',
            v_solicitud.fotografia_public_id,
        'fotografia_url',
            v_solicitud.fotografia_url,
        'intentos', v_solicitud.intentos
    );

END;
$function$
;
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
             USING ERRCODE = 'PT409';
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
CREATE OR REPLACE FUNCTION public.reabrir_verificacion_fisica_animal(p_id_animal uuid, p_version_esperada bigint, p_id_verificacion_esperada uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_usuario uuid := auth.uid();
    v_animal public.animales%ROWTYPE;
    v_verificacion public.verificaciones_fisicas_animales%ROWTYPE;
    v_version_nueva bigint;
BEGIN
    -- El mismo bloqueo de fila que usan recomendacion y decision.
    -- Comprueba rol autorizado, ficha activa y version esperada.
    v_animal := privado.bloquear_ficha_revision(
        p_id_animal, p_version_esperada
    );

    -- Una recomendacion ya enviada debe seguir el flujo administrativo.
    -- No se reabren fichas aprobadas, rechazadas ni pendientes de decision.
    IF v_animal.revision_administrativa NOT IN ('en_revision', 'devuelta') THEN
        RAISE EXCEPTION 'El estado actual no permite reabrir la verificacion.'
            USING ERRCODE = '22023';
    END IF;

    IF v_usuario IS NULL OR v_animal.revision_asignada_a IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION 'Solo el responsable actual puede reabrir la verificacion.'
            USING ERRCODE = '42501';
    END IF;

    IF p_motivo IS NULL OR length(btrim(p_motivo)) NOT BETWEEN 1 AND 2000
        OR p_motivo !~ '[^[:space:]]' THEN
        RAISE EXCEPTION 'Indica un motivo de reapertura de 1 a 2000 caracteres.'
            USING ERRCODE = '22023';
    END IF;

    v_verificacion := privado.ultima_verificacion_fisica_animal(p_id_animal);

    -- La version sola no distingue dos verificaciones de una misma ficha.
    -- Exigir tambien el ID exacto que el usuario estaba consultando.
    IF p_id_verificacion_esperada IS NULL
        OR v_verificacion.id_verificacion IS NULL
        OR v_verificacion.id_verificacion IS DISTINCT FROM p_id_verificacion_esperada
        OR v_verificacion.ciclo_revision IS DISTINCT FROM v_animal.ciclo_revision
        OR v_verificacion.version_ficha IS DISTINCT FROM v_animal.version_ficha
        OR v_verificacion.realizado_por IS DISTINCT FROM v_usuario THEN
        RAISE EXCEPTION 'La verificacion ya no esta vigente. Actualiza la ficha.'
            USING ERRCODE = 'PT409';
    END IF;

    -- La version es el mecanismo existente de control de concurrencia.
    -- Invalidar la evidencia inmediatamente, sin borrar historial ni cambiar
    -- datos del animal, fotografias, ciclo, responsable o estado.
    UPDATE public.animales
    SET version_ficha = version_ficha + 1,
        revision_actualizada_en = clock_timestamp()
    WHERE id_animal = p_id_animal
    RETURNING version_ficha INTO v_version_nueva;

    -- Motivo y detalle quedan en el historial inmutable de revision.
    -- El motivo sigue la politica de lectura del historial existente.
    INSERT INTO public.historial_revision_animales (
        id_animal, ciclo_revision, estado_anterior, estado_nuevo,
        accion, realizado_por, motivo, detalles, fecha_evento
    ) VALUES (
        p_id_animal, v_animal.ciclo_revision,
        v_animal.revision_administrativa, v_animal.revision_administrativa,
        'reapertura_verificacion', v_usuario, btrim(p_motivo),
        jsonb_build_object(
            'id_verificacion_invalidada', v_verificacion.id_verificacion,
            'resultado_anterior', v_verificacion.resultado,
            'version_anterior', v_animal.version_ficha,
            'version_nueva', v_version_nueva
        ),
        clock_timestamp()
    );

    RETURN jsonb_build_object(
        'id_animal', p_id_animal,
        'id_verificacion_invalidada', v_verificacion.id_verificacion,
        'ciclo_revision', v_animal.ciclo_revision,
        'version_actual', v_version_nueva,
        'vigente', false
    );
END;
$function$
;

CREATE OR REPLACE FUNCTION privado.actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

DECLARE

    v_usuario uuid;

    v_estado text;

BEGIN

    -- Validar los parametros originales.

    IF p_id_incidencia IS NULL

       OR coalesce(p_id_mensaje, 0) <= 0

       OR coalesce(p_telegram_user_id, 0) <= 0

       OR NOT coalesce(

           (
               p_estado_esperado = 'reportada'

               AND p_nuevo_estado = 'en_atencion'
           )

           OR

           (
               p_estado_esperado = 'en_atencion'

               AND p_nuevo_estado = 'resuelta'
           ),

           false

       )

    THEN

        RAISE EXCEPTION
            'Accion de Telegram invalida.'
            USING ERRCODE = '22023';

    END IF;


    -- Verificar vinculacion activa de Telegram.

    BEGIN

        SELECT id_usuario

        INTO STRICT v_usuario

        FROM public.vinculaciones_telegram

        WHERE telegram_user_id = p_telegram_user_id

          AND activo

        FOR SHARE;

    EXCEPTION

        WHEN no_data_found OR too_many_rows THEN

            RAISE EXCEPTION
                'Vinculacion de Telegram no disponible.'
                USING ERRCODE = '42501';

    END;


    -- Conservar los permisos originales de I04.

    PERFORM privado.exigir_rol_asignado(
        v_usuario,
        ARRAY[2]::smallint[]
    );


    -- Verificar que el mensaje corresponda
    -- a la incidencia indicada.

    IF NOT EXISTS (

        SELECT 1

        FROM public.sincronizaciones_incidencias

        WHERE id_incidencia = p_id_incidencia

          AND servicio = 'telegram'

          AND datos_enviados ->> 'operacion'
              = 'aviso_prueba_i04'

          AND estado = 'enviado'

          AND respuesta =
              'id_mensaje=' || p_id_mensaje::text

    ) THEN

        RAISE EXCEPTION
            'El mensaje no corresponde a una incidencia valida.'
            USING ERRCODE = '42501';

    END IF;


    -- Bloquear la incidencia durante la transicion.

    PERFORM 1

    FROM public.incidencias i

    WHERE i.id_incidencia = p_id_incidencia

      AND privado.notificacion_referencia_vigente(
          i.id_incidencia,
          i.id_avistamiento
      )

    FOR UPDATE OF i;


    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La incidencia ya no esta disponible.'
            USING ERRCODE = '42501';

    END IF;


    -- Reutilizar los bloqueos y protecciones
    -- de escritura instalados en el SQL 69.

    PERFORM privado.proteger_incidencia_escritura(
        p_id_incidencia
    );


    -- Conservar la transicion original de estados.

    BEGIN

        PERFORM privado.aplicar_transicion_incidencia(
            v_usuario,
            p_id_incidencia,
            p_estado_esperado,
            p_nuevo_estado,
            true
        );

    EXCEPTION

        WHEN SQLSTATE 'PT409' THEN

            SELECT i.estado

            INTO v_estado

            FROM public.incidencias i

            WHERE i.id_incidencia = p_id_incidencia

              AND privado.notificacion_referencia_vigente(
                  i.id_incidencia,
                  i.id_avistamiento
              );


            IF NOT FOUND THEN

                RAISE EXCEPTION
                    'La incidencia ya no esta disponible.'
                    USING ERRCODE = '42501';

            END IF;


            IF v_estado IS DISTINCT FROM p_nuevo_estado

               AND v_estado IS DISTINCT FROM 'resuelta'

            THEN

                RAISE;

            END IF;

            RETURN v_estado;

    END;


    RETURN p_nuevo_estado;

END;

$function$
;

-- Fin de las 14 definiciones actualizadas.

DO $postcondiciones$
DECLARE
    v_control record;
    v_oid oid;
    v_hash text;
    v_metadatos jsonb;
BEGIN
    FOR v_control IN
        SELECT *
        FROM pg_temp.patitas_control_sql108
        ORDER BY firma
    LOOP
        v_oid := to_regprocedure(v_control.firma);

        IF v_oid IS DISTINCT FROM
            v_control.oid_original
        THEN
            RAISE EXCEPTION
                'SQL108: identidad alterada: %',
                v_control.firma;
        END IF;

        v_hash := md5(pg_get_functiondef(v_oid));

        IF v_hash IS DISTINCT FROM
            v_control.hash_nuevo
        THEN
            RAISE EXCEPTION
                'SQL108: definicion nueva inesperada: %',
                v_control.firma;
        END IF;

        SELECT to_jsonb(p) - 'prosrc'
        INTO v_metadatos
        FROM pg_proc p
        WHERE p.oid = v_oid;

        IF v_metadatos IS DISTINCT FROM
            v_control.metadatos_originales
        THEN
            RAISE EXCEPTION
                'SQL108: metadatos alterados: %',
                v_control.firma;
        END IF;
    END LOOP;

    RAISE NOTICE
        'SQL108: 14 definiciones nuevas verificadas.';

    RAISE NOTICE
        'SQL108: identidades y metadatos preservados.';
END;
$postcondiciones$;

NOTIFY pgrst, 'reload schema';

COMMIT;
