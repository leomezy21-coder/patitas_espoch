--
-- PostgreSQL database dump
--

\restrict VAkpnA04PSadeOgCMehPRqwkIdOnGtv6FHHGSejiuGzaQdGM4ErJ0xAoukai21h

-- Dumped from database version 17.12
-- Dumped by pg_dump version 17.12

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: privado; Type: SCHEMA; Schema: -; Owner: postgres
--

CREATE SCHEMA privado;


ALTER SCHEMA privado OWNER TO postgres;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: pg_database_owner
--

CREATE SCHEMA IF NOT EXISTS public;


ALTER SCHEMA public OWNER TO pg_database_owner;

--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: pg_database_owner
--

COMMENT ON SCHEMA public IS 'standard public schema';


--
-- Name: actualizar_incidencia_desde_telegram(uuid, bigint, bigint, text, text); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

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

        WHEN serialization_failure THEN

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

$$;


ALTER FUNCTION privado.actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text) OWNER TO postgres;

--
-- Name: aplicar_transicion_incidencia(uuid, uuid, text, text, boolean); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.aplicar_transicion_incidencia(p_id_usuario uuid, p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text, p_validar_por_asignacion boolean DEFAULT false) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
      USING ERRCODE = '40001';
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
$$;


ALTER FUNCTION privado.aplicar_transicion_incidencia(p_id_usuario uuid, p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text, p_validar_por_asignacion boolean) OWNER TO postgres;

--
-- Name: asignar_rol_usuario(uuid, smallint, smallint); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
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
    RAISE EXCEPTION 'El rol actual cambio. Actualiza la lista.' USING ERRCODE = '40001';
  END IF;

  IF p_id_rol = 2::smallint THEN
    RETURN public.agregar_rol_usuario(p_id_usuario, 2::smallint);
  END IF;

  RETURN public.retirar_rol_usuario(p_id_usuario, 2::smallint);
END;
$$;


ALTER FUNCTION privado.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) OWNER TO postgres;

--
-- Name: asignar_zona_habitual_rf11(uuid, uuid, uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.asignar_zona_habitual_rf11(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_anterior uuid;
BEGIN
 PERFORM privado.exigir_rol_animal(auth.uid(),ARRAY[3]::smallint[]);
 SELECT id_zona_habitual INTO v_anterior FROM public.animales
 WHERE id_animal=p_id_animal AND activo FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Animal no disponible' USING ERRCODE='22023'; END IF;
 IF v_anterior IS DISTINCT FROM p_zona_esperada THEN
  RAISE EXCEPTION 'La zona cambio. Actualiza la ficha.' USING ERRCODE='40001'; END IF;
 IF p_id_zona IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.zonas z
 JOIN privado.geocercas_rf11 g USING(id_zona) JOIN public.zonas padre ON padre.id_zona=z.id_zona_padre
 WHERE z.id_zona=p_id_zona AND z.activa AND padre.activa AND g.nivel='sector') THEN
  RAISE EXCEPTION 'Selecciona un sector activo' USING ERRCODE='22023'; END IF;
 IF v_anterior IS DISTINCT FROM p_id_zona THEN
  UPDATE public.animales SET id_zona_habitual=p_id_zona,zona_habitual_asignada_en=clock_timestamp(),
  zona_habitual_asignada_por=auth.uid() WHERE id_animal=p_id_animal;
 END IF;
 RETURN privado.ficha_animal_json(p_id_animal);
END $$;


ALTER FUNCTION privado.asignar_zona_habitual_rf11(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) OWNER TO postgres;

--
-- Name: avistamiento_json(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.avistamiento_json(p_id_avistamiento uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object(
    'id_avistamiento', v.id_avistamiento,
    'id_animal', v.id_animal,
    'nombre_animal', a.nombre,
    'identificador_animal', a.identificador,
    'especie_animal', a.especie,
    'estado_general_animal', privado.calcular_estado_animal(
      a.revision_administrativa,
      a.estado_vacunacion,
      coalesce(c.estado_validacion, 'pendiente')
    ),
    'id_usuario', CASE WHEN v.id_usuario = auth.uid() THEN v.id_usuario ELSE NULL END,
    'latitud', privado.latitud_avistamiento(v.id_avistamiento),
    'longitud', privado.longitud_avistamiento(v.id_avistamiento),
    'precision_gps_m', v.precision_gps_m,
    'dentro_campus', v.dentro_campus,
    'fuera_zona_habitual', v.fuera_zona_habitual,
    'zona_detectada', z.nombre,
    'sede_detectada', sede.nombre,
    'zona_habitual_referencia', habitual.nombre,
    'id_zona_habitual_referencia',v.id_zona_habitual_referencia,
    'observaciones', v.observaciones,
    'fecha_avistamiento', v.fecha_avistamiento,
    'url_fotografia', (
      SELECT f.url_fotografia
      FROM public.fotografias f
      WHERE f.id_avistamiento = v.id_avistamiento
        AND privado.referencia_animal_no_eliminada(
            f.id_animal
        )
      ORDER BY f.fecha_subida DESC, f.id_fotografia
      LIMIT 1
    )
  )
  FROM public.avistamientos v
  JOIN public.animales a ON a.id_animal = v.id_animal
  LEFT JOIN public.comportamientos c ON c.id_animal = a.id_animal
  LEFT JOIN public.zonas z ON z.id_zona = v.id_zona_detectada
  LEFT JOIN public.zonas sede ON sede.id_zona=v.id_campus_detectado
  LEFT JOIN public.zonas habitual ON habitual.id_zona=v.id_zona_habitual_referencia
  WHERE v.id_avistamiento = p_id_avistamiento
    AND a.eliminado IS FALSE;
$$;


ALTER FUNCTION privado.avistamiento_json(p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: bloquear_administradores_activos(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.bloquear_administradores_activos(p_excluir_usuario uuid DEFAULT NULL::uuid) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_total integer;
BEGIN
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('patitas_espoch_ultimo_administrador', 0)
  );

  PERFORM ur.id_usuario
  FROM public.usuario_roles ur
  JOIN public.perfiles_usuario p ON p.id_usuario = ur.id_usuario
  WHERE ur.id_rol = 3::smallint
    AND ur.activo IS TRUE
    AND p.activo IS TRUE
  ORDER BY ur.id_usuario
  FOR UPDATE OF ur;

  SELECT count(*)::integer
    INTO v_total
  FROM public.usuario_roles ur
  JOIN public.perfiles_usuario p ON p.id_usuario = ur.id_usuario
  WHERE ur.id_rol = 3::smallint
    AND ur.activo IS TRUE
    AND p.activo IS TRUE
    AND (p_excluir_usuario IS NULL OR ur.id_usuario <> p_excluir_usuario);

  RETURN coalesce(v_total, 0);
END;
$$;


ALTER FUNCTION privado.bloquear_administradores_activos(p_excluir_usuario uuid) OWNER TO postgres;

--
-- Name: calcular_estado_animal(text, text, text); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.calcular_estado_animal(p_revision text, p_vacunas text, p_conducta text) RETURNS text
    LANGUAGE sql IMMUTABLE
    SET search_path TO ''
    AS $$
  SELECT CASE
    WHEN p_revision='rechazada' THEN 'rechazado'
    WHEN p_revision<>'aprobada' OR p_revision IS NULL THEN 'pendiente'
    WHEN p_vacunas='desfavorable' OR p_conducta='desfavorable' THEN 'requiere_atencion'
    WHEN p_vacunas='favorable' AND p_conducta='favorable' THEN 'seguro'
    ELSE 'pendiente' END;
$$;


ALTER FUNCTION privado.calcular_estado_animal(p_revision text, p_vacunas text, p_conducta text) OWNER TO postgres;

--
-- Name: clasificar_geocercas_rf11(extensions.geometry); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.clasificar_geocercas_rf11(p extensions.geometry) RETURNS TABLE(id_campus uuid, id_sector uuid, dentro boolean)
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
 id_campus:=NULL; id_sector:=NULL; dentro:=NULL;
 IF p IS NULL OR extensions.ST_IsEmpty(p) OR extensions.ST_SRID(p)<>4326
 OR extensions.GeometryType(p)<>'POINT' OR NOT extensions.ST_IsValid(p)
 OR extensions.ST_X(p) NOT BETWEEN -180 AND 180 OR extensions.ST_Y(p) NOT BETWEEN -90 AND 90
 OR extensions.ST_X(p)::text IN ('NaN','Infinity','-Infinity')
 OR extensions.ST_Y(p)::text IN ('NaN','Infinity','-Infinity') THEN RETURN NEXT; RETURN; END IF;
 IF (SELECT count(*) FROM public.zonas z JOIN privado.geocercas_rf11 g USING(id_zona)
 WHERE g.nivel='campus' AND z.activa)<>2 THEN RETURN NEXT; RETURN; END IF;
 SELECT z.id_zona INTO id_campus FROM public.zonas z JOIN privado.geocercas_rf11 g USING(id_zona)
 WHERE z.activa AND g.nivel='campus' AND extensions.ST_Covers(z.geometria,p)
 ORDER BY g.sede,z.id_zona LIMIT 1;
 dentro:=id_campus IS NOT NULL;
 IF dentro THEN
  SELECT z.id_zona INTO id_sector FROM public.zonas z JOIN privado.geocercas_rf11 g USING(id_zona)
  WHERE z.activa AND g.nivel='sector' AND z.id_zona_padre=id_campus
  AND extensions.ST_Covers(z.geometria,p) ORDER BY g.codigo,z.id_zona LIMIT 1;
 END IF;
 RETURN NEXT;
END $$;


ALTER FUNCTION privado.clasificar_geocercas_rf11(p extensions.geometry) OWNER TO postgres;

--
-- Name: contar_administradores_asignados(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.contar_administradores_asignados() RETURNS integer
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT privado.bloquear_administradores_activos(NULL);
$$;


ALTER FUNCTION privado.contar_administradores_asignados() OWNER TO postgres;

--
-- Name: crear_perfil_usuario(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.crear_perfil_usuario() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
BEGIN
  IF lower(btrim(COALESCE(NEW.email, ''))) !~ '^[^@\s]+@espoch\.edu\.ec$' THEN
    RAISE EXCEPTION 'Solo se permite el registro con correo institucional @espoch.edu.ec.'
      USING ERRCODE = 'check_violation';
  END IF;

  INSERT INTO public.perfiles_usuario (id_usuario, id_rol, nombre_completo)
  VALUES (
    NEW.id,
    1,
    NULLIF(left(btrim(COALESCE(NEW.raw_user_meta_data ->> 'nombre_completo', '')), 150), '')
  )
  ON CONFLICT (id_usuario) DO NOTHING;

  INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo)
  VALUES (NEW.id, 1::smallint, NULL, true)
  ON CONFLICT (id_usuario, id_rol) DO UPDATE
    SET activo = true;

  RETURN NEW;
END;
$_$;


ALTER FUNCTION privado.crear_perfil_usuario() OWNER TO postgres;

--
-- Name: es_administrador(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.es_administrador() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.perfiles_usuario p
    WHERE p.id_usuario = (SELECT auth.uid())
      AND p.activo IS TRUE
      AND p.id_rol = 3
  );
$$;


ALTER FUNCTION privado.es_administrador() OWNER TO postgres;

--
-- Name: es_personal_autorizado(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.es_personal_autorizado() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.perfiles_usuario p
    WHERE p.id_usuario = (SELECT auth.uid())
      AND p.activo IS TRUE
      AND p.id_rol IN (2, 3)
  );
$$;


ALTER FUNCTION privado.es_personal_autorizado() OWNER TO postgres;

--
-- Name: es_usuario_activo(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.es_usuario_activo() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.perfiles_usuario p
    WHERE p.id_usuario = (SELECT auth.uid()) AND p.activo IS TRUE
  );
$$;


ALTER FUNCTION privado.es_usuario_activo() OWNER TO postgres;

--
-- Name: exigir_rol_animal(uuid, smallint[]); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.exigir_rol_animal(p_usuario uuid, p_roles smallint[]) RETURNS smallint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_rol smallint;
BEGIN
  SELECT p.id_rol INTO v_rol FROM public.perfiles_usuario p
  WHERE p.id_usuario=p_usuario AND p.activo IS TRUE FOR SHARE;
  IF v_rol IS NULL OR NOT (v_rol=ANY(p_roles)) THEN
    RAISE EXCEPTION 'No tienes permiso para esta operacion.' USING ERRCODE='42501';
  END IF;
  RETURN v_rol;
END $$;


ALTER FUNCTION privado.exigir_rol_animal(p_usuario uuid, p_roles smallint[]) OWNER TO postgres;

--
-- Name: exigir_rol_asignado(uuid, smallint[]); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.exigir_rol_asignado(p_usuario uuid, p_roles smallint[]) RETURNS smallint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_rol smallint;
BEGIN
  IF p_usuario IS NULL THEN
    RAISE EXCEPTION 'No tienes permiso para esta operacion.' USING ERRCODE = '42501';
  END IF;

  PERFORM 1
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = p_usuario
    AND p.activo IS TRUE
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No tienes permiso para esta operacion.' USING ERRCODE = '42501';
  END IF;

  SELECT ur.id_rol
    INTO v_rol
  FROM public.usuario_roles ur
  WHERE ur.id_usuario = p_usuario
    AND ur.activo IS TRUE
    AND ur.id_rol = ANY(p_roles)
  ORDER BY ur.id_rol
  LIMIT 1
  FOR SHARE;

  IF v_rol IS NULL THEN
    RAISE EXCEPTION 'No tienes permiso para esta operacion.' USING ERRCODE = '42501';
  END IF;

  RETURN v_rol;
END;
$$;


ALTER FUNCTION privado.exigir_rol_asignado(p_usuario uuid, p_roles smallint[]) OWNER TO postgres;

--
-- Name: ficha_animal_json(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.ficha_animal_json(p_id uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT jsonb_build_object(
        'id_animal', a.id_animal,
        'identificador', a.identificador,
        'nombre', a.nombre,
        'especie', a.especie,
        'raza', a.raza,
        'sexo', a.sexo,
        'caracteristicas_fisicas',
            a.caracteristicas_fisicas,
        'observaciones', a.observaciones,
        'id_zona_habitual', a.id_zona_habitual,
        'zona_habitual_asignada_en',
            a.zona_habitual_asignada_en,
        'zona_habitual', z.nombre,
        'registrado_por', a.registrado_por,
        'activo', a.activo,
        'revision_administrativa',
            a.revision_administrativa,
        'observacion_revision', a.observacion_revision,
        'revisado_por', a.revisado_por,
        'fecha_revision', a.fecha_revision,
        'estado_vacunacion', a.estado_vacunacion,
        'observacion_vacunacion', a.observacion_vacunacion,
        'vacunacion_validada_por',
            a.vacunacion_validada_por,
        'fecha_validacion_vacunacion',
            a.fecha_validacion_vacunacion,

        'estado_comportamiento',
            coalesce(c.estado_validacion, 'pendiente'),

        'comportamiento', c.descripcion,
        'recomendaciones', c.recomendaciones,
        'comportamiento_validado_por', c.actualizado_por,
        'fecha_validacion_comportamiento',
            c.fecha_actualizacion,

        'estado_general',
            privado.calcular_estado_animal(
                a.revision_administrativa,
                a.estado_vacunacion,
                coalesce(c.estado_validacion, 'pendiente')
            ),

        'url_fotografia', (
            SELECT f.url_fotografia
            FROM public.fotografias f
            WHERE f.id_animal = a.id_animal
              AND f.id_avistamiento IS NULL
            ORDER BY f.fecha_subida DESC, f.id_fotografia
            LIMIT 1
        ),

        'ultimo_avistamiento', (
            SELECT v.fecha_avistamiento::text
            FROM public.avistamientos v
            WHERE v.id_animal = a.id_animal
            ORDER BY v.fecha_avistamiento DESC
            LIMIT 1
        ),

        'vacunaciones', coalesce(
            (
                SELECT jsonb_agg(
                    jsonb_build_object(
                        'id_vacunacion', v.id_vacunacion,
                        'nombre', vc.nombre,
                        'fecha_aplicacion', v.fecha_aplicacion,
                        'proxima_dosis', v.proxima_dosis,
                        'modalidad',
                            CASE
                                WHEN v.fecha_aplicacion IS NULL
                                    THEN 'programada'
                                ELSE 'aplicada'
                            END,
                        'observaciones', v.observaciones,
                        'registrado_por', v.registrado_por,
                        'actualizado_por', v.actualizado_por,
                        'fecha_actualizacion',
                            v.fecha_actualizacion
                    )
                    ORDER BY
                        coalesce(
                            v.fecha_aplicacion,
                            v.proxima_dosis
                        ) DESC,
                        v.id_vacunacion
                )
                FROM public.vacunaciones v
                JOIN public.vacunas vc
                    ON vc.id_vacuna = v.id_vacuna
                WHERE v.id_animal = a.id_animal
            ),
            '[]'::jsonb
        )
    )

    FROM public.animales a

    LEFT JOIN public.zonas z
        ON z.id_zona = a.id_zona_habitual

    LEFT JOIN public.comportamientos c
        ON c.id_animal = a.id_animal

    WHERE a.id_animal = p_id
      AND a.eliminado IS FALSE;

$$;


ALTER FUNCTION privado.ficha_animal_json(p_id uuid) OWNER TO postgres;

--
-- Name: finalizar_aviso_telegram_piloto(uuid, bigint, text); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  UPDATE public.sincronizaciones_incidencias s
  SET estado = CASE WHEN p_id_mensaje > 0 THEN 'enviado' ELSE 'error' END,
      respuesta = CASE
        WHEN p_id_mensaje > 0 THEN 'id_mensaje=' || p_id_mensaje::text
        ELSE left(coalesce(p_error, 'resultado_desconocido'), 100)
      END,
      fecha_envio = now()
  WHERE s.id_sincronizacion = p_id_sincronizacion
    AND s.servicio = 'telegram'
    AND s.datos_enviados ->> 'operacion' = 'aviso_prueba_i04'
    AND s.estado = 'reclamado';
  RETURN FOUND;
END;
$$;


ALTER FUNCTION privado.finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text) OWNER TO postgres;

--
-- Name: fn_proteger_datos_animal_relacionados(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.fn_proteger_datos_animal_relacionados() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_filas jsonb[] := ARRAY[]::jsonb[];

    v_fila jsonb;

    v_exigir_activa boolean;

BEGIN

    -- Comprobar el estado anterior y el nuevo.
    -- Evita eludir la proteccion cambiando el ID
    -- del animal asociado a un registro existente.

    IF TG_OP IN ('UPDATE', 'DELETE') THEN

        v_filas := array_append(
            v_filas,
            to_jsonb(OLD)
        );

    END IF;

    IF TG_OP IN ('INSERT', 'UPDATE') THEN

        v_filas := array_append(
            v_filas,
            to_jsonb(NEW)
        );

    END IF;

    -- Las evaluaciones requieren una ficha activa.
    -- Los nuevos reportes tambien requieren una
    -- ficha activa cuando tienen un animal asociado.

    v_exigir_activa :=

        TG_TABLE_NAME IN (
            'comportamientos',
            'vacunaciones',
            'reevaluaciones_comportamiento',
            'historial_reevaluaciones_comportamiento'
        )

        OR

        (
            TG_OP = 'INSERT'

            AND TG_TABLE_NAME IN (
                'avistamientos',
                'incidencias'
            )
        );

    FOREACH v_fila IN ARRAY v_filas

    LOOP

        -- Validar referencia directa al animal.

        IF v_fila ? 'id_animal' THEN

            PERFORM privado.proteger_animal_escritura(
                (v_fila->>'id_animal')::uuid,
                v_exigir_activa
            );

        END IF;

        -- Validar candidatos de identificacion.

        IF v_fila ? 'id_animal_candidato' THEN

            PERFORM privado.proteger_animal_escritura(
                (v_fila->>'id_animal_candidato')::uuid,
                false
            );

        END IF;

        -- Validar referencias indirectas a traves
        -- de avistamientos.
        --
        -- No se consulta a si misma la tabla
        -- avistamientos durante su escritura.

        IF TG_TABLE_NAME <> 'avistamientos'

            AND v_fila ? 'id_avistamiento' THEN

            PERFORM privado.proteger_avistamiento_escritura(
                (v_fila->>'id_avistamiento')::uuid
            );

        END IF;

        -- Proteger historial y registros asociados
        -- a incidencias de animales eliminados.

        IF TG_TABLE_NAME <> 'incidencias'

            AND v_fila ? 'id_incidencia' THEN

            PERFORM privado.proteger_incidencia_escritura(
                (v_fila->>'id_incidencia')::uuid
            );

        END IF;

    END LOOP;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    RETURN NEW;

END;

$$;


ALTER FUNCTION privado.fn_proteger_datos_animal_relacionados() OWNER TO postgres;

--
-- Name: fn_proteger_estado_ficha_animal(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.fn_proteger_estado_ficha_animal() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_archivo public.bitacora_archivo_animales%ROWTYPE;

BEGIN

    -- Una ficha nueva no puede nacer eliminada.

    IF TG_OP = 'INSERT' THEN

        IF NEW.eliminado IS TRUE THEN

            RAISE EXCEPTION
                'Una ficha nueva no puede registrarse como eliminada.'
                USING ERRCODE = '22023';

        END IF;

        RETURN NEW;

    END IF;

    -- Una ficha eliminada queda protegida contra
    -- actualizaciones y eliminaciones fisicas.

    IF OLD.eliminado IS TRUE THEN

        RAISE EXCEPTION
            'La ficha fue eliminada y no puede modificarse.'
            USING ERRCODE = '22023';

    END IF;

    -- La eliminacion fisica de otras fichas conserva
    -- las restricciones y permisos existentes.

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    -- No permitir eliminar directamente una ficha activa.

    IF NEW.eliminado IS TRUE THEN

        IF OLD.activo IS DISTINCT FROM FALSE THEN

            RAISE EXCEPTION
                'Debes archivar la ficha antes de eliminarla.'
                USING ERRCODE = '22023';

        END IF;

        -- Verificar tambien el registro de archivado.

        SELECT b.*
        INTO v_archivo

        FROM public.bitacora_archivo_animales b

        WHERE b.id_animal = OLD.id_animal

        ORDER BY b.id_registro DESC

        LIMIT 1
        FOR SHARE;

        IF NOT FOUND
            OR v_archivo.fecha_desarchivo IS NOT NULL
            OR v_archivo.desarchivado_por IS NOT NULL THEN

            RAISE EXCEPTION
                'No existe un archivado valido para eliminar la ficha.'
                USING ERRCODE = '22023';

        END IF;

    END IF;

    -- Mientras permanezca archivada, no se permiten
    -- modificaciones directas de la ficha.
    --
    -- Se permite cambiar a activa o eliminada mediante
    -- las operaciones correspondientes.

    IF OLD.activo IS FALSE
        AND NEW.activo IS DISTINCT FROM TRUE
        AND NEW.eliminado IS FALSE THEN

        RAISE EXCEPTION
            'Debes desarchivar la ficha antes de modificarla.'
            USING ERRCODE = '22023';

    END IF;

    RETURN NEW;

END;

$$;


ALTER FUNCTION privado.fn_proteger_estado_ficha_animal() OWNER TO postgres;

--
-- Name: generar_incidencia_automatica_fuera_zona(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.generar_incidencia_automatica_fuera_zona() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_avistamiento public.avistamientos%ROWTYPE;

    v_id_incidencia uuid;

    v_zona_habitual text;

    v_zona_detectada text;

    v_nombre_animal text;

    v_descripcion text;

    v_fecha timestamptz;

BEGIN

    -- Las fotografias de fichas no generan incidencias.

    IF NEW.id_avistamiento IS NULL THEN
        RETURN NEW;
    END IF;

    -- Esperar hasta que exista una fotografia registrada.

    IF nullif(btrim(NEW.url_fotografia), '') IS NULL THEN
        RETURN NEW;
    END IF;

    -- Consultar y bloquear el avistamiento.

    SELECT v.*

    INTO v_avistamiento

    FROM public.avistamientos v

    WHERE v.id_avistamiento = NEW.id_avistamiento

    FOR SHARE;

    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    -- Solo generar incidencias cuando la geocerca
    -- confirme que esta fuera de su zona habitual.

    IF v_avistamiento.fuera_zona_habitual
        IS DISTINCT FROM TRUE THEN

        RETURN NEW;

    END IF;

    IF v_avistamiento.id_zona_habitual_referencia IS NULL
        OR v_avistamiento.id_animal IS NULL
        OR v_avistamiento.ubicacion IS NULL THEN

        RETURN NEW;

    END IF;

    -- Evitar asociaciones inconsistentes entre la foto
    -- y el animal del avistamiento.

    IF NEW.id_animal IS NOT NULL
        AND NEW.id_animal IS DISTINCT FROM
            v_avistamiento.id_animal THEN

        RAISE EXCEPTION
            'La fotografia no corresponde al animal del avistamiento.'
            USING ERRCODE = '22023';

    END IF;

    -- Solo se generan incidencias para fichas activas
    -- y no eliminadas.

    SELECT a.nombre

    INTO v_nombre_animal

    FROM public.animales a

    WHERE a.id_animal = v_avistamiento.id_animal

      AND a.activo IS TRUE

      AND a.eliminado IS FALSE

    FOR SHARE;

    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    -- Comprobar que el usuario reportante sigue activo.

    PERFORM 1

    FROM public.perfiles_usuario p

    WHERE p.id_usuario = v_avistamiento.id_usuario

      AND p.activo IS TRUE

      AND p.id_rol IN (1, 2, 3)

    FOR SHARE;

    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    -- Serializar la generacion automatica por animal.
    -- Evita duplicados entre reportes simultaneos.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(
            'patitas:incidencia_fuera_zona:'
            || v_avistamiento.id_animal::text,
            0
        )
    );

    -- No volver a generar una incidencia para
    -- un avistamiento que ya origino un reporte
    -- de fuera de zona.

    IF EXISTS (

        SELECT 1

        FROM public.incidencias i

        WHERE i.id_avistamiento =
            v_avistamiento.id_avistamiento

          AND i.tipo = 'fuera_zona'

    ) THEN

        RETURN NEW;

    END IF;

    -- No crear otra incidencia automatica mientras
    -- exista una incidencia activa por fuera de zona,
    -- sea manual o automatica.

    IF EXISTS (

        SELECT 1

        FROM public.incidencias i

        WHERE i.id_animal = v_avistamiento.id_animal

          AND i.tipo = 'fuera_zona'

          AND i.estado IN (
              'reportada',
              'en_atencion'
          )

    ) THEN

        RETURN NEW;

    END IF;

    -- =================================================
    -- 4. CONSTRUIR LA DESCRIPCION
    -- =================================================

    SELECT z.nombre

    INTO v_zona_habitual

    FROM public.zonas z

    WHERE z.id_zona =
        v_avistamiento.id_zona_habitual_referencia;

    SELECT z.nombre

    INTO v_zona_detectada

    FROM public.zonas z

    WHERE z.id_zona = coalesce(
        v_avistamiento.id_zona_detectada,
        v_avistamiento.id_campus_detectado
    );

    v_descripcion :=
        'Incidencia generada automaticamente por geocerca. '
        || 'El animal '
        || coalesce(v_nombre_animal, 'comunitario')
        || ' fue reportado fuera de su zona habitual. '
        || 'Zona habitual de referencia: '
        || coalesce(v_zona_habitual, 'No disponible')
        || '. ';

    IF v_avistamiento.dentro_campus IS FALSE THEN

        v_descripcion := v_descripcion
            || 'El avistamiento se registro fuera del campus. ';

    ELSE

        v_descripcion := v_descripcion
            || 'Zona detectada: '
            || coalesce(
                v_zona_detectada,
                'Sin sector identificado'
            )
            || '. ';

    END IF;

    IF nullif(
        btrim(v_avistamiento.observaciones),
        ''
    ) IS NOT NULL THEN

        v_descripcion := v_descripcion
            || 'Observaciones del avistamiento: '
            || v_avistamiento.observaciones;

    END IF;

    v_descripcion := left(v_descripcion, 2000);

    -- =================================================
    -- 5. REGISTRAR LA INCIDENCIA
    -- =================================================

    v_id_incidencia := pg_catalog.gen_random_uuid();

    v_fecha := clock_timestamp();

    INSERT INTO public.incidencias (

        id_incidencia,

        id_animal,

        id_avistamiento,

        id_usuario_reporta,

        id_usuario_responsable,

        id_zona,

        tipo,

        descripcion,

        ubicacion,

        estado,

        fecha_registro,

        fecha_actualizacion,

        fecha_resolucion,

        generada_automaticamente

    )

    VALUES (

        v_id_incidencia,

        v_avistamiento.id_animal,

        v_avistamiento.id_avistamiento,

        v_avistamiento.id_usuario,

        NULL,

        coalesce(
            v_avistamiento.id_zona_detectada,
            v_avistamiento.id_campus_detectado
        ),

        'fuera_zona',

        v_descripcion,

        v_avistamiento.ubicacion,

        'reportada',

        v_fecha,

        v_fecha,

        NULL,

        true

    );

    -- =================================================
    -- 6. REGISTRAR EL ESTADO INICIAL EN EL HISTORIAL
    -- =================================================

    INSERT INTO public.historial_estados_incidencias (

        id_incidencia,

        estado_anterior,

        estado_nuevo,

        cambiado_por,

        fecha_cambio

    )

    VALUES (

        v_id_incidencia,

        NULL,

        'reportada',

        v_avistamiento.id_usuario,

        v_fecha

    );

    -- El trigger existente de incidencias generara
    -- las notificaciones internas correspondientes.

    RETURN NEW;

END;

$$;


ALTER FUNCTION privado.generar_incidencia_automatica_fuera_zona() OWNER TO postgres;

--
-- Name: generar_notificaciones_cambio_estado_incidencia(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.generar_notificaciones_cambio_estado_incidencia() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_incidencia public.incidencias%ROWTYPE;
  v_nombre_animal text;
  v_etiqueta_estado text;
  v_titulo varchar(150);
  v_mensaje text;
BEGIN
  -- El movimiento inicial (estado_anterior IS NULL) ya es cubierto por el
  -- trigger AFTER INSERT de public.incidencias.
  IF NEW.estado_anterior IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT *
    INTO v_incidencia
    FROM public.incidencias i
   WHERE i.id_incidencia = NEW.id_incidencia;

  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  SELECT coalesce(nullif(btrim(a.nombre), ''), 'Animal comunitario')
    INTO v_nombre_animal
    FROM public.animales a
   WHERE a.id_animal = v_incidencia.id_animal;

  v_etiqueta_estado := CASE NEW.estado_nuevo
    WHEN 'en_atencion' THEN 'En atención'
    WHEN 'resuelta' THEN 'Resuelta'
    ELSE 'Reportada'
  END;

  v_titulo := left('Incidencia ' || lower(v_etiqueta_estado) || ': ' || coalesce(v_nombre_animal, 'Animal'), 150);
  v_mensaje := 'El estado de la incidencia de ' || coalesce(v_nombre_animal, 'Animal') ||
               ' cambió a «' || v_etiqueta_estado || '».';

  -- Notifica al usuario reportante activo y, si aplica, al responsable activo
  -- cuando otro usuario autorizado ejecuta la transicion, sin duplicar filas.
  INSERT INTO public.notificaciones (
    id_usuario,
    id_incidencia,
    id_avistamiento,
    titulo,
    mensaje,
    leida,
    estado_envio,
    fecha_envio
  )
  SELECT DISTINCT
    destinatario.id_usuario,
    v_incidencia.id_incidencia,
    v_incidencia.id_avistamiento,
    v_titulo,
    v_mensaje,
    false,
    'pendiente',
    coalesce(NEW.fecha_cambio, clock_timestamp())
  FROM (
    SELECT v_incidencia.id_usuario_reporta AS id_usuario
    UNION
    SELECT v_incidencia.id_usuario_responsable AS id_usuario
  ) destinatario
  JOIN public.perfiles_usuario p
    ON p.id_usuario = destinatario.id_usuario
   AND p.activo IS TRUE
  WHERE destinatario.id_usuario IS NOT NULL
    AND destinatario.id_usuario <> NEW.cambiado_por
    AND NOT EXISTS (
      SELECT 1
      FROM public.notificaciones n
      WHERE n.id_incidencia = v_incidencia.id_incidencia
        AND n.id_usuario = destinatario.id_usuario
        AND n.titulo = v_titulo
    );

  RETURN NEW;
END $$;


ALTER FUNCTION privado.generar_notificaciones_cambio_estado_incidencia() OWNER TO postgres;

--
-- Name: generar_notificaciones_nueva_incidencia(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.generar_notificaciones_nueva_incidencia() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_nombre_animal text;
  v_etiqueta_tipo text;
  v_titulo varchar(150);
  v_mensaje text;
BEGIN
  SELECT coalesce(nullif(btrim(a.nombre), ''), 'Animal comunitario')
    INTO v_nombre_animal
    FROM public.animales a
   WHERE a.id_animal = NEW.id_animal;

  v_etiqueta_tipo := CASE NEW.tipo
    WHEN 'herido' THEN 'Herido'
    WHEN 'desorientado' THEN 'Desorientado'
    WHEN 'fuera_zona' THEN 'Fuera de zona habitual'
    ELSE 'Requiere atenciÃ³n'
  END;

  v_titulo := left('Nueva incidencia: ' || coalesce(v_nombre_animal, 'Animal') || ' (' || v_etiqueta_tipo || ')', 150);
  v_mensaje := left(btrim(NEW.descripcion), 500);

  INSERT INTO public.notificaciones (
    id_usuario, id_incidencia, id_avistamiento, titulo, mensaje, leida, estado_envio, fecha_envio
  )
  SELECT
    p.id_usuario,
    NEW.id_incidencia,
    NEW.id_avistamiento,
    v_titulo,
    v_mensaje,
    false,
    'pendiente',
    coalesce(NEW.fecha_registro, clock_timestamp())
  FROM public.perfiles_usuario p
  WHERE p.activo IS TRUE
    AND EXISTS (
      SELECT 1
      FROM public.usuario_roles ur
      WHERE ur.id_usuario = p.id_usuario
        AND ur.id_rol IN (2::smallint, 3::smallint)
        AND ur.activo IS TRUE
    )
    AND p.id_usuario <> NEW.id_usuario_reporta
    AND NOT EXISTS (
      SELECT 1
      FROM public.notificaciones n
      WHERE n.id_incidencia = NEW.id_incidencia
        AND n.id_usuario = p.id_usuario
        AND n.titulo = v_titulo
    );

  RETURN NEW;
END $$;


ALTER FUNCTION privado.generar_notificaciones_nueva_incidencia() OWNER TO postgres;

--
-- Name: gobernanza_administradores(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_administradores() RETURNS uuid[]
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_ids uuid[];
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  SELECT coalesce(array_agg(ur.id_usuario ORDER BY ur.id_usuario), ARRAY[]::uuid[])
    INTO v_ids
  FROM public.usuario_roles ur
  JOIN public.perfiles_usuario p ON p.id_usuario=ur.id_usuario
  WHERE ur.id_rol=3 AND ur.activo IS TRUE AND p.activo IS TRUE;
  RETURN v_ids;
END $$;


ALTER FUNCTION privado.gobernanza_administradores() OWNER TO postgres;

--
-- Name: gobernanza_asignar_personal_base(uuid, uuid, timestamp with time zone); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_asignar_personal_base(p_actor uuid, p_afectado uuid, p_fecha timestamp with time zone) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
 IF p_actor IS NULL OR p_afectado IS NULL OR p_fecha IS NULL THEN RAISE EXCEPTION 'Datos de asignación incompletos.'; END IF;
 INSERT INTO public.usuario_roles(id_usuario,id_rol,activo,asignado_por,fecha_asignacion)
 VALUES(p_afectado,2,true,p_actor,p_fecha)
 ON CONFLICT(id_usuario,id_rol) DO UPDATE SET activo=true,asignado_por=excluded.asignado_por,fecha_asignacion=excluded.fecha_asignacion
 WHERE public.usuario_roles.activo IS DISTINCT FROM true;
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO public.bitacora_cambio_roles(id_administrador,id_usuario_afectado,rol_anterior,rol_nuevo,fecha_cambio,accion)
 VALUES(p_actor,p_afectado,1,2,p_fecha,'asignacion');
 RETURN true;
END $$;


ALTER FUNCTION privado.gobernanza_asignar_personal_base(p_actor uuid, p_afectado uuid, p_fecha timestamp with time zone) OWNER TO postgres;

--
-- Name: gobernanza_aviso_plazo_confirmado(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_aviso_plazo_confirmado(p_id uuid) RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
 SELECT coalesce((SELECT s.fecha_inicio_plazo IS NOT NULL AND EXISTS (
   SELECT 1 FROM public.eventos_gobernanza e WHERE e.id_solicitud=s.id_solicitud AND e.tipo_evento='plazo_iniciado')
 AND NOT EXISTS (
   SELECT 1 FROM (SELECT s.id_afectado AS id UNION SELECT id_usuario FROM public.electores_administrativos WHERE id_solicitud=s.id_solicitud) d
   CROSS JOIN (VALUES ('correo'),('aplicacion')) c(canal)
   WHERE NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza e USING(id_evento)
     WHERE e.id_solicitud=s.id_solicitud AND e.tipo_evento='plazo_iniciado' AND en.id_destinatario=d.id
       AND en.canal=c.canal AND en.estado='enviado' AND en.fecha_envio<=s.fecha_inicio_plazo)
 ) FROM public.solicitudes_administrativas s WHERE s.id_solicitud=p_id),false);
$$;


ALTER FUNCTION privado.gobernanza_aviso_plazo_confirmado(p_id uuid) OWNER TO postgres;

--
-- Name: gobernanza_cerrar_sin_cambio(uuid, uuid, text, text); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_cerrar_sin_cambio(p_id uuid, p_actor uuid, p_estado text, p_motivo text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  IF p_estado IS NULL OR p_estado NOT IN ('rechazada','cancelada','expirada') THEN
    RAISE EXCEPTION 'Estado de cierre inválido.' USING ERRCODE='22023';
  END IF;
  UPDATE public.solicitudes_administrativas
  SET estado=p_estado,fecha_resolucion=clock_timestamp(),motivo_resolucion=p_motivo
  WHERE id_solicitud=p_id AND estado IN ('pendiente','aprobada')
  RETURNING * INTO s;
  IF NOT FOUND THEN RETURN; END IF;
  PERFORM privado.gobernanza_evento(p_id,p_actor,p_estado,
    jsonb_build_object('motivo',p_motivo),
    ARRAY[s.id_solicitante,s.id_afectado] || s.administradores_al_crear);
END $$;


ALTER FUNCTION privado.gobernanza_cerrar_sin_cambio(p_id uuid, p_actor uuid, p_estado text, p_motivo text) OWNER TO postgres;

--
-- Name: gobernanza_composicion_valida(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_composicion_valida(p_id uuid) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE; v_admins uuid[];
BEGIN
  v_admins := privado.gobernanza_administradores();
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF NOT FOUND OR s.estado NOT IN ('pendiente','aprobada') THEN RETURN false; END IF;
  IF s.administradores_al_crear IS DISTINCT FROM v_admins OR NOT EXISTS (
    SELECT 1 FROM public.perfiles_usuario p WHERE p.id_usuario=s.id_afectado AND p.activo IS TRUE
  ) OR NOT (1::smallint=ANY(privado.gobernanza_roles(s.id_afectado))) THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Composición o cuenta afectada ya no válida.');
    RETURN false;
  END IF;
  RETURN true;
END $$;


ALTER FUNCTION privado.gobernanza_composicion_valida(p_id uuid) OWNER TO postgres;

--
-- Name: gobernanza_congelar_perfiles(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_congelar_perfiles() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF TG_OP='UPDATE' THEN
    IF OLD.activo IS NOT DISTINCT FROM NEW.activo AND OLD.id_usuario IS NOT DISTINCT FROM NEW.id_usuario THEN
      RETURN NEW;
    END IF;
  END IF;
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('patitas_espoch_ultimo_administrador',0));
  IF EXISTS (
    SELECT 1 FROM public.solicitudes_administrativas s
    WHERE s.estado IN ('pendiente','aprobada')
      AND (OLD.id_usuario=ANY(s.administradores_al_crear) OR OLD.id_usuario=s.id_afectado)
  ) OR (EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada'))
    AND EXISTS (SELECT 1 FROM public.usuario_roles ur WHERE ur.id_usuario=OLD.id_usuario AND ur.id_rol=3 AND ur.activo IS TRUE)) THEN
    RAISE EXCEPTION 'No se puede alterar un perfil participante durante una solicitud administrativa.' USING ERRCODE='42501';
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END $$;


ALTER FUNCTION privado.gobernanza_congelar_perfiles() OWNER TO postgres;

--
-- Name: gobernanza_congelar_roles_admin(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_congelar_roles_admin() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_cambio boolean := false;
BEGIN
  IF TG_OP='INSERT' THEN
    v_cambio := NEW.id_rol=3 AND NEW.activo IS TRUE;
  ELSIF TG_OP='DELETE' THEN
    v_cambio := OLD.id_rol=3 AND OLD.activo IS TRUE;
  ELSE
    v_cambio := (OLD.id_rol=3 OR NEW.id_rol=3) AND
      (OLD.id_usuario IS DISTINCT FROM NEW.id_usuario OR OLD.id_rol IS DISTINCT FROM NEW.id_rol
       OR OLD.activo IS DISTINCT FROM NEW.activo);
  END IF;
  IF v_cambio THEN
    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('patitas_espoch_ultimo_administrador',0));
    IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
      RAISE EXCEPTION 'La composición administrativa está protegida por una solicitud abierta.' USING ERRCODE='42501';
    END IF;
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END $$;


ALTER FUNCTION privado.gobernanza_congelar_roles_admin() OWNER TO postgres;

--
-- Name: gobernanza_crear_colectiva(uuid, uuid, text, text); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_crear_colectiva(p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE v_admins uuid[]; v_electores uuid[]; v_roles smallint[];
  v_mecanismo text; v_n integer; v_umbral integer; v_id uuid;
BEGIN
  v_admins := privado.gobernanza_administradores();
  PERFORM privado.gobernanza_exigir_actor(p_actor);
  IF p_tipo IS NULL OR p_tipo NOT IN ('destitucion','nombramiento') OR p_afectado IS NULL
     OR p_actor=p_afectado OR p_motivo IS NULL OR char_length(btrim(p_motivo)) NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'Solicitud inválida o motivo obligatorio.' USING ERRCODE='22023';
  END IF;
  IF cardinality(v_admins)<2 THEN
    RAISE EXCEPTION 'Se requiere al menos dos administradores para el procedimiento colectivo.' USING ERRCODE='22023';
  END IF;
  IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
    RAISE EXCEPTION 'Ya existe una solicitud administrativa abierta.' USING ERRCODE='22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.perfiles_usuario p JOIN auth.users u ON u.id=p.id_usuario
     WHERE p.id_usuario=p_afectado AND p.activo IS TRUE AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$') THEN
    RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE='22023';
  END IF;
  v_roles := privado.gobernanza_roles(p_afectado);
  IF NOT (1::smallint=ANY(v_roles)) THEN RAISE EXCEPTION 'El destino no tiene el rol general obligatorio.'; END IF;
  IF p_tipo='destitucion' THEN
    IF NOT (p_afectado=ANY(v_admins)) THEN RAISE EXCEPTION 'El destino no es administrador activo.' USING ERRCODE='22023'; END IF;
    IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas s WHERE s.tipo='destitucion'
      AND s.id_afectado=p_afectado AND s.estado='rechazada'
      AND s.fecha_resolucion > clock_timestamp()-interval '24 hours') THEN
      RAISE EXCEPTION 'Existe un bloqueo de 24 horas para ese administrador.' USING ERRCODE='22023';
    END IF;
    IF cardinality(v_admins)=2 THEN
      v_mecanismo := 'oposicion_12h'; v_electores := ARRAY[]::uuid[];
    ELSE
      v_mecanismo := 'votacion'; v_electores := array_remove(v_admins,p_afectado);
    END IF;
  ELSE
    IF 3::smallint=ANY(v_roles) THEN RAISE EXCEPTION 'El candidato ya tiene rol administrador.' USING ERRCODE='22023'; END IF;
    v_mecanismo := 'votacion'; v_electores := v_admins;
  END IF;
  v_n := cardinality(v_electores);
  v_umbral := CASE WHEN v_n=0 THEN 0 ELSE greatest(2,ceil(v_n*0.75)::integer) END;
  INSERT INTO public.solicitudes_administrativas(tipo,mecanismo,id_solicitante,id_afectado,motivo,
    administradores_al_crear,total_electores,votos_requeridos,roles_anteriores)
  VALUES(p_tipo,v_mecanismo,p_actor,p_afectado,btrim(p_motivo),v_admins,v_n,v_umbral,v_roles)
  RETURNING id_solicitud INTO v_id;
  INSERT INTO public.electores_administrativos(id_solicitud,id_usuario)
  SELECT v_id,e.id FROM unnest(v_electores) e(id);
  PERFORM privado.gobernanza_evento(v_id,p_actor,'creada',
    jsonb_build_object('mecanismo',v_mecanismo,'total_electores',v_n,'votos_requeridos',v_umbral),
    ARRAY[p_afectado] || v_electores);
  RETURN v_id;
END $_$;


ALTER FUNCTION privado.gobernanza_crear_colectiva(p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text) OWNER TO postgres;

--
-- Name: gobernanza_decidir_vencimiento(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_decidir_vencimiento(p_id uuid) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF NOT FOUND THEN RETURN 'inexistente'; END IF;
  IF s.estado<>'pendiente' THEN RETURN s.estado; END IF;
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN 'cancelada'; END IF;
  IF s.fecha_inicio_plazo IS NULL OR clock_timestamp()<s.fecha_inicio_plazo THEN RETURN 'pendiente'; END IF;
  IF NOT privado.gobernanza_aviso_plazo_confirmado(p_id) THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Avisos de plazo no confirmados antes del inicio.');
    RETURN 'cancelada';
  END IF;
  IF clock_timestamp()<s.fecha_limite THEN RETURN 'pendiente'; END IF;
  IF s.mecanismo='oposicion_12h' THEN
    UPDATE public.solicitudes_administrativas SET estado='aprobada',motivo_resolucion='Plazo de oposición vencido sin rechazo.' WHERE id_solicitud=p_id;
    PERFORM privado.gobernanza_evento(p_id,NULL,'aprobada',jsonb_build_object('mecanismo','oposicion_12h'));
    RETURN 'aprobada';
  ELSIF s.mecanismo='votacion' THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'expirada','Plazo vencido sin alcanzar el umbral.');
    RETURN 'expirada';
  END IF;
  RETURN 'pendiente';
END $$;


ALTER FUNCTION privado.gobernanza_decidir_vencimiento(p_id uuid) OWNER TO postgres;

--
-- Name: gobernanza_ejecutar_colectiva(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_ejecutar_colectiva(p_id uuid) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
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
  IF NOT FOUND THEN RAISE EXCEPTION 'La decisión cambió.' USING ERRCODE='40001'; END IF;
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
END $_$;


ALTER FUNCTION privado.gobernanza_ejecutar_colectiva(p_id uuid) OWNER TO postgres;

--
-- Name: gobernanza_ejecutar_individual_verificada(uuid, uuid, uuid, text, text); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_ejecutar_individual_verificada(p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE
  v_admins uuid[]; v_roles smallint[]; v_posteriores smallint[];
  v_mecanismo text; v_ahora timestamptz; v_activo smallint;
  s public.solicitudes_administrativas%ROWTYPE;
BEGIN
  IF p_id IS NULL OR p_actor IS NULL OR p_afectado IS NULL OR p_tipo IS NULL
    OR p_tipo NOT IN ('renuncia','nombramiento') OR p_motivo IS NULL
    OR char_length(btrim(p_motivo)) NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'Solicitud inválida o motivo obligatorio.' USING ERRCODE='22023';
  END IF;
  v_admins:=privado.gobernanza_administradores();
  -- Un identificador de operación permite reintentar sin duplicar auditoría.
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF FOUND THEN
    IF s.estado='ejecutada' AND s.id_solicitante=p_actor AND s.id_afectado=p_afectado
       AND s.tipo=p_tipo AND s.mecanismo IN ('voluntario','administrador_unico')
       AND s.motivo=btrim(p_motivo) THEN RETURN p_id; END IF;
    RAISE EXCEPTION 'Identificador de operación ya utilizado.' USING ERRCODE='22023';
  END IF;
  -- Bloquea perfiles en orden estable y vuelve a comprobar rol activo y cuenta.
  PERFORM p.id_usuario FROM public.perfiles_usuario p
  WHERE p.id_usuario IN (p_actor,p_afectado) ORDER BY p.id_usuario FOR UPDATE;
  PERFORM privado.gobernanza_exigir_actor(p_actor);
  IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
    RAISE EXCEPTION 'Existe una solicitud administrativa abierta.' USING ERRCODE='22023';
  END IF;
  SELECT p.id_rol INTO v_activo FROM public.perfiles_usuario p JOIN auth.users u ON u.id=p.id_usuario
    WHERE p.id_usuario=p_afectado AND p.activo IS TRUE AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$';
  IF v_activo IS NULL THEN RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE='22023'; END IF;
  v_roles:=privado.gobernanza_roles(p_afectado);
  IF NOT (1::smallint=ANY(v_roles)) THEN RAISE EXCEPTION 'Falta rol general obligatorio.' USING ERRCODE='22023'; END IF;
  IF p_tipo='renuncia' THEN
    IF p_actor<>p_afectado OR NOT (3::smallint=ANY(v_roles)) THEN
      RAISE EXCEPTION 'Solo se admite renunciar al propio rol administrador.' USING ERRCODE='42501';
    END IF;
    IF privado.bloquear_administradores_activos(p_actor)<1 THEN
      RAISE EXCEPTION 'Debe permanecer al menos un administrador activo.' USING ERRCODE='22023';
    END IF;
    v_mecanismo:='voluntario'; v_posteriores:=array_remove(v_roles,3::smallint);
  ELSE
    IF cardinality(v_admins)<>1 OR v_admins[1]<>p_actor THEN
      RAISE EXCEPTION 'El nombramiento debe someterse a aprobación colectiva.' USING ERRCODE='22023';
    END IF;
    IF p_actor=p_afectado OR 3::smallint=ANY(v_roles) THEN
      RAISE EXCEPTION 'El candidato ya posee rol administrador o es el solicitante.' USING ERRCODE='22023';
    END IF;
    v_mecanismo:='administrador_unico'; v_posteriores:=ARRAY[1,2,3]::smallint[];
  END IF;
  v_ahora:=clock_timestamp();
  -- Marca temporal del núcleo; la futura frontera confiable debe haber verificado
  -- realmente la identidad inmediatamente antes de llamar. No aceptar bool del cliente.
  INSERT INTO public.solicitudes_administrativas(id_solicitud,tipo,mecanismo,estado,id_solicitante,id_afectado,motivo,
    fecha_creacion,fecha_verificacion_identidad,fecha_resolucion,fecha_ejecucion,administradores_al_crear,
    total_electores,votos_requeridos,roles_anteriores,roles_posteriores,motivo_resolucion)
  VALUES(p_id,p_tipo,v_mecanismo,'ejecutada',p_actor,p_afectado,btrim(p_motivo),v_ahora,v_ahora,v_ahora,v_ahora,
    v_admins,0,0,v_roles,v_posteriores,'Procedimiento individual verificado.');
  IF p_tipo='renuncia' THEN
    IF v_activo=3 THEN UPDATE public.perfiles_usuario SET id_rol=1 WHERE id_usuario=p_actor; END IF;
    UPDATE public.usuario_roles SET activo=false WHERE id_usuario=p_actor AND id_rol=3 AND activo IS TRUE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Asignación administrativa inexistente.'; END IF;
  ELSE
    PERFORM privado.gobernanza_asignar_personal_base(p_actor,p_afectado,v_ahora);
    INSERT INTO public.usuario_roles(id_usuario,id_rol,activo,asignado_por,fecha_asignacion)
    VALUES(p_afectado,3,true,p_actor,v_ahora)
    ON CONFLICT(id_usuario,id_rol) DO UPDATE SET activo=true,asignado_por=excluded.asignado_por,fecha_asignacion=excluded.fecha_asignacion;
  END IF;
  IF privado.gobernanza_roles(p_afectado) IS DISTINCT FROM v_posteriores
    OR privado.bloquear_administradores_activos(NULL)<1 THEN RAISE EXCEPTION 'Resultado administrativo inválido.'; END IF;
  INSERT INTO public.bitacora_cambio_roles(id_administrador,id_usuario_afectado,rol_anterior,rol_nuevo,fecha_cambio,accion)
  VALUES(p_actor,p_afectado,CASE WHEN p_tipo='renuncia' THEN 3 ELSE 1 END,
    CASE WHEN p_tipo='renuncia' THEN 1 ELSE 3 END,v_ahora,CASE WHEN p_tipo='renuncia' THEN 'retiro' ELSE 'asignacion' END);
  PERFORM privado.gobernanza_evento(p_id,p_actor,'identidad_verificada',jsonb_build_object('fecha',v_ahora));
  PERFORM privado.gobernanza_evento(p_id,p_actor,'ejecutada',jsonb_build_object('tipo',p_tipo,'mecanismo',v_mecanismo,
    'motivo',btrim(p_motivo),'roles_anteriores',v_roles,'roles_posteriores',v_posteriores,'fecha_ejecucion',v_ahora),
    ARRAY[p_actor,p_afectado] || v_admins);
  RETURN p_id;
END $_$;


ALTER FUNCTION privado.gobernanza_ejecutar_individual_verificada(p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text) OWNER TO postgres;

--
-- Name: gobernanza_evento(uuid, uuid, text, jsonb, uuid[]); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_evento(p_solicitud uuid, p_actor uuid, p_tipo text, p_detalles jsonb, p_destinatarios uuid[] DEFAULT ARRAY[]::uuid[]) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_evento uuid;
BEGIN
  INSERT INTO public.eventos_gobernanza(id_solicitud,id_actor,tipo_evento,detalles)
  VALUES(p_solicitud,p_actor,p_tipo,coalesce(p_detalles,'{}'::jsonb))
  RETURNING id_evento INTO v_evento;
  INSERT INTO public.envios_gobernanza(id_evento,id_destinatario,canal)
  SELECT DISTINCT v_evento,d.id,c.canal
  FROM unnest(coalesce(p_destinatarios,ARRAY[]::uuid[])) d(id)
  CROSS JOIN (VALUES ('aplicacion'),('correo'),('push')) c(canal)
  WHERE d.id IS NOT NULL
  ON CONFLICT (id_evento,id_destinatario,canal) DO NOTHING;
  RETURN v_evento;
END $$;


ALTER FUNCTION privado.gobernanza_evento(p_solicitud uuid, p_actor uuid, p_tipo text, p_detalles jsonb, p_destinatarios uuid[]) OWNER TO postgres;

--
-- Name: gobernanza_exigir_actor(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_exigir_actor(p_actor uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF p_actor IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.perfiles_usuario p
    JOIN public.usuario_roles ur ON ur.id_usuario=p.id_usuario
    WHERE p.id_usuario=p_actor AND p.activo IS TRUE AND p.id_rol=3
      AND ur.id_rol=3 AND ur.activo IS TRUE
  ) THEN
    RAISE EXCEPTION 'Se requiere un administrador con rol activo.' USING ERRCODE='42501';
  END IF;
END $$;


ALTER FUNCTION privado.gobernanza_exigir_actor(p_actor uuid) OWNER TO postgres;

--
-- Name: gobernanza_iniciar_plazo(uuid, interval); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_iniciar_plazo(p_id uuid, p_duracion interval DEFAULT '24:00:00'::interval) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE; v_ahora timestamptz;
BEGIN
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN false; END IF;
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF s.estado<>'pendiente' OR s.mecanismo NOT IN ('oposicion_12h','votacion') THEN RETURN false; END IF;
  IF s.fecha_inicio_plazo IS NOT NULL THEN RETURN true; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.eventos_gobernanza e WHERE e.id_solicitud=p_id AND e.tipo_evento='creada') THEN RETURN false; END IF;
  IF EXISTS (
    SELECT 1 FROM (SELECT s.id_afectado AS id UNION SELECT id_usuario FROM public.electores_administrativos WHERE id_solicitud=p_id) d
    CROSS JOIN (VALUES('aplicacion'),('correo')) c(canal)
    WHERE NOT EXISTS (SELECT 1 FROM public.envios_gobernanza en JOIN public.eventos_gobernanza e ON e.id_evento=en.id_evento
      WHERE e.id_solicitud=p_id AND e.tipo_evento='creada' AND en.id_destinatario=d.id AND en.canal=c.canal AND en.estado='enviado')
  ) THEN RETURN false; END IF;
  IF s.mecanismo='oposicion_12h' THEN p_duracion:=interval '12 hours';
  ELSIF p_duracion IS NULL OR p_duracion < interval '1 hour' OR p_duracion > interval '7 days' THEN
    RAISE EXCEPTION 'Duración de votación no válida.' USING ERRCODE='22023';
  END IF;
  v_ahora:=clock_timestamp()+CASE WHEN s.mecanismo='votacion' THEN interval '5 minutes' ELSE interval '15 minutes' END;
  UPDATE public.solicitudes_administrativas SET fecha_inicio_plazo=v_ahora,fecha_limite=v_ahora+p_duracion WHERE id_solicitud=p_id;
  PERFORM privado.gobernanza_evento(p_id,NULL,'plazo_iniciado',jsonb_build_object('fecha_inicio',v_ahora,'fecha_limite',v_ahora+p_duracion),
    ARRAY[s.id_afectado,s.id_solicitante] || ARRAY(SELECT id_usuario FROM public.electores_administrativos WHERE id_solicitud=p_id));
  RETURN true;
END $$;


ALTER FUNCTION privado.gobernanza_iniciar_plazo(p_id uuid, p_duracion interval) OWNER TO postgres;

--
-- Name: gobernanza_oponerse(uuid, uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_oponerse(p_actor uuid, p_id uuid) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  PERFORM privado.gobernanza_exigir_actor(p_actor);
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF NOT FOUND OR s.id_afectado IS DISTINCT FROM p_actor OR s.mecanismo<>'oposicion_12h' THEN
    RAISE EXCEPTION 'No puede oponerse a esa solicitud.' USING ERRCODE='42501';
  END IF;
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN false; END IF;
  IF s.estado<>'pendiente' OR (s.fecha_limite IS NOT NULL AND clock_timestamp()>=s.fecha_limite) THEN
    RAISE EXCEPTION 'La solicitud no admite oposición.' USING ERRCODE='22023';
  END IF;
  PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,p_actor,'rechazada','Oposición del administrador afectado.');
  RETURN true;
END $$;


ALTER FUNCTION privado.gobernanza_oponerse(p_actor uuid, p_id uuid) OWNER TO postgres;

--
-- Name: gobernanza_publicar_aviso_aplicacion(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_publicar_aviso_aplicacion(p_id uuid) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  en public.envios_gobernanza%ROWTYPE;
  ev public.eventos_gobernanza%ROWTYPE;
  s public.solicitudes_administrativas%ROWTYPE;
  v_titulo text; v_mensaje text; v_tipo text;
BEGIN
  SELECT * INTO en FROM public.envios_gobernanza WHERE id_envio=p_id FOR UPDATE;
  IF NOT FOUND OR en.canal<>'aplicacion' THEN RETURN false; END IF;
  IF en.estado='enviado' THEN RETURN true; END IF;
  IF en.estado NOT IN ('pendiente','error') THEN RETURN false; END IF;
  SELECT * INTO STRICT ev FROM public.eventos_gobernanza WHERE id_evento=en.id_evento;
  SELECT * INTO STRICT s FROM public.solicitudes_administrativas WHERE id_solicitud=ev.id_solicitud;
  IF NOT EXISTS (SELECT 1 FROM public.perfiles_usuario WHERE id_usuario=en.id_destinatario AND activo IS TRUE) THEN
    UPDATE public.envios_gobernanza SET estado='omitido',intentos=intentos+1,
      fecha_ultimo_intento=clock_timestamp(),proximo_intento=NULL,ultimo_error='Cuenta inactiva.' WHERE id_envio=p_id;
    RETURN false;
  END IF;
  v_tipo:=CASE s.tipo WHEN 'destitucion' THEN 'Retiro administrativo' WHEN 'nombramiento' THEN 'Nombramiento administrativo' ELSE 'Renuncia administrativa' END;
  v_titulo:=v_tipo||' - '||CASE ev.tipo_evento
    WHEN 'creada' THEN 'Nueva solicitud' WHEN 'plazo_iniciado' THEN 'Plazo programado'
    WHEN 'ejecutada' THEN 'Operación ejecutada' WHEN 'rechazada' THEN 'Solicitud rechazada'
    WHEN 'cancelada' THEN 'Solicitud cancelada' WHEN 'expirada' THEN 'Solicitud expirada'
    WHEN 'aprobada' THEN 'Solicitud aprobada' ELSE 'Actualización' END;
  v_mensaje:=CASE ev.tipo_evento
    WHEN 'creada' THEN 'Se registró una solicitud administrativa. El plazo se iniciará después de los avisos obligatorios. Los permisos actuales se conservan.'
    WHEN 'plazo_iniciado' THEN 'El plazo está programado. Consulte la solicitud. Inicio (Ecuador): '||to_char(s.fecha_inicio_plazo AT TIME ZONE 'America/Guayaquil','DD/MM/YYYY HH24:MI:SS')||'. Límite (Ecuador): '||to_char(s.fecha_limite AT TIME ZONE 'America/Guayaquil','DD/MM/YYYY HH24:MI:SS')||'. El procedimiento se cancela si faltan avisos obligatorios.'
    WHEN 'ejecutada' THEN 'Se ejecutó una decisión administrativa. La cuenta no ha sido eliminada; los demás roles se conservan.'
    WHEN 'rechazada' THEN 'La solicitud fue rechazada. No se modificaron los permisos por esta solicitud.'
    WHEN 'cancelada' THEN 'La solicitud fue cancelada.'
    WHEN 'expirada' THEN 'La solicitud terminó sin alcanzar la aprobación necesaria.'
    ELSE 'Consulte el estado de la solicitud administrativa.' END;
  v_mensaje:=v_mensaje||' Referencia: '||s.id_solicitud::text;
  -- UUID del envío como ID estable: una fila de cola = una notificación interna.
  -- No se reutiliza el canal FCM de incidencias ni se inventa una incidencia.
  INSERT INTO public.notificaciones(id_notificacion,id_usuario,id_incidencia,id_avistamiento,titulo,mensaje,leida,estado_envio,fecha_envio)
    VALUES(en.id_envio,en.id_destinatario,NULL,NULL,left(v_titulo,150),v_mensaje,false,'enviado',clock_timestamp());
  UPDATE public.envios_gobernanza SET estado='enviado',intentos=intentos+1,
    fecha_ultimo_intento=clock_timestamp(),fecha_envio=clock_timestamp(),proximo_intento=NULL,
    referencia_externa=en.id_envio::text,ultimo_error=NULL WHERE id_envio=p_id;
  RETURN true;
END $$;


ALTER FUNCTION privado.gobernanza_publicar_aviso_aplicacion(p_id uuid) OWNER TO postgres;

--
-- Name: gobernanza_regularizar_personal_admin(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_regularizar_personal_admin(p_actor uuid) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_usuario uuid; v_total integer:=0;
BEGIN
 PERFORM privado.bloquear_administradores_activos(NULL);
 PERFORM privado.gobernanza_exigir_actor(p_actor);
 IF EXISTS (SELECT 1 FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada')) THEN
   RAISE EXCEPTION 'Hay una solicitud administrativa abierta.' USING ERRCODE='22023';
 END IF;
 FOR v_usuario IN SELECT ur.id_usuario FROM public.usuario_roles ur WHERE ur.id_rol=3 AND ur.activo IS TRUE ORDER BY ur.id_usuario
 LOOP
   PERFORM 1 FROM public.perfiles_usuario WHERE id_usuario=v_usuario FOR UPDATE;
   IF privado.gobernanza_asignar_personal_base(p_actor,v_usuario,clock_timestamp()) THEN v_total:=v_total+1; END IF;
 END LOOP;
 RETURN v_total;
END $$;


ALTER FUNCTION privado.gobernanza_regularizar_personal_admin(p_actor uuid) OWNER TO postgres;

--
-- Name: gobernanza_roles(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_roles(p_usuario uuid) RETURNS smallint[]
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT coalesce(array_agg(id_rol ORDER BY id_rol), ARRAY[]::smallint[])
  FROM public.usuario_roles WHERE id_usuario=p_usuario AND activo IS TRUE;
$$;


ALTER FUNCTION privado.gobernanza_roles(p_usuario uuid) OWNER TO postgres;

--
-- Name: gobernanza_usuario_sesion(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_usuario_sesion() RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE v_actor uuid:=auth.uid(); v_sesion uuid;
BEGIN
 BEGIN
   v_sesion:=nullif(auth.jwt()->>'session_id','')::uuid;
 EXCEPTION WHEN invalid_text_representation THEN
   RAISE EXCEPTION 'Sesión inválida.' USING ERRCODE='42501';
 END;
 IF v_actor IS NULL OR v_sesion IS NULL OR NOT EXISTS (
   SELECT 1 FROM auth.sessions se JOIN auth.users u ON u.id=se.user_id
   JOIN public.perfiles_usuario p ON p.id_usuario=u.id
   WHERE se.id=v_sesion AND se.user_id=v_actor AND (se.not_after IS NULL OR se.not_after>clock_timestamp())
   AND u.email_confirmed_at IS NOT NULL AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$' AND p.activo IS TRUE
 ) THEN RAISE EXCEPTION 'Se requiere una sesión institucional activa.' USING ERRCODE='42501'; END IF;
 RETURN v_actor;
END $_$;


ALTER FUNCTION privado.gobernanza_usuario_sesion() OWNER TO postgres;

--
-- Name: gobernanza_votar(uuid, uuid, text); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.gobernanza_votar(p_actor uuid, p_id uuid, p_voto text) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE; v_favor integer; v_total integer;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  PERFORM privado.gobernanza_exigir_actor(p_actor);
  IF p_voto IS NULL OR p_voto NOT IN ('a_favor','en_contra') THEN RAISE EXCEPTION 'Voto inválido.' USING ERRCODE='22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.electores_administrativos WHERE id_solicitud=p_id AND id_usuario=p_actor) THEN
    RAISE EXCEPTION 'No tiene derecho a votar en esta solicitud.' USING ERRCODE='42501';
  END IF;
  IF NOT privado.gobernanza_composicion_valida(p_id) THEN RETURN 'cerrada'; END IF;
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE id_solicitud=p_id FOR UPDATE;
  IF s.estado<>'pendiente' OR s.mecanismo<>'votacion' OR s.fecha_limite IS NULL OR clock_timestamp()>=s.fecha_limite THEN
    RAISE EXCEPTION 'La votación no está abierta.' USING ERRCODE='22023';
  END IF;
  IF clock_timestamp()<s.fecha_inicio_plazo THEN RAISE EXCEPTION 'La votación todavía no ha iniciado.' USING ERRCODE='22023'; END IF;
  IF NOT privado.gobernanza_aviso_plazo_confirmado(p_id) THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,NULL,'cancelada','Avisos de plazo no confirmados antes del inicio.');
    RETURN 'cancelada';
  END IF;
  IF EXISTS (SELECT 1 FROM public.votos_administrativos WHERE id_solicitud=p_id AND id_usuario=p_actor) THEN
    RAISE EXCEPTION 'Ya emitió un voto irrevocable.' USING ERRCODE='22023';
  END IF;
  INSERT INTO public.votos_administrativos(id_solicitud,id_usuario,voto) VALUES(p_id,p_actor,p_voto);
  PERFORM privado.gobernanza_evento(p_id,p_actor,'voto_emitido',jsonb_build_object('voto',p_voto));
  SELECT count(*) FILTER (WHERE voto='a_favor'),count(*) INTO v_favor,v_total FROM public.votos_administrativos WHERE id_solicitud=p_id;
  IF v_favor>=s.votos_requeridos THEN
    UPDATE public.solicitudes_administrativas SET estado='aprobada',motivo_resolucion='Umbral de votos alcanzado.' WHERE id_solicitud=p_id;
    PERFORM privado.gobernanza_evento(p_id,p_actor,'aprobada',jsonb_build_object('votos_a_favor',v_favor));
    RETURN 'aprobada';
  ELSIF v_favor+s.total_electores-v_total<s.votos_requeridos THEN
    PERFORM privado.gobernanza_cerrar_sin_cambio(p_id,p_actor,'rechazada','Umbral de aprobación matemáticamente inalcanzable.');
    RETURN 'rechazada';
  END IF;
  RETURN 'pendiente';
END $$;


ALTER FUNCTION privado.gobernanza_votar(p_actor uuid, p_id uuid, p_voto text) OWNER TO postgres;

--
-- Name: incidencia_json(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.incidencia_json(p_id_incidencia uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT jsonb_build_object(

        'id_incidencia', i.id_incidencia,

        'id_animal', i.id_animal,

        'nombre_animal', a.nombre,

        'identificador_animal', a.identificador,

        'especie_animal', a.especie,

        'id_avistamiento', i.id_avistamiento,

        -- Nuevo campo incorporado en el script 70.
        'generada_automaticamente',
            i.generada_automaticamente,

        'id_usuario_reporta', CASE

            WHEN (
                i.id_usuario_reporta = auth.uid()
                AND privado.es_usuario_activo()
            )
            OR privado.es_personal_autorizado()

            THEN i.id_usuario_reporta

            ELSE NULL

        END,

        'id_usuario_responsable', CASE

            WHEN i.id_usuario_responsable IS NULL
                THEN NULL

            WHEN privado.es_personal_autorizado()
                OR (
                    i.id_usuario_responsable = auth.uid()
                    AND privado.es_usuario_activo()
                )
                THEN i.id_usuario_responsable

            ELSE NULL

        END,

        'nombre_usuario_responsable', CASE

            WHEN i.id_usuario_responsable IS NULL
                THEN NULL

            WHEN privado.es_personal_autorizado()
                OR (
                    i.id_usuario_responsable = auth.uid()
                    AND privado.es_usuario_activo()
                )

                THEN coalesce(
                    nullif(btrim(pr.nombre_completo), ''),
                    'Personal autorizado'
                )

            ELSE 'Personal autorizado'

        END,

        'id_zona', i.id_zona,

        'zona', z.nombre,

        'tipo', i.tipo,

        'descripcion', i.descripcion,

        'latitud', CASE

            WHEN i.ubicacion IS NULL THEN NULL

            ELSE extensions.ST_Y(
                i.ubicacion::extensions.geometry
            )::double precision

        END,

        'longitud', CASE

            WHEN i.ubicacion IS NULL THEN NULL

            ELSE extensions.ST_X(
                i.ubicacion::extensions.geometry
            )::double precision

        END,

        'estado', i.estado,

        'fecha_registro', i.fecha_registro,

        'fecha_actualizacion', i.fecha_actualizacion,

        'fecha_resolucion', i.fecha_resolucion,

        'historial', coalesce(

            (

                SELECT jsonb_agg(

                    jsonb_build_object(

                        'id_historial',
                            h.id_historial,

                        'id_incidencia',
                            h.id_incidencia,

                        'estado_anterior',
                            h.estado_anterior,

                        'estado_nuevo',
                            h.estado_nuevo,

                        'cambiado_por', CASE

                            WHEN (
                                h.cambiado_por = auth.uid()
                                AND privado.es_usuario_activo()
                            )

                            OR privado.es_personal_autorizado()

                            THEN h.cambiado_por

                            ELSE NULL

                        END,

                        'nombre_cambiado_por', CASE

                            WHEN h.cambiado_por = auth.uid()

                                AND privado.es_usuario_activo()

                                THEN coalesce(
                                    nullif(
                                        btrim(pu.nombre_completo),
                                        ''
                                    ),
                                    'Tu cuenta'
                                )

                            WHEN privado.es_personal_autorizado()

                                THEN coalesce(
                                    nullif(
                                        btrim(pu.nombre_completo),
                                        ''
                                    ),
                                    'Usuario institucional'
                                )

                            WHEN h.estado_anterior IS NULL

                                THEN 'Reporte inicial'

                            ELSE 'Personal autorizado'

                        END,

                        'fecha_cambio',
                            h.fecha_cambio

                    )

                    ORDER BY
                        h.fecha_cambio ASC,
                        h.id_historial ASC

                )

                FROM public.historial_estados_incidencias h

                LEFT JOIN public.perfiles_usuario pu
                    ON pu.id_usuario = h.cambiado_por

                WHERE h.id_incidencia = i.id_incidencia

            ),

            '[]'::jsonb

        )

    )

    FROM public.incidencias i

    LEFT JOIN public.animales a
        ON a.id_animal = i.id_animal

    LEFT JOIN public.zonas z
        ON z.id_zona = i.id_zona

    LEFT JOIN public.perfiles_usuario pr
        ON pr.id_usuario = i.id_usuario_responsable

    WHERE i.id_incidencia = p_id_incidencia
      AND privado.notificacion_referencia_vigente(
          i.id_incidencia,
          i.id_avistamiento
      );

$$;


ALTER FUNCTION privado.incidencia_json(p_id_incidencia uuid) OWNER TO postgres;

--
-- Name: insertar_fila_avistamiento(uuid, uuid, uuid, double precision, double precision, numeric, text, timestamp with time zone); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.insertar_fila_avistamiento(p_id_avistamiento uuid, p_id_animal uuid, p_usuario uuid, p_longitud double precision, p_latitud double precision, p_precision_gps_m numeric, p_observaciones text, p_fecha_avistamiento timestamp with time zone) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
    BEGIN
      INSERT INTO public.avistamientos (
        id_avistamiento,
        id_animal,
        id_usuario,
        id_zona_detectada,
        ubicacion,
        precision_gps_m,
        dentro_campus,
        fuera_zona_habitual,
        observaciones,
        fecha_avistamiento
      ) VALUES (
        p_id_avistamiento,
        p_id_animal,
        p_usuario,
        NULL,
        extensions.ST_SetSRID(extensions.ST_MakePoint(p_longitud, p_latitud), 4326),
        p_precision_gps_m,
        NULL,
        NULL,
        nullif(btrim(coalesce(p_observaciones, '')), ''),
        p_fecha_avistamiento
      );
    END;
    $$;


ALTER FUNCTION privado.insertar_fila_avistamiento(p_id_avistamiento uuid, p_id_animal uuid, p_usuario uuid, p_longitud double precision, p_latitud double precision, p_precision_gps_m numeric, p_observaciones text, p_fecha_avistamiento timestamp with time zone) OWNER TO postgres;

--
-- Name: interoperabilidad_referencia_vigente(text, uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.interoperabilidad_referencia_vigente(p_entidad text, p_id_entidad uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT CASE

        WHEN p_id_entidad IS NULL THEN
            true

        WHEN lower(btrim(p_entidad)) = 'animales' THEN
            privado.referencia_animal_no_eliminada(
                p_id_entidad
            )

        WHEN lower(btrim(p_entidad)) = 'avistamientos' THEN
            privado.referencia_avistamiento_no_eliminada(
                p_id_entidad
            )

        WHEN lower(btrim(p_entidad)) = 'incidencias' THEN
            privado.notificacion_referencia_vigente(
                p_id_entidad,
                NULL::uuid
            )

        WHEN lower(btrim(p_entidad)) =
             'reevaluaciones_comportamiento' THEN

            privado.referencia_reevaluacion_no_eliminada(
                p_id_entidad
            )

        ELSE
            true

    END;

$$;


ALTER FUNCTION privado.interoperabilidad_referencia_vigente(p_entidad text, p_id_entidad uuid) OWNER TO postgres;

--
-- Name: latitud_avistamiento(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.latitud_avistamiento(p_id_avistamiento uuid) RETURNS double precision
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
      SELECT extensions.ST_Y(v.ubicacion::extensions.geometry)::double precision
      FROM public.avistamientos v
      WHERE v.id_avistamiento = p_id_avistamiento;
    $$;


ALTER FUNCTION privado.latitud_avistamiento(p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: listar_geocercas_rf11(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.listar_geocercas_rf11() RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v jsonb;
BEGIN
 -- Solo lectura: no usar el helper FOR SHARE dentro de una funcion STABLE.
 IF NOT EXISTS(SELECT 1 FROM public.perfiles_usuario WHERE id_usuario=auth.uid()
 AND activo AND id_rol IN (1,2,3)) THEN RAISE insufficient_privilege; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id_zona',z.id_zona,'nombre',z.nombre,
 'id_zona_padre',z.id_zona_padre,'sede',g.sede,'codigo',g.codigo,'nivel',g.nivel,'color',g.color,
 'geometria',extensions.ST_AsGeoJSON(z.geometria,15)::jsonb) ORDER BY g.sede,g.nivel,g.codigo),'[]'::jsonb)
 INTO v FROM public.zonas z JOIN privado.geocercas_rf11 g USING(id_zona) WHERE z.activa;
 RETURN v;
END $$;


ALTER FUNCTION privado.listar_geocercas_rf11() OWNER TO postgres;

--
-- Name: listar_usuarios_administracion(text, integer, integer); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE
  v_actor uuid := auth.uid();
  v_rol smallint;
  v_resultado jsonb;
BEGIN
  SELECT p.id_rol INTO v_rol
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = v_actor AND p.activo IS TRUE
  FOR SHARE;

  IF v_rol IS DISTINCT FROM 3::smallint THEN
    RAISE EXCEPTION 'Solo un administrador activo puede gestionar roles.' USING ERRCODE = '42501';
  END IF;

  IF p_busqueda IS NULL OR length(btrim(p_busqueda)) > 150 OR
     p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 50 OR
     p_desplazamiento IS NULL OR p_desplazamiento < 0 THEN
    RAISE EXCEPTION 'Parametros de consulta no validos.' USING ERRCODE = '22023';
  END IF;

  SELECT coalesce(jsonb_agg(t.dato ORDER BY t.correo, t.id_usuario), '[]'::jsonb)
    INTO v_resultado
  FROM (
    SELECT u.email AS correo, p.id_usuario,
           privado.usuario_administracion_json(p.id_usuario) AS dato
    FROM public.perfiles_usuario p
    JOIN auth.users u ON u.id = p.id_usuario
    WHERE lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$'
      AND strpos(lower(u.email), lower(btrim(p_busqueda))) > 0
    ORDER BY u.email, p.id_usuario
    LIMIT p_limite OFFSET p_desplazamiento
  ) t;

  RETURN v_resultado;
END;
$_$;


ALTER FUNCTION privado.listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer) OWNER TO postgres;

--
-- Name: longitud_avistamiento(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.longitud_avistamiento(p_id_avistamiento uuid) RETURNS double precision
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
      SELECT extensions.ST_X(v.ubicacion::extensions.geometry)::double precision
      FROM public.avistamientos v
      WHERE v.id_avistamiento = p_id_avistamiento;
    $$;


ALTER FUNCTION privado.longitud_avistamiento(p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: notificacion_referencia_vigente(uuid, uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.notificacion_referencia_vigente(p_id_incidencia uuid, p_id_avistamiento uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT
        (
            p_id_incidencia IS NULL

            OR EXISTS (
                SELECT 1
                FROM public.incidencias i
                WHERE i.id_incidencia = p_id_incidencia

                  AND privado.referencia_animal_no_eliminada(
                      i.id_animal
                  )

                  AND privado.referencia_avistamiento_no_eliminada(
                      i.id_avistamiento
                  )
            )
        )

        AND privado.referencia_avistamiento_no_eliminada(
            p_id_avistamiento
        );

$$;


ALTER FUNCTION privado.notificacion_referencia_vigente(p_id_incidencia uuid, p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: proteger_actualizacion_notificacion(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_actualizacion_notificacion() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
BEGIN
  IF current_user = 'authenticated' THEN
    IF OLD.id_usuario IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION 'Solo puedes actualizar tus propias notificaciones.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.id_notificacion IS DISTINCT FROM OLD.id_notificacion
       OR NEW.id_usuario IS DISTINCT FROM OLD.id_usuario
       OR NEW.id_incidencia IS DISTINCT FROM OLD.id_incidencia
       OR NEW.id_avistamiento IS DISTINCT FROM OLD.id_avistamiento
       OR NEW.titulo IS DISTINCT FROM OLD.titulo
       OR NEW.mensaje IS DISTINCT FROM OLD.mensaje
       OR NEW.estado_envio IS DISTINCT FROM OLD.estado_envio
       OR NEW.fecha_envio IS DISTINCT FROM OLD.fecha_envio THEN
      RAISE EXCEPTION 'Solo se permite actualizar el estado de lectura (leida) de la notificacion.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END $$;


ALTER FUNCTION privado.proteger_actualizacion_notificacion() OWNER TO postgres;

--
-- Name: proteger_animal_escritura(uuid, boolean); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_animal_escritura(p_id_animal uuid, p_exigir_activa boolean DEFAULT false) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_activo boolean;
    v_eliminado boolean;

BEGIN

    -- Permitir referencias opcionales sin animal.

    IF p_id_animal IS NULL THEN
        RETURN;
    END IF;

    -- El bloqueo evita que el animal sea eliminado
    -- mientras se ejecuta una operacion relacionada.

    SELECT a.activo, a.eliminado
    INTO v_activo, v_eliminado
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
    FOR SHARE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha del animal no esta disponible.'
            USING ERRCODE = '22023';

    END IF;

    IF v_eliminado IS TRUE THEN

        RAISE EXCEPTION
            'No se permiten modificaciones sobre una ficha eliminada.'
            USING ERRCODE = '22023';

    END IF;

    IF p_exigir_activa IS TRUE
        AND v_activo IS DISTINCT FROM TRUE THEN

        RAISE EXCEPTION
            'Debes desarchivar la ficha antes de modificarla.'
            USING ERRCODE = '22023';

    END IF;

END;

$$;


ALTER FUNCTION privado.proteger_animal_escritura(p_id_animal uuid, p_exigir_activa boolean) OWNER TO postgres;

--
-- Name: proteger_avistamiento_escritura(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_avistamiento_escritura(p_id_avistamiento uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_id_animal uuid;

BEGIN

    IF p_id_avistamiento IS NULL THEN
        RETURN;
    END IF;

    SELECT v.id_animal
    INTO v_id_animal
    FROM public.avistamientos v
    WHERE v.id_avistamiento = p_id_avistamiento
    FOR SHARE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'El avistamiento no esta disponible.'
            USING ERRCODE = '22023';

    END IF;

    PERFORM privado.proteger_animal_escritura(
        v_id_animal,
        false
    );

END;

$$;


ALTER FUNCTION privado.proteger_avistamiento_escritura(p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: proteger_identidad_avistamiento_con_incidencia(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_identidad_avistamiento_con_incidencia() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

BEGIN

    IF NEW.id_animal IS DISTINCT FROM OLD.id_animal THEN

        IF EXISTS (

            SELECT 1

            FROM public.incidencias i

            WHERE i.id_avistamiento = OLD.id_avistamiento

        ) THEN

            RAISE EXCEPTION
                'Este avistamiento tiene una incidencia vinculada. Su identidad requiere revision antes de modificarse.'
                USING ERRCODE = '22023';

        END IF;

    END IF;

    RETURN NEW;

END;

$$;


ALTER FUNCTION privado.proteger_identidad_avistamiento_con_incidencia() OWNER TO postgres;

--
-- Name: proteger_incidencia_escritura(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_incidencia_escritura(p_id_incidencia uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_id_animal uuid;
    v_id_avistamiento uuid;

BEGIN

    IF p_id_incidencia IS NULL THEN
        RETURN;
    END IF;

    SELECT
        i.id_animal,
        i.id_avistamiento

    INTO
        v_id_animal,
        v_id_avistamiento

    FROM public.incidencias i

    WHERE i.id_incidencia = p_id_incidencia

    FOR SHARE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La incidencia no esta disponible.'
            USING ERRCODE = '22023';

    END IF;

    PERFORM privado.proteger_animal_escritura(
        v_id_animal,
        false
    );

    PERFORM privado.proteger_avistamiento_escritura(
        v_id_avistamiento
    );

END;

$$;


ALTER FUNCTION privado.proteger_incidencia_escritura(p_id_incidencia uuid) OWNER TO postgres;

--
-- Name: proteger_reclamo_notificacion_fcm(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_reclamo_notificacion_fcm() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

BEGIN

    IF NEW.estado_envio = 'procesando' THEN

        PERFORM privado.proteger_incidencia_escritura(
            NEW.id_incidencia
        );

        PERFORM privado.proteger_avistamiento_escritura(
            NEW.id_avistamiento
        );

    END IF;

    RETURN NEW;

END;

$$;


ALTER FUNCTION privado.proteger_reclamo_notificacion_fcm() OWNER TO postgres;

--
-- Name: proteger_reclamo_sincronizacion_incidencia(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_reclamo_sincronizacion_incidencia() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

BEGIN

    IF NEW.servicio IN ('telegram', 'fcm')

       AND NEW.estado = 'reclamado' THEN

        PERFORM privado.proteger_incidencia_escritura(
            NEW.id_incidencia
        );

    END IF;

    RETURN NEW;

END;

$$;


ALTER FUNCTION privado.proteger_reclamo_sincronizacion_incidencia() OWNER TO postgres;

--
-- Name: proteger_referencias_notificacion(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_referencias_notificacion() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

BEGIN

    IF NOT privado.notificacion_referencia_vigente(
        NEW.id_incidencia,
        NEW.id_avistamiento
    ) THEN

        RAISE EXCEPTION
            'La notificacion esta relacionada con una ficha no disponible.'
            USING ERRCODE = '42501';

    END IF;

    RETURN NEW;

END;

$$;


ALTER FUNCTION privado.proteger_referencias_notificacion() OWNER TO postgres;

--
-- Name: proteger_ultimo_admin_en_perfil(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_ultimo_admin_en_perfil() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_es_admin boolean;
  v_restantes integer;
BEGIN
  IF OLD.activo IS TRUE AND (TG_OP = 'DELETE' OR NEW.activo IS DISTINCT FROM true) THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.usuario_roles ur
      WHERE ur.id_usuario = OLD.id_usuario
        AND ur.id_rol = 3::smallint
        AND ur.activo IS TRUE
    ) INTO v_es_admin;

    IF v_es_admin THEN
      v_restantes := privado.bloquear_administradores_activos(OLD.id_usuario);
      IF v_restantes < 1 THEN
        RAISE EXCEPTION 'No se puede desactivar o eliminar al ultimo administrador activo.'
          USING ERRCODE = '22023';
      END IF;
    END IF;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;


ALTER FUNCTION privado.proteger_ultimo_admin_en_perfil() OWNER TO postgres;

--
-- Name: proteger_usuario_roles(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.proteger_usuario_roles() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_restantes integer;
  v_existe_perfil boolean;
BEGIN
  IF OLD.id_rol = 1::smallint AND (
    TG_OP = 'DELETE'
    OR NEW.activo IS DISTINCT FROM true
    OR NEW.id_rol IS DISTINCT FROM 1::smallint
  ) THEN
    SELECT EXISTS (
      SELECT 1 FROM public.perfiles_usuario p WHERE p.id_usuario = OLD.id_usuario
    ) INTO v_existe_perfil;
    IF v_existe_perfil THEN
      RAISE EXCEPTION 'El rol usuario general es obligatorio y no puede retirarse.'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  IF OLD.id_rol = 3::smallint AND OLD.activo IS TRUE AND (
    TG_OP = 'DELETE'
    OR NEW.activo IS DISTINCT FROM true
    OR NEW.id_rol IS DISTINCT FROM 3::smallint
  ) THEN
    v_restantes := privado.bloquear_administradores_activos(OLD.id_usuario);
    IF v_restantes < 1 THEN
      RAISE EXCEPTION 'Debe permanecer al menos un administrador activo en el sistema.'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;


ALTER FUNCTION privado.proteger_usuario_roles() OWNER TO postgres;

--
-- Name: reclamar_aviso_telegram_general(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.reclamar_aviso_telegram_general() RETURNS TABLE(id_sincronizacion uuid, id_incidencia uuid, animal text, tipo text, descripcion text, fecha_registro timestamp with time zone)
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$

    WITH reclamo AS (

        INSERT INTO public.sincronizaciones_incidencias AS s (
            id_incidencia,
            servicio,
            estado,
            datos_enviados,
            fecha_envio,
            reintentos
        )

        SELECT
            i.id_incidencia,
            'telegram',
            'reclamado',

            jsonb_build_object(
                'operacion', 'aviso_prueba_i04',
                'modalidad', 'general'
            ),

            now(),
            0

        FROM public.incidencias i

        JOIN public.perfiles_usuario p
            ON p.id_usuario = i.id_usuario_reporta

        JOIN privado.configuracion_envio_telegram c
            ON c.id = 1

        WHERE c.habilitado

          AND i.fecha_registro >= c.desde

          AND p.activo

          AND i.estado = 'reportada'

          -- Excluir incidencias de fichas eliminadas.

          AND privado.notificacion_referencia_vigente(
              i.id_incidencia,
              i.id_avistamiento
          )

          AND NOT EXISTS (

              SELECT 1

              FROM public.sincronizaciones_incidencias x

              WHERE x.id_incidencia = i.id_incidencia

                AND x.servicio = 'telegram'

                AND x.datos_enviados ->> 'operacion'
                    = 'aviso_prueba_i04'

          )

        ORDER BY
            i.fecha_registro,
            i.id_incidencia

        LIMIT 1

        FOR UPDATE OF i SKIP LOCKED

        ON CONFLICT (id_incidencia)

        WHERE servicio = 'telegram'

          AND datos_enviados ->> 'operacion'
              = 'aviso_prueba_i04'

        DO NOTHING

        RETURNING
            s.id_sincronizacion,
            s.id_incidencia

    )

    SELECT

        r.id_sincronizacion,

        r.id_incidencia,

        coalesce(
            nullif(btrim(a.nombre), ''),
            nullif(btrim(a.identificador), ''),
            'Sin identificar'
        )::text,

        i.tipo::text,

        i.descripcion::text,

        i.fecha_registro

    FROM reclamo r

    JOIN public.incidencias i
        ON i.id_incidencia = r.id_incidencia

    LEFT JOIN public.animales a
        ON a.id_animal = i.id_animal;

$$;


ALTER FUNCTION privado.reclamar_aviso_telegram_general() OWNER TO postgres;

--
-- Name: reclamar_aviso_telegram_piloto(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.reclamar_aviso_telegram_piloto(p_id_reportante uuid) RETURNS TABLE(id_sincronizacion uuid, id_incidencia uuid)
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$

    INSERT INTO public.sincronizaciones_incidencias
        AS sincronizacion (
            id_incidencia,
            servicio,
            estado,
            datos_enviados,
            fecha_envio,
            reintentos
        )

    SELECT

        i.id_incidencia,

        'telegram',

        'reclamado',

        jsonb_build_object(
            'operacion', 'aviso_prueba_i04'
        ),

        now(),

        0

    FROM public.incidencias i

    JOIN public.perfiles_usuario p
        ON p.id_usuario = i.id_usuario_reporta

    WHERE i.id_usuario_reporta = p_id_reportante

      AND p.activo

      AND i.fecha_registro >=
          '2026-12-04 14:16:08.196305+00'::timestamptz

      AND i.estado = 'reportada'

      AND i.fecha_registro >=
          now() - interval '15 minutes'

      -- Excluir incidencias de fichas eliminadas.

      AND privado.notificacion_referencia_vigente(
          i.id_incidencia,
          i.id_avistamiento
      )

      AND NOT EXISTS (

          SELECT 1

          FROM public.sincronizaciones_incidencias s

          WHERE s.id_incidencia = i.id_incidencia

            AND s.servicio = 'telegram'

            AND s.datos_enviados ->> 'operacion'
                = 'aviso_prueba_i04'

      )

    ORDER BY
        i.fecha_registro,
        i.id_incidencia

    LIMIT 1

    ON CONFLICT (id_incidencia)

    WHERE servicio = 'telegram'

      AND datos_enviados ->> 'operacion'
          = 'aviso_prueba_i04'

    DO NOTHING

    RETURNING
        sincronizacion.id_sincronizacion,
        sincronizacion.id_incidencia;

$$;


ALTER FUNCTION privado.reclamar_aviso_telegram_piloto(p_id_reportante uuid) OWNER TO postgres;

--
-- Name: reclamar_notificaciones_fcm_pendientes(uuid, integer, integer); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.reclamar_notificaciones_fcm_pendientes(p_id_incidencia uuid, p_max_reintentos integer DEFAULT 3, p_segundos_expiracion_procesando integer DEFAULT 90) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_limite_reintentos integer := LEAST(GREATEST(coalesce(p_max_reintentos, 3), 1), 5);
  v_segundos_expiracion integer := LEAST(GREATEST(coalesce(p_segundos_expiracion_procesando, 90), 30), 600);
  v_ahora timestamptz := clock_timestamp();
  v_resultado jsonb;
BEGIN
  IF p_id_incidencia IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  -- Los reintentos se calculan por id_notificacion, no por incidencia.
  -- Se registra cada reclamacion EN LA MISMA TRANSACCION que cambia el estado.
  -- NOTA: esta bitacora usa el estado 'reclamado' en sincronizaciones_incidencias;
  -- verificar antes del despliegue que la columna admita ese valor.
  WITH candidatas AS (
    SELECT
      n.id_notificacion,
      n.estado_envio,
      (
        SELECT count(*)::integer
        FROM public.sincronizaciones_incidencias s
        WHERE s.id_incidencia = p_id_incidencia
          AND s.servicio = 'fcm'
          AND s.estado = 'reclamado'
          AND s.datos_enviados ->> 'id_notificacion' = n.id_notificacion::text
      ) AS intentos,
      (
        SELECT max(s.fecha_envio)
        FROM public.sincronizaciones_incidencias s
        WHERE s.id_incidencia = p_id_incidencia
          AND s.servicio = 'fcm'
          AND s.estado = 'reclamado'
          AND s.datos_enviados ->> 'id_notificacion' = n.id_notificacion::text
      ) AS ultimo_reclamo
    FROM public.notificaciones n
    WHERE n.id_incidencia = p_id_incidencia
      AND privado.notificacion_referencia_vigente(
          n.id_incidencia,
          n.id_avistamiento
      )
      AND n.estado_envio IN ('pendiente', 'error', 'procesando')
    FOR UPDATE OF n SKIP LOCKED
  ), elegibles AS (
    SELECT c.*
    FROM candidatas c
    WHERE c.intentos < v_limite_reintentos
      AND (
        c.estado_envio IN ('pendiente', 'error')
        OR (
          c.estado_envio = 'procesando'
          AND c.ultimo_reclamo IS NOT NULL
          AND c.ultimo_reclamo < v_ahora - make_interval(secs => v_segundos_expiracion)
        )
      )
  ), reclamadas AS (
    UPDATE public.notificaciones n
       SET estado_envio = 'procesando'
      FROM elegibles e
     WHERE n.id_notificacion = e.id_notificacion
    RETURNING
      n.id_notificacion,
      n.id_usuario,
      n.titulo,
      n.mensaje,
      n.estado_envio
  ), registros_reclamo AS (
    INSERT INTO public.sincronizaciones_incidencias (
      id_incidencia, servicio, estado, datos_enviados, fecha_envio, reintentos
    )
    SELECT
      p_id_incidencia,
      'fcm',
      'reclamado',
      jsonb_build_object('id_notificacion', r.id_notificacion::text),
      v_ahora,
      e.intentos + 1
    FROM reclamadas r
    JOIN elegibles e ON e.id_notificacion = r.id_notificacion
    RETURNING id_sincronizacion
  )
  SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]'::jsonb)
    INTO v_resultado
    FROM reclamadas r;

  RETURN v_resultado;
END $$;


ALTER FUNCTION privado.reclamar_notificaciones_fcm_pendientes(p_id_incidencia uuid, p_max_reintentos integer, p_segundos_expiracion_procesando integer) OWNER TO postgres;

--
-- Name: recuperar_analisis_gemini_abandonados(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.recuperar_analisis_gemini_abandonados() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_recuperados integer;

BEGIN

    WITH abandonados AS (

        SELECT r.id_registro

        FROM public.registros_interoperabilidad r

        WHERE r.servicio = 'Gemini'

          AND r.operacion = 'identificar_fotografia'

          AND r.resultado = 'en_curso'

          AND r.fecha_registro <=
              statement_timestamp() - interval '10 minutes'

        ORDER BY r.fecha_registro, r.id_registro

        LIMIT 100

        FOR UPDATE SKIP LOCKED

    )

    UPDATE public.registros_interoperabilidad r

    SET resultado = 'error',

        detalle_error = 'tiempo_agotado'

    FROM abandonados a

    WHERE r.id_registro = a.id_registro

      AND r.resultado = 'en_curso';


    GET DIAGNOSTICS
        v_recuperados = ROW_COUNT;

    RETURN v_recuperados;

END;

$$;


ALTER FUNCTION privado.recuperar_analisis_gemini_abandonados() OWNER TO postgres;

--
-- Name: recuperar_avisos_telegram_abandonados(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.recuperar_avisos_telegram_abandonados() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_recuperados integer;

BEGIN

    WITH abandonados AS (

        SELECT s.id_sincronizacion

        FROM public.sincronizaciones_incidencias s

        WHERE s.servicio = 'telegram'

          AND s.estado = 'reclamado'

          AND s.datos_enviados->>'operacion'
              = 'aviso_prueba_i04'

          AND s.fecha_envio <=
              statement_timestamp() - interval '15 minutes'

        ORDER BY
            s.fecha_envio,
            s.id_sincronizacion

        LIMIT 100

        FOR UPDATE SKIP LOCKED

    )

    UPDATE public.sincronizaciones_incidencias s

    SET estado = 'error',

        respuesta = 'telegram_resultado_desconocido',

        fecha_envio = clock_timestamp()

    FROM abandonados a

    WHERE s.id_sincronizacion = a.id_sincronizacion

      AND s.estado = 'reclamado';


    GET DIAGNOSTICS
        v_recuperados = ROW_COUNT;

    RETURN v_recuperados;

END;

$$;


ALTER FUNCTION privado.recuperar_avisos_telegram_abandonados() OWNER TO postgres;

--
-- Name: recuperar_reclamaciones_fcm(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.recuperar_reclamaciones_fcm() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_notificacion public.notificaciones%ROWTYPE;

    v_intentos bigint;

    v_ultimo_reclamo timestamptz;

    v_estado_final text;

    v_recuperados integer := 0;

BEGIN

    -- Seleccionar exclusivamente notificaciones
    -- relacionadas con incidencias disponibles.

    FOR v_notificacion IN

        SELECT n.*

        FROM public.notificaciones n

        CROSS JOIN LATERAL (

            SELECT
                count(*) AS intentos,
                max(s.fecha_envio) AS ultimo_reclamo

            FROM public.sincronizaciones_incidencias s

            WHERE s.id_incidencia = n.id_incidencia
              AND s.servicio = 'fcm'
              AND s.estado = 'reclamado'
              AND s.datos_enviados->>'id_notificacion'
                  = n.id_notificacion::text

        ) r

        WHERE n.id_incidencia IS NOT NULL

          AND privado.notificacion_referencia_vigente(
              n.id_incidencia,
              n.id_avistamiento
          )

          AND (

              (
                  n.estado_envio = 'procesando'

                  AND (
                      r.ultimo_reclamo IS NULL

                      OR r.ultimo_reclamo <=
                          statement_timestamp()
                          - interval '10 minutes'
                  )
              )

              OR

              (
                  n.estado_envio IN ('error', 'pendiente')
                  AND r.intentos >= 3
              )

          )

        ORDER BY n.id_notificacion

        LIMIT 100

        FOR UPDATE OF n SKIP LOCKED

    LOOP

        -- Volver a consultar el historial despues
        -- de adquirir el bloqueo de la notificacion.

        SELECT
            count(*),
            max(s.fecha_envio)

        INTO
            v_intentos,
            v_ultimo_reclamo

        FROM public.sincronizaciones_incidencias s

        WHERE s.id_incidencia =
              v_notificacion.id_incidencia

          AND s.servicio = 'fcm'

          AND s.estado = 'reclamado'

          AND s.datos_enviados->>'id_notificacion'
              = v_notificacion.id_notificacion::text;


        v_estado_final := NULL;


        IF v_notificacion.estado_envio = 'procesando' THEN

            -- No existe una reclamacion verificable.
            -- Evitar reenvios de resultado desconocido.

            IF v_ultimo_reclamo IS NULL THEN

                v_estado_final := 'error_final';


            -- Conservar las reclamaciones vigentes.

            ELSIF v_ultimo_reclamo >
                clock_timestamp() - interval '10 minutes'
            THEN

                CONTINUE;


            -- El limite de intentos fue alcanzado.

            ELSIF v_intentos >= 3 THEN

                v_estado_final := 'error_final';


            -- Permitir que el despacho normal reclame
            -- nuevamente esta notificacion.

            ELSE

                v_estado_final := 'error';

            END IF;


        ELSIF v_notificacion.estado_envio
            IN ('error', 'pendiente')

            AND v_intentos >= 3

        THEN

            v_estado_final := 'error_final';

        END IF;


        IF v_estado_final IS NULL THEN

            CONTINUE;

        END IF;


        -- Conservar todos los registros historicos
        -- de reclamaciones y la fecha original.

        UPDATE public.notificaciones

        SET estado_envio = v_estado_final

        WHERE id_notificacion =
              v_notificacion.id_notificacion

          AND estado_envio =
              v_notificacion.estado_envio;


        IF FOUND THEN

            v_recuperados := v_recuperados + 1;

        END IF;

    END LOOP;


    RETURN v_recuperados;

END;
$$;


ALTER FUNCTION privado.recuperar_reclamaciones_fcm() OWNER TO postgres;

--
-- Name: referencia_animal_no_eliminada(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.referencia_animal_no_eliminada(p_id_animal uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT
        p_id_animal IS NULL
        OR EXISTS (
            SELECT 1
            FROM public.animales a
            WHERE a.id_animal = p_id_animal
              AND a.eliminado IS FALSE
        );

$$;


ALTER FUNCTION privado.referencia_animal_no_eliminada(p_id_animal uuid) OWNER TO postgres;

--
-- Name: referencia_avistamiento_no_eliminada(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.referencia_avistamiento_no_eliminada(p_id_avistamiento uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT
        p_id_avistamiento IS NULL
        OR EXISTS (
            SELECT 1
            FROM public.avistamientos v
            WHERE v.id_avistamiento = p_id_avistamiento
              AND privado.referencia_animal_no_eliminada(
                  v.id_animal
              )
        );

$$;


ALTER FUNCTION privado.referencia_avistamiento_no_eliminada(p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: referencia_reevaluacion_no_eliminada(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.referencia_reevaluacion_no_eliminada(p_id_reevaluacion uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT
        p_id_reevaluacion IS NULL

        OR EXISTS (
            SELECT 1
            FROM public.reevaluaciones_comportamiento r

            WHERE r.id_reevaluacion = p_id_reevaluacion

              AND privado.referencia_animal_no_eliminada(
                  r.id_animal
              )

              AND privado.notificacion_referencia_vigente(
                  r.id_incidencia,
                  NULL::uuid
              )
        );

$$;


ALTER FUNCTION privado.referencia_reevaluacion_no_eliminada(p_id_reevaluacion uuid) OWNER TO postgres;

--
-- Name: ubicacion_dentro_campus(extensions.geometry); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.ubicacion_dentro_campus(p_ubicacion extensions.geometry) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
 SELECT dentro FROM privado.clasificar_geocercas_rf11(p_ubicacion);
$$;


ALTER FUNCTION privado.ubicacion_dentro_campus(p_ubicacion extensions.geometry) OWNER TO postgres;

--
-- Name: usuario_administracion_json(uuid); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.usuario_administracion_json(p_id_usuario uuid) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT jsonb_build_object(
    'id_usuario', p.id_usuario,
    'correo', u.email,
    'nombre_completo', p.nombre_completo,
    'id_rol', p.id_rol,
    'rol', r.nombre,
    'activo', p.activo,
    'roles_asignados', coalesce((
      SELECT jsonb_agg(
        jsonb_build_object(
          'id_rol', ur.id_rol,
          'rol', r2.nombre,
          'fecha_asignacion', ur.fecha_asignacion
        )
        ORDER BY ur.id_rol
      )
      FROM public.usuario_roles ur
      JOIN public.roles r2 ON r2.id_rol = ur.id_rol
      WHERE ur.id_usuario = p.id_usuario
        AND ur.activo IS TRUE
    ), '[]'::jsonb)
  )
  FROM public.perfiles_usuario p
  JOIN auth.users u ON u.id = p.id_usuario
  JOIN public.roles r ON r.id_rol = p.id_rol
  WHERE p.id_usuario = p_id_usuario;
$$;


ALTER FUNCTION privado.usuario_administracion_json(p_id_usuario uuid) OWNER TO postgres;

--
-- Name: validar_campus_avistamiento(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.validar_campus_avistamiento() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v record; v_habitual uuid; v_asignada timestamptz; v_geom extensions.geometry;
BEGIN
 SELECT * INTO v FROM privado.clasificar_geocercas_rf11(NEW.ubicacion);
 NEW.id_campus_detectado:=v.id_campus;
 NEW.id_zona_detectada:=v.id_sector;
 NEW.dentro_campus:=v.dentro;
 -- Guardar una referencia temporal, no comparar reportes anteriores con asignaciones futuras.
 IF TG_OP='INSERT' THEN
  SELECT id_zona_habitual,zona_habitual_asignada_en INTO v_habitual,v_asignada
   FROM public.animales WHERE id_animal=NEW.id_animal FOR SHARE;
  IF v_asignada IS NULL OR v_asignada>NEW.fecha_avistamiento THEN v_habitual:=NULL; END IF;
  NEW.id_zona_habitual_referencia:=v_habitual;
 ELSIF NEW.id_animal IS DISTINCT FROM OLD.id_animal THEN
  -- RF-13 puede corregir la identidad: no reutilizar la zona del animal anterior.
  -- Sin historial temporal del nuevo animal no se inventa una comparacion pasada.
  NEW.id_zona_habitual_referencia:=NULL;
 ELSE
  NEW.id_zona_habitual_referencia:=OLD.id_zona_habitual_referencia;
 END IF;
 NEW.fuera_zona_habitual:=NULL;
 SELECT z.geometria INTO v_geom FROM public.zonas z
 JOIN privado.geocercas_rf11 g USING(id_zona)
 WHERE z.id_zona=NEW.id_zona_habitual_referencia AND z.activa AND g.nivel='sector';
 IF v_geom IS NOT NULL AND v.dentro IS NOT NULL THEN
  NEW.fuera_zona_habitual:=NOT extensions.ST_Covers(v_geom,NEW.ubicacion);
 END IF;
 RETURN NEW;
END $$;


ALTER FUNCTION privado.validar_campus_avistamiento() OWNER TO postgres;

--
-- Name: validar_eliminacion_sin_operaciones_pendientes(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.validar_eliminacion_sin_operaciones_pendientes() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_incidencias_activas boolean;

    v_reevaluaciones_pendientes boolean;

    v_fcm_procesando boolean;

    v_telegram_procesando boolean;

    v_gemini_procesando boolean;

BEGIN

    -- Solo aplicar durante el cambio a eliminado.

    IF OLD.eliminado IS DISTINCT FROM FALSE
        OR NEW.eliminado IS DISTINCT FROM TRUE THEN

        RETURN NEW;

    END IF;


    -- La ficha debe estar archivada.

    IF OLD.activo IS DISTINCT FROM FALSE THEN

        RAISE EXCEPTION
            'Debes archivar la ficha antes de eliminarla.'
            USING ERRCODE = '22023';

    END IF;


    -- Compartir el bloqueo utilizado por la reserva
    -- de analisis fotograficos de Gemini.
    --
    -- Evita que una reserva concurrente quede fuera
    -- de las comprobaciones de eliminacion.

    PERFORM pg_catalog.pg_advisory_xact_lock(
        71313001
    );


    -- Identificar referencias directas e indirectas
    -- relacionadas con la ficha.

    WITH avistamientos_ficha AS (

        SELECT v.id_avistamiento

        FROM public.avistamientos v

        WHERE v.id_animal = OLD.id_animal

    ),

    incidencias_ficha AS (

        SELECT
            i.id_incidencia,
            i.estado

        FROM public.incidencias i

        WHERE i.id_animal = OLD.id_animal

           OR i.id_avistamiento IN (

               SELECT id_avistamiento

               FROM avistamientos_ficha

           )

    )

    SELECT

        -- Incidencias que necesitan atencion.

        EXISTS (

            SELECT 1

            FROM incidencias_ficha i

            WHERE i.estado IN (
                'reportada',
                'en_atencion'
            )

        ),

        -- Reevaluaciones que no han terminado.

        EXISTS (

            SELECT 1

            FROM public.reevaluaciones_comportamiento r

            WHERE (

                r.id_animal = OLD.id_animal

                OR r.id_incidencia IN (

                    SELECT id_incidencia

                    FROM incidencias_ficha

                )

            )

            AND r.estado IN (
                'pendiente',
                'en_revision'
            )

        ),

        -- Notificaciones Firebase en procesamiento.

        EXISTS (

            SELECT 1

            FROM public.notificaciones n

            WHERE n.estado_envio = 'procesando'

              AND (

                  n.id_incidencia IN (

                      SELECT id_incidencia

                      FROM incidencias_ficha

                  )

                  OR n.id_avistamiento IN (

                      SELECT id_avistamiento

                      FROM avistamientos_ficha

                  )

              )

        ),

        -- Avisos Telegram reclamados pero sin finalizar.

        EXISTS (

            SELECT 1

            FROM public.sincronizaciones_incidencias s

            WHERE s.servicio = 'telegram'

              AND s.estado = 'reclamado'

              AND s.id_incidencia IN (

                  SELECT id_incidencia

                  FROM incidencias_ficha

              )

        ),

        -- Bloqueo conservador de analisis Gemini.
        --
        -- Los analisis pueden incluir fotografias de
        -- varios animales candidatos. Actualmente no
        -- se almacena la lista completa de candidatos
        -- entregada al proveedor externo.

        EXISTS (

            SELECT 1

            FROM public.registros_interoperabilidad r

            WHERE r.servicio = 'Gemini'

              AND r.operacion =
                  'identificar_fotografia'

              AND r.resultado = 'en_curso'

        )

    INTO

        v_incidencias_activas,

        v_reevaluaciones_pendientes,

        v_fcm_procesando,

        v_telegram_procesando,

        v_gemini_procesando;


    -- =================================================
    -- Rechazar operaciones pendientes.
    -- =================================================

    IF v_incidencias_activas THEN

        RAISE EXCEPTION
            'No se puede eliminar la ficha porque tiene incidencias activas.'
            USING ERRCODE = '22023';

    END IF;


    IF v_reevaluaciones_pendientes THEN

        RAISE EXCEPTION
            'No se puede eliminar la ficha porque tiene reevaluaciones pendientes.'
            USING ERRCODE = '22023';

    END IF;


    IF v_fcm_procesando THEN

        RAISE EXCEPTION
            'Existen notificaciones Firebase en procesamiento.'
            USING ERRCODE = '55000';

    END IF;


    IF v_telegram_procesando THEN

        RAISE EXCEPTION
            'Existen avisos de Telegram en procesamiento.'
            USING ERRCODE = '55000';

    END IF;


    IF v_gemini_procesando THEN

        RAISE EXCEPTION
            'Existe un analisis fotografico en curso. Intenta eliminar la ficha cuando finalice.'
            USING ERRCODE = '55000';

    END IF;


    RETURN NEW;

END;

$$;


ALTER FUNCTION privado.validar_eliminacion_sin_operaciones_pendientes() OWNER TO postgres;

--
-- Name: validar_rol_seleccionado_perfil(); Type: FUNCTION; Schema: privado; Owner: postgres
--

CREATE FUNCTION privado.validar_rol_seleccionado_perfil() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_tiene_rol boolean;
BEGIN
  IF NEW.id_rol IS NULL OR NEW.id_rol NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'El rol seleccionado no es valido.' USING ERRCODE = '22023';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.id_rol <> 1::smallint THEN
      RAISE EXCEPTION 'Todo perfil nuevo debe iniciar con rol usuario general.' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.id_rol IS DISTINCT FROM OLD.id_rol THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.usuario_roles ur
      WHERE ur.id_usuario = NEW.id_usuario
        AND ur.id_rol = NEW.id_rol
        AND ur.activo IS TRUE
    ) INTO v_tiene_rol;

    IF NOT v_tiene_rol THEN
      RAISE EXCEPTION 'No es posible seleccionar un rol no asignado a esta cuenta.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;


ALTER FUNCTION privado.validar_rol_seleccionado_perfil() OWNER TO postgres;

--
-- Name: actualizar_estado_incidencia(uuid, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.actualizar_estado_incidencia(p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM privado.aplicar_transicion_incidencia(
    auth.uid(), p_id_incidencia, p_estado_esperado, p_nuevo_estado, false
  );
  RETURN privado.incidencia_json(p_id_incidencia);
END;
$$;


ALTER FUNCTION public.actualizar_estado_incidencia(p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text) OWNER TO postgres;

--
-- Name: actualizar_incidencia_desde_telegram(uuid, bigint, bigint, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text) RETURNS text
    LANGUAGE sql
    SET search_path TO ''
    AS $$
  SELECT privado.actualizar_incidencia_desde_telegram(
    p_id_incidencia, p_id_mensaje, p_telegram_user_id, p_estado_esperado, p_nuevo_estado
  );
$$;


ALTER FUNCTION public.actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text) OWNER TO postgres;

--
-- Name: actualizar_mi_avatar(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.actualizar_mi_avatar(p_avatar_id integer) RETURNS smallint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
    v_usuario uuid := auth.uid();
    v_avatar smallint;
BEGIN
    IF v_usuario IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado';
    END IF;

    IF p_avatar_id IS NULL
       OR p_avatar_id NOT BETWEEN 0 AND 9 THEN
        RAISE EXCEPTION 'Identificador de avatar no válido';
    END IF;

    UPDATE public.perfiles_usuario AS p
    SET avatar_id = p_avatar_id::smallint
    WHERE p.id_usuario = v_usuario
    RETURNING p.avatar_id INTO v_avatar;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Perfil de usuario no encontrado';
    END IF;

    RETURN v_avatar;
END;
$$;


ALTER FUNCTION public.actualizar_mi_avatar(p_avatar_id integer) OWNER TO postgres;

--
-- Name: agregar_rol_usuario(uuid, smallint); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.agregar_rol_usuario(p_id_usuario uuid, p_id_rol smallint) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE
  v_actor uuid := auth.uid();
  v_rol_actor smallint;
  v_rol_actual smallint;
  v_activo boolean;
  v_correo text;
  v_es_admin_destino boolean;
  v_ya_tenia boolean;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  PERFORM p.id_usuario
  FROM public.perfiles_usuario p
  WHERE p.id_usuario IN (v_actor, p_id_usuario)
  ORDER BY p.id_usuario
  FOR UPDATE;

  SELECT p.id_rol INTO v_rol_actor
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = v_actor AND p.activo IS TRUE;

  IF v_rol_actor IS DISTINCT FROM 3::smallint THEN
    RAISE EXCEPTION 'Solo un administrador activo puede gestionar roles.' USING ERRCODE = '42501';
  END IF;

  IF p_id_usuario IS NULL OR p_id_usuario = v_actor OR p_id_rol IS NULL OR p_id_rol NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'No se puede modificar el propio rol o el rol solicitado no es valido.' USING ERRCODE = '22023';
  END IF;

  IF p_id_rol = 3::smallint THEN
    RAISE EXCEPTION 'La asignacion del rol administrador requiere el procedimiento de gobernanza administrativa.'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.id_rol, p.activo
    INTO v_rol_actual, v_activo
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = p_id_usuario;

  SELECT u.email INTO v_correo
  FROM auth.users u
  WHERE u.id = p_id_usuario
  FOR SHARE;

  IF v_rol_actual IS NULL OR v_activo IS DISTINCT FROM true OR
     v_correo IS NULL OR lower(v_correo) !~ '^[^@\s]+@espoch\.edu\.ec$' THEN
    RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE = '22023';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.usuario_roles ur
    WHERE ur.id_usuario = p_id_usuario AND ur.id_rol = 3::smallint AND ur.activo IS TRUE
  ) INTO v_es_admin_destino;

  IF v_es_admin_destino THEN
    RAISE EXCEPTION 'No se pueden modificar directamente los roles de otro administrador.'
      USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo)
  VALUES (p_id_usuario, 1::smallint, v_actor, true)
  ON CONFLICT (id_usuario, id_rol) DO UPDATE SET activo = true;

  IF p_id_rol = 2::smallint THEN
    SELECT EXISTS (
      SELECT 1 FROM public.usuario_roles ur
      WHERE ur.id_usuario = p_id_usuario AND ur.id_rol = 2::smallint AND ur.activo IS TRUE
    ) INTO v_ya_tenia;

    INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo, fecha_asignacion)
    VALUES (p_id_usuario, 2::smallint, v_actor, true, now())
    ON CONFLICT (id_usuario, id_rol) DO UPDATE
      SET activo = true,
          asignado_por = v_actor,
          fecha_asignacion = now();

    IF NOT v_ya_tenia THEN
      INSERT INTO public.bitacora_cambio_roles (
        id_administrador, id_usuario_afectado, rol_anterior, rol_nuevo, fecha_cambio, accion
      ) VALUES (
        v_actor, p_id_usuario, 1::smallint, 2::smallint, now(), 'asignacion'
      );
    END IF;
  END IF;

  RETURN privado.usuario_administracion_json(p_id_usuario);
END;
$_$;


ALTER FUNCTION public.agregar_rol_usuario(p_id_usuario uuid, p_id_rol smallint) OWNER TO postgres;

--
-- Name: archivar_ficha_animal(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.archivar_ficha_animal(p_id_animal uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE
    v_usuario uuid := auth.uid();
    v_activo boolean;

BEGIN

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[3]::smallint[]
    );

    IF p_id_animal IS NULL THEN

        RAISE EXCEPTION
            'Selecciona una ficha valida.'
            USING ERRCODE = '22023';

    END IF;

    -- No permitir operaciones sobre fichas eliminadas.

    SELECT a.activo
    INTO v_activo
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
      AND a.eliminado IS FALSE
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha no esta disponible o fue eliminada.'
            USING ERRCODE = '22023';

    END IF;

    IF v_activo IS TRUE THEN

        UPDATE public.animales
        SET activo = false
        WHERE id_animal = p_id_animal;

        INSERT INTO public.bitacora_archivo_animales (
            id_animal,
            archivado_por,
            fecha_archivo
        )
        VALUES (
            p_id_animal,
            v_usuario,
            now()
        );

    END IF;

    RETURN privado.ficha_animal_json(p_id_animal);

END;

$$;


ALTER FUNCTION public.archivar_ficha_animal(p_id_animal uuid) OWNER TO postgres;

--
-- Name: asignar_rol_usuario(uuid, smallint, smallint); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) RETURNS jsonb
    LANGUAGE sql
    SET search_path TO ''
    AS $$
  SELECT privado.asignar_rol_usuario(p_id_usuario,p_id_rol,p_rol_esperado);
$$;


ALTER FUNCTION public.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) OWNER TO postgres;

--
-- Name: asignar_zona_habitual(uuid, uuid, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.asignar_zona_habitual(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) RETURNS jsonb
    LANGUAGE sql
    SET search_path TO ''
    AS $$
 SELECT privado.asignar_zona_habitual_rf11(p_id_animal,p_id_zona,p_zona_esperada);
$$;


ALTER FUNCTION public.asignar_zona_habitual(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) OWNER TO postgres;

--
-- Name: aviso_telegram_disponible(uuid, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.aviso_telegram_disponible(p_id_sincronizacion uuid, p_id_incidencia uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT EXISTS (

        SELECT 1

        FROM public.sincronizaciones_incidencias s

        JOIN public.incidencias i
            ON i.id_incidencia = s.id_incidencia

        WHERE s.id_sincronizacion =
              p_id_sincronizacion

          AND s.id_incidencia = p_id_incidencia

          AND s.servicio = 'telegram'

          AND s.estado = 'reclamado'

          AND s.datos_enviados ->> 'operacion'
              = 'aviso_prueba_i04'

          AND i.estado = 'reportada'

          AND privado.notificacion_referencia_vigente(
              i.id_incidencia,
              i.id_avistamiento
          )

    );

$$;


ALTER FUNCTION public.aviso_telegram_disponible(p_id_sincronizacion uuid, p_id_incidencia uuid) OWNER TO postgres;

--
-- Name: confirmar_identificacion_fotografica(uuid, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.confirmar_identificacion_fotografica(p_id_avistamiento uuid, p_id_coincidencia uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_usuario uuid:=auth.uid(); v_c public.coincidencias_fotograficas%ROWTYPE; v_fecha timestamptz;
BEGIN
  PERFORM privado.exigir_rol_animal(v_usuario,ARRAY[1,2,3]::smallint[]);
  PERFORM 1 FROM public.avistamientos WHERE id_avistamiento=p_id_avistamiento AND id_usuario=v_usuario FOR UPDATE;
  IF NOT FOUND THEN RAISE insufficient_privilege; END IF;

  PERFORM privado.proteger_avistamiento_escritura(
      p_id_avistamiento
  );
  SELECT fecha_registro INTO v_fecha FROM public.registros_interoperabilidad WHERE servicio='Gemini'
    AND operacion='identificar_fotografia' AND id_entidad=p_id_avistamiento AND resultado='exito'
    ORDER BY fecha_registro DESC,id_registro LIMIT 1;
  IF EXISTS (SELECT 1 FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia'
    AND id_entidad=p_id_avistamiento AND (v_fecha IS NULL OR fecha_registro>v_fecha)) THEN RAISE EXCEPTION 'Consulta el ultimo analisis.'; END IF;
  SELECT * INTO v_c FROM public.coincidencias_fotograficas WHERE id_coincidencia=p_id_coincidencia
    AND id_avistamiento=p_id_avistamiento AND fecha_analisis=v_fecha FOR UPDATE;
  IF NOT FOUND OR coalesce(v_c.estado,'') NOT IN ('sugerida','confirmada') THEN RAISE EXCEPTION 'Candidato no disponible.' USING ERRCODE='22023'; END IF;
  PERFORM privado.proteger_animal_escritura(
      v_c.id_animal_candidato,
      false
  );

  IF v_c.estado='confirmada' THEN RETURN privado.avistamiento_json(p_id_avistamiento); END IF;
  IF NOT EXISTS (SELECT 1 FROM public.animales WHERE id_animal=v_c.id_animal_candidato AND activo) THEN RAISE EXCEPTION 'Animal no disponible.'; END IF;
  UPDATE public.coincidencias_fotograficas SET estado=CASE WHEN id_coincidencia=p_id_coincidencia THEN 'confirmada' ELSE 'descartada' END,
    confirmado_por=CASE WHEN id_coincidencia=p_id_coincidencia THEN v_usuario ELSE NULL END
    WHERE id_avistamiento=p_id_avistamiento
      AND fecha_analisis=v_fecha
      AND privado.referencia_animal_no_eliminada(
          id_animal_candidato
      );
  -- Ubicacion, fecha, observaciones, dentro_campus y zona detectada se conservan.
  UPDATE public.avistamientos SET fuera_zona_habitual=CASE WHEN id_animal IS DISTINCT FROM v_c.id_animal_candidato THEN NULL ELSE fuera_zona_habitual END,
    id_animal=v_c.id_animal_candidato WHERE id_avistamiento=p_id_avistamiento;
  UPDATE public.fotografias SET id_animal=v_c.id_animal_candidato WHERE id_avistamiento=p_id_avistamiento;
  INSERT INTO public.registros_interoperabilidad(servicio,operacion,entidad_afectada,id_entidad,resultado,usuario_relacionado)
    VALUES('Gemini','confirmar_identificacion','avistamientos',p_id_avistamiento,'exito',v_usuario);
  RETURN privado.avistamiento_json(p_id_avistamiento);
END $$;


ALTER FUNCTION public.confirmar_identificacion_fotografica(p_id_avistamiento uuid, p_id_coincidencia uuid) OWNER TO postgres;

--
-- Name: consultar_gobernanza(uuid, integer, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.consultar_gobernanza(p_id uuid DEFAULT NULL::uuid, p_limite integer DEFAULT 20, p_desplazamiento integer DEFAULT 0) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_actor uuid:=privado.gobernanza_usuario_sesion(); v_admin boolean; v_total integer; v_abierta uuid; v_filas jsonb; v_ahora timestamptz:=clock_timestamp();
BEGIN
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 50 OR p_desplazamiento IS NULL OR p_desplazamiento<0 THEN
   RAISE EXCEPTION 'Paginación inválida.' USING ERRCODE='22023';
 END IF;
 SELECT EXISTS(SELECT 1 FROM public.perfiles_usuario p JOIN public.usuario_roles ur ON ur.id_usuario=p.id_usuario
   WHERE p.id_usuario=v_actor AND p.activo IS TRUE AND p.id_rol=3 AND ur.id_rol=3 AND ur.activo IS TRUE) INTO v_admin;
 IF v_admin THEN
   SELECT count(*)::integer INTO v_total FROM public.usuario_roles ur JOIN public.perfiles_usuario p USING(id_usuario)
    WHERE ur.id_rol=3 AND ur.activo IS TRUE AND p.activo IS TRUE;
   SELECT id_solicitud INTO v_abierta FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada');
 END IF;
 SELECT coalesce(jsonb_agg(q.dato ORDER BY q.abierta DESC,q.fecha_creacion DESC,q.id_solicitud),'[]'::jsonb) INTO v_filas
 FROM (
   SELECT s.id_solicitud,s.fecha_creacion,(s.estado IN ('pendiente','aprobada')) AS abierta,
   jsonb_build_object(
     'id_solicitud',s.id_solicitud,'tipo',s.tipo,'mecanismo',s.mecanismo,'estado',s.estado,
     'id_solicitante',s.id_solicitante,'solicitante',ps.nombre_completo,
     'id_afectado',s.id_afectado,'afectado',pa.nombre_completo,'motivo',s.motivo,
     'fecha_creacion',s.fecha_creacion,'fecha_inicio_plazo',s.fecha_inicio_plazo,'fecha_limite',s.fecha_limite,
     'fecha_resolucion',s.fecha_resolucion,'fecha_ejecucion',s.fecha_ejecucion,'motivo_resolucion',s.motivo_resolucion,
     'roles_anteriores',s.roles_anteriores,'roles_posteriores',s.roles_posteriores,
     'total_electores',s.total_electores,'votos_requeridos',s.votos_requeridos,
     'votos_a_favor',(SELECT count(*) FROM public.votos_administrativos v WHERE v.id_solicitud=s.id_solicitud AND v.voto='a_favor'),
     'votos_en_contra',(SELECT count(*) FROM public.votos_administrativos v WHERE v.id_solicitud=s.id_solicitud AND v.voto='en_contra'),
     'mi_voto',(SELECT voto FROM public.votos_administrativos v WHERE v.id_solicitud=s.id_solicitud AND v.id_usuario=v_actor),
     'puede_oponerse',v_admin AND s.id_afectado=v_actor AND s.estado='pendiente' AND s.mecanismo='oposicion_12h' AND (s.fecha_limite IS NULL OR v_ahora<s.fecha_limite),
     'puede_votar',v_admin AND s.estado='pendiente' AND s.mecanismo='votacion' AND coalesce(v_ahora>=s.fecha_inicio_plazo AND v_ahora<s.fecha_limite,false)
       AND EXISTS(SELECT 1 FROM public.electores_administrativos e WHERE e.id_solicitud=s.id_solicitud AND e.id_usuario=v_actor)
       AND NOT EXISTS(SELECT 1 FROM public.votos_administrativos v WHERE v.id_solicitud=s.id_solicitud AND v.id_usuario=v_actor)
       AND privado.gobernanza_aviso_plazo_confirmado(s.id_solicitud)
   ) AS dato
   FROM public.solicitudes_administrativas s
   JOIN public.perfiles_usuario ps ON ps.id_usuario=s.id_solicitante
   JOIN public.perfiles_usuario pa ON pa.id_usuario=s.id_afectado
   WHERE (p_id IS NULL OR s.id_solicitud=p_id)
   AND (v_admin OR s.id_afectado=v_actor OR s.id_solicitante=v_actor OR EXISTS(
     SELECT 1 FROM public.electores_administrativos e WHERE e.id_solicitud=s.id_solicitud AND e.id_usuario=v_actor))
   ORDER BY abierta DESC,s.fecha_creacion DESC,s.id_solicitud LIMIT p_limite OFFSET p_desplazamiento
 ) q;
 RETURN jsonb_build_object('es_administrador',v_admin,'total_administradores',v_total,'solicitud_abierta',v_abierta,'hora_servidor',v_ahora,'solicitudes',v_filas);
END $$;


ALTER FUNCTION public.consultar_gobernanza(p_id uuid, p_limite integer, p_desplazamiento integer) OWNER TO postgres;

--
-- Name: consultar_identificacion_fotografica(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.consultar_identificacion_fotografica(p_id_avistamiento uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_usuario uuid := auth.uid();

    v_log public.registros_interoperabilidad%ROWTYPE;

    v_estado text;
    v_lista jsonb;

BEGIN

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    -- Verificar propiedad y disponibilidad del reporte.

    IF NOT EXISTS (

        SELECT 1

        FROM public.avistamientos v

        WHERE v.id_avistamiento = p_id_avistamiento

          AND v.id_usuario = v_usuario

          AND privado.referencia_animal_no_eliminada(
              v.id_animal
          )

    ) THEN

        RAISE insufficient_privilege;

    END IF;

    SELECT *
    INTO v_log

    FROM public.registros_interoperabilidad

    WHERE servicio = 'Gemini'

      AND operacion = 'identificar_fotografia'

      AND id_entidad = p_id_avistamiento

    ORDER BY
        fecha_registro DESC,
        id_registro

    LIMIT 1;

    IF NOT FOUND THEN

        RETURN jsonb_build_object(
            'estado', 'sin_analisis',
            'candidatos', '[]'::jsonb
        );

    END IF;

    SELECT coalesce(

        jsonb_agg(

            jsonb_build_object(

                'id_coincidencia', c.id_coincidencia,

                'id_animal', c.id_animal_candidato,

                'nombre',
                    coalesce(a.nombre, a.identificador),

                'explicacion', c.explicacion,

                'estado', c.estado,

                'url_fotografia', (

                    SELECT f.url_fotografia

                    FROM public.fotografias f

                    WHERE f.id_animal = a.id_animal

                      AND f.id_avistamiento IS NULL

                    ORDER BY
                        f.fecha_subida DESC,
                        f.id_fotografia

                    LIMIT 1

                )

            )

            ORDER BY c.id_coincidencia

        ),

        '[]'::jsonb

    )
    INTO v_lista

    FROM public.coincidencias_fotograficas c

    JOIN public.animales a
        ON a.id_animal = c.id_animal_candidato

    WHERE c.id_avistamiento = p_id_avistamiento

      AND c.fecha_analisis = v_log.fecha_registro

      AND a.eliminado IS FALSE;

    v_estado := CASE

        WHEN v_log.resultado = 'en_curso' THEN

            CASE
                WHEN v_log.fecha_registro >
                    now() - interval '2 minutes'
                    THEN 'en_curso'
                ELSE 'error'
            END

        WHEN v_log.resultado = 'error'
            THEN 'error'

        WHEN EXISTS (
            SELECT 1
            FROM jsonb_array_elements(v_lista) x
            WHERE x->>'estado' = 'confirmada'
        )
            THEN 'confirmada'

        WHEN jsonb_array_length(v_lista) = 0
            THEN 'sin_coincidencias'

        WHEN NOT EXISTS (
            SELECT 1
            FROM jsonb_array_elements(v_lista) x
            WHERE x->>'estado' = 'sugerida'
        )
            THEN 'descartada'

        ELSE 'pendiente'

    END;

    RETURN jsonb_build_object(
        'estado', v_estado,
        'candidatos', v_lista
    );

END;

$$;


ALTER FUNCTION public.consultar_identificacion_fotografica(p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: crear_solicitud_gobernanza(uuid, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.crear_solicitud_gobernanza(p_afectado uuid, p_tipo text, p_motivo text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_actor uuid;
BEGIN
 PERFORM privado.bloquear_administradores_activos(NULL);
 v_actor:=privado.gobernanza_usuario_sesion();
 -- Impide cambiar el rol seleccionado del actor durante la autorización.
 PERFORM 1 FROM public.perfiles_usuario WHERE id_usuario=v_actor FOR SHARE;
 RETURN privado.gobernanza_crear_colectiva(v_actor,p_afectado,p_tipo,p_motivo);
END $$;


ALTER FUNCTION public.crear_solicitud_gobernanza(p_afectado uuid, p_tipo text, p_motivo text) OWNER TO postgres;

--
-- Name: desarchivar_ficha_animal(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.desarchivar_ficha_animal(p_id_animal uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE
    v_usuario uuid := auth.uid();
    v_activo boolean;
    v_archivo public.bitacora_archivo_animales%ROWTYPE;

BEGIN

    -- Solo administradores activos.

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[3]::smallint[]
    );

    IF p_id_animal IS NULL THEN

        RAISE EXCEPTION
            'Selecciona una ficha valida.'
            USING ERRCODE = '22023';

    END IF;

    -- Bloquear la ficha y excluir animales eliminados.

    SELECT a.activo
    INTO v_activo
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
      AND a.eliminado IS FALSE
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha no esta disponible o fue eliminada.'
            USING ERRCODE = '22023';

    END IF;

    -- Obtener el ultimo archivado.

    SELECT b.*
    INTO v_archivo
    FROM public.bitacora_archivo_animales b
    WHERE b.id_animal = p_id_animal
    ORDER BY b.id_registro DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha no tiene un registro de archivado.'
            USING ERRCODE = '22023';

    END IF;

    -- Restauracion repetida: conservar la auditoria.

    IF v_activo IS TRUE
        AND v_archivo.fecha_desarchivo IS NOT NULL THEN

        RETURN privado.ficha_animal_json(p_id_animal);

    END IF;

    IF v_activo IS DISTINCT FROM FALSE
        OR v_archivo.fecha_desarchivo IS NOT NULL THEN

        RAISE EXCEPTION
            'La ficha no tiene un archivado pendiente de restaurar.'
            USING ERRCODE = '22023';

    END IF;

    -- Restaurar la ficha.

    UPDATE public.animales
    SET activo = true
    WHERE id_animal = p_id_animal;

    -- Conservar el historial de restauracion.

    UPDATE public.bitacora_archivo_animales
    SET
        desarchivado_por = v_usuario,
        fecha_desarchivo = clock_timestamp()
    WHERE id_registro = v_archivo.id_registro;

    RETURN privado.ficha_animal_json(p_id_animal);

END;

$$;


ALTER FUNCTION public.desarchivar_ficha_animal(p_id_animal uuid) OWNER TO postgres;

--
-- Name: descartar_identificacion_fotografica(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.descartar_identificacion_fotografica(p_id_avistamiento uuid) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_usuario uuid:=auth.uid(); v_fecha timestamptz;
BEGIN
  PERFORM privado.exigir_rol_animal(v_usuario,ARRAY[1,2,3]::smallint[]);
  PERFORM 1 FROM public.avistamientos WHERE id_avistamiento=p_id_avistamiento AND id_usuario=v_usuario FOR UPDATE;
  IF NOT FOUND THEN RAISE insufficient_privilege; END IF;

  PERFORM privado.proteger_avistamiento_escritura(
      p_id_avistamiento
  );
  SELECT fecha_registro INTO v_fecha FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia'
    AND id_entidad=p_id_avistamiento ORDER BY fecha_registro DESC,id_registro LIMIT 1;
  UPDATE public.coincidencias_fotograficas SET estado='descartada',confirmado_por=NULL
    WHERE id_avistamiento=p_id_avistamiento
      AND fecha_analisis=v_fecha
      AND estado='sugerida'
      AND privado.referencia_animal_no_eliminada(
          id_animal_candidato
      );
  RETURN true;
END $$;


ALTER FUNCTION public.descartar_identificacion_fotografica(p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: desvincular_dispositivo_fcm(text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.desvincular_dispositivo_fcm(p_token_fcm text DEFAULT NULL::text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_usuario uuid := auth.uid();
  v_token text := nullif(btrim(coalesce(p_token_fcm, '')), '');
  v_eliminados integer := 0;
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Debes iniciar sesion para desvincular el dispositivo.'
      USING ERRCODE = '42501';
  END IF;

  IF v_token IS NOT NULL THEN
    DELETE FROM public.dispositivos_fcm
    WHERE id_usuario = v_usuario
      AND token_fcm = v_token;
  ELSE
    DELETE FROM public.dispositivos_fcm
    WHERE id_usuario = v_usuario;
  END IF;

  GET DIAGNOSTICS v_eliminados = ROW_COUNT;
  RETURN v_eliminados > 0;
END $$;


ALTER FUNCTION public.desvincular_dispositivo_fcm(p_token_fcm text) OWNER TO postgres;

--
-- Name: ejecutar_gobernanza_identidad_servidor(uuid, uuid, uuid, text, text, uuid, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.ejecutar_gobernanza_identidad_servidor(p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text, p_sesion_actual uuid, p_sesion_verificada uuid) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE
  v_operacion uuid;
  v_usada uuid;
BEGIN
  IF p_id IS NULL OR p_actor IS NULL OR p_afectado IS NULL
     OR p_sesion_actual IS NULL OR p_sesion_verificada IS NULL
     OR p_sesion_actual = p_sesion_verificada THEN
    RAISE EXCEPTION 'Se requiere una verificacion de identidad nueva.' USING ERRCODE='42501';
  END IF;
  -- Mismo bloqueo de todas las decisiones para serializar consumo y ejecucion.
  PERFORM privado.bloquear_administradores_activos(NULL);
  -- Las dos sesiones deben existir y pertenecer al mismo usuario. La nueva
  -- sesion no se acepta si ha transcurrido mas de 120 s desde su creacion.
  IF NOT EXISTS (SELECT 1 FROM auth.sessions s
      WHERE s.id=p_sesion_actual AND s.user_id=p_actor
        AND (s.not_after IS NULL OR s.not_after > clock_timestamp()))
     OR NOT EXISTS (SELECT 1 FROM auth.sessions s
      WHERE s.id=p_sesion_verificada AND s.user_id=p_actor
        AND s.created_at BETWEEN clock_timestamp()-interval '120 seconds' AND clock_timestamp()
        AND (s.not_after IS NULL OR s.not_after > clock_timestamp()))
     OR NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id=p_actor
        AND u.email_confirmed_at IS NOT NULL AND lower(u.email) ~ '^[^@\s]+@espoch\.edu\.ec$') THEN
    RAISE EXCEPTION 'La sesion de verificacion no es valida o ha caducado.' USING ERRCODE='42501';
  END IF;
  SELECT e.id_solicitud INTO v_usada FROM public.eventos_gobernanza e
  WHERE e.tipo_evento='sesion_verificacion_consumida'
    AND e.detalles->>'id_sesion'=p_sesion_verificada::text LIMIT 1;
  IF v_usada IS NOT NULL AND v_usada IS DISTINCT FROM p_id THEN
    RAISE EXCEPTION 'La verificacion ya fue utilizada.' USING ERRCODE='42501';
  END IF;
  v_operacion:=privado.gobernanza_ejecutar_individual_verificada(p_id,p_actor,p_afectado,p_tipo,p_motivo);
  IF v_usada IS NULL THEN
    PERFORM privado.gobernanza_evento(v_operacion,p_actor,'sesion_verificacion_consumida',
      jsonb_build_object('id_sesion',p_sesion_verificada));
  END IF;
  RETURN v_operacion;
END $_$;


ALTER FUNCTION public.ejecutar_gobernanza_identidad_servidor(p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text, p_sesion_actual uuid, p_sesion_verificada uuid) OWNER TO postgres;

--
-- Name: eliminar_ficha_animal(uuid, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.eliminar_ficha_animal(p_id_animal uuid, p_motivo text, p_confirmacion text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_usuario uuid := auth.uid();

    v_animal public.animales%ROWTYPE;

    v_archivo public.bitacora_archivo_animales%ROWTYPE;

    v_motivo text := btrim(p_motivo);

    v_fecha timestamptz;

BEGIN

    -- =================================================
    -- Validar cuenta activa y rol administrador.
    -- =================================================

    PERFORM privado.exigir_rol_animal(
        v_usuario,
        ARRAY[3]::smallint[]
    );

    -- =================================================
    -- Validar los datos recibidos.
    -- =================================================

    IF p_id_animal IS NULL THEN

        RAISE EXCEPTION
            'Selecciona una ficha valida.'
            USING ERRCODE = '22023';

    END IF;

    IF p_confirmacion IS DISTINCT FROM 'ELIMINAR' THEN

        RAISE EXCEPTION
            'Escribe ELIMINAR para confirmar la operacion.'
            USING ERRCODE = '22023';

    END IF;

    IF v_motivo IS NULL
        OR v_motivo !~ '[^[:space:]]' THEN

        RAISE EXCEPTION
            'Debes ingresar el motivo de eliminacion.'
            USING ERRCODE = '22023';

    END IF;

    IF char_length(v_motivo) > 500 THEN

        RAISE EXCEPTION
            'El motivo no puede superar los 500 caracteres.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Bloquear la ficha durante la operacion.
    -- =================================================

    SELECT a.*
    INTO v_animal
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'Animal no encontrado.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Impedir eliminar una ficha ya eliminada.
    -- =================================================

    IF v_animal.eliminado IS TRUE THEN

        RAISE EXCEPTION
            'La ficha ya fue eliminada.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Impedir eliminar una ficha activa.
    -- =================================================

    IF v_animal.activo IS DISTINCT FROM FALSE THEN

        RAISE EXCEPTION
            'Debes archivar la ficha antes de eliminarla.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Verificar que existe un archivado valido.
    -- =================================================

    SELECT b.*
    INTO v_archivo
    FROM public.bitacora_archivo_animales b
    WHERE b.id_animal = p_id_animal
    ORDER BY b.id_registro DESC
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND THEN

        RAISE EXCEPTION
            'La ficha no tiene un registro de archivado.'
            USING ERRCODE = '22023';

    END IF;

    -- El ultimo archivado no debe estar restaurado.

    IF v_archivo.fecha_desarchivo IS NOT NULL
        OR v_archivo.desarchivado_por IS NOT NULL THEN

        RAISE EXCEPTION
            'La ficha no tiene un archivado valido pendiente.'
            USING ERRCODE = '22023';

    END IF;

    -- =================================================
    -- Registrar la eliminacion logica definitiva.
    -- =================================================

    v_fecha := clock_timestamp();

    UPDATE public.animales
    SET
        activo = false,
        eliminado = true,
        eliminado_por = v_usuario,
        fecha_eliminacion = v_fecha,
        motivo_eliminacion = v_motivo
    WHERE id_animal = p_id_animal;

    -- No se eliminan registros relacionados.
    -- No se ejecuta DELETE sobre ninguna tabla.

    -- =================================================
    -- Devolver la confirmacion de la operacion.
    -- =================================================

    RETURN jsonb_build_object(
        'id_animal', p_id_animal,
        'eliminado', true,
        'activo', false,
        'fecha_eliminacion', v_fecha,
        'mensaje', 'Ficha eliminada correctamente.'
    );

END;

$$;


ALTER FUNCTION public.eliminar_ficha_animal(p_id_animal uuid, p_motivo text, p_confirmacion text) OWNER TO postgres;

--
-- Name: finalizar_aviso_telegram_piloto(uuid, bigint, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text) RETURNS boolean
    LANGUAGE sql
    SET search_path TO ''
    AS $$
  SELECT privado.finalizar_aviso_telegram_piloto(p_id_sincronizacion, p_id_mensaje, p_error);
$$;


ALTER FUNCTION public.finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text) OWNER TO postgres;

--
-- Name: finalizar_correo_gobernanza(uuid, integer, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.finalizar_correo_gobernanza(p_id uuid, p_intento integer, p_resultado text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF p_id IS NULL OR p_intento IS NULL OR p_intento NOT BETWEEN 1 AND 3 OR p_resultado IS NULL
    OR p_resultado NOT IN ('aceptado','reintentar','incierto','rechazado','sin_destinatario') THEN
    RAISE EXCEPTION 'Resultado invalido.' USING ERRCODE='22023'; END IF;
  UPDATE public.envios_gobernanza en SET
    estado=CASE p_resultado WHEN 'aceptado' THEN 'enviado' WHEN 'sin_destinatario' THEN 'omitido' ELSE 'error' END,
    fecha_envio=CASE WHEN p_resultado='aceptado' THEN clock_timestamp() ELSE NULL END,
    referencia_externa=CASE WHEN p_resultado='aceptado' THEN 'SMTP 250; mensaje='||p_id::text ELSE NULL END,
    proximo_intento=CASE WHEN p_resultado='reintentar' AND en.intentos<3 THEN clock_timestamp()+interval '5 minutes' * en.intentos ELSE NULL END,
    ultimo_error=CASE p_resultado WHEN 'aceptado' THEN NULL WHEN 'sin_destinatario' THEN 'Cuenta inactiva o correo institucional no verificado.'
      WHEN 'reintentar' THEN 'Fallo temporal confirmado.' WHEN 'incierto' THEN 'Resultado SMTP incierto: requiere revision.' ELSE 'Correo rechazado.' END
    WHERE en.id_envio=p_id AND en.canal='correo' AND en.estado='procesando' AND en.intentos=p_intento;
  RETURN FOUND;
END $$;


ALTER FUNCTION public.finalizar_correo_gobernanza(p_id uuid, p_intento integer, p_resultado text) OWNER TO postgres;

--
-- Name: finalizar_identificacion_fotografica(uuid, uuid, jsonb, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.finalizar_identificacion_fotografica(p_id_analisis uuid, p_id_usuario uuid, p_coincidencias jsonb, p_error text DEFAULT NULL::text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_log public.registros_interoperabilidad%ROWTYPE; v_item jsonb; v_reporte public.avistamientos%ROWTYPE;
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE insufficient_privilege; END IF;
  -- Mismo orden de bloqueos que iniciar/confirmar: reporte, despues registro.
  SELECT * INTO v_log FROM public.registros_interoperabilidad WHERE id_registro=p_id_analisis;
  IF NOT FOUND OR v_log.usuario_relacionado IS DISTINCT FROM p_id_usuario
     OR v_log.servicio<>'Gemini' OR v_log.operacion<>'identificar_fotografia' THEN RAISE insufficient_privilege; END IF;
  SELECT * INTO v_reporte FROM public.avistamientos WHERE id_avistamiento=v_log.id_entidad FOR UPDATE;
  IF NOT FOUND OR v_reporte.id_usuario IS DISTINCT FROM p_id_usuario THEN RAISE insufficient_privilege; END IF;
  SELECT * INTO v_log FROM public.registros_interoperabilidad WHERE id_registro=p_id_analisis FOR UPDATE;
  IF v_log.resultado<>'en_curso' THEN RETURN false; END IF;
  IF p_error IS NOT NULL THEN
    IF p_error NOT IN ('cuota_gemini','proveedor_no_disponible','respuesta_invalida','foto_no_disponible','cuenta_no_disponible') THEN
      RAISE EXCEPTION 'Codigo de error no permitido.';
    END IF;
    UPDATE public.registros_interoperabilidad SET resultado='error',detalle_error=p_error WHERE id_registro=p_id_analisis;
    RETURN true;
  END IF;
  PERFORM privado.exigir_rol_animal(p_id_usuario, ARRAY[1,2,3]::smallint[]);
  PERFORM privado.proteger_avistamiento_escritura(
      v_log.id_entidad
  );

  IF jsonb_typeof(p_coincidencias) IS DISTINCT FROM 'array' OR jsonb_array_length(p_coincidencias)>3 THEN RAISE EXCEPTION 'Respuesta invalida.'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_coincidencias) x GROUP BY x->>'id_animal' HAVING count(*)>1) THEN RAISE EXCEPTION 'Candidatos duplicados.'; END IF;
  FOR v_item IN SELECT * FROM jsonb_array_elements(p_coincidencias) LOOP
    IF jsonb_typeof(v_item->'id_animal') IS DISTINCT FROM 'string'
       OR jsonb_typeof(v_item->'explicacion') IS DISTINCT FROM 'string'
       OR length(btrim(v_item->>'explicacion')) NOT BETWEEN 1 AND 400
       OR NOT EXISTS (SELECT 1 FROM public.animales WHERE id_animal=(v_item->>'id_animal')::uuid AND activo) THEN
      RAISE EXCEPTION 'Candidato invalido.';
    END IF;
    INSERT INTO public.coincidencias_fotograficas(id_avistamiento,id_animal_candidato,explicacion,estado,fecha_analisis)
      VALUES(v_log.id_entidad,(v_item->>'id_animal')::uuid,btrim(v_item->>'explicacion'),'sugerida',v_log.fecha_registro);
  END LOOP;
  UPDATE public.registros_interoperabilidad SET resultado='exito',detalle_error=NULL WHERE id_registro=p_id_analisis;
  RETURN true;
END $$;


ALTER FUNCTION public.finalizar_identificacion_fotografica(p_id_analisis uuid, p_id_usuario uuid, p_coincidencias jsonb, p_error text) OWNER TO postgres;

--
-- Name: finalizar_notificacion_fcm(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.finalizar_notificacion_fcm(p_id_notificacion uuid, p_id_reclamo uuid, p_estado text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_id_incidencia uuid;

BEGIN

    IF p_estado IS NULL

       OR p_estado NOT IN (

           'enviado',

           'sin_dispositivo',

           'error'

       )

    THEN

        RAISE EXCEPTION

            'Estado de finalizacion FCM invalido.'

            USING ERRCODE = '22023';

    END IF;


    -- Bloquear la fila antes de verificar
    -- la propiedad de la reclamacion.

    SELECT n.id_incidencia

    INTO v_id_incidencia

    FROM public.notificaciones n

    WHERE n.id_notificacion = p_id_notificacion

    FOR UPDATE OF n;


    IF NOT FOUND OR v_id_incidencia IS NULL THEN

        RETURN false;

    END IF;


    IF public.reclamo_fcm_vigente(

        v_id_incidencia,

        p_id_notificacion,

        p_id_reclamo

    ) IS DISTINCT FROM true THEN

        RETURN false;

    END IF;


    UPDATE public.notificaciones

    SET estado_envio = p_estado

    WHERE id_notificacion = p_id_notificacion

      AND estado_envio = 'procesando';


    RETURN FOUND;

END;

$$;


ALTER FUNCTION public.finalizar_notificacion_fcm(p_id_notificacion uuid, p_id_reclamo uuid, p_estado text) OWNER TO postgres;

--
-- Name: finalizar_push_gobernanza(uuid, integer, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.finalizar_push_gobernanza(p_id uuid, p_intento integer, p_resultado text) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
 IF p_id IS NULL OR p_intento IS NULL OR p_intento NOT BETWEEN 1 AND 3 OR p_resultado IS NULL
    OR p_resultado NOT IN ('aceptado','sin_dispositivo','reintentar','incierto','rechazado') THEN
   RAISE EXCEPTION 'Resultado invalido.' USING ERRCODE='22023';
 END IF;
 UPDATE public.envios_gobernanza en SET
   estado=CASE p_resultado WHEN 'aceptado' THEN 'enviado' WHEN 'sin_dispositivo' THEN 'omitido' ELSE 'error' END,
   fecha_envio=CASE WHEN p_resultado='aceptado' THEN clock_timestamp() ELSE NULL END,
   referencia_externa=CASE WHEN p_resultado='aceptado' THEN 'FCM aceptado; envio='||p_id::text ELSE NULL END,
   proximo_intento=CASE WHEN p_resultado='reintentar' AND en.intentos<3 THEN clock_timestamp()+interval '5 minutes'*en.intentos ELSE NULL END,
   ultimo_error=CASE p_resultado WHEN 'aceptado' THEN NULL WHEN 'sin_dispositivo' THEN 'Sin dispositivo FCM vigente o cuenta inactiva.'
     WHEN 'reintentar' THEN 'Fallo temporal confirmado.' WHEN 'incierto' THEN 'Resultado FCM incierto: requiere revision.' ELSE 'Envio rechazado por FCM.' END
 WHERE en.id_envio=p_id AND en.canal='push' AND en.estado='procesando' AND en.intentos=p_intento;
 RETURN FOUND;
END $$;


ALTER FUNCTION public.finalizar_push_gobernanza(p_id uuid, p_intento integer, p_resultado text) OWNER TO postgres;

--
-- Name: fn_crear_reevaluacion_comportamiento(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_crear_reevaluacion_comportamiento() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
    -- Solo procesar incidencias de comportamiento
    -- que tengan un animal identificado.
    IF NEW.id_animal IS NOT NULL
       AND LOWER(TRIM(NEW.tipo)) = 'comportamiento'
    THEN

        INSERT INTO public.reevaluaciones_comportamiento (
            id_animal,
            id_incidencia,
            estado
        )
        VALUES (
            NEW.id_animal,
            NEW.id_incidencia,
            'pendiente'
        )
        ON CONFLICT (id_incidencia) DO NOTHING;

    END IF;

    RETURN NEW;
END;
$$;


ALTER FUNCTION public.fn_crear_reevaluacion_comportamiento() OWNER TO postgres;

--
-- Name: incidencia_fcm_disponible(uuid, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.incidencia_fcm_disponible(p_id_incidencia uuid, p_id_notificacion uuid DEFAULT NULL::uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT EXISTS (

        SELECT 1

        FROM public.incidencias i

        WHERE i.id_incidencia = p_id_incidencia

          AND privado.notificacion_referencia_vigente(
              i.id_incidencia,
              i.id_avistamiento
          )

          AND (
              p_id_notificacion IS NULL

              OR EXISTS (

                  SELECT 1

                  FROM public.notificaciones n

                  WHERE n.id_notificacion =
                      p_id_notificacion

                    AND n.id_incidencia =
                        i.id_incidencia

                    AND n.estado_envio = 'procesando'

                    AND privado.notificacion_referencia_vigente(
                        n.id_incidencia,
                        n.id_avistamiento
                    )

              )
          )
    );

$$;


ALTER FUNCTION public.incidencia_fcm_disponible(p_id_incidencia uuid, p_id_notificacion uuid) OWNER TO postgres;

--
-- Name: iniciar_identificacion_fotografica(uuid, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.iniciar_identificacion_fotografica(p_id_avistamiento uuid, p_id_usuario uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_reporte public.avistamientos%ROWTYPE; v_log public.registros_interoperabilidad%ROWTYPE;
  v_foto text; v_candidatos jsonb; v_total integer; v_id uuid;
  v_dia timestamptz := date_trunc('day', now() AT TIME ZONE 'America/Los_Angeles') AT TIME ZONE 'America/Los_Angeles';
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN RAISE insufficient_privilege; END IF;
  PERFORM privado.exigir_rol_animal(p_id_usuario, ARRAY[1,2,3]::smallint[]);
  SELECT * INTO v_reporte FROM public.avistamientos WHERE id_avistamiento=p_id_avistamiento FOR UPDATE;
  IF NOT FOUND OR v_reporte.id_usuario IS DISTINCT FROM p_id_usuario THEN RAISE insufficient_privilege; END IF;

  PERFORM privado.proteger_avistamiento_escritura(
      p_id_avistamiento
  );
  IF EXISTS (SELECT 1 FROM public.coincidencias_fotograficas WHERE id_avistamiento=p_id_avistamiento AND estado='confirmada') THEN
    RAISE EXCEPTION 'Identificacion ya confirmada.' USING ERRCODE='22023';
  END IF;
  SELECT url_fotografia INTO v_foto FROM public.fotografias
    WHERE id_avistamiento=p_id_avistamiento ORDER BY fecha_subida DESC,id_fotografia LIMIT 1;
  IF coalesce(v_foto,'')='' THEN RAISE EXCEPTION 'Completa primero la fotografia.' USING ERRCODE='22023'; END IF;
  SELECT count(*) INTO v_total FROM public.animales a WHERE a.activo
    AND EXISTS (SELECT 1 FROM public.fotografias f WHERE f.id_animal=a.id_animal AND f.id_avistamiento IS NULL AND coalesce(f.url_fotografia,'')<>'');
  IF v_total=0 OR v_total>12 THEN
    RAISE EXCEPTION 'Esta etapa admite entre 1 y 12 fichas activas con foto; utiliza la identificacion manual.' USING ERRCODE='22023';
  END IF;
  -- Serializa reservas de todo el proyecto para limitar llamadas concurrentes.
  PERFORM pg_catalog.pg_advisory_xact_lock(71313001);
  SELECT * INTO v_log FROM public.registros_interoperabilidad
    WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND id_entidad=p_id_avistamiento
    ORDER BY fecha_registro DESC,id_registro LIMIT 1;
  IF v_log.resultado='en_curso' AND v_log.fecha_registro>now()-interval '2 minutes' THEN
    RAISE EXCEPTION 'Analisis en curso. Espera antes de reintentar.' USING ERRCODE='P0001';
  END IF;
  IF (SELECT count(*) FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND fecha_registro>now()-interval '1 minute')>=10
    OR (SELECT count(*) FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND fecha_registro>=v_dia)>=400
    OR (SELECT count(*) FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND usuario_relacionado=p_id_usuario AND fecha_registro>now()-interval '1 minute')>=2
    OR (SELECT count(*) FROM public.registros_interoperabilidad WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND usuario_relacionado=p_id_usuario AND fecha_registro>=v_dia)>=20 THEN
    RAISE EXCEPTION 'Limite de analisis alcanzado. Conserva el reporte y reintenta mas tarde.' USING ERRCODE='P0001';
  END IF;
  UPDATE public.registros_interoperabilidad SET resultado='error',detalle_error='tiempo_agotado'
    WHERE servicio='Gemini' AND operacion='identificar_fotografia' AND id_entidad=p_id_avistamiento AND resultado='en_curso';
  SELECT jsonb_agg(jsonb_build_object('id_animal',a.id_animal,'nombre',a.nombre,
    'url_fotografia',(SELECT f.url_fotografia FROM public.fotografias f WHERE f.id_animal=a.id_animal
      AND f.id_avistamiento IS NULL AND coalesce(f.url_fotografia,'')<>'' ORDER BY f.fecha_subida DESC,f.id_fotografia LIMIT 1)) ORDER BY a.id_animal)
    INTO v_candidatos FROM public.animales a WHERE a.activo AND EXISTS (
      SELECT 1 FROM public.fotografias f WHERE f.id_animal=a.id_animal AND f.id_avistamiento IS NULL AND coalesce(f.url_fotografia,'')<>'');
  INSERT INTO public.registros_interoperabilidad(servicio,operacion,entidad_afectada,id_entidad,resultado,usuario_relacionado,fecha_registro)
    VALUES ('Gemini','identificar_fotografia','avistamientos',p_id_avistamiento,'en_curso',p_id_usuario,clock_timestamp()) RETURNING id_registro INTO v_id;
  RETURN jsonb_build_object('id_analisis',v_id,'url_fotografia',v_foto,'candidatos',v_candidatos);
END $$;


ALTER FUNCTION public.iniciar_identificacion_fotografica(p_id_avistamiento uuid, p_id_usuario uuid) OWNER TO postgres;

--
-- Name: iniciar_reevaluacion_comportamiento(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.iniciar_reevaluacion_comportamiento(p_id_reevaluacion uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
    v_id UUID;
BEGIN
    -- Solo personal autorizado activo.
    IF NOT EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE id_usuario = auth.uid()
          AND id_rol = 2
          AND activo IS TRUE
    ) THEN
        RAISE EXCEPTION 'No autorizado para iniciar reevaluaciones.'
            USING ERRCODE = '42501';
    END IF;

    -- Cambiar únicamente solicitudes pendientes.
    UPDATE public.reevaluaciones_comportamiento
    SET
        estado = 'en_revision',
        id_usuario_revisor = auth.uid(),
        fecha_actualizacion = NOW()
    WHERE id_reevaluacion = p_id_reevaluacion
      AND estado = 'pendiente'
    RETURNING id_reevaluacion INTO v_id;

    IF v_id IS NULL THEN
        RAISE EXCEPTION
            'La solicitud no existe o ya no está pendiente.';
    END IF;
END;
$$;


ALTER FUNCTION public.iniciar_reevaluacion_comportamiento(p_id_reevaluacion uuid) OWNER TO postgres;

--
-- Name: listar_avistamientos_recientes(uuid, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.listar_avistamientos_recientes(p_id_animal uuid DEFAULT NULL::uuid, p_limite integer DEFAULT 50) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_usuario uuid := auth.uid();
    v_rol smallint;

    v_limite integer :=
        LEAST(
            GREATEST(coalesce(p_limite, 50), 1),
            100
        );

    v_resultado jsonb;

BEGIN

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    SELECT coalesce(
        jsonb_agg(
            privado.avistamiento_json(
                sub.id_avistamiento
            )
            ORDER BY
                sub.fecha_avistamiento DESC,
                sub.id_avistamiento
        ),
        '[]'::jsonb
    )
    INTO v_resultado

    FROM (
        SELECT
            v.id_avistamiento,
            v.fecha_avistamiento

        FROM public.avistamientos v

        JOIN public.animales a
            ON a.id_animal = v.id_animal

        WHERE a.eliminado IS FALSE

          AND (
              a.activo
              OR a.registrado_por = v_usuario
              OR v_rol IN (2,3)
          )

          AND (
              p_id_animal IS NULL
              OR v.id_animal = p_id_animal
          )

        ORDER BY
            v.fecha_avistamiento DESC,
            v.id_avistamiento

        LIMIT v_limite

    ) sub;

    RETURN v_resultado;

END;

$$;


ALTER FUNCTION public.listar_avistamientos_recientes(p_id_animal uuid, p_limite integer) OWNER TO postgres;

--
-- Name: listar_fichas_animales(boolean); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.listar_fichas_animales(p_solo_propios boolean DEFAULT false) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE
    v_usuario uuid := auth.uid();
    v_rol smallint;
    v_resultado jsonb;

BEGIN

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    SELECT coalesce(
        jsonb_agg(
            privado.ficha_animal_json(a.id_animal)
            ORDER BY a.fecha_registro DESC, a.id_animal
        ),
        '[]'::jsonb
    )
    INTO v_resultado

    FROM public.animales a

    WHERE a.eliminado IS FALSE

      AND (
          a.activo
          OR a.registrado_por = v_usuario
          OR v_rol IN (2,3)
      )

      AND (
          NOT coalesce(p_solo_propios, false)
          OR a.registrado_por = v_usuario
      );

    RETURN v_resultado;

END;

$$;


ALTER FUNCTION public.listar_fichas_animales(p_solo_propios boolean) OWNER TO postgres;

--
-- Name: listar_geocercas(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.listar_geocercas() RETURNS jsonb
    LANGUAGE sql STABLE
    SET search_path TO ''
    AS $$
 SELECT privado.listar_geocercas_rf11();
$$;


ALTER FUNCTION public.listar_geocercas() OWNER TO postgres;

--
-- Name: listar_incidencias(text, uuid, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.listar_incidencias(p_estado text DEFAULT NULL::text, p_id_animal uuid DEFAULT NULL::uuid, p_limite integer DEFAULT 50) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_usuario uuid := auth.uid();
    v_rol smallint;

    v_estado text :=
        nullif(
            lower(btrim(coalesce(p_estado, ''))),
            ''
        );

    v_limite integer :=
        LEAST(
            GREATEST(coalesce(p_limite, 50), 1),
            100
        );

    v_resultado jsonb;

BEGIN

    IF v_usuario IS NULL THEN

        RAISE EXCEPTION
            'Debes iniciar sesion para consultar incidencias.'
            USING ERRCODE = '42501';

    END IF;

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    IF v_estado IS NOT NULL
        AND v_estado NOT IN (
            'reportada',
            'en_atencion',
            'resuelta',
            'activas'
        ) THEN

        RAISE EXCEPTION
            'El filtro de estado de incidencia no es valido.'
            USING ERRCODE = '22023';

    END IF;

    SELECT coalesce(
        jsonb_agg(
            privado.incidencia_json(sub.id_incidencia)
            ORDER BY
                sub.fecha_registro DESC,
                sub.id_incidencia
        ),
        '[]'::jsonb
    )
    INTO v_resultado

    FROM (

        SELECT
            i.id_incidencia,
            i.fecha_registro

        FROM public.incidencias i

        WHERE privado.referencia_animal_no_eliminada(
            i.id_animal
        )

          AND privado.referencia_avistamiento_no_eliminada(
              i.id_avistamiento
          )

          AND (
              v_rol IN (2,3)
              OR i.id_usuario_reporta = v_usuario
          )

          AND (
              p_id_animal IS NULL
              OR i.id_animal = p_id_animal
          )

          AND (
              v_estado IS NULL
              OR (
                  v_estado = 'activas'
                  AND i.estado IN (
                      'reportada',
                      'en_atencion'
                  )
              )
              OR (
                  v_estado <> 'activas'
                  AND i.estado = v_estado
              )
          )

        ORDER BY
            i.fecha_registro DESC,
            i.id_incidencia

        LIMIT v_limite

    ) sub;

    RETURN v_resultado;

END;

$$;


ALTER FUNCTION public.listar_incidencias(p_estado text, p_id_animal uuid, p_limite integer) OWNER TO postgres;

--
-- Name: listar_incidencias_fcm_elegibles(integer, integer, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.listar_incidencias_fcm_elegibles(p_limite integer DEFAULT 3, p_max_reintentos integer DEFAULT 3, p_segundos_expiracion_procesando integer DEFAULT 600) RETURNS TABLE(id_incidencia uuid)
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_limite integer :=
        least(
            greatest(coalesce(p_limite, 3), 1),
            10
        );

BEGIN

    -- Mantener los parametros sincronizados
    -- con las funciones del SQL 76h.

    IF coalesce(p_max_reintentos, 3) <> 3

       OR coalesce(
           p_segundos_expiracion_procesando,
           600
       ) <> 600

    THEN

        RAISE EXCEPTION
            'Configuracion de reclamaciones FCM invalida.'
            USING ERRCODE = '22023';

    END IF;


    RETURN QUERY

    SELECT n.id_incidencia

    FROM public.notificaciones n

    CROSS JOIN LATERAL (

        SELECT
            count(*) AS intentos,
            max(s.fecha_envio) AS ultimo_reclamo

        FROM public.sincronizaciones_incidencias s

        WHERE s.id_incidencia = n.id_incidencia
          AND s.servicio = 'fcm'
          AND s.estado = 'reclamado'
          AND s.datos_enviados->>'id_notificacion'
              = n.id_notificacion::text

    ) r

    WHERE n.id_incidencia IS NOT NULL

      AND privado.notificacion_referencia_vigente(
          n.id_incidencia,
          n.id_avistamiento
      )

      AND r.intentos < 3

      AND (

          n.estado_envio IN ('pendiente', 'error')

          OR (

              n.estado_envio = 'procesando'

              AND r.ultimo_reclamo <
                  statement_timestamp()
                  - interval '10 minutes'

          )

      )

    GROUP BY n.id_incidencia

    ORDER BY
        min(n.fecha_envio) ASC NULLS LAST,
        n.id_incidencia

    LIMIT v_limite;

END;
$$;


ALTER FUNCTION public.listar_incidencias_fcm_elegibles(p_limite integer, p_max_reintentos integer, p_segundos_expiracion_procesando integer) OWNER TO postgres;

--
-- Name: listar_usuarios_administracion(text, integer, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.listar_usuarios_administracion(p_busqueda text DEFAULT ''::text, p_limite integer DEFAULT 25, p_desplazamiento integer DEFAULT 0) RETURNS jsonb
    LANGUAGE sql
    SET search_path TO ''
    AS $$
  SELECT privado.listar_usuarios_administracion(p_busqueda,p_limite,p_desplazamiento);
$$;


ALTER FUNCTION public.listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer) OWNER TO postgres;

--
-- Name: obtener_avistamiento(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.obtener_avistamiento(p_id_avistamiento uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_usuario uuid := auth.uid();
    v_rol smallint;

BEGIN

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    IF NOT EXISTS (

        SELECT 1

        FROM public.avistamientos v

        JOIN public.animales a
            ON a.id_animal = v.id_animal

        WHERE v.id_avistamiento = p_id_avistamiento

          AND a.eliminado IS FALSE

          AND (
              a.activo
              OR a.registrado_por = v_usuario
              OR v_rol IN (2,3)
          )

    ) THEN

        RAISE EXCEPTION
            'El avistamiento no esta disponible.'
            USING ERRCODE = '42501';

    END IF;

    RETURN privado.avistamiento_json(
        p_id_avistamiento
    );

END;

$$;


ALTER FUNCTION public.obtener_avistamiento(p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: obtener_detalle_incidencia(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.obtener_detalle_incidencia(p_id_incidencia uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_usuario uuid := auth.uid();
    v_rol smallint;

BEGIN

    IF v_usuario IS NULL THEN

        RAISE EXCEPTION
            'Debes iniciar sesion para consultar el detalle de la incidencia.'
            USING ERRCODE = '42501';

    END IF;

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    IF p_id_incidencia IS NULL THEN

        RAISE EXCEPTION
            'Identificador de incidencia obligatorio.'
            USING ERRCODE = '22023';

    END IF;

    IF NOT EXISTS (

        SELECT 1

        FROM public.incidencias i

        WHERE i.id_incidencia = p_id_incidencia

          AND privado.referencia_animal_no_eliminada(
              i.id_animal
          )

          AND privado.referencia_avistamiento_no_eliminada(
              i.id_avistamiento
          )

          AND (
              v_rol IN (2,3)
              OR i.id_usuario_reporta = v_usuario
          )

    ) THEN

        RAISE EXCEPTION
            'La incidencia solicitada no esta disponible para tu cuenta.'
            USING ERRCODE = '42501';

    END IF;

    RETURN privado.incidencia_json(
        p_id_incidencia
    );

END;

$$;


ALTER FUNCTION public.obtener_detalle_incidencia(p_id_incidencia uuid) OWNER TO postgres;

--
-- Name: obtener_ficha_animal(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.obtener_ficha_animal(p_id_animal uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE
    v_usuario uuid := auth.uid();
    v_rol smallint;
    v_resultado jsonb;

BEGIN

    v_rol := privado.exigir_rol_animal(
        v_usuario,
        ARRAY[1,2,3]::smallint[]
    );

    SELECT privado.ficha_animal_json(a.id_animal)
    INTO v_resultado
    FROM public.animales a

    WHERE a.id_animal = p_id_animal
      AND a.eliminado IS FALSE
      AND (
          a.activo
          OR a.registrado_por = v_usuario
          OR v_rol IN (2,3)
      );

    IF v_resultado IS NULL THEN

        RAISE EXCEPTION
            'La ficha no esta disponible.'
            USING ERRCODE = '42501';

    END IF;

    RETURN v_resultado;

END;

$$;


ALTER FUNCTION public.obtener_ficha_animal(p_id_animal uuid) OWNER TO postgres;

--
-- Name: obtener_mi_avatar(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.obtener_mi_avatar() RETURNS smallint
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
    v_usuario uuid := auth.uid();
    v_avatar smallint;
BEGIN
    IF v_usuario IS NULL THEN
        RAISE EXCEPTION 'Usuario no autenticado';
    END IF;

    SELECT p.avatar_id
    INTO v_avatar
    FROM public.perfiles_usuario AS p
    WHERE p.id_usuario = v_usuario;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Perfil de usuario no encontrado';
    END IF;

    RETURN v_avatar;
END;
$$;


ALTER FUNCTION public.obtener_mi_avatar() OWNER TO postgres;

--
-- Name: obtener_mis_roles_asignados(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.obtener_mis_roles_asignados() RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_usuario uuid := auth.uid();
  v_rol_activo smallint;
  v_nombre_rol text;
  v_roles jsonb;
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  SELECT p.id_rol, r.nombre
    INTO v_rol_activo, v_nombre_rol
  FROM public.perfiles_usuario p
  JOIN public.roles r ON r.id_rol = p.id_rol
  WHERE p.id_usuario = v_usuario
    AND p.activo IS TRUE
  FOR SHARE OF p;

  IF v_rol_activo IS NULL THEN
    RAISE EXCEPTION 'Cuenta institucional inactiva o no encontrada.' USING ERRCODE = '42501';
  END IF;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'id_rol', ur.id_rol,
      'rol', r.nombre,
      'fecha_asignacion', ur.fecha_asignacion
    )
    ORDER BY ur.id_rol
  ), '[]'::jsonb)
    INTO v_roles
  FROM public.usuario_roles ur
  JOIN public.roles r ON r.id_rol = ur.id_rol
  WHERE ur.id_usuario = v_usuario
    AND ur.activo IS TRUE;

  RETURN jsonb_build_object(
    'id_usuario', v_usuario,
    'id_rol', v_rol_activo,
    'rol', v_nombre_rol,
    'roles_asignados', v_roles
  );
END;
$$;


ALTER FUNCTION public.obtener_mis_roles_asignados() OWNER TO postgres;

--
-- Name: oponerse_solicitud_gobernanza(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.oponerse_solicitud_gobernanza(p_id uuid) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_actor uuid;
BEGIN
 PERFORM privado.bloquear_administradores_activos(NULL);
 v_actor:=privado.gobernanza_usuario_sesion();
 PERFORM 1 FROM public.perfiles_usuario WHERE id_usuario=v_actor FOR SHARE;
 RETURN privado.gobernanza_oponerse(v_actor,p_id);
END $$;


ALTER FUNCTION public.oponerse_solicitud_gobernanza(p_id uuid) OWNER TO postgres;

--
-- Name: patitas_marcar_notificacion_leida(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.patitas_marcar_notificacion_leida(p_id_notificacion uuid) RETURNS boolean
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
    filas_actualizadas integer;
BEGIN
    -- Validar sesion y cuenta activa.
    IF auth.uid() IS NULL
       OR NOT COALESCE(privado.es_usuario_activo(), false)
    THEN
        RETURN false;
    END IF;

    -- Solo modificar la notificacion del usuario actual.
    UPDATE public.notificaciones
    SET leida = true
    WHERE id_notificacion = p_id_notificacion
      AND id_usuario = auth.uid()
      AND leida = false
      AND privado.notificacion_referencia_vigente(
          id_incidencia,
          id_avistamiento
      );

    GET DIAGNOSTICS filas_actualizadas = ROW_COUNT;

    RETURN filas_actualizadas > 0;
END;
$$;


ALTER FUNCTION public.patitas_marcar_notificacion_leida(p_id_notificacion uuid) OWNER TO postgres;

--
-- Name: patitas_marcar_todas_leidas(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.patitas_marcar_todas_leidas() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
    filas_actualizadas integer;
BEGIN
    IF auth.uid() IS NULL
       OR NOT COALESCE(privado.es_usuario_activo(), false)
    THEN
        RETURN 0;
    END IF;

    UPDATE public.notificaciones
    SET leida = true
    WHERE id_usuario = auth.uid()
      AND leida = false
      AND privado.notificacion_referencia_vigente(
          id_incidencia,
          id_avistamiento
      );

    GET DIAGNOSTICS filas_actualizadas = ROW_COUNT;

    RETURN filas_actualizadas;
END;
$$;


ALTER FUNCTION public.patitas_marcar_todas_leidas() OWNER TO postgres;

--
-- Name: preparar_avistamiento(uuid, uuid, uuid, double precision, double precision, numeric, timestamp with time zone, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.preparar_avistamiento(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_rol smallint;
  v_anterior public.avistamientos%ROWTYPE;
BEGIN
  v_rol := privado.exigir_rol_animal(p_usuario, ARRAY[1,2,3]::smallint[]);
  IF p_id_avistamiento IS NULL OR p_id_animal IS NULL
     OR p_latitud IS NULL OR p_latitud::text IN ('NaN', 'Infinity', '-Infinity')
     OR p_latitud NOT BETWEEN -90.0 AND 90.0
     OR p_longitud IS NULL OR p_longitud::text IN ('NaN', 'Infinity', '-Infinity')
     OR p_longitud NOT BETWEEN -180.0 AND 180.0
     OR (p_precision_gps_m IS NOT NULL AND (p_precision_gps_m::text IN ('NaN', 'Infinity', '-Infinity') OR p_precision_gps_m < 0 OR p_precision_gps_m > 100000))
     OR p_fecha_avistamiento IS NULL OR NOT pg_catalog.isfinite(p_fecha_avistamiento)
     OR p_fecha_avistamiento > now() + interval '5 minutes'
     OR length(coalesce(p_observaciones, '')) > 2000
  THEN
    RAISE EXCEPTION 'Revisa los datos del avistamiento.' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_id_avistamiento::text, 0));
  SELECT * INTO v_anterior
  FROM public.avistamientos
  WHERE id_avistamiento = p_id_avistamiento
  FOR SHARE;
  IF FOUND THEN
    IF v_anterior.id_usuario IS DISTINCT FROM p_usuario THEN
      RAISE EXCEPTION 'Identificador ajeno.' USING ERRCODE = '42501';
    END IF;
    IF v_anterior.id_animal IS DISTINCT FROM p_id_animal
       OR privado.latitud_avistamiento(p_id_avistamiento) IS DISTINCT FROM p_latitud
       OR privado.longitud_avistamiento(p_id_avistamiento) IS DISTINCT FROM p_longitud
       OR v_anterior.precision_gps_m IS DISTINCT FROM p_precision_gps_m
       OR v_anterior.fecha_avistamiento IS DISTINCT FROM p_fecha_avistamiento
       OR coalesce(v_anterior.observaciones, '') IS DISTINCT FROM btrim(coalesce(p_observaciones, '')) THEN
      RAISE EXCEPTION 'Identificador asociado a otros datos.' USING ERRCODE = '22023';
    END IF;
    PERFORM privado.proteger_avistamiento_escritura(
      p_id_avistamiento
    );

    RETURN p_id_avistamiento;
  END IF;

  -- Nuevos avistamientos requieren una ficha activa (bloqueo FOR SHARE contra archivo concurrente).
  PERFORM 1
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
      AND a.activo IS TRUE
    FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No se puede registrar un avistamiento sobre una ficha archivada o no disponible.'
      USING ERRCODE = '22023';
  END IF;

  PERFORM privado.insertar_fila_avistamiento(p_id_avistamiento, p_id_animal, p_usuario,
    p_longitud, p_latitud, p_precision_gps_m, p_observaciones, p_fecha_avistamiento);
  RETURN p_id_avistamiento;
END;
$$;


ALTER FUNCTION public.preparar_avistamiento(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text) OWNER TO postgres;

--
-- Name: procesar_avisos_gobernanza_aplicacion(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.procesar_avisos_gobernanza_aplicacion(p_limite integer DEFAULT 10) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE r record; v_ok integer:=0; v_omitidos integer:=0; v_error integer:=0;
BEGIN
  IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 30 THEN RAISE EXCEPTION 'Límite inválido.' USING ERRCODE='22023'; END IF;
  FOR r IN SELECT id_envio FROM public.envios_gobernanza
    WHERE canal='aplicacion' AND estado IN ('pendiente','error') AND intentos<3
      AND proximo_intento<=clock_timestamp()
    ORDER BY fecha_creacion,id_envio LIMIT p_limite FOR UPDATE SKIP LOCKED
  LOOP
    BEGIN
      IF privado.gobernanza_publicar_aviso_aplicacion(r.id_envio) THEN v_ok:=v_ok+1;
      ELSE v_omitidos:=v_omitidos+1; END IF;
    EXCEPTION WHEN OTHERS THEN
      UPDATE public.envios_gobernanza SET estado='error',intentos=intentos+1,
        fecha_ultimo_intento=clock_timestamp(),proximo_intento=clock_timestamp()+interval '5 minutes',
        ultimo_error='Error de publicación interna ('||SQLSTATE||').' WHERE id_envio=r.id_envio;
      v_error:=v_error+1;
    END;
  END LOOP;
  RETURN jsonb_build_object('publicadas',v_ok,'omitidas',v_omitidos,'errores',v_error);
END $$;


ALTER FUNCTION public.procesar_avisos_gobernanza_aplicacion(p_limite integer) OWNER TO postgres;

--
-- Name: procesar_plazos_gobernanza(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.procesar_plazos_gobernanza() RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE s public.solicitudes_administrativas%ROWTYPE; v_estado text; v_inicio boolean;
BEGIN
  PERFORM privado.bloquear_administradores_activos(NULL);
  SELECT * INTO s FROM public.solicitudes_administrativas WHERE estado IN ('pendiente','aprobada') FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('estado','sin_solicitudes'); END IF;
  IF s.mecanismo NOT IN ('oposicion_12h','votacion') THEN RAISE EXCEPTION 'Procedimiento no colectivo.' USING ERRCODE='42501'; END IF;
  IF NOT privado.gobernanza_composicion_valida(s.id_solicitud) THEN RETURN jsonb_build_object('estado','cancelada'); END IF;
  IF s.estado='pendiente' AND s.fecha_inicio_plazo IS NULL THEN
    IF clock_timestamp()>=s.fecha_creacion+interval '24 hours' THEN
      PERFORM privado.gobernanza_cerrar_sin_cambio(s.id_solicitud,NULL,'cancelada','No se completaron los avisos iniciales en 24 horas.');
      RETURN jsonb_build_object('estado','cancelada');
    END IF;
    v_inicio:=privado.gobernanza_iniciar_plazo(s.id_solicitud);
    RETURN jsonb_build_object('estado','pendiente','plazo_programado',v_inicio);
  END IF;
  v_estado:=privado.gobernanza_decidir_vencimiento(s.id_solicitud);
  IF v_estado='aprobada' THEN v_estado:=privado.gobernanza_ejecutar_colectiva(s.id_solicitud); END IF;
  RETURN jsonb_build_object('estado',v_estado);
END $$;


ALTER FUNCTION public.procesar_plazos_gobernanza() OWNER TO postgres;

--
-- Name: reclamar_aviso_telegram_general(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.reclamar_aviso_telegram_general() RETURNS TABLE(id_sincronizacion uuid, id_incidencia uuid, animal text, tipo text, descripcion text, fecha_registro timestamp with time zone)
    LANGUAGE sql
    SET search_path TO ''
    AS $$
  SELECT * FROM privado.reclamar_aviso_telegram_general();
$$;


ALTER FUNCTION public.reclamar_aviso_telegram_general() OWNER TO postgres;

--
-- Name: reclamar_aviso_telegram_piloto(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.reclamar_aviso_telegram_piloto(p_id_reportante uuid) RETURNS TABLE(id_sincronizacion uuid, id_incidencia uuid)
    LANGUAGE sql
    SET search_path TO ''
    AS $$
  SELECT * FROM privado.reclamar_aviso_telegram_piloto(p_id_reportante);
$$;


ALTER FUNCTION public.reclamar_aviso_telegram_piloto(p_id_reportante uuid) OWNER TO postgres;

--
-- Name: reclamar_correos_gobernanza(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.reclamar_correos_gobernanza(p_limite integer DEFAULT 3) RETURNS TABLE(id_envio uuid, intento integer, correo text, id_solicitud uuid, tipo text, evento text, fecha_limite timestamp with time zone)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
BEGIN
  IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 5 THEN RAISE EXCEPTION 'Limite invalido.' USING ERRCODE='22023'; END IF;
  -- Si un trabajador desaparece durante SMTP no sabemos si el proveedor acepto.
  -- No reenviar automaticamente una entrega incierta.
  UPDATE public.envios_gobernanza en SET estado='error',proximo_intento=NULL,
    ultimo_error='Resultado SMTP incierto: requiere revision.'
    WHERE en.canal='correo' AND en.estado='procesando' AND en.proximo_intento<=clock_timestamp();
  RETURN QUERY
  WITH elegibles AS (
    SELECT en.id_envio FROM public.envios_gobernanza en
    WHERE en.canal='correo' AND en.estado IN ('pendiente','error') AND en.intentos<3
      AND en.proximo_intento<=clock_timestamp()
    ORDER BY en.fecha_creacion,en.id_envio LIMIT p_limite FOR UPDATE SKIP LOCKED
  ), reclamados AS (
    UPDATE public.envios_gobernanza en SET estado='procesando',intentos=en.intentos+1,
      fecha_ultimo_intento=clock_timestamp(),proximo_intento=clock_timestamp()+interval '5 minutes',ultimo_error=NULL
    FROM elegibles el WHERE en.id_envio=el.id_envio RETURNING en.*
  )
  SELECT r.id_envio,r.intentos,CASE WHEN p.activo IS TRUE AND u.email_confirmed_at IS NOT NULL
    AND lower(u.email) ~ '^[a-z0-9._+\-]+@espoch\.edu\.ec$' THEN lower(u.email)::text ELSE NULL::text END,
    s.id_solicitud,s.tipo,e.tipo_evento,s.fecha_limite
  FROM reclamados r JOIN public.eventos_gobernanza e ON e.id_evento=r.id_evento
    JOIN public.solicitudes_administrativas s ON s.id_solicitud=e.id_solicitud
    JOIN public.perfiles_usuario p ON p.id_usuario=r.id_destinatario
    LEFT JOIN auth.users u ON u.id=p.id_usuario;
END $_$;


ALTER FUNCTION public.reclamar_correos_gobernanza(p_limite integer) OWNER TO postgres;

--
-- Name: reclamar_notificaciones_fcm_pendientes(uuid, integer, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.reclamar_notificaciones_fcm_pendientes(p_id_incidencia uuid, p_max_reintentos integer DEFAULT 3, p_segundos_expiracion_procesando integer DEFAULT 90) RETURNS jsonb
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  SELECT privado.reclamar_notificaciones_fcm_pendientes(
    p_id_incidencia,
    p_max_reintentos,
    p_segundos_expiracion_procesando
  );
$$;


ALTER FUNCTION public.reclamar_notificaciones_fcm_pendientes(p_id_incidencia uuid, p_max_reintentos integer, p_segundos_expiracion_procesando integer) OWNER TO postgres;

--
-- Name: reclamar_notificaciones_fcm_v2(uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.reclamar_notificaciones_fcm_v2(p_id_incidencia uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$

DECLARE

    v_notificacion public.notificaciones%ROWTYPE;

    v_intentos integer;

    v_ultimo_reclamo timestamptz;

    v_ahora timestamptz;

    v_id_reclamo uuid;

    v_resultado jsonb := '[]'::jsonb;

BEGIN

    IF p_id_incidencia IS NULL THEN

        RETURN '[]'::jsonb;

    END IF;


    -- Bloquear cada notificacion antes de calcular
    -- su cantidad de intentos y su vigencia.

    FOR v_notificacion IN

        SELECT n.*

        FROM public.notificaciones n

        WHERE n.id_incidencia = p_id_incidencia

          AND n.estado_envio IN (
              'pendiente',
              'error',
              'procesando'
          )

          AND privado.notificacion_referencia_vigente(
              n.id_incidencia,
              n.id_avistamiento
          )

        ORDER BY n.id_notificacion

        FOR UPDATE OF n SKIP LOCKED

    LOOP

        -- Consultar los intentos despues de adquirir
        -- el bloqueo de la notificacion.

        SELECT

            count(*)::integer,

            max(s.fecha_envio)

        INTO

            v_intentos,

            v_ultimo_reclamo

        FROM public.sincronizaciones_incidencias s

        WHERE s.id_incidencia = p_id_incidencia

          AND s.servicio = 'fcm'

          AND s.estado = 'reclamado'

          AND s.datos_enviados->>'id_notificacion'
              = v_notificacion.id_notificacion::text;


        v_ahora := clock_timestamp();


        -- No superar tres intentos.

        IF v_intentos >= 3 THEN

            CONTINUE;

        END IF;


        -- No recuperar reclamaciones vigentes.

        IF v_notificacion.estado_envio = 'procesando'

           AND (

               v_ultimo_reclamo IS NULL

               OR v_ultimo_reclamo >=
                   v_ahora - interval '10 minutes'

           )

        THEN

            CONTINUE;

        END IF;


        -- Los triggers existentes verifican
        -- que la ficha no haya sido eliminada.

        UPDATE public.notificaciones

        SET estado_envio = 'procesando'

        WHERE id_notificacion =
              v_notificacion.id_notificacion;


        -- Registrar la reclamacion en la misma
        -- transaccion que cambia el estado.

        INSERT INTO public.sincronizaciones_incidencias (

            id_incidencia,

            servicio,

            estado,

            datos_enviados,

            fecha_envio,

            reintentos

        )

        VALUES (

            p_id_incidencia,

            'fcm',

            'reclamado',

            jsonb_build_object(
                'id_notificacion',
                v_notificacion.id_notificacion::text
            ),

            v_ahora,

            v_intentos + 1

        )

        RETURNING id_sincronizacion
        INTO v_id_reclamo;


        -- Devolver tambien el identificador
        -- individual de la reclamacion.

        v_resultado := v_resultado ||

            jsonb_build_array(

                jsonb_build_object(

                    'id_notificacion',
                    v_notificacion.id_notificacion,

                    'id_usuario',
                    v_notificacion.id_usuario,

                    'titulo',
                    v_notificacion.titulo,

                    'mensaje',
                    v_notificacion.mensaje,

                    'estado_envio',
                    'procesando',

                    'id_reclamo',
                    v_id_reclamo,

                    'intento',
                    v_intentos + 1

                )

            );

    END LOOP;


    RETURN v_resultado;

END;

$$;


ALTER FUNCTION public.reclamar_notificaciones_fcm_v2(p_id_incidencia uuid) OWNER TO postgres;

--
-- Name: reclamar_push_gobernanza(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.reclamar_push_gobernanza(p_limite integer DEFAULT 3) RETURNS TABLE(id_envio uuid, intento integer, id_solicitud uuid, dispositivos text[])
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
BEGIN
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 5 THEN
   RAISE EXCEPTION 'Limite invalido.' USING ERRCODE='22023';
 END IF;
 -- Una ejecucion interrumpida puede haber enviado el mensaje: no duplicarla.
 UPDATE public.envios_gobernanza en SET estado='error',proximo_intento=NULL,
   ultimo_error='Resultado FCM incierto: requiere revision.'
 WHERE en.canal='push' AND en.estado='procesando' AND en.proximo_intento<=clock_timestamp();
 RETURN QUERY
 WITH elegibles AS (
   SELECT en.id_envio FROM public.envios_gobernanza en
   WHERE en.canal='push' AND en.estado IN ('pendiente','error') AND en.intentos<3
      AND en.proximo_intento<=clock_timestamp()
   ORDER BY en.fecha_creacion,en.id_envio LIMIT p_limite FOR UPDATE SKIP LOCKED
 ), reclamados AS (
   UPDATE public.envios_gobernanza en SET estado='procesando',intentos=en.intentos+1,
     fecha_ultimo_intento=clock_timestamp(),proximo_intento=clock_timestamp()+interval '5 minutes',ultimo_error=NULL
   FROM elegibles el WHERE en.id_envio=el.id_envio RETURNING en.*
 )
 SELECT r.id_envio,r.intentos,e.id_solicitud,
   CASE WHEN p.activo IS TRUE THEN ARRAY(
     SELECT DISTINCT btrim(d.token_fcm::text) FROM public.dispositivos_fcm d
     WHERE d.id_usuario=r.id_destinatario AND btrim(d.token_fcm::text) ~ '^[A-Za-z0-9_-]{22}$'
     ORDER BY btrim(d.token_fcm::text)
   ) ELSE ARRAY[]::text[] END
 FROM reclamados r JOIN public.eventos_gobernanza e ON e.id_evento=r.id_evento
 JOIN public.perfiles_usuario p ON p.id_usuario=r.id_destinatario;
END $_$;


ALTER FUNCTION public.reclamar_push_gobernanza(p_limite integer) OWNER TO postgres;

--
-- Name: reclamo_fcm_vigente(uuid, uuid, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.reclamo_fcm_vigente(p_id_incidencia uuid, p_id_notificacion uuid, p_id_reclamo uuid) RETURNS boolean
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$

    SELECT EXISTS (

        SELECT 1

        FROM public.sincronizaciones_incidencias s

        WHERE s.id_sincronizacion = p_id_reclamo

          AND s.id_incidencia = p_id_incidencia

          AND s.servicio = 'fcm'

          AND s.estado = 'reclamado'

          AND s.datos_enviados->>'id_notificacion'
              = p_id_notificacion::text

          AND s.fecha_envio >
              clock_timestamp() - interval '10 minutes'


          -- La reclamacion debe ser la mas reciente
          -- de esta notificacion.

          AND s.id_sincronizacion = (

              SELECT x.id_sincronizacion

              FROM public.sincronizaciones_incidencias x

              WHERE x.id_incidencia = p_id_incidencia

                AND x.servicio = 'fcm'

                AND x.estado = 'reclamado'

                AND x.datos_enviados->>'id_notificacion'
                    = p_id_notificacion::text

              ORDER BY

                  x.reintentos DESC,

                  x.fecha_envio DESC NULLS LAST,

                  x.id_sincronizacion DESC

              LIMIT 1

          )


          -- Reutilizar las protecciones del SQL 72.

          AND public.incidencia_fcm_disponible(

              p_id_incidencia,

              p_id_notificacion

          )

    );

$$;


ALTER FUNCTION public.reclamo_fcm_vigente(p_id_incidencia uuid, p_id_notificacion uuid, p_id_reclamo uuid) OWNER TO postgres;

--
-- Name: registrar_animal_con_foto(uuid, uuid, text, text, text, text, text, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registrar_animal_con_foto(p_usuario uuid, p_id_animal uuid, p_nombre text, p_especie text, p_raza text, p_sexo text, p_descripcion text, p_url_fotografia text, p_public_id text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_propietario uuid;
BEGIN
  PERFORM privado.exigir_rol_animal(p_usuario,ARRAY[1,2,3]::smallint[]);
  PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_id_animal::text,0));
  SELECT registrado_por INTO v_propietario FROM public.animales WHERE id_animal=p_id_animal;
  IF FOUND THEN
    IF v_propietario IS DISTINCT FROM p_usuario THEN
      RAISE EXCEPTION 'Identificador ya utilizado.' USING ERRCODE='42501';
    END IF;
    PERFORM privado.proteger_animal_escritura(
      p_id_animal,
      false
    );

    RETURN p_id_animal;
  END IF;
  IF p_nombre IS NULL OR length(btrim(p_nombre)) NOT BETWEEN 1 AND 100 OR
     p_especie IS NULL OR p_especie NOT IN ('Perro','Gato') OR
     p_sexo IS NULL OR p_sexo NOT IN ('Macho','Hembra','No identificado') OR
     length(coalesce(p_raza,''))>100 OR length(coalesce(p_descripcion,''))>2000 OR
     p_id_animal IS NULL OR p_url_fotografia IS NULL OR
     p_url_fotografia !~ '^https://res\.cloudinary\.com/[A-Za-z0-9_-]+/image/upload/' OR
     p_public_id IS DISTINCT FROM ('patitas_espoch/animales/'||p_usuario::text||'/'||p_id_animal::text)
  THEN RAISE EXCEPTION 'Revisa los datos basicos y la fotografia.' USING ERRCODE='22023'; END IF;
  INSERT INTO public.animales(id_animal,identificador,nombre,especie,raza,sexo,caracteristicas_fisicas,registrado_por)
  VALUES(p_id_animal,'PAT-'||p_id_animal::text,btrim(p_nombre),p_especie,nullif(btrim(p_raza),''),p_sexo,nullif(btrim(p_descripcion),''),p_usuario);
  INSERT INTO public.fotografias(id_animal,url_fotografia,public_id_cloudinary,subida_por)
  VALUES(p_id_animal,p_url_fotografia,p_public_id,p_usuario);
  RETURN p_id_animal;
END $$;


ALTER FUNCTION public.registrar_animal_con_foto(p_usuario uuid, p_id_animal uuid, p_nombre text, p_especie text, p_raza text, p_sexo text, p_descripcion text, p_url_fotografia text, p_public_id text) OWNER TO postgres;

--
-- Name: registrar_avistamiento_con_foto(uuid, uuid, uuid, double precision, double precision, numeric, timestamp with time zone, text, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registrar_avistamiento_con_foto(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text, p_url_fotografia text, p_public_id text) RETURNS uuid
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  IF p_url_fotografia IS NULL
     OR p_url_fotografia !~ '^https://res\.cloudinary\.com/[A-Za-z0-9_-]+/image/upload/'
     OR p_public_id IS DISTINCT FROM ('patitas_espoch/avistamientos/' || p_usuario::text || '/' || p_id_avistamiento::text) THEN
    RAISE EXCEPTION 'Fotografia no valida.' USING ERRCODE = '22023';
  END IF;
  PERFORM public.preparar_avistamiento(p_usuario, p_id_avistamiento, p_id_animal,
    p_latitud, p_longitud, p_precision_gps_m, p_fecha_avistamiento, p_observaciones);
  IF EXISTS (SELECT 1 FROM public.fotografias WHERE id_avistamiento = p_id_avistamiento) THEN
    RETURN p_id_avistamiento;
  END IF;
  -- Esquema real verificado: id_animal es anulable. Asociar la foto al
  -- avistamiento mantiene separada la fotografia principal de la ficha.
  INSERT INTO public.fotografias (id_animal, id_avistamiento, url_fotografia, public_id_cloudinary, subida_por)
    VALUES (NULL, p_id_avistamiento, p_url_fotografia, p_public_id, p_usuario);
  RETURN p_id_avistamiento;
END $$;


ALTER FUNCTION public.registrar_avistamiento_con_foto(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text, p_url_fotografia text, p_public_id text) OWNER TO postgres;

--
-- Name: registrar_dispositivo_fcm(text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registrar_dispositivo_fcm(p_token_fcm text, p_tipo_dispositivo text DEFAULT 'android'::text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_usuario uuid := auth.uid();
  v_token text := btrim(coalesce(p_token_fcm, ''));
  v_tipo text := lower(btrim(coalesce(p_tipo_dispositivo, 'android')));
  v_id_dispositivo uuid;
  v_ahora timestamptz := clock_timestamp();
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Debes iniciar sesion para registrar el dispositivo de notificaciones.'
      USING ERRCODE = '42501';
  END IF;

  -- Verifica cuenta activa y rol oficial (1, 2 o 3) con bloqueo FOR SHARE.
  PERFORM privado.exigir_rol_animal(v_usuario, ARRAY[1, 2, 3]::smallint[]);

  IF char_length(v_token) < 8 OR char_length(v_token) > 512 OR v_token ~ '\s' THEN
    RAISE EXCEPTION 'El identificador de instalacion del dispositivo no es valido.'
      USING ERRCODE = '22023';
  END IF;

  IF v_tipo NOT IN ('android', 'ios', 'web') THEN
    v_tipo := 'android';
  END IF;

  INSERT INTO public.dispositivos_fcm (
    id_usuario,
    token_fcm,
    tipo_dispositivo,
    fecha_registro
  ) VALUES (
    v_usuario,
    v_token,
    v_tipo,
    v_ahora
  )
  ON CONFLICT (token_fcm) DO UPDATE
    SET id_usuario = EXCLUDED.id_usuario,
        tipo_dispositivo = EXCLUDED.tipo_dispositivo,
        fecha_registro = EXCLUDED.fecha_registro
  RETURNING id_dispositivo INTO v_id_dispositivo;

  RETURN jsonb_build_object(
    'id_dispositivo', v_id_dispositivo,
    'id_usuario', v_usuario,
    'tipo_dispositivo', v_tipo,
    'vinculado', true
  );
END $$;


ALTER FUNCTION public.registrar_dispositivo_fcm(p_token_fcm text, p_tipo_dispositivo text) OWNER TO postgres;

--
-- Name: registrar_incidencia(uuid, uuid, text, text, double precision, double precision, uuid); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registrar_incidencia(p_id_incidencia uuid, p_id_animal uuid, p_tipo text, p_descripcion text, p_latitud double precision DEFAULT NULL::double precision, p_longitud double precision DEFAULT NULL::double precision, p_id_avistamiento uuid DEFAULT NULL::uuid) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_usuario uuid := auth.uid();
  v_rol smallint;
  v_tipo text := lower(btrim(coalesce(p_tipo, '')));
  v_descripcion text := btrim(coalesce(p_descripcion, ''));
  v_ubicacion extensions.geometry := NULL;
  v_id_zona uuid := NULL;
  v_ahora timestamptz := clock_timestamp();
  v_existente public.incidencias%ROWTYPE;
  v_lat_existente double precision;
  v_lon_existente double precision;
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Debes iniciar sesion para reportar una incidencia.'
      USING ERRCODE = '42501';
  END IF;

  -- Comprueba cuenta activa y rol oficial (1, 2 o 3) con bloqueo FOR SHARE.
  v_rol := privado.exigir_rol_animal(v_usuario, ARRAY[1, 2, 3]::smallint[]);

  IF p_id_incidencia IS NULL OR p_id_animal IS NULL THEN
    RAISE EXCEPTION 'Selecciona el animal relacionado con la incidencia.'
      USING ERRCODE = '22023';
  END IF;

  IF v_tipo NOT IN ('herido', 'desorientado', 'fuera_zona', 'atencion', 'comportamiento') THEN
    RAISE EXCEPTION 'Selecciona un tipo de incidencia valido.'
      USING ERRCODE = '22023';
  END IF;

  IF char_length(v_descripcion) NOT BETWEEN 5 AND 2000 THEN
    RAISE EXCEPTION 'Describe la incidencia usando entre 5 y 2000 caracteres.'
      USING ERRCODE = '22023';
  END IF;

  IF (p_latitud IS NULL) <> (p_longitud IS NULL) THEN
    RAISE EXCEPTION 'Las coordenadas de ubicacion estan incompletas.'
      USING ERRCODE = '22023';
  END IF;

  IF p_latitud IS NOT NULL AND p_longitud IS NOT NULL THEN
    IF p_latitud::text IN ('NaN', 'Infinity', '-Infinity')
       OR p_longitud::text IN ('NaN', 'Infinity', '-Infinity')
       OR p_latitud NOT BETWEEN -90.0 AND 90.0
       OR p_longitud NOT BETWEEN -180.0 AND 180.0
       OR (p_latitud = 0.0 AND p_longitud = 0.0) THEN
      RAISE EXCEPTION 'Las coordenadas de la incidencia no son validas.'
        USING ERRCODE = '22023';
    END IF;
    v_ubicacion := extensions.ST_SetSRID(
      extensions.ST_MakePoint(p_longitud, p_latitud),
      4326
    );
  END IF;

  -- Serializa por UUID de incidencia para garantizar idempotencia ante reintentos.
  PERFORM pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_id_incidencia::text, 0)
  );

  SELECT * INTO v_existente
  FROM public.incidencias
  WHERE id_incidencia = p_id_incidencia
  FOR SHARE;

  IF FOUND THEN
    IF v_existente.id_usuario_reporta IS DISTINCT FROM v_usuario THEN
      RAISE EXCEPTION 'El identificador de la incidencia no esta disponible.'
        USING ERRCODE = '42501';
    END IF;

    v_lat_existente := CASE
      WHEN v_existente.ubicacion IS NULL THEN NULL
      ELSE extensions.ST_Y(v_existente.ubicacion::extensions.geometry)::double precision
    END;
    v_lon_existente := CASE
      WHEN v_existente.ubicacion IS NULL THEN NULL
      ELSE extensions.ST_X(v_existente.ubicacion::extensions.geometry)::double precision
    END;

    IF v_existente.id_animal IS DISTINCT FROM p_id_animal
       OR v_existente.tipo IS DISTINCT FROM v_tipo
       OR v_existente.descripcion IS DISTINCT FROM v_descripcion
       OR v_existente.id_avistamiento IS DISTINCT FROM p_id_avistamiento
       OR v_lat_existente IS DISTINCT FROM p_latitud
       OR v_lon_existente IS DISTINCT FROM p_longitud THEN
      RAISE EXCEPTION 'El identificador ya corresponde a otra incidencia.'
        USING ERRCODE = '22023';
    END IF;
    PERFORM privado.proteger_incidencia_escritura(
      p_id_incidencia
    );

    RETURN privado.incidencia_json(p_id_incidencia);
  END IF;

  -- Nuevas incidencias requieren una ficha activa (bloqueo FOR SHARE contra archivo concurrente).
  PERFORM 1
    FROM public.animales a
    WHERE a.id_animal = p_id_animal
      AND a.activo IS TRUE
    FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'No se puede registrar una incidencia sobre una ficha archivada o no disponible.'
      USING ERRCODE = '22023';
  END IF;

  IF p_id_avistamiento IS NOT NULL THEN
    SELECT v.id_zona_detectada INTO v_id_zona
    FROM public.avistamientos v
    JOIN public.animales a ON a.id_animal = v.id_animal
    WHERE v.id_avistamiento = p_id_avistamiento
      AND v.id_animal = p_id_animal
      AND a.activo IS TRUE
      AND (v.id_usuario = v_usuario OR v_rol IN (2, 3));
    IF NOT FOUND THEN
      RAISE EXCEPTION 'El avistamiento asociado no esta disponible o no corresponde al animal seleccionado.'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  IF v_ubicacion IS NOT NULL
     AND to_regprocedure('privado.clasificar_geocercas_rf11(extensions.geometry)') IS NOT NULL THEN
    SELECT coalesce(c.id_sector, c.id_campus)
      INTO v_id_zona
      FROM privado.clasificar_geocercas_rf11(v_ubicacion) c;
  END IF;

  INSERT INTO public.incidencias (
    id_incidencia,
    id_animal,
    id_avistamiento,
    id_usuario_reporta,
    id_usuario_responsable,
    id_zona,
    tipo,
    descripcion,
    ubicacion,
    estado,
    fecha_registro,
    fecha_actualizacion,
    fecha_resolucion
  ) VALUES (
    p_id_incidencia,
    p_id_animal,
    p_id_avistamiento,
    v_usuario,
    NULL,
    v_id_zona,
    v_tipo,
    v_descripcion,
    v_ubicacion,
    'reportada',
    v_ahora,
    v_ahora,
    NULL
  );

  INSERT INTO public.historial_estados_incidencias (
    id_incidencia,
    estado_anterior,
    estado_nuevo,
    cambiado_por,
    fecha_cambio
  ) VALUES (
    p_id_incidencia,
    NULL,
    'reportada',
    v_usuario,
    v_ahora
  );

  RETURN privado.incidencia_json(p_id_incidencia);
END;
$$;


ALTER FUNCTION public.registrar_incidencia(p_id_incidencia uuid, p_id_animal uuid, p_tipo text, p_descripcion text, p_latitud double precision, p_longitud double precision, p_id_avistamiento uuid) OWNER TO postgres;

--
-- Name: registrar_reevaluacion_comportamiento(uuid, uuid, text, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.registrar_reevaluacion_comportamiento(p_id_reevaluacion uuid, p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_re public.reevaluaciones_comportamiento%ROWTYPE;
  v_estado_anterior text;
  v_descripcion_anterior text;
  v_recomendaciones_anteriores text;
BEGIN
  PERFORM privado.exigir_rol_animal(auth.uid(), ARRAY[2]::smallint[]);
  IF p_estado IS NULL OR p_estado NOT IN ('favorable','desfavorable') OR
      length(btrim(coalesce(p_descripcion,''))) NOT BETWEEN 1 AND 2000 OR
      length(coalesce(p_recomendaciones,'')) > 2000 THEN
    RAISE EXCEPTION 'Completa una reevaluacion favorable o desfavorable.'
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_re
  FROM public.reevaluaciones_comportamiento r
  WHERE r.id_reevaluacion = p_id_reevaluacion
  FOR UPDATE;
  IF NOT FOUND OR v_re.estado IS DISTINCT FROM 'en_revision' OR
      v_re.id_usuario_revisor IS DISTINCT FROM auth.uid() OR
      v_re.id_animal IS DISTINCT FROM p_id_animal THEN
    RAISE EXCEPTION 'La reevaluacion no corresponde a tu cuenta o al animal.'
      USING ERRCODE = '42501';
  END IF;

  -- Mantener el orden de bloqueo de la RPC original: animal, conducta.
  -- Así se evita que una evaluación simultánea altere el historial capturado.
  PERFORM 1 FROM public.animales a
  WHERE a.id_animal = p_id_animal FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'El animal no existe.' USING ERRCODE = '22023';
  END IF;

  -- Capturar datos anteriores antes de modificar la conducta.
  SELECT c.estado_validacion, c.descripcion, c.recomendaciones
    INTO v_estado_anterior, v_descripcion_anterior, v_recomendaciones_anteriores
  FROM public.comportamientos c
  WHERE c.id_animal = p_id_animal
  FOR UPDATE;

  -- Conserva las mismas reglas y cálculos de la evaluación existente.
  PERFORM public.validar_comportamiento_animal(
    p_id_animal, p_estado, p_descripcion, coalesce(p_recomendaciones, '')
  );

  INSERT INTO public.historial_reevaluaciones_comportamiento (
    id_reevaluacion, id_animal,
    estado_anterior, descripcion_anterior, recomendaciones_anteriores,
    estado_nuevo, descripcion_nueva, recomendaciones_nuevas, registrado_por
  ) VALUES (
    p_id_reevaluacion, p_id_animal,
    v_estado_anterior, v_descripcion_anterior, v_recomendaciones_anteriores,
    p_estado, btrim(p_descripcion), nullif(btrim(coalesce(p_recomendaciones,'')),''),
    auth.uid()
  );

  UPDATE public.reevaluaciones_comportamiento
  SET estado = 'resuelto', necesita_nueva_evaluacion = true,
      observaciones = btrim(p_descripcion),
      fecha_actualizacion = now(), fecha_resolucion = now()
  WHERE id_reevaluacion = p_id_reevaluacion;
END;
$$;


ALTER FUNCTION public.registrar_reevaluacion_comportamiento(p_id_reevaluacion uuid, p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text) OWNER TO postgres;

--
-- Name: resolver_reevaluacion_sin_nueva_evaluacion(uuid, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.resolver_reevaluacion_sin_nueva_evaluacion(p_id_reevaluacion uuid, p_observaciones text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_re public.reevaluaciones_comportamiento%ROWTYPE;
BEGIN
  -- Esta validación existente exige personal autorizado activo (rol 2).
  PERFORM privado.exigir_rol_animal(auth.uid(), ARRAY[2]::smallint[]);
  IF length(btrim(coalesce(p_observaciones,''))) NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'Escribe una justificacion de hasta 2000 caracteres.'
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_re
  FROM public.reevaluaciones_comportamiento r
  WHERE r.id_reevaluacion = p_id_reevaluacion
  FOR UPDATE;
  IF NOT FOUND OR v_re.estado IS DISTINCT FROM 'en_revision' OR
      v_re.id_usuario_revisor IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'La reevaluacion no esta asignada a tu cuenta o ya fue resuelta.'
      USING ERRCODE = '42501';
  END IF;

  UPDATE public.reevaluaciones_comportamiento
  SET estado = 'resuelto', necesita_nueva_evaluacion = false,
      observaciones = btrim(p_observaciones),
      fecha_actualizacion = now(), fecha_resolucion = now()
  WHERE id_reevaluacion = p_id_reevaluacion;
END;
$$;


ALTER FUNCTION public.resolver_reevaluacion_sin_nueva_evaluacion(p_id_reevaluacion uuid, p_observaciones text) OWNER TO postgres;

--
-- Name: retirar_rol_usuario(uuid, smallint); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.retirar_rol_usuario(p_id_usuario uuid, p_id_rol smallint) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
DECLARE
  v_actor uuid := auth.uid();
  v_rol_actor smallint;
  v_rol_actual smallint;
  v_activo boolean;
  v_correo text;
  v_es_admin_destino boolean;
  v_tenia_rol boolean;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  PERFORM p.id_usuario
  FROM public.perfiles_usuario p
  WHERE p.id_usuario IN (v_actor, p_id_usuario)
  ORDER BY p.id_usuario
  FOR UPDATE;

  SELECT p.id_rol INTO v_rol_actor
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = v_actor AND p.activo IS TRUE;

  IF v_rol_actor IS DISTINCT FROM 3::smallint THEN
    RAISE EXCEPTION 'Solo un administrador activo puede gestionar roles.' USING ERRCODE = '42501';
  END IF;

  IF p_id_usuario IS NULL OR p_id_usuario = v_actor OR p_id_rol IS NULL OR p_id_rol NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'No se puede modificar el propio rol o el rol solicitado no es valido.' USING ERRCODE = '22023';
  END IF;

  IF p_id_rol = 1::smallint THEN
    RAISE EXCEPTION 'El rol usuario general es obligatorio y no puede retirarse.'
      USING ERRCODE = '22023';
  END IF;

  IF p_id_rol = 3::smallint THEN
    RAISE EXCEPTION 'El retiro del rol administrador requiere el procedimiento de gobernanza administrativa.'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.id_rol, p.activo
    INTO v_rol_actual, v_activo
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = p_id_usuario;

  SELECT u.email INTO v_correo
  FROM auth.users u
  WHERE u.id = p_id_usuario
  FOR SHARE;

  IF v_rol_actual IS NULL OR v_activo IS DISTINCT FROM true OR
     v_correo IS NULL OR lower(v_correo) !~ '^[^@\s]+@espoch\.edu\.ec$' THEN
    RAISE EXCEPTION 'El destino debe ser una cuenta institucional activa.' USING ERRCODE = '22023';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.usuario_roles ur
    WHERE ur.id_usuario = p_id_usuario AND ur.id_rol = 3::smallint AND ur.activo IS TRUE
  ) INTO v_es_admin_destino;

  IF v_es_admin_destino THEN
    RAISE EXCEPTION 'No se pueden modificar directamente los roles de otro administrador.'
      USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.usuario_roles ur
    WHERE ur.id_usuario = p_id_usuario AND ur.id_rol = p_id_rol AND ur.activo IS TRUE
  ) INTO v_tenia_rol;

  IF v_tenia_rol THEN
    UPDATE public.usuario_roles
       SET activo = false
     WHERE id_usuario = p_id_usuario
       AND id_rol = p_id_rol;

    INSERT INTO public.usuario_roles (id_usuario, id_rol, asignado_por, activo)
    VALUES (p_id_usuario, 1::smallint, v_actor, true)
    ON CONFLICT (id_usuario, id_rol) DO UPDATE SET activo = true;

    IF v_rol_actual = p_id_rol THEN
      UPDATE public.perfiles_usuario
         SET id_rol = 1::smallint
       WHERE id_usuario = p_id_usuario;
    END IF;

    INSERT INTO public.bitacora_cambio_roles (
      id_administrador, id_usuario_afectado, rol_anterior, rol_nuevo, fecha_cambio, accion
    ) VALUES (
      v_actor, p_id_usuario, p_id_rol, 1::smallint, now(), 'retiro'
    );
  END IF;

  RETURN privado.usuario_administracion_json(p_id_usuario);
END;
$_$;


ALTER FUNCTION public.retirar_rol_usuario(p_id_usuario uuid, p_id_rol smallint) OWNER TO postgres;

--
-- Name: revisar_registro_animal(uuid, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.revisar_registro_animal(p_id_animal uuid, p_resultado text, p_observacion text DEFAULT ''::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM privado.exigir_rol_animal(auth.uid(),ARRAY[3]::smallint[]);
  IF p_resultado IS NULL OR p_resultado NOT IN ('aprobada','rechazada') OR
     length(coalesce(p_observacion,''))>2000 OR
     (p_resultado='rechazada' AND length(btrim(coalesce(p_observacion,'')))=0)
  THEN RAISE EXCEPTION 'Indica el resultado y una observacion para rechazar.' USING ERRCODE='22023'; END IF;
  UPDATE public.animales SET revision_administrativa=p_resultado,revisado_por=auth.uid(),
    fecha_revision=now(),observacion_revision=nullif(btrim(p_observacion),'')
  WHERE id_animal=p_id_animal;
  IF NOT FOUND THEN RAISE EXCEPTION 'Animal no encontrado.' USING ERRCODE='22023'; END IF;
END $$;


ALTER FUNCTION public.revisar_registro_animal(p_id_animal uuid, p_resultado text, p_observacion text) OWNER TO postgres;

--
-- Name: rls_auto_enable(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.rls_auto_enable() RETURNS event_trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'pg_catalog'
    AS $$
DECLARE
  cmd record;
  tbl name;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        SELECT c.relname INTO tbl FROM pg_catalog.pg_class c WHERE c.oid = cmd.objid;
        EXECUTE format('alter table if exists %I.%I enable row level security', cmd.schema_name, tbl);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


ALTER FUNCTION public.rls_auto_enable() OWNER TO postgres;

--
-- Name: seleccionar_rol_activo(smallint); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.seleccionar_rol_activo(p_id_rol smallint) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_usuario uuid := auth.uid();
  v_activo boolean;
  v_tiene_rol boolean;
BEGIN
  IF v_usuario IS NULL THEN
    RAISE EXCEPTION 'Se requiere una sesion.' USING ERRCODE = '42501';
  END IF;

  IF p_id_rol IS NULL OR p_id_rol NOT IN (1, 2, 3) THEN
    RAISE EXCEPTION 'El rol solicitado no es valido.' USING ERRCODE = '22023';
  END IF;

  SELECT p.activo
    INTO v_activo
  FROM public.perfiles_usuario p
  WHERE p.id_usuario = v_usuario
  FOR UPDATE;

  IF v_activo IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'Tu cuenta institucional esta inactiva.' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.usuario_roles ur
    WHERE ur.id_usuario = v_usuario
      AND ur.id_rol = p_id_rol
      AND ur.activo IS TRUE
  ) INTO v_tiene_rol;

  IF NOT v_tiene_rol THEN
    RAISE EXCEPTION 'No tienes asignado el rol solicitado.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.perfiles_usuario
     SET id_rol = p_id_rol
   WHERE id_usuario = v_usuario;

  RETURN public.obtener_mis_roles_asignados();
END;
$$;


ALTER FUNCTION public.seleccionar_rol_activo(p_id_rol smallint) OWNER TO postgres;

--
-- Name: validar_comportamiento_animal(uuid, text, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.validar_comportamiento_animal(p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text DEFAULT ''::text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
BEGIN
  PERFORM privado.exigir_rol_animal(auth.uid(),ARRAY[2]::smallint[]);
  IF p_estado IS NULL OR p_estado NOT IN ('pendiente','favorable','desfavorable') OR
     length(coalesce(p_descripcion,''))>2000 OR length(coalesce(p_recomendaciones,''))>2000 OR
     (p_estado<>'pendiente' AND length(btrim(coalesce(p_descripcion,'')))=0)
  THEN RAISE EXCEPTION 'Completa la evaluacion de comportamiento.' USING ERRCODE='22023'; END IF;
  PERFORM 1 FROM public.animales WHERE id_animal=p_id_animal FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Animal no encontrado.' USING ERRCODE='22023'; END IF;
  INSERT INTO public.comportamientos(id_animal,descripcion,recomendaciones,estado_validacion,actualizado_por,fecha_actualizacion)
  VALUES(p_id_animal,nullif(btrim(p_descripcion),''),nullif(btrim(p_recomendaciones),''),p_estado,auth.uid(),now())
  ON CONFLICT(id_animal) DO UPDATE SET descripcion=EXCLUDED.descripcion,recomendaciones=EXCLUDED.recomendaciones,
    estado_validacion=EXCLUDED.estado_validacion,actualizado_por=EXCLUDED.actualizado_por,fecha_actualizacion=EXCLUDED.fecha_actualizacion;
END $$;


ALTER FUNCTION public.validar_comportamiento_animal(p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text) OWNER TO postgres;

--
-- Name: validar_correo_espoch(jsonb); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.validar_correo_espoch(event jsonb) RETURNS jsonb
    LANGUAGE plpgsql STABLE
    SET search_path TO ''
    AS $$
DECLARE
    correo text;
BEGIN
    correo := lower(trim(coalesce(event->'user'->>'email', '')));

    IF split_part(correo, '@', 2) <> 'espoch.edu.ec'
       OR split_part(correo, '@', 1) = ''
       OR split_part(correo, '@', 3) <> '' THEN

        RETURN jsonb_build_object(
            'error', jsonb_build_object(
                'http_code', 403,
                'message', 'Solo se permiten correos institucionales de la ESPOCH.'
            )
        );
    END IF;

    RETURN '{}'::jsonb;
END;
$$;


ALTER FUNCTION public.validar_correo_espoch(event jsonb) OWNER TO postgres;

--
-- Name: validar_vacunacion_animal(uuid, text, text, uuid, text, date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.validar_vacunacion_animal(p_id_animal uuid, p_estado text, p_observaciones text DEFAULT ''::text, p_id_vacunacion uuid DEFAULT NULL::uuid, p_nombre_vacuna text DEFAULT NULL::text, p_fecha date DEFAULT NULL::date, p_proxima_dosis date DEFAULT NULL::date) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE
  v_id_vacuna smallint;
BEGIN
  -- Exclusivo para personal_autorizado (rol 2 activo)
  PERFORM privado.exigir_rol_animal(auth.uid(), ARRAY[2]::smallint[]);

  IF p_estado IS NULL
     OR p_estado NOT IN ('pendiente', 'favorable', 'desfavorable')
     OR length(coalesce(p_observaciones, '')) > 2000
     OR (p_estado = 'desfavorable' AND length(btrim(coalesce(p_observaciones, ''))) = 0) THEN
    RAISE EXCEPTION 'Revisa la evaluacion de vacunacion.'
      USING ERRCODE = '22023';
  END IF;

  PERFORM 1
  FROM public.animales
  WHERE id_animal = p_id_animal
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Animal no encontrado.'
      USING ERRCODE = '22023';
  END IF;

  IF nullif(btrim(p_nombre_vacuna), '') IS NOT NULL
     OR p_id_vacunacion IS NOT NULL
     OR p_fecha IS NOT NULL
     OR p_proxima_dosis IS NOT NULL THEN

    IF length(btrim(coalesce(p_nombre_vacuna, ''))) NOT BETWEEN 1 AND 120 THEN
      RAISE EXCEPTION 'Indica el nombre de la vacuna.'
        USING ERRCODE = '22023';
    END IF;

    IF p_fecha IS NULL AND p_proxima_dosis IS NULL THEN
      RAISE EXCEPTION 'Indica la fecha de aplicacion o la fecha programada de la vacuna.'
        USING ERRCODE = '22023';
    END IF;

    -- Modalidad A: Vacuna aplicada (p_fecha NOT NULL)
    IF p_fecha IS NOT NULL THEN
      IF p_fecha > current_date THEN
        RAISE EXCEPTION 'Indica una fecha de aplicacion valida, sin usar fechas futuras.'
          USING ERRCODE = '22023';
      END IF;

      IF p_proxima_dosis IS NOT NULL AND p_proxima_dosis <= p_fecha THEN
        RAISE EXCEPTION 'La fecha de la proxima dosis debe ser posterior a la fecha de aplicacion.'
          USING ERRCODE = '22023';
      END IF;
    ELSE
      -- Modalidad B: Programar vacuna (p_fecha IS NULL y p_proxima_dosis NOT NULL)
      IF p_proxima_dosis <= current_date THEN
        RAISE EXCEPTION 'La fecha para programar una vacuna debe ser futura.'
          USING ERRCODE = '22023';
      END IF;
    END IF;

    INSERT INTO public.vacunas(nombre)
    VALUES (btrim(p_nombre_vacuna))
    ON CONFLICT (nombre) DO NOTHING;

    SELECT id_vacuna
      INTO v_id_vacuna
      FROM public.vacunas
     WHERE nombre = btrim(p_nombre_vacuna);

    IF p_id_vacunacion IS NULL THEN
      INSERT INTO public.vacunaciones(
        id_animal,
        id_vacuna,
        fecha_aplicacion,
        proxima_dosis,
        observaciones,
        registrado_por
      ) VALUES (
        p_id_animal,
        v_id_vacuna,
        p_fecha,
        p_proxima_dosis,
        nullif(btrim(p_observaciones), ''),
        auth.uid()
      );
    ELSE
      UPDATE public.vacunaciones
         SET id_vacuna = v_id_vacuna,
             fecha_aplicacion = p_fecha,
             proxima_dosis = p_proxima_dosis,
             observaciones = nullif(btrim(p_observaciones), ''),
             actualizado_por = auth.uid(),
             fecha_actualizacion = now()
       WHERE id_vacunacion = p_id_vacunacion
         AND id_animal = p_id_animal;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'La vacunacion no pertenece a esta ficha.'
          USING ERRCODE = '22023';
      END IF;
    END IF;
  END IF;

  -- Solo las vacunas realmente aplicadas (fecha_aplicacion IS NOT NULL) permiten validar como favorable.
  IF p_estado = 'favorable'
     AND NOT EXISTS (
       SELECT 1
       FROM public.vacunaciones
       WHERE id_animal = p_id_animal
         AND fecha_aplicacion IS NOT NULL
     ) THEN
    RAISE EXCEPTION 'Registra o verifica al menos una vacuna aplicada antes de validar.'
      USING ERRCODE = '22023';
  END IF;

  UPDATE public.animales
     SET estado_vacunacion = p_estado,
         vacunacion_validada_por = CASE WHEN p_estado = 'pendiente' THEN NULL ELSE auth.uid() END,
         fecha_validacion_vacunacion = CASE WHEN p_estado = 'pendiente' THEN NULL ELSE now() END,
         observacion_vacunacion = nullif(btrim(p_observaciones), '')
   WHERE id_animal = p_id_animal;
END $$;


ALTER FUNCTION public.validar_vacunacion_animal(p_id_animal uuid, p_estado text, p_observaciones text, p_id_vacunacion uuid, p_nombre_vacuna text, p_fecha date, p_proxima_dosis date) OWNER TO postgres;

--
-- Name: votar_solicitud_gobernanza(uuid, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.votar_solicitud_gobernanza(p_id uuid, p_voto text) RETURNS text
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
DECLARE v_actor uuid;
BEGIN
 PERFORM privado.bloquear_administradores_activos(NULL);
 v_actor:=privado.gobernanza_usuario_sesion();
 PERFORM 1 FROM public.perfiles_usuario WHERE id_usuario=v_actor FOR SHARE;
 -- Aprobar no ejecuta cambios directamente: el procesador de servidor lo hace.
 RETURN privado.gobernanza_votar(v_actor,p_id,p_voto);
END $$;


ALTER FUNCTION public.votar_solicitud_gobernanza(p_id uuid, p_voto text) OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: configuracion_envio_telegram; Type: TABLE; Schema: privado; Owner: postgres
--

CREATE TABLE privado.configuracion_envio_telegram (
    id smallint NOT NULL,
    habilitado boolean DEFAULT false NOT NULL,
    desde timestamp with time zone,
    CONSTRAINT configuracion_envio_telegram_check CHECK (((NOT habilitado) OR (desde IS NOT NULL))),
    CONSTRAINT configuracion_envio_telegram_id_check CHECK ((id = 1))
);


ALTER TABLE privado.configuracion_envio_telegram OWNER TO postgres;

--
-- Name: geocercas_rf11; Type: TABLE; Schema: privado; Owner: postgres
--

CREATE TABLE privado.geocercas_rf11 (
    id_zona uuid NOT NULL,
    sede text NOT NULL,
    codigo text NOT NULL,
    nivel text NOT NULL,
    color text NOT NULL,
    tipo_fuente text NOT NULL,
    CONSTRAINT geocercas_rf11_nivel_check CHECK ((nivel = ANY (ARRAY['campus'::text, 'sector'::text]))),
    CONSTRAINT geocercas_rf11_sede_check CHECK ((sede = ANY (ARRAY['matriz'::text, 'tunshi'::text])))
);


ALTER TABLE privado.geocercas_rf11 OWNER TO postgres;

--
-- Name: animales; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.animales (
    id_animal uuid DEFAULT gen_random_uuid() NOT NULL,
    identificador character varying(60) NOT NULL,
    nombre character varying(100),
    especie character varying(50) NOT NULL,
    caracteristicas_fisicas text,
    observaciones text,
    id_zona_habitual uuid,
    codigo_qr uuid DEFAULT gen_random_uuid(),
    registrado_por uuid,
    activo boolean DEFAULT true NOT NULL,
    fecha_registro timestamp with time zone DEFAULT now() NOT NULL,
    raza character varying(100),
    sexo character varying(20),
    revision_administrativa character varying(20) DEFAULT 'pendiente'::character varying NOT NULL,
    revisado_por uuid,
    fecha_revision timestamp with time zone,
    observacion_revision text,
    estado_vacunacion character varying(20) DEFAULT 'pendiente'::character varying NOT NULL,
    vacunacion_validada_por uuid,
    fecha_validacion_vacunacion timestamp with time zone,
    observacion_vacunacion text,
    zona_habitual_asignada_en timestamp with time zone,
    zona_habitual_asignada_por uuid,
    eliminado boolean DEFAULT false NOT NULL,
    eliminado_por uuid,
    fecha_eliminacion timestamp with time zone,
    motivo_eliminacion text,
    CONSTRAINT animales_eliminacion_consistente CHECK ((((eliminado IS FALSE) AND (eliminado_por IS NULL) AND (fecha_eliminacion IS NULL) AND (motivo_eliminacion IS NULL)) OR ((eliminado IS TRUE) AND (activo IS FALSE) AND (eliminado_por IS NOT NULL) AND (fecha_eliminacion IS NOT NULL) AND (motivo_eliminacion IS NOT NULL) AND (motivo_eliminacion ~ '[^[:space:]]'::text) AND ((char_length(motivo_eliminacion) >= 1) AND (char_length(motivo_eliminacion) <= 500))))),
    CONSTRAINT animales_estados_revision_validos CHECK ((((revision_administrativa)::text = ANY (ARRAY[('pendiente'::character varying)::text, ('aprobada'::character varying)::text, ('rechazada'::character varying)::text])) AND ((estado_vacunacion)::text = ANY (ARRAY[('pendiente'::character varying)::text, ('favorable'::character varying)::text, ('desfavorable'::character varying)::text])) AND ((sexo IS NULL) OR ((sexo)::text = ANY (ARRAY[('Macho'::character varying)::text, ('Hembra'::character varying)::text, ('No identificado'::character varying)::text]))) AND (((revision_administrativa)::text = 'pendiente'::text) OR ((revisado_por IS NOT NULL) AND (fecha_revision IS NOT NULL))) AND (((revision_administrativa)::text <> 'rechazada'::text) OR (length(btrim(COALESCE(observacion_revision, ''::text))) > 0)) AND (((estado_vacunacion)::text = 'pendiente'::text) OR ((vacunacion_validada_por IS NOT NULL) AND (fecha_validacion_vacunacion IS NOT NULL)))))
);


ALTER TABLE public.animales OWNER TO postgres;

--
-- Name: avistamientos; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.avistamientos (
    id_avistamiento uuid DEFAULT gen_random_uuid() NOT NULL,
    id_animal uuid,
    id_usuario uuid NOT NULL,
    id_zona_detectada uuid,
    ubicacion extensions.geometry(Point,4326),
    precision_gps_m numeric,
    dentro_campus boolean,
    fuera_zona_habitual boolean,
    observaciones text,
    fecha_avistamiento timestamp with time zone DEFAULT now() NOT NULL,
    id_campus_detectado uuid,
    id_zona_habitual_referencia uuid
);


ALTER TABLE public.avistamientos OWNER TO postgres;

--
-- Name: bitacora_archivo_animales; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.bitacora_archivo_animales (
    id_registro bigint NOT NULL,
    id_animal uuid NOT NULL,
    archivado_por uuid NOT NULL,
    fecha_archivo timestamp with time zone DEFAULT now() NOT NULL,
    desarchivado_por uuid,
    fecha_desarchivo timestamp with time zone,
    CONSTRAINT bitacora_desarchivo_consistente CHECK ((((desarchivado_por IS NULL) AND (fecha_desarchivo IS NULL)) OR ((desarchivado_por IS NOT NULL) AND (fecha_desarchivo IS NOT NULL))))
);


ALTER TABLE public.bitacora_archivo_animales OWNER TO postgres;

--
-- Name: bitacora_archivo_animales_id_registro_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.bitacora_archivo_animales ALTER COLUMN id_registro ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.bitacora_archivo_animales_id_registro_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: bitacora_cambio_roles; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.bitacora_cambio_roles (
    id_registro bigint NOT NULL,
    id_administrador uuid NOT NULL,
    id_usuario_afectado uuid NOT NULL,
    rol_anterior smallint NOT NULL,
    rol_nuevo smallint NOT NULL,
    fecha_cambio timestamp with time zone DEFAULT now() NOT NULL,
    accion text DEFAULT 'cambio'::text NOT NULL,
    CONSTRAINT chk_bitacora_cambio_roles_accion CHECK ((accion = ANY (ARRAY['cambio'::text, 'asignacion'::text, 'retiro'::text]))),
    CONSTRAINT chk_bitacora_cambio_roles_distintos CHECK ((rol_anterior <> rol_nuevo))
);


ALTER TABLE public.bitacora_cambio_roles OWNER TO postgres;

--
-- Name: bitacora_cambio_roles_id_registro_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.bitacora_cambio_roles ALTER COLUMN id_registro ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.bitacora_cambio_roles_id_registro_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: coincidencias_fotograficas; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.coincidencias_fotograficas (
    id_coincidencia uuid DEFAULT gen_random_uuid() NOT NULL,
    id_avistamiento uuid NOT NULL,
    id_animal_candidato uuid NOT NULL,
    explicacion text,
    estado character varying(20),
    confirmado_por uuid,
    fecha_analisis timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.coincidencias_fotograficas OWNER TO postgres;

--
-- Name: comportamientos; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.comportamientos (
    id_animal uuid NOT NULL,
    descripcion text,
    recomendaciones text,
    actualizado_por uuid,
    fecha_actualizacion timestamp with time zone DEFAULT now() NOT NULL,
    estado_validacion character varying(20) DEFAULT 'pendiente'::character varying NOT NULL,
    CONSTRAINT comportamientos_validacion_valida CHECK ((((estado_validacion)::text = ANY (ARRAY[('pendiente'::character varying)::text, ('favorable'::character varying)::text, ('desfavorable'::character varying)::text])) AND (((estado_validacion)::text = 'pendiente'::text) OR ((actualizado_por IS NOT NULL) AND (length(btrim(COALESCE(descripcion, ''::text))) > 0)))))
);


ALTER TABLE public.comportamientos OWNER TO postgres;

--
-- Name: dispositivos_fcm; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.dispositivos_fcm (
    id_dispositivo uuid DEFAULT gen_random_uuid() NOT NULL,
    id_usuario uuid NOT NULL,
    token_fcm text NOT NULL,
    tipo_dispositivo character varying(20),
    fecha_registro timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.dispositivos_fcm OWNER TO postgres;

--
-- Name: electores_administrativos; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.electores_administrativos (
    id_solicitud uuid NOT NULL,
    id_usuario uuid NOT NULL,
    fecha_registro timestamp with time zone DEFAULT clock_timestamp() NOT NULL
);


ALTER TABLE public.electores_administrativos OWNER TO postgres;

--
-- Name: envios_gobernanza; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.envios_gobernanza (
    id_envio uuid DEFAULT gen_random_uuid() NOT NULL,
    id_evento uuid NOT NULL,
    id_destinatario uuid NOT NULL,
    canal text NOT NULL,
    estado text DEFAULT 'pendiente'::text NOT NULL,
    intentos integer DEFAULT 0 NOT NULL,
    fecha_creacion timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    proximo_intento timestamp with time zone DEFAULT clock_timestamp(),
    fecha_ultimo_intento timestamp with time zone,
    fecha_envio timestamp with time zone,
    referencia_externa text,
    ultimo_error text,
    CONSTRAINT envios_gobernanza_canal_check CHECK ((canal = ANY (ARRAY['aplicacion'::text, 'push'::text, 'correo'::text]))),
    CONSTRAINT envios_gobernanza_check CHECK (((estado <> 'enviado'::text) OR (fecha_envio IS NOT NULL))),
    CONSTRAINT envios_gobernanza_estado_check CHECK ((estado = ANY (ARRAY['pendiente'::text, 'procesando'::text, 'enviado'::text, 'error'::text, 'omitido'::text]))),
    CONSTRAINT envios_gobernanza_intentos_check CHECK ((intentos >= 0))
);


ALTER TABLE public.envios_gobernanza OWNER TO postgres;

--
-- Name: eventos_gobernanza; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.eventos_gobernanza (
    id_evento uuid DEFAULT gen_random_uuid() NOT NULL,
    id_solicitud uuid NOT NULL,
    id_actor uuid,
    tipo_evento text NOT NULL,
    fecha_evento timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    detalles jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT eventos_gobernanza_detalles_check CHECK ((jsonb_typeof(detalles) = 'object'::text)),
    CONSTRAINT eventos_gobernanza_tipo_evento_check CHECK (((char_length(btrim(tipo_evento)) >= 1) AND (char_length(btrim(tipo_evento)) <= 100)))
);


ALTER TABLE public.eventos_gobernanza OWNER TO postgres;

--
-- Name: fotografias; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.fotografias (
    id_fotografia uuid DEFAULT gen_random_uuid() NOT NULL,
    id_animal uuid,
    id_avistamiento uuid,
    url_fotografia text,
    public_id_cloudinary text,
    subida_por uuid,
    fecha_subida timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.fotografias OWNER TO postgres;

--
-- Name: historial_estados_incidencias; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.historial_estados_incidencias (
    id_historial uuid DEFAULT gen_random_uuid() NOT NULL,
    id_incidencia uuid NOT NULL,
    estado_anterior character varying(20),
    estado_nuevo character varying(20) NOT NULL,
    cambiado_por uuid,
    fecha_cambio timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.historial_estados_incidencias OWNER TO postgres;

--
-- Name: historial_reevaluaciones_comportamiento; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.historial_reevaluaciones_comportamiento (
    id_historial uuid DEFAULT gen_random_uuid() NOT NULL,
    id_reevaluacion uuid NOT NULL,
    id_animal uuid NOT NULL,
    estado_anterior text,
    descripcion_anterior text,
    recomendaciones_anteriores text,
    estado_nuevo text NOT NULL,
    descripcion_nueva text NOT NULL,
    recomendaciones_nuevas text,
    registrado_por uuid NOT NULL,
    fecha_registro timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT historial_reevaluaciones_comportamiento_estado_nuevo_check CHECK ((estado_nuevo = ANY (ARRAY['favorable'::text, 'desfavorable'::text])))
);


ALTER TABLE public.historial_reevaluaciones_comportamiento OWNER TO postgres;

--
-- Name: incidencias; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.incidencias (
    id_incidencia uuid DEFAULT gen_random_uuid() NOT NULL,
    id_animal uuid,
    id_avistamiento uuid,
    id_usuario_reporta uuid NOT NULL,
    id_usuario_responsable uuid,
    id_zona uuid,
    tipo character varying(30) NOT NULL,
    descripcion text,
    ubicacion extensions.geometry(Point,4326),
    estado character varying(20) DEFAULT 'reportada'::character varying NOT NULL,
    fecha_registro timestamp with time zone DEFAULT now() NOT NULL,
    fecha_actualizacion timestamp with time zone DEFAULT now() NOT NULL,
    fecha_resolucion timestamp with time zone,
    generada_automaticamente boolean DEFAULT false NOT NULL,
    CONSTRAINT incidencias_automaticas_consistentes CHECK (((generada_automaticamente IS FALSE) OR ((NOT ((tipo)::text IS DISTINCT FROM 'fuera_zona'::text)) AND (id_animal IS NOT NULL) AND (id_avistamiento IS NOT NULL))))
);


ALTER TABLE public.incidencias OWNER TO postgres;

--
-- Name: notificaciones; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.notificaciones (
    id_notificacion uuid DEFAULT gen_random_uuid() NOT NULL,
    id_usuario uuid NOT NULL,
    id_incidencia uuid,
    id_avistamiento uuid,
    titulo character varying(150),
    mensaje text,
    leida boolean DEFAULT false NOT NULL,
    estado_envio character varying(25),
    fecha_envio timestamp with time zone
);


ALTER TABLE public.notificaciones OWNER TO postgres;

--
-- Name: perfiles_usuario; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.perfiles_usuario (
    id_usuario uuid NOT NULL,
    id_rol smallint NOT NULL,
    nombre_completo character varying(150),
    activo boolean DEFAULT true NOT NULL,
    fecha_registro timestamp with time zone DEFAULT now() NOT NULL,
    avatar_id smallint DEFAULT 0 NOT NULL,
    CONSTRAINT perfiles_usuario_avatar_id_check CHECK (((avatar_id >= 0) AND (avatar_id <= 9)))
);


ALTER TABLE public.perfiles_usuario OWNER TO postgres;

--
-- Name: reevaluaciones_comportamiento; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.reevaluaciones_comportamiento (
    id_reevaluacion uuid DEFAULT gen_random_uuid() NOT NULL,
    id_animal uuid NOT NULL,
    id_incidencia uuid NOT NULL,
    id_usuario_revisor uuid,
    estado character varying(20) DEFAULT 'pendiente'::character varying NOT NULL,
    necesita_nueva_evaluacion boolean,
    observaciones text,
    fecha_registro timestamp with time zone DEFAULT now() NOT NULL,
    fecha_actualizacion timestamp with time zone DEFAULT now() NOT NULL,
    fecha_resolucion timestamp with time zone,
    CONSTRAINT reevaluaciones_comportamiento_estado_check CHECK (((estado)::text = ANY (ARRAY[('pendiente'::character varying)::text, ('en_revision'::character varying)::text, ('resuelto'::character varying)::text])))
);


ALTER TABLE public.reevaluaciones_comportamiento OWNER TO postgres;

--
-- Name: registros_interoperabilidad; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.registros_interoperabilidad (
    id_registro uuid DEFAULT gen_random_uuid() NOT NULL,
    servicio character varying(30) NOT NULL,
    operacion character varying(50) NOT NULL,
    entidad_afectada character varying(50),
    id_entidad uuid,
    resultado character varying(20),
    detalle_error text,
    fecha_registro timestamp with time zone DEFAULT now() NOT NULL,
    usuario_relacionado uuid
);


ALTER TABLE public.registros_interoperabilidad OWNER TO postgres;

--
-- Name: roles; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.roles (
    id_rol smallint NOT NULL,
    nombre character varying(40) NOT NULL,
    descripcion text
);


ALTER TABLE public.roles OWNER TO postgres;

--
-- Name: sincronizaciones_incidencias; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.sincronizaciones_incidencias (
    id_sincronizacion uuid DEFAULT gen_random_uuid() NOT NULL,
    id_incidencia uuid NOT NULL,
    servicio character varying(30) NOT NULL,
    estado character varying(20),
    datos_enviados jsonb,
    respuesta text,
    fecha_envio timestamp with time zone,
    reintentos integer DEFAULT 0 NOT NULL
);


ALTER TABLE public.sincronizaciones_incidencias OWNER TO postgres;

--
-- Name: solicitudes_administrativas; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.solicitudes_administrativas (
    id_solicitud uuid DEFAULT gen_random_uuid() NOT NULL,
    tipo text NOT NULL,
    mecanismo text NOT NULL,
    estado text DEFAULT 'pendiente'::text NOT NULL,
    id_solicitante uuid NOT NULL,
    id_afectado uuid NOT NULL,
    motivo text NOT NULL,
    fecha_creacion timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    fecha_inicio_plazo timestamp with time zone,
    fecha_limite timestamp with time zone,
    fecha_resolucion timestamp with time zone,
    fecha_ejecucion timestamp with time zone,
    fecha_verificacion_identidad timestamp with time zone,
    administradores_al_crear uuid[] NOT NULL,
    total_electores integer NOT NULL,
    votos_requeridos integer NOT NULL,
    roles_anteriores smallint[] NOT NULL,
    roles_posteriores smallint[],
    motivo_resolucion text,
    CONSTRAINT solicitudes_administrativas_administradores_al_crear_check CHECK ((cardinality(administradores_al_crear) >= 1)),
    CONSTRAINT solicitudes_administrativas_check CHECK (((votos_requeridos >= 0) AND (votos_requeridos <= total_electores))),
    CONSTRAINT solicitudes_administrativas_check1 CHECK ((((tipo = 'renuncia'::text) AND (mecanismo = 'voluntario'::text) AND (id_solicitante = id_afectado)) OR ((tipo = 'destitucion'::text) AND (mecanismo = ANY (ARRAY['oposicion_12h'::text, 'votacion'::text])) AND (id_solicitante <> id_afectado)) OR ((tipo = 'nombramiento'::text) AND (mecanismo = ANY (ARRAY['administrador_unico'::text, 'votacion'::text])) AND (id_solicitante <> id_afectado)))),
    CONSTRAINT solicitudes_administrativas_check2 CHECK ((((mecanismo = 'votacion'::text) AND (total_electores >= 2) AND (votos_requeridos = GREATEST(2, (ceil(((total_electores)::numeric * 0.75)))::integer))) OR ((mecanismo <> 'votacion'::text) AND (total_electores = 0) AND (votos_requeridos = 0)))),
    CONSTRAINT solicitudes_administrativas_check3 CHECK ((((fecha_inicio_plazo IS NULL) AND (fecha_limite IS NULL)) OR ((fecha_inicio_plazo IS NOT NULL) AND (fecha_limite IS NOT NULL) AND (fecha_inicio_plazo >= fecha_creacion) AND (fecha_limite > fecha_inicio_plazo)))),
    CONSTRAINT solicitudes_administrativas_check4 CHECK (((mecanismo <> 'oposicion_12h'::text) OR (fecha_limite IS NULL) OR (fecha_limite = (fecha_inicio_plazo + '12:00:00'::interval)))),
    CONSTRAINT solicitudes_administrativas_check5 CHECK ((((estado = ANY (ARRAY['pendiente'::text, 'aprobada'::text])) AND (fecha_resolucion IS NULL)) OR ((estado = ANY (ARRAY['rechazada'::text, 'cancelada'::text, 'expirada'::text, 'ejecutada'::text])) AND (fecha_resolucion IS NOT NULL)))),
    CONSTRAINT solicitudes_administrativas_check6 CHECK ((((estado = 'ejecutada'::text) AND (fecha_ejecucion IS NOT NULL) AND (roles_posteriores IS NOT NULL)) OR ((estado <> 'ejecutada'::text) AND (fecha_ejecucion IS NULL)))),
    CONSTRAINT solicitudes_administrativas_check7 CHECK (((fecha_resolucion IS NULL) OR (fecha_resolucion >= fecha_creacion))),
    CONSTRAINT solicitudes_administrativas_check8 CHECK (((fecha_ejecucion IS NULL) OR (fecha_ejecucion >= fecha_creacion))),
    CONSTRAINT solicitudes_administrativas_estado_check CHECK ((estado = ANY (ARRAY['pendiente'::text, 'aprobada'::text, 'rechazada'::text, 'cancelada'::text, 'expirada'::text, 'ejecutada'::text]))),
    CONSTRAINT solicitudes_administrativas_mecanismo_check CHECK ((mecanismo = ANY (ARRAY['voluntario'::text, 'oposicion_12h'::text, 'votacion'::text, 'administrador_unico'::text]))),
    CONSTRAINT solicitudes_administrativas_motivo_check CHECK (((char_length(btrim(motivo)) >= 1) AND (char_length(btrim(motivo)) <= 2000))),
    CONSTRAINT solicitudes_administrativas_roles_anteriores_check CHECK (((1)::smallint = ANY (roles_anteriores))),
    CONSTRAINT solicitudes_administrativas_roles_posteriores_check CHECK (((roles_posteriores IS NULL) OR ((1)::smallint = ANY (roles_posteriores)))),
    CONSTRAINT solicitudes_administrativas_tipo_check CHECK ((tipo = ANY (ARRAY['renuncia'::text, 'destitucion'::text, 'nombramiento'::text]))),
    CONSTRAINT solicitudes_administrativas_total_electores_check CHECK ((total_electores >= 0))
);


ALTER TABLE public.solicitudes_administrativas OWNER TO postgres;

--
-- Name: usuario_roles; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.usuario_roles (
    id_usuario uuid NOT NULL,
    id_rol smallint NOT NULL,
    fecha_asignacion timestamp with time zone DEFAULT now() NOT NULL,
    asignado_por uuid,
    activo boolean DEFAULT true NOT NULL
);


ALTER TABLE public.usuario_roles OWNER TO postgres;

--
-- Name: vacunaciones; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.vacunaciones (
    id_vacunacion uuid DEFAULT gen_random_uuid() NOT NULL,
    id_animal uuid NOT NULL,
    id_vacuna smallint NOT NULL,
    fecha_aplicacion date,
    observaciones text,
    registrado_por uuid,
    fecha_registro timestamp with time zone DEFAULT now() NOT NULL,
    actualizado_por uuid,
    fecha_actualizacion timestamp with time zone,
    proxima_dosis date,
    CONSTRAINT vacunaciones_fechas_modalidad_chk CHECK ((((fecha_aplicacion IS NOT NULL) AND ((proxima_dosis IS NULL) OR (proxima_dosis > fecha_aplicacion))) OR ((fecha_aplicacion IS NULL) AND (proxima_dosis IS NOT NULL))))
);


ALTER TABLE public.vacunaciones OWNER TO postgres;

--
-- Name: vacunas; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.vacunas (
    id_vacuna smallint NOT NULL,
    nombre character varying(120) NOT NULL,
    descripcion text
);


ALTER TABLE public.vacunas OWNER TO postgres;

--
-- Name: vacunas_id_vacuna_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.vacunas ALTER COLUMN id_vacuna ADD GENERATED BY DEFAULT AS IDENTITY (
    SEQUENCE NAME public.vacunas_id_vacuna_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: vinculaciones_telegram; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.vinculaciones_telegram (
    id_vinculacion uuid DEFAULT gen_random_uuid() NOT NULL,
    id_usuario uuid NOT NULL,
    telegram_user_id bigint NOT NULL,
    fecha_vinculacion timestamp with time zone DEFAULT now() NOT NULL,
    activo boolean DEFAULT true NOT NULL
);


ALTER TABLE public.vinculaciones_telegram OWNER TO postgres;

--
-- Name: votos_administrativos; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.votos_administrativos (
    id_solicitud uuid NOT NULL,
    id_usuario uuid NOT NULL,
    voto text NOT NULL,
    fecha_voto timestamp with time zone DEFAULT clock_timestamp() NOT NULL,
    CONSTRAINT votos_administrativos_voto_check CHECK ((voto = ANY (ARRAY['a_favor'::text, 'en_contra'::text])))
);


ALTER TABLE public.votos_administrativos OWNER TO postgres;

--
-- Name: zonas; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.zonas (
    id_zona uuid DEFAULT gen_random_uuid() NOT NULL,
    nombre character varying(100) NOT NULL,
    descripcion text,
    tipo character varying(20),
    id_zona_padre uuid,
    geometria extensions.geometry(Polygon,4326),
    activa boolean DEFAULT true NOT NULL
);


ALTER TABLE public.zonas OWNER TO postgres;

--
-- Name: configuracion_envio_telegram configuracion_envio_telegram_pkey; Type: CONSTRAINT; Schema: privado; Owner: postgres
--

ALTER TABLE ONLY privado.configuracion_envio_telegram
    ADD CONSTRAINT configuracion_envio_telegram_pkey PRIMARY KEY (id);


--
-- Name: geocercas_rf11 geocercas_rf11_pkey; Type: CONSTRAINT; Schema: privado; Owner: postgres
--

ALTER TABLE ONLY privado.geocercas_rf11
    ADD CONSTRAINT geocercas_rf11_pkey PRIMARY KEY (id_zona);


--
-- Name: geocercas_rf11 geocercas_rf11_sede_codigo_key; Type: CONSTRAINT; Schema: privado; Owner: postgres
--

ALTER TABLE ONLY privado.geocercas_rf11
    ADD CONSTRAINT geocercas_rf11_sede_codigo_key UNIQUE (sede, codigo);


--
-- Name: animales animales_codigo_qr_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.animales
    ADD CONSTRAINT animales_codigo_qr_key UNIQUE (codigo_qr);


--
-- Name: animales animales_identificador_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.animales
    ADD CONSTRAINT animales_identificador_key UNIQUE (identificador);


--
-- Name: animales animales_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.animales
    ADD CONSTRAINT animales_pkey PRIMARY KEY (id_animal);


--
-- Name: avistamientos avistamientos_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.avistamientos
    ADD CONSTRAINT avistamientos_pkey PRIMARY KEY (id_avistamiento);


--
-- Name: bitacora_archivo_animales bitacora_archivo_animales_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bitacora_archivo_animales
    ADD CONSTRAINT bitacora_archivo_animales_pkey PRIMARY KEY (id_registro);


--
-- Name: bitacora_cambio_roles bitacora_cambio_roles_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bitacora_cambio_roles
    ADD CONSTRAINT bitacora_cambio_roles_pkey PRIMARY KEY (id_registro);


--
-- Name: coincidencias_fotograficas coincidencias_fotograficas_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.coincidencias_fotograficas
    ADD CONSTRAINT coincidencias_fotograficas_pkey PRIMARY KEY (id_coincidencia);


--
-- Name: comportamientos comportamientos_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.comportamientos
    ADD CONSTRAINT comportamientos_pkey PRIMARY KEY (id_animal);


--
-- Name: dispositivos_fcm dispositivos_fcm_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.dispositivos_fcm
    ADD CONSTRAINT dispositivos_fcm_pkey PRIMARY KEY (id_dispositivo);


--
-- Name: dispositivos_fcm dispositivos_fcm_token_fcm_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.dispositivos_fcm
    ADD CONSTRAINT dispositivos_fcm_token_fcm_key UNIQUE (token_fcm);


--
-- Name: electores_administrativos electores_administrativos_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.electores_administrativos
    ADD CONSTRAINT electores_administrativos_pkey PRIMARY KEY (id_solicitud, id_usuario);


--
-- Name: envios_gobernanza envios_gobernanza_id_evento_id_destinatario_canal_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.envios_gobernanza
    ADD CONSTRAINT envios_gobernanza_id_evento_id_destinatario_canal_key UNIQUE (id_evento, id_destinatario, canal);


--
-- Name: envios_gobernanza envios_gobernanza_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.envios_gobernanza
    ADD CONSTRAINT envios_gobernanza_pkey PRIMARY KEY (id_envio);


--
-- Name: eventos_gobernanza eventos_gobernanza_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.eventos_gobernanza
    ADD CONSTRAINT eventos_gobernanza_pkey PRIMARY KEY (id_evento);


--
-- Name: fotografias fotografias_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.fotografias
    ADD CONSTRAINT fotografias_pkey PRIMARY KEY (id_fotografia);


--
-- Name: historial_estados_incidencias historial_estados_incidencias_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.historial_estados_incidencias
    ADD CONSTRAINT historial_estados_incidencias_pkey PRIMARY KEY (id_historial);


--
-- Name: historial_reevaluaciones_comportamiento historial_reevaluaciones_comportamiento_id_reevaluacion_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.historial_reevaluaciones_comportamiento
    ADD CONSTRAINT historial_reevaluaciones_comportamiento_id_reevaluacion_key UNIQUE (id_reevaluacion);


--
-- Name: historial_reevaluaciones_comportamiento historial_reevaluaciones_comportamiento_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.historial_reevaluaciones_comportamiento
    ADD CONSTRAINT historial_reevaluaciones_comportamiento_pkey PRIMARY KEY (id_historial);


--
-- Name: incidencias incidencias_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.incidencias
    ADD CONSTRAINT incidencias_pkey PRIMARY KEY (id_incidencia);


--
-- Name: notificaciones notificaciones_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.notificaciones
    ADD CONSTRAINT notificaciones_pkey PRIMARY KEY (id_notificacion);


--
-- Name: perfiles_usuario perfiles_usuario_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.perfiles_usuario
    ADD CONSTRAINT perfiles_usuario_pkey PRIMARY KEY (id_usuario);


--
-- Name: reevaluaciones_comportamiento reevaluaciones_comportamiento_id_incidencia_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.reevaluaciones_comportamiento
    ADD CONSTRAINT reevaluaciones_comportamiento_id_incidencia_key UNIQUE (id_incidencia);


--
-- Name: reevaluaciones_comportamiento reevaluaciones_comportamiento_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.reevaluaciones_comportamiento
    ADD CONSTRAINT reevaluaciones_comportamiento_pkey PRIMARY KEY (id_reevaluacion);


--
-- Name: registros_interoperabilidad registros_interoperabilidad_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registros_interoperabilidad
    ADD CONSTRAINT registros_interoperabilidad_pkey PRIMARY KEY (id_registro);


--
-- Name: roles roles_nombre_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.roles
    ADD CONSTRAINT roles_nombre_key UNIQUE (nombre);


--
-- Name: roles roles_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.roles
    ADD CONSTRAINT roles_pkey PRIMARY KEY (id_rol);


--
-- Name: sincronizaciones_incidencias sincronizaciones_incidencias_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sincronizaciones_incidencias
    ADD CONSTRAINT sincronizaciones_incidencias_pkey PRIMARY KEY (id_sincronizacion);


--
-- Name: solicitudes_administrativas solicitudes_administrativas_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.solicitudes_administrativas
    ADD CONSTRAINT solicitudes_administrativas_pkey PRIMARY KEY (id_solicitud);


--
-- Name: usuario_roles usuario_roles_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.usuario_roles
    ADD CONSTRAINT usuario_roles_pkey PRIMARY KEY (id_usuario, id_rol);


--
-- Name: vacunaciones vacunaciones_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vacunaciones
    ADD CONSTRAINT vacunaciones_pkey PRIMARY KEY (id_vacunacion);


--
-- Name: vacunas vacunas_nombre_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vacunas
    ADD CONSTRAINT vacunas_nombre_key UNIQUE (nombre);


--
-- Name: vacunas vacunas_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vacunas
    ADD CONSTRAINT vacunas_pkey PRIMARY KEY (id_vacuna);


--
-- Name: vinculaciones_telegram vinculaciones_telegram_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vinculaciones_telegram
    ADD CONSTRAINT vinculaciones_telegram_pkey PRIMARY KEY (id_vinculacion);


--
-- Name: vinculaciones_telegram vinculaciones_telegram_telegram_user_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vinculaciones_telegram
    ADD CONSTRAINT vinculaciones_telegram_telegram_user_id_key UNIQUE (telegram_user_id);


--
-- Name: votos_administrativos votos_administrativos_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.votos_administrativos
    ADD CONSTRAINT votos_administrativos_pkey PRIMARY KEY (id_solicitud, id_usuario);


--
-- Name: zonas zonas_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zonas
    ADD CONSTRAINT zonas_pkey PRIMARY KEY (id_zona);


--
-- Name: avistamientos_campus_rf11_idx; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX avistamientos_campus_rf11_idx ON public.avistamientos USING btree (id_campus_detectado);


--
-- Name: geocercas_rf11_geometria_idx; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX geocercas_rf11_geometria_idx ON public.zonas USING gist (geometria) WHERE activa;


--
-- Name: idx_animales_registrado_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_animales_registrado_fecha ON public.animales USING btree (registrado_por, fecha_registro DESC);


--
-- Name: idx_avistamientos_animal_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_avistamientos_animal_fecha ON public.avistamientos USING btree (id_animal, fecha_avistamiento DESC);


--
-- Name: idx_avistamientos_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_avistamientos_fecha ON public.avistamientos USING btree (fecha_avistamiento DESC, id_avistamiento);


--
-- Name: idx_bitacora_archivo_animales_animal_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_bitacora_archivo_animales_animal_fecha ON public.bitacora_archivo_animales USING btree (id_animal, fecha_archivo DESC);


--
-- Name: idx_bitacora_cambio_roles_afectado_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_bitacora_cambio_roles_afectado_fecha ON public.bitacora_cambio_roles USING btree (id_usuario_afectado, fecha_cambio DESC);


--
-- Name: idx_bitacora_cambio_roles_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_bitacora_cambio_roles_fecha ON public.bitacora_cambio_roles USING btree (fecha_cambio DESC);


--
-- Name: idx_dispositivos_fcm_usuario; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_dispositivos_fcm_usuario ON public.dispositivos_fcm USING btree (id_usuario);


--
-- Name: idx_envios_gobernanza_pendientes; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_envios_gobernanza_pendientes ON public.envios_gobernanza USING btree (proximo_intento) WHERE (estado = ANY (ARRAY['pendiente'::text, 'error'::text]));


--
-- Name: idx_eventos_gobernanza_solicitud; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_eventos_gobernanza_solicitud ON public.eventos_gobernanza USING btree (id_solicitud, fecha_evento);


--
-- Name: idx_fotografias_avistamiento; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_fotografias_avistamiento ON public.fotografias USING btree (id_avistamiento) WHERE (id_avistamiento IS NOT NULL);


--
-- Name: idx_gobernanza_bloqueo_destitucion; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_gobernanza_bloqueo_destitucion ON public.solicitudes_administrativas USING btree (id_afectado, fecha_resolucion DESC) WHERE ((tipo = 'destitucion'::text) AND (estado = 'rechazada'::text));


--
-- Name: idx_gobernanza_plazo; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_gobernanza_plazo ON public.solicitudes_administrativas USING btree (fecha_limite) WHERE (estado = 'pendiente'::text);


--
-- Name: idx_gobernanza_solicitud_abierta; Type: INDEX; Schema: public; Owner: postgres
--

CREATE UNIQUE INDEX idx_gobernanza_solicitud_abierta ON public.solicitudes_administrativas USING btree ((1)) WHERE (estado = ANY (ARRAY['pendiente'::text, 'aprobada'::text]));


--
-- Name: idx_historial_estados_incidencia_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_historial_estados_incidencia_fecha ON public.historial_estados_incidencias USING btree (id_incidencia, fecha_cambio DESC);


--
-- Name: idx_i03_reclamos_fcm_notificacion; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_i03_reclamos_fcm_notificacion ON public.sincronizaciones_incidencias USING btree (id_incidencia, ((datos_enviados ->> 'id_notificacion'::text)), fecha_envio DESC) WHERE (((servicio)::text = 'fcm'::text) AND ((estado)::text = 'reclamado'::text));


--
-- Name: idx_incidencia_automatica_animal_activa; Type: INDEX; Schema: public; Owner: postgres
--

CREATE UNIQUE INDEX idx_incidencia_automatica_animal_activa ON public.incidencias USING btree (id_animal) WHERE ((generada_automaticamente IS TRUE) AND ((estado)::text = ANY ((ARRAY['reportada'::character varying, 'en_atencion'::character varying])::text[])));


--
-- Name: idx_incidencia_automatica_avistamiento; Type: INDEX; Schema: public; Owner: postgres
--

CREATE UNIQUE INDEX idx_incidencia_automatica_avistamiento ON public.incidencias USING btree (id_avistamiento) WHERE (generada_automaticamente IS TRUE);


--
-- Name: idx_incidencias_animal_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_incidencias_animal_fecha ON public.incidencias USING btree (id_animal, fecha_registro DESC);


--
-- Name: idx_incidencias_estado_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_incidencias_estado_fecha ON public.incidencias USING btree (estado, fecha_registro DESC);


--
-- Name: idx_incidencias_reportante_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_incidencias_reportante_fecha ON public.incidencias USING btree (id_usuario_reporta, fecha_registro DESC);


--
-- Name: idx_notificaciones_incidencia_usuario; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_notificaciones_incidencia_usuario ON public.notificaciones USING btree (id_incidencia, id_usuario);


--
-- Name: idx_reevaluaciones_animal; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_reevaluaciones_animal ON public.reevaluaciones_comportamiento USING btree (id_animal);


--
-- Name: idx_reevaluaciones_estado; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_reevaluaciones_estado ON public.reevaluaciones_comportamiento USING btree (estado);


--
-- Name: idx_sincronizaciones_aviso_piloto_telegram; Type: INDEX; Schema: public; Owner: postgres
--

CREATE UNIQUE INDEX idx_sincronizaciones_aviso_piloto_telegram ON public.sincronizaciones_incidencias USING btree (id_incidencia) WHERE (((servicio)::text = 'telegram'::text) AND ((datos_enviados ->> 'operacion'::text) = 'aviso_prueba_i04'::text));


--
-- Name: idx_usuario_roles_rol_activo; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_usuario_roles_rol_activo ON public.usuario_roles USING btree (id_rol, activo, id_usuario);


--
-- Name: idx_vacunaciones_proxima_dosis; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_vacunaciones_proxima_dosis ON public.vacunaciones USING btree (proxima_dosis, id_animal) WHERE (proxima_dosis IS NOT NULL);


--
-- Name: indice_animales_zona; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX indice_animales_zona ON public.animales USING btree (id_zona_habitual);


--
-- Name: indice_avistamientos_animal_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX indice_avistamientos_animal_fecha ON public.avistamientos USING btree (id_animal, fecha_avistamiento DESC);


--
-- Name: indice_avistamientos_ubicacion; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX indice_avistamientos_ubicacion ON public.avistamientos USING gist (ubicacion);


--
-- Name: indice_incidencias_estado; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX indice_incidencias_estado ON public.incidencias USING btree (estado);


--
-- Name: indice_incidencias_ubicacion; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX indice_incidencias_ubicacion ON public.incidencias USING gist (ubicacion);


--
-- Name: indice_rf13_coincidencias_reporte_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX indice_rf13_coincidencias_reporte_fecha ON public.coincidencias_fotograficas USING btree (id_avistamiento, fecha_analisis);


--
-- Name: indice_rf13_operaciones_fecha; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX indice_rf13_operaciones_fecha ON public.registros_interoperabilidad USING btree (servicio, operacion, fecha_registro);


--
-- Name: indice_zonas_geometria; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX indice_zonas_geometria ON public.zonas USING gist (geometria);


--
-- Name: incidencias trg_crear_reevaluacion_comportamiento; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_crear_reevaluacion_comportamiento AFTER INSERT OR UPDATE OF tipo, id_animal ON public.incidencias FOR EACH ROW EXECUTE FUNCTION public.fn_crear_reevaluacion_comportamiento();


--
-- Name: fotografias trg_generar_incidencia_automatica_fuera_zona; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_generar_incidencia_automatica_fuera_zona AFTER INSERT ON public.fotografias FOR EACH ROW WHEN ((new.id_avistamiento IS NOT NULL)) EXECUTE FUNCTION privado.generar_incidencia_automatica_fuera_zona();


--
-- Name: perfiles_usuario trg_gobernanza_congelar_perfiles; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_gobernanza_congelar_perfiles BEFORE DELETE OR UPDATE OF activo, id_usuario ON public.perfiles_usuario FOR EACH ROW EXECUTE FUNCTION privado.gobernanza_congelar_perfiles();


--
-- Name: usuario_roles trg_gobernanza_congelar_roles_admin; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_gobernanza_congelar_roles_admin BEFORE INSERT OR DELETE OR UPDATE ON public.usuario_roles FOR EACH ROW EXECUTE FUNCTION privado.gobernanza_congelar_roles_admin();


--
-- Name: historial_estados_incidencias trg_notificar_cambio_estado_incidencia; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_notificar_cambio_estado_incidencia AFTER INSERT ON public.historial_estados_incidencias FOR EACH ROW EXECUTE FUNCTION privado.generar_notificaciones_cambio_estado_incidencia();


--
-- Name: incidencias trg_notificar_nueva_incidencia; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_notificar_nueva_incidencia AFTER INSERT ON public.incidencias FOR EACH ROW EXECUTE FUNCTION privado.generar_notificaciones_nueva_incidencia();


--
-- Name: notificaciones trg_proteger_actualizacion_notificacion; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_actualizacion_notificacion BEFORE UPDATE ON public.notificaciones FOR EACH ROW EXECUTE FUNCTION privado.proteger_actualizacion_notificacion();


--
-- Name: avistamientos trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.avistamientos FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: bitacora_archivo_animales trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.bitacora_archivo_animales FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: coincidencias_fotograficas trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.coincidencias_fotograficas FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: comportamientos trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.comportamientos FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: fotografias trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.fotografias FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: historial_estados_incidencias trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.historial_estados_incidencias FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: historial_reevaluaciones_comportamiento trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.historial_reevaluaciones_comportamiento FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: incidencias trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.incidencias FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: reevaluaciones_comportamiento trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.reevaluaciones_comportamiento FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: vacunaciones trg_proteger_datos_animal_relacionados; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_datos_animal_relacionados BEFORE INSERT OR DELETE OR UPDATE ON public.vacunaciones FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_datos_animal_relacionados();


--
-- Name: animales trg_proteger_estado_ficha_animal; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_estado_ficha_animal BEFORE INSERT OR DELETE OR UPDATE ON public.animales FOR EACH ROW EXECUTE FUNCTION privado.fn_proteger_estado_ficha_animal();


--
-- Name: avistamientos trg_proteger_identidad_avistamiento_con_incidencia; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_identidad_avistamiento_con_incidencia BEFORE UPDATE OF id_animal ON public.avistamientos FOR EACH ROW EXECUTE FUNCTION privado.proteger_identidad_avistamiento_con_incidencia();


--
-- Name: notificaciones trg_proteger_reclamo_notificacion_fcm; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_reclamo_notificacion_fcm BEFORE INSERT OR UPDATE OF estado_envio, id_incidencia, id_avistamiento ON public.notificaciones FOR EACH ROW EXECUTE FUNCTION privado.proteger_reclamo_notificacion_fcm();


--
-- Name: sincronizaciones_incidencias trg_proteger_reclamo_sincronizacion_incidencia; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_reclamo_sincronizacion_incidencia BEFORE INSERT OR UPDATE OF estado, servicio, id_incidencia ON public.sincronizaciones_incidencias FOR EACH ROW EXECUTE FUNCTION privado.proteger_reclamo_sincronizacion_incidencia();


--
-- Name: notificaciones trg_proteger_referencias_notificacion; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_referencias_notificacion BEFORE INSERT OR UPDATE OF id_incidencia, id_avistamiento ON public.notificaciones FOR EACH ROW EXECUTE FUNCTION privado.proteger_referencias_notificacion();


--
-- Name: perfiles_usuario trg_proteger_ultimo_admin_perfil; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_ultimo_admin_perfil BEFORE DELETE OR UPDATE OF activo ON public.perfiles_usuario FOR EACH ROW EXECUTE FUNCTION privado.proteger_ultimo_admin_en_perfil();


--
-- Name: usuario_roles trg_proteger_usuario_roles; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_proteger_usuario_roles BEFORE DELETE OR UPDATE ON public.usuario_roles FOR EACH ROW EXECUTE FUNCTION privado.proteger_usuario_roles();


--
-- Name: animales trg_validar_eliminacion_sin_operaciones_pendientes; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_validar_eliminacion_sin_operaciones_pendientes BEFORE UPDATE OF eliminado ON public.animales FOR EACH ROW WHEN (((old.eliminado IS FALSE) AND (new.eliminado IS TRUE))) EXECUTE FUNCTION privado.validar_eliminacion_sin_operaciones_pendientes();


--
-- Name: perfiles_usuario trg_validar_rol_seleccionado_perfil; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_validar_rol_seleccionado_perfil BEFORE INSERT OR UPDATE OF id_rol ON public.perfiles_usuario FOR EACH ROW EXECUTE FUNCTION privado.validar_rol_seleccionado_perfil();


--
-- Name: avistamientos validar_campus_al_guardar_avistamiento; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER validar_campus_al_guardar_avistamiento BEFORE INSERT OR UPDATE OF ubicacion, id_animal, fecha_avistamiento, dentro_campus, id_zona_detectada, id_campus_detectado, fuera_zona_habitual, id_zona_habitual_referencia ON public.avistamientos FOR EACH ROW EXECUTE FUNCTION privado.validar_campus_avistamiento();


--
-- Name: geocercas_rf11 geocercas_rf11_id_zona_fkey; Type: FK CONSTRAINT; Schema: privado; Owner: postgres
--

ALTER TABLE ONLY privado.geocercas_rf11
    ADD CONSTRAINT geocercas_rf11_id_zona_fkey FOREIGN KEY (id_zona) REFERENCES public.zonas(id_zona);


--
-- Name: animales animales_eliminado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.animales
    ADD CONSTRAINT animales_eliminado_por_fkey FOREIGN KEY (eliminado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: animales animales_id_zona_habitual_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.animales
    ADD CONSTRAINT animales_id_zona_habitual_fkey FOREIGN KEY (id_zona_habitual) REFERENCES public.zonas(id_zona);


--
-- Name: animales animales_registrado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.animales
    ADD CONSTRAINT animales_registrado_por_fkey FOREIGN KEY (registrado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: animales animales_revisado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.animales
    ADD CONSTRAINT animales_revisado_por_fkey FOREIGN KEY (revisado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: animales animales_vacunacion_validada_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.animales
    ADD CONSTRAINT animales_vacunacion_validada_por_fkey FOREIGN KEY (vacunacion_validada_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: animales animales_zona_habitual_asignada_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.animales
    ADD CONSTRAINT animales_zona_habitual_asignada_por_fkey FOREIGN KEY (zona_habitual_asignada_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: avistamientos avistamientos_id_animal_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.avistamientos
    ADD CONSTRAINT avistamientos_id_animal_fkey FOREIGN KEY (id_animal) REFERENCES public.animales(id_animal);


--
-- Name: avistamientos avistamientos_id_campus_detectado_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.avistamientos
    ADD CONSTRAINT avistamientos_id_campus_detectado_fkey FOREIGN KEY (id_campus_detectado) REFERENCES public.zonas(id_zona);


--
-- Name: avistamientos avistamientos_id_usuario_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.avistamientos
    ADD CONSTRAINT avistamientos_id_usuario_fkey FOREIGN KEY (id_usuario) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: avistamientos avistamientos_id_zona_detectada_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.avistamientos
    ADD CONSTRAINT avistamientos_id_zona_detectada_fkey FOREIGN KEY (id_zona_detectada) REFERENCES public.zonas(id_zona);


--
-- Name: avistamientos avistamientos_id_zona_habitual_referencia_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.avistamientos
    ADD CONSTRAINT avistamientos_id_zona_habitual_referencia_fkey FOREIGN KEY (id_zona_habitual_referencia) REFERENCES public.zonas(id_zona);


--
-- Name: bitacora_archivo_animales bitacora_archivo_animales_archivado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bitacora_archivo_animales
    ADD CONSTRAINT bitacora_archivo_animales_archivado_por_fkey FOREIGN KEY (archivado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: bitacora_archivo_animales bitacora_archivo_animales_desarchivado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bitacora_archivo_animales
    ADD CONSTRAINT bitacora_archivo_animales_desarchivado_por_fkey FOREIGN KEY (desarchivado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: bitacora_archivo_animales bitacora_archivo_animales_id_animal_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bitacora_archivo_animales
    ADD CONSTRAINT bitacora_archivo_animales_id_animal_fkey FOREIGN KEY (id_animal) REFERENCES public.animales(id_animal);


--
-- Name: bitacora_cambio_roles bitacora_cambio_roles_id_administrador_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bitacora_cambio_roles
    ADD CONSTRAINT bitacora_cambio_roles_id_administrador_fkey FOREIGN KEY (id_administrador) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: bitacora_cambio_roles bitacora_cambio_roles_id_usuario_afectado_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bitacora_cambio_roles
    ADD CONSTRAINT bitacora_cambio_roles_id_usuario_afectado_fkey FOREIGN KEY (id_usuario_afectado) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: bitacora_cambio_roles bitacora_cambio_roles_rol_anterior_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bitacora_cambio_roles
    ADD CONSTRAINT bitacora_cambio_roles_rol_anterior_fkey FOREIGN KEY (rol_anterior) REFERENCES public.roles(id_rol);


--
-- Name: bitacora_cambio_roles bitacora_cambio_roles_rol_nuevo_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.bitacora_cambio_roles
    ADD CONSTRAINT bitacora_cambio_roles_rol_nuevo_fkey FOREIGN KEY (rol_nuevo) REFERENCES public.roles(id_rol);


--
-- Name: coincidencias_fotograficas coincidencias_fotograficas_confirmado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.coincidencias_fotograficas
    ADD CONSTRAINT coincidencias_fotograficas_confirmado_por_fkey FOREIGN KEY (confirmado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: coincidencias_fotograficas coincidencias_fotograficas_id_animal_candidato_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.coincidencias_fotograficas
    ADD CONSTRAINT coincidencias_fotograficas_id_animal_candidato_fkey FOREIGN KEY (id_animal_candidato) REFERENCES public.animales(id_animal);


--
-- Name: coincidencias_fotograficas coincidencias_fotograficas_id_avistamiento_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.coincidencias_fotograficas
    ADD CONSTRAINT coincidencias_fotograficas_id_avistamiento_fkey FOREIGN KEY (id_avistamiento) REFERENCES public.avistamientos(id_avistamiento);


--
-- Name: comportamientos comportamientos_actualizado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.comportamientos
    ADD CONSTRAINT comportamientos_actualizado_por_fkey FOREIGN KEY (actualizado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: comportamientos comportamientos_id_animal_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.comportamientos
    ADD CONSTRAINT comportamientos_id_animal_fkey FOREIGN KEY (id_animal) REFERENCES public.animales(id_animal);


--
-- Name: dispositivos_fcm dispositivos_fcm_id_usuario_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.dispositivos_fcm
    ADD CONSTRAINT dispositivos_fcm_id_usuario_fkey FOREIGN KEY (id_usuario) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: electores_administrativos electores_administrativos_id_solicitud_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.electores_administrativos
    ADD CONSTRAINT electores_administrativos_id_solicitud_fkey FOREIGN KEY (id_solicitud) REFERENCES public.solicitudes_administrativas(id_solicitud) ON DELETE RESTRICT;


--
-- Name: electores_administrativos electores_administrativos_id_usuario_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.electores_administrativos
    ADD CONSTRAINT electores_administrativos_id_usuario_fkey FOREIGN KEY (id_usuario) REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT;


--
-- Name: envios_gobernanza envios_gobernanza_id_destinatario_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.envios_gobernanza
    ADD CONSTRAINT envios_gobernanza_id_destinatario_fkey FOREIGN KEY (id_destinatario) REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT;


--
-- Name: envios_gobernanza envios_gobernanza_id_evento_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.envios_gobernanza
    ADD CONSTRAINT envios_gobernanza_id_evento_fkey FOREIGN KEY (id_evento) REFERENCES public.eventos_gobernanza(id_evento) ON DELETE RESTRICT;


--
-- Name: eventos_gobernanza eventos_gobernanza_id_actor_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.eventos_gobernanza
    ADD CONSTRAINT eventos_gobernanza_id_actor_fkey FOREIGN KEY (id_actor) REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT;


--
-- Name: eventos_gobernanza eventos_gobernanza_id_solicitud_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.eventos_gobernanza
    ADD CONSTRAINT eventos_gobernanza_id_solicitud_fkey FOREIGN KEY (id_solicitud) REFERENCES public.solicitudes_administrativas(id_solicitud) ON DELETE RESTRICT;


--
-- Name: fotografias fotografias_id_animal_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.fotografias
    ADD CONSTRAINT fotografias_id_animal_fkey FOREIGN KEY (id_animal) REFERENCES public.animales(id_animal);


--
-- Name: fotografias fotografias_id_avistamiento_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.fotografias
    ADD CONSTRAINT fotografias_id_avistamiento_fkey FOREIGN KEY (id_avistamiento) REFERENCES public.avistamientos(id_avistamiento);


--
-- Name: fotografias fotografias_subida_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.fotografias
    ADD CONSTRAINT fotografias_subida_por_fkey FOREIGN KEY (subida_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: historial_estados_incidencias historial_estados_incidencias_cambiado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.historial_estados_incidencias
    ADD CONSTRAINT historial_estados_incidencias_cambiado_por_fkey FOREIGN KEY (cambiado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: historial_estados_incidencias historial_estados_incidencias_id_incidencia_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.historial_estados_incidencias
    ADD CONSTRAINT historial_estados_incidencias_id_incidencia_fkey FOREIGN KEY (id_incidencia) REFERENCES public.incidencias(id_incidencia);


--
-- Name: historial_reevaluaciones_comportamiento historial_reevaluaciones_comportamiento_id_animal_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.historial_reevaluaciones_comportamiento
    ADD CONSTRAINT historial_reevaluaciones_comportamiento_id_animal_fkey FOREIGN KEY (id_animal) REFERENCES public.animales(id_animal);


--
-- Name: historial_reevaluaciones_comportamiento historial_reevaluaciones_comportamiento_id_reevaluacion_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.historial_reevaluaciones_comportamiento
    ADD CONSTRAINT historial_reevaluaciones_comportamiento_id_reevaluacion_fkey FOREIGN KEY (id_reevaluacion) REFERENCES public.reevaluaciones_comportamiento(id_reevaluacion);


--
-- Name: historial_reevaluaciones_comportamiento historial_reevaluaciones_comportamiento_registrado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.historial_reevaluaciones_comportamiento
    ADD CONSTRAINT historial_reevaluaciones_comportamiento_registrado_por_fkey FOREIGN KEY (registrado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: incidencias incidencias_id_animal_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.incidencias
    ADD CONSTRAINT incidencias_id_animal_fkey FOREIGN KEY (id_animal) REFERENCES public.animales(id_animal);


--
-- Name: incidencias incidencias_id_avistamiento_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.incidencias
    ADD CONSTRAINT incidencias_id_avistamiento_fkey FOREIGN KEY (id_avistamiento) REFERENCES public.avistamientos(id_avistamiento);


--
-- Name: incidencias incidencias_id_usuario_reporta_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.incidencias
    ADD CONSTRAINT incidencias_id_usuario_reporta_fkey FOREIGN KEY (id_usuario_reporta) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: incidencias incidencias_id_usuario_responsable_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.incidencias
    ADD CONSTRAINT incidencias_id_usuario_responsable_fkey FOREIGN KEY (id_usuario_responsable) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: incidencias incidencias_id_zona_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.incidencias
    ADD CONSTRAINT incidencias_id_zona_fkey FOREIGN KEY (id_zona) REFERENCES public.zonas(id_zona);


--
-- Name: notificaciones notificaciones_id_avistamiento_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.notificaciones
    ADD CONSTRAINT notificaciones_id_avistamiento_fkey FOREIGN KEY (id_avistamiento) REFERENCES public.avistamientos(id_avistamiento);


--
-- Name: notificaciones notificaciones_id_incidencia_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.notificaciones
    ADD CONSTRAINT notificaciones_id_incidencia_fkey FOREIGN KEY (id_incidencia) REFERENCES public.incidencias(id_incidencia);


--
-- Name: notificaciones notificaciones_id_usuario_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.notificaciones
    ADD CONSTRAINT notificaciones_id_usuario_fkey FOREIGN KEY (id_usuario) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: perfiles_usuario perfiles_usuario_id_rol_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.perfiles_usuario
    ADD CONSTRAINT perfiles_usuario_id_rol_fkey FOREIGN KEY (id_rol) REFERENCES public.roles(id_rol);


--
-- Name: perfiles_usuario perfiles_usuario_id_usuario_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.perfiles_usuario
    ADD CONSTRAINT perfiles_usuario_id_usuario_fkey FOREIGN KEY (id_usuario) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: reevaluaciones_comportamiento reevaluaciones_comportamiento_id_animal_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.reevaluaciones_comportamiento
    ADD CONSTRAINT reevaluaciones_comportamiento_id_animal_fkey FOREIGN KEY (id_animal) REFERENCES public.animales(id_animal);


--
-- Name: reevaluaciones_comportamiento reevaluaciones_comportamiento_id_incidencia_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.reevaluaciones_comportamiento
    ADD CONSTRAINT reevaluaciones_comportamiento_id_incidencia_fkey FOREIGN KEY (id_incidencia) REFERENCES public.incidencias(id_incidencia);


--
-- Name: reevaluaciones_comportamiento reevaluaciones_comportamiento_id_usuario_revisor_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.reevaluaciones_comportamiento
    ADD CONSTRAINT reevaluaciones_comportamiento_id_usuario_revisor_fkey FOREIGN KEY (id_usuario_revisor) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: registros_interoperabilidad registros_interoperabilidad_usuario_relacionado_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.registros_interoperabilidad
    ADD CONSTRAINT registros_interoperabilidad_usuario_relacionado_fkey FOREIGN KEY (usuario_relacionado) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: sincronizaciones_incidencias sincronizaciones_incidencias_id_incidencia_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.sincronizaciones_incidencias
    ADD CONSTRAINT sincronizaciones_incidencias_id_incidencia_fkey FOREIGN KEY (id_incidencia) REFERENCES public.incidencias(id_incidencia);


--
-- Name: solicitudes_administrativas solicitudes_administrativas_id_afectado_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.solicitudes_administrativas
    ADD CONSTRAINT solicitudes_administrativas_id_afectado_fkey FOREIGN KEY (id_afectado) REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT;


--
-- Name: solicitudes_administrativas solicitudes_administrativas_id_solicitante_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.solicitudes_administrativas
    ADD CONSTRAINT solicitudes_administrativas_id_solicitante_fkey FOREIGN KEY (id_solicitante) REFERENCES public.perfiles_usuario(id_usuario) ON DELETE RESTRICT;


--
-- Name: usuario_roles usuario_roles_asignado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.usuario_roles
    ADD CONSTRAINT usuario_roles_asignado_por_fkey FOREIGN KEY (asignado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: usuario_roles usuario_roles_id_rol_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.usuario_roles
    ADD CONSTRAINT usuario_roles_id_rol_fkey FOREIGN KEY (id_rol) REFERENCES public.roles(id_rol);


--
-- Name: usuario_roles usuario_roles_id_usuario_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.usuario_roles
    ADD CONSTRAINT usuario_roles_id_usuario_fkey FOREIGN KEY (id_usuario) REFERENCES public.perfiles_usuario(id_usuario) ON DELETE CASCADE;


--
-- Name: vacunaciones vacunaciones_actualizado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vacunaciones
    ADD CONSTRAINT vacunaciones_actualizado_por_fkey FOREIGN KEY (actualizado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: vacunaciones vacunaciones_id_animal_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vacunaciones
    ADD CONSTRAINT vacunaciones_id_animal_fkey FOREIGN KEY (id_animal) REFERENCES public.animales(id_animal);


--
-- Name: vacunaciones vacunaciones_id_vacuna_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vacunaciones
    ADD CONSTRAINT vacunaciones_id_vacuna_fkey FOREIGN KEY (id_vacuna) REFERENCES public.vacunas(id_vacuna);


--
-- Name: vacunaciones vacunaciones_registrado_por_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vacunaciones
    ADD CONSTRAINT vacunaciones_registrado_por_fkey FOREIGN KEY (registrado_por) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: vinculaciones_telegram vinculaciones_telegram_id_usuario_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.vinculaciones_telegram
    ADD CONSTRAINT vinculaciones_telegram_id_usuario_fkey FOREIGN KEY (id_usuario) REFERENCES public.perfiles_usuario(id_usuario);


--
-- Name: votos_administrativos votos_administrativos_id_solicitud_id_usuario_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.votos_administrativos
    ADD CONSTRAINT votos_administrativos_id_solicitud_id_usuario_fkey FOREIGN KEY (id_solicitud, id_usuario) REFERENCES public.electores_administrativos(id_solicitud, id_usuario) ON DELETE RESTRICT;


--
-- Name: zonas zonas_id_zona_padre_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.zonas
    ADD CONSTRAINT zonas_id_zona_padre_fkey FOREIGN KEY (id_zona_padre) REFERENCES public.zonas(id_zona);


--
-- Name: configuracion_envio_telegram; Type: ROW SECURITY; Schema: privado; Owner: postgres
--

ALTER TABLE privado.configuracion_envio_telegram ENABLE ROW LEVEL SECURITY;

--
-- Name: geocercas_rf11; Type: ROW SECURITY; Schema: privado; Owner: postgres
--

ALTER TABLE privado.geocercas_rf11 ENABLE ROW LEVEL SECURITY;

--
-- Name: animales; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.animales ENABLE ROW LEVEL SECURITY;

--
-- Name: avistamientos; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.avistamientos ENABLE ROW LEVEL SECURITY;

--
-- Name: bitacora_archivo_animales; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.bitacora_archivo_animales ENABLE ROW LEVEL SECURITY;

--
-- Name: bitacora_cambio_roles; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.bitacora_cambio_roles ENABLE ROW LEVEL SECURITY;

--
-- Name: coincidencias_fotograficas; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.coincidencias_fotograficas ENABLE ROW LEVEL SECURITY;

--
-- Name: comportamientos; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.comportamientos ENABLE ROW LEVEL SECURITY;

--
-- Name: animales consultar_animales; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_animales ON public.animales FOR SELECT TO authenticated USING ((((activo IS TRUE) AND ( SELECT privado.es_usuario_activo() AS es_usuario_activo)) OR ( SELECT privado.es_personal_autorizado() AS es_personal_autorizado)));


--
-- Name: avistamientos consultar_avistamientos_propios_o_staff; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_avistamientos_propios_o_staff ON public.avistamientos FOR SELECT TO authenticated USING (((( SELECT privado.es_usuario_activo() AS es_usuario_activo) AND (id_usuario = ( SELECT auth.uid() AS uid))) OR ( SELECT privado.es_personal_autorizado() AS es_personal_autorizado)));


--
-- Name: bitacora_archivo_animales consultar_bitacora_archivo_animales_admin; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_bitacora_archivo_animales_admin ON public.bitacora_archivo_animales FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.perfiles_usuario p
  WHERE ((p.id_usuario = auth.uid()) AND (p.id_rol = (3)::smallint) AND (p.activo IS TRUE)))));


--
-- Name: bitacora_cambio_roles consultar_bitacora_cambio_roles_admin; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_bitacora_cambio_roles_admin ON public.bitacora_cambio_roles FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.perfiles_usuario p
  WHERE ((p.id_usuario = auth.uid()) AND (p.id_rol = (3)::smallint) AND (p.activo IS TRUE)))));


--
-- Name: coincidencias_fotograficas consultar_coincidencias_propias_o_staff; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_coincidencias_propias_o_staff ON public.coincidencias_fotograficas FOR SELECT TO authenticated USING ((( SELECT privado.es_personal_autorizado() AS es_personal_autorizado) OR (( SELECT privado.es_usuario_activo() AS es_usuario_activo) AND (EXISTS ( SELECT 1
   FROM public.avistamientos a
  WHERE ((a.id_avistamiento = coincidencias_fotograficas.id_avistamiento) AND (a.id_usuario = ( SELECT auth.uid() AS uid))))))));


--
-- Name: comportamientos consultar_comportamientos; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_comportamientos ON public.comportamientos FOR SELECT TO authenticated USING ((( SELECT privado.es_personal_autorizado() AS es_personal_autorizado) OR (( SELECT privado.es_usuario_activo() AS es_usuario_activo) AND (EXISTS ( SELECT 1
   FROM public.animales a
  WHERE ((a.id_animal = comportamientos.id_animal) AND (a.activo IS TRUE)))))));


--
-- Name: fotografias consultar_fotografias_aprobadas_o_staff; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_fotografias_aprobadas_o_staff ON public.fotografias FOR SELECT TO authenticated USING ((( SELECT privado.es_personal_autorizado() AS es_personal_autorizado) OR (( SELECT privado.es_usuario_activo() AS es_usuario_activo) AND (id_avistamiento IS NULL) AND (EXISTS ( SELECT 1
   FROM public.animales a
  WHERE ((a.id_animal = fotografias.id_animal) AND (a.activo IS TRUE)))))));


--
-- Name: historial_estados_incidencias consultar_historial_incidente_propio_o_staff; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_historial_incidente_propio_o_staff ON public.historial_estados_incidencias FOR SELECT TO authenticated USING ((( SELECT privado.es_personal_autorizado() AS es_personal_autorizado) OR (( SELECT privado.es_usuario_activo() AS es_usuario_activo) AND (EXISTS ( SELECT 1
   FROM public.incidencias i
  WHERE ((i.id_incidencia = historial_estados_incidencias.id_incidencia) AND (i.id_usuario_reporta = ( SELECT auth.uid() AS uid))))))));


--
-- Name: incidencias consultar_incidencias_propias_o_staff; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_incidencias_propias_o_staff ON public.incidencias FOR SELECT TO authenticated USING (((( SELECT privado.es_usuario_activo() AS es_usuario_activo) AND (id_usuario_reporta = ( SELECT auth.uid() AS uid))) OR ( SELECT privado.es_personal_autorizado() AS es_personal_autorizado)));


--
-- Name: notificaciones consultar_notificaciones_propias; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_notificaciones_propias ON public.notificaciones FOR SELECT TO authenticated USING ((( SELECT privado.es_usuario_activo() AS es_usuario_activo) AND (id_usuario = ( SELECT auth.uid() AS uid))));


--
-- Name: perfiles_usuario consultar_perfil_propio_o_admin; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_perfil_propio_o_admin ON public.perfiles_usuario FOR SELECT TO authenticated USING (((id_usuario = ( SELECT auth.uid() AS uid)) OR ( SELECT privado.es_administrador() AS es_administrador)));


--
-- Name: registros_interoperabilidad consultar_registros_interoperabilidad_admin; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_registros_interoperabilidad_admin ON public.registros_interoperabilidad FOR SELECT TO authenticated USING (( SELECT privado.es_administrador() AS es_administrador));


--
-- Name: roles consultar_roles; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_roles ON public.roles FOR SELECT TO authenticated USING (( SELECT privado.es_usuario_activo() AS es_usuario_activo));


--
-- Name: sincronizaciones_incidencias consultar_sincronizaciones_admin; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_sincronizaciones_admin ON public.sincronizaciones_incidencias FOR SELECT TO authenticated USING (( SELECT privado.es_administrador() AS es_administrador));


--
-- Name: usuario_roles consultar_usuario_roles_propio_o_admin; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_usuario_roles_propio_o_admin ON public.usuario_roles FOR SELECT TO authenticated USING (((id_usuario = auth.uid()) OR (EXISTS ( SELECT 1
   FROM public.perfiles_usuario p
  WHERE ((p.id_usuario = auth.uid()) AND (p.id_rol = (3)::smallint) AND (p.activo IS TRUE))))));


--
-- Name: vacunaciones consultar_vacunaciones; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_vacunaciones ON public.vacunaciones FOR SELECT TO authenticated USING ((( SELECT privado.es_personal_autorizado() AS es_personal_autorizado) OR (( SELECT privado.es_usuario_activo() AS es_usuario_activo) AND (EXISTS ( SELECT 1
   FROM public.animales a
  WHERE ((a.id_animal = vacunaciones.id_animal) AND (a.activo IS TRUE)))))));


--
-- Name: vacunas consultar_vacunas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_vacunas ON public.vacunas FOR SELECT TO authenticated USING (( SELECT privado.es_usuario_activo() AS es_usuario_activo));


--
-- Name: zonas consultar_zonas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY consultar_zonas ON public.zonas FOR SELECT TO authenticated USING ((((activa IS TRUE) AND ( SELECT privado.es_usuario_activo() AS es_usuario_activo)) OR ( SELECT privado.es_personal_autorizado() AS es_personal_autorizado)));


--
-- Name: dispositivos_fcm; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.dispositivos_fcm ENABLE ROW LEVEL SECURITY;

--
-- Name: electores_administrativos; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.electores_administrativos ENABLE ROW LEVEL SECURITY;

--
-- Name: envios_gobernanza; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.envios_gobernanza ENABLE ROW LEVEL SECURITY;

--
-- Name: eventos_gobernanza; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.eventos_gobernanza ENABLE ROW LEVEL SECURITY;

--
-- Name: animales excluir_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_animales_eliminados ON public.animales AS RESTRICTIVE FOR SELECT TO authenticated USING ((eliminado IS FALSE));


--
-- Name: avistamientos excluir_avistamientos_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_avistamientos_animales_eliminados ON public.avistamientos AS RESTRICTIVE FOR SELECT TO authenticated USING (privado.referencia_animal_no_eliminada(id_animal));


--
-- Name: coincidencias_fotograficas excluir_coincidencias_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_coincidencias_animales_eliminados ON public.coincidencias_fotograficas AS RESTRICTIVE FOR SELECT TO authenticated USING ((privado.referencia_animal_no_eliminada(id_animal_candidato) AND privado.referencia_avistamiento_no_eliminada(id_avistamiento)));


--
-- Name: comportamientos excluir_comportamientos_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_comportamientos_animales_eliminados ON public.comportamientos AS RESTRICTIVE FOR SELECT TO authenticated USING (privado.referencia_animal_no_eliminada(id_animal));


--
-- Name: fotografias excluir_fotografias_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_fotografias_animales_eliminados ON public.fotografias AS RESTRICTIVE FOR SELECT TO authenticated USING ((privado.referencia_animal_no_eliminada(id_animal) AND privado.referencia_avistamiento_no_eliminada(id_avistamiento)));


--
-- Name: historial_estados_incidencias excluir_historial_incidencias_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_historial_incidencias_animales_eliminados ON public.historial_estados_incidencias AS RESTRICTIVE FOR SELECT TO authenticated USING (privado.notificacion_referencia_vigente(id_incidencia, NULL::uuid));


--
-- Name: historial_reevaluaciones_comportamiento excluir_historial_reevaluaciones_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_historial_reevaluaciones_animales_eliminados ON public.historial_reevaluaciones_comportamiento AS RESTRICTIVE FOR SELECT TO authenticated USING ((privado.referencia_animal_no_eliminada(id_animal) AND privado.referencia_reevaluacion_no_eliminada(id_reevaluacion)));


--
-- Name: incidencias excluir_incidencias_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_incidencias_animales_eliminados ON public.incidencias AS RESTRICTIVE FOR SELECT TO authenticated USING ((privado.referencia_animal_no_eliminada(id_animal) AND privado.referencia_avistamiento_no_eliminada(id_avistamiento)));


--
-- Name: registros_interoperabilidad excluir_interoperabilidad_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_interoperabilidad_animales_eliminados ON public.registros_interoperabilidad AS RESTRICTIVE FOR SELECT TO authenticated USING (privado.interoperabilidad_referencia_vigente((entidad_afectada)::text, id_entidad));


--
-- Name: notificaciones excluir_notificaciones_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_notificaciones_animales_eliminados ON public.notificaciones AS RESTRICTIVE FOR SELECT TO authenticated USING (privado.notificacion_referencia_vigente(id_incidencia, id_avistamiento));


--
-- Name: reevaluaciones_comportamiento excluir_reevaluaciones_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_reevaluaciones_animales_eliminados ON public.reevaluaciones_comportamiento AS RESTRICTIVE FOR SELECT TO authenticated USING (privado.referencia_animal_no_eliminada(id_animal));


--
-- Name: reevaluaciones_comportamiento excluir_reevaluaciones_incidencias_eliminadas; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_reevaluaciones_incidencias_eliminadas ON public.reevaluaciones_comportamiento AS RESTRICTIVE FOR SELECT TO authenticated USING (privado.notificacion_referencia_vigente(id_incidencia, NULL::uuid));


--
-- Name: sincronizaciones_incidencias excluir_sincronizaciones_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_sincronizaciones_animales_eliminados ON public.sincronizaciones_incidencias AS RESTRICTIVE FOR SELECT TO authenticated USING (privado.notificacion_referencia_vigente(id_incidencia, NULL::uuid));


--
-- Name: vacunaciones excluir_vacunaciones_animales_eliminados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY excluir_vacunaciones_animales_eliminados ON public.vacunaciones AS RESTRICTIVE FOR SELECT TO authenticated USING (privado.referencia_animal_no_eliminada(id_animal));


--
-- Name: fotografias; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.fotografias ENABLE ROW LEVEL SECURITY;

--
-- Name: historial_estados_incidencias; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.historial_estados_incidencias ENABLE ROW LEVEL SECURITY;

--
-- Name: historial_reevaluaciones_comportamiento; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.historial_reevaluaciones_comportamiento ENABLE ROW LEVEL SECURITY;

--
-- Name: incidencias; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.incidencias ENABLE ROW LEVEL SECURITY;

--
-- Name: notificaciones; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.notificaciones ENABLE ROW LEVEL SECURITY;

--
-- Name: perfiles_usuario; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.perfiles_usuario ENABLE ROW LEVEL SECURITY;

--
-- Name: reevaluaciones_comportamiento; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.reevaluaciones_comportamiento ENABLE ROW LEVEL SECURITY;

--
-- Name: reevaluaciones_comportamiento reevaluaciones_consultar_autorizados; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY reevaluaciones_consultar_autorizados ON public.reevaluaciones_comportamiento FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.perfiles_usuario p
  WHERE ((p.id_usuario = auth.uid()) AND (p.id_rol = ANY (ARRAY[2, 3])) AND (p.activo = true)))));


--
-- Name: registros_interoperabilidad; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.registros_interoperabilidad ENABLE ROW LEVEL SECURITY;

--
-- Name: roles; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.roles ENABLE ROW LEVEL SECURITY;

--
-- Name: sincronizaciones_incidencias; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.sincronizaciones_incidencias ENABLE ROW LEVEL SECURITY;

--
-- Name: solicitudes_administrativas; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.solicitudes_administrativas ENABLE ROW LEVEL SECURITY;

--
-- Name: usuario_roles; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.usuario_roles ENABLE ROW LEVEL SECURITY;

--
-- Name: vacunaciones; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.vacunaciones ENABLE ROW LEVEL SECURITY;

--
-- Name: vacunas; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.vacunas ENABLE ROW LEVEL SECURITY;

--
-- Name: vinculaciones_telegram; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.vinculaciones_telegram ENABLE ROW LEVEL SECURITY;

--
-- Name: votos_administrativos; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.votos_administrativos ENABLE ROW LEVEL SECURITY;

--
-- Name: zonas; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.zonas ENABLE ROW LEVEL SECURITY;

--
-- Name: SCHEMA privado; Type: ACL; Schema: -; Owner: postgres
--

GRANT USAGE ON SCHEMA privado TO authenticated;
GRANT USAGE ON SCHEMA privado TO service_role;


--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: pg_database_owner
--

GRANT USAGE ON SCHEMA public TO postgres;
GRANT USAGE ON SCHEMA public TO anon;
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE ON SCHEMA public TO service_role;
GRANT USAGE ON SCHEMA public TO supabase_auth_admin;


--
-- Name: FUNCTION actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text) TO service_role;


--
-- Name: FUNCTION aplicar_transicion_incidencia(p_id_usuario uuid, p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text, p_validar_por_asignacion boolean); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.aplicar_transicion_incidencia(p_id_usuario uuid, p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text, p_validar_por_asignacion boolean) FROM PUBLIC;


--
-- Name: FUNCTION asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) TO authenticated;


--
-- Name: FUNCTION asignar_zona_habitual_rf11(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.asignar_zona_habitual_rf11(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.asignar_zona_habitual_rf11(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) TO authenticated;


--
-- Name: FUNCTION avistamiento_json(p_id_avistamiento uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.avistamiento_json(p_id_avistamiento uuid) FROM PUBLIC;


--
-- Name: FUNCTION bloquear_administradores_activos(p_excluir_usuario uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.bloquear_administradores_activos(p_excluir_usuario uuid) FROM PUBLIC;


--
-- Name: FUNCTION calcular_estado_animal(p_revision text, p_vacunas text, p_conducta text); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.calcular_estado_animal(p_revision text, p_vacunas text, p_conducta text) FROM PUBLIC;


--
-- Name: FUNCTION clasificar_geocercas_rf11(p extensions.geometry); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.clasificar_geocercas_rf11(p extensions.geometry) FROM PUBLIC;


--
-- Name: FUNCTION contar_administradores_asignados(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.contar_administradores_asignados() FROM PUBLIC;


--
-- Name: FUNCTION crear_perfil_usuario(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.crear_perfil_usuario() FROM PUBLIC;


--
-- Name: FUNCTION es_administrador(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.es_administrador() FROM PUBLIC;
GRANT ALL ON FUNCTION privado.es_administrador() TO authenticated;


--
-- Name: FUNCTION es_personal_autorizado(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.es_personal_autorizado() FROM PUBLIC;
GRANT ALL ON FUNCTION privado.es_personal_autorizado() TO authenticated;


--
-- Name: FUNCTION es_usuario_activo(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.es_usuario_activo() FROM PUBLIC;
GRANT ALL ON FUNCTION privado.es_usuario_activo() TO authenticated;


--
-- Name: FUNCTION exigir_rol_animal(p_usuario uuid, p_roles smallint[]); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.exigir_rol_animal(p_usuario uuid, p_roles smallint[]) FROM PUBLIC;


--
-- Name: FUNCTION exigir_rol_asignado(p_usuario uuid, p_roles smallint[]); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.exigir_rol_asignado(p_usuario uuid, p_roles smallint[]) FROM PUBLIC;


--
-- Name: FUNCTION ficha_animal_json(p_id uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.ficha_animal_json(p_id uuid) FROM PUBLIC;


--
-- Name: FUNCTION finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text) TO service_role;


--
-- Name: FUNCTION fn_proteger_datos_animal_relacionados(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.fn_proteger_datos_animal_relacionados() FROM PUBLIC;


--
-- Name: FUNCTION fn_proteger_estado_ficha_animal(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.fn_proteger_estado_ficha_animal() FROM PUBLIC;


--
-- Name: FUNCTION generar_incidencia_automatica_fuera_zona(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.generar_incidencia_automatica_fuera_zona() FROM PUBLIC;


--
-- Name: FUNCTION generar_notificaciones_cambio_estado_incidencia(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.generar_notificaciones_cambio_estado_incidencia() FROM PUBLIC;


--
-- Name: FUNCTION generar_notificaciones_nueva_incidencia(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.generar_notificaciones_nueva_incidencia() FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_administradores(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_administradores() FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_asignar_personal_base(p_actor uuid, p_afectado uuid, p_fecha timestamp with time zone); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_asignar_personal_base(p_actor uuid, p_afectado uuid, p_fecha timestamp with time zone) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_aviso_plazo_confirmado(p_id uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_aviso_plazo_confirmado(p_id uuid) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_cerrar_sin_cambio(p_id uuid, p_actor uuid, p_estado text, p_motivo text); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_cerrar_sin_cambio(p_id uuid, p_actor uuid, p_estado text, p_motivo text) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_composicion_valida(p_id uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_composicion_valida(p_id uuid) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_congelar_perfiles(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_congelar_perfiles() FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_congelar_roles_admin(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_congelar_roles_admin() FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_crear_colectiva(p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_crear_colectiva(p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_decidir_vencimiento(p_id uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_decidir_vencimiento(p_id uuid) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_ejecutar_colectiva(p_id uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_ejecutar_colectiva(p_id uuid) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_ejecutar_individual_verificada(p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_ejecutar_individual_verificada(p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_evento(p_solicitud uuid, p_actor uuid, p_tipo text, p_detalles jsonb, p_destinatarios uuid[]); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_evento(p_solicitud uuid, p_actor uuid, p_tipo text, p_detalles jsonb, p_destinatarios uuid[]) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_exigir_actor(p_actor uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_exigir_actor(p_actor uuid) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_iniciar_plazo(p_id uuid, p_duracion interval); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_iniciar_plazo(p_id uuid, p_duracion interval) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_oponerse(p_actor uuid, p_id uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_oponerse(p_actor uuid, p_id uuid) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_publicar_aviso_aplicacion(p_id uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_publicar_aviso_aplicacion(p_id uuid) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_regularizar_personal_admin(p_actor uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_regularizar_personal_admin(p_actor uuid) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_roles(p_usuario uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_roles(p_usuario uuid) FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_usuario_sesion(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_usuario_sesion() FROM PUBLIC;


--
-- Name: FUNCTION gobernanza_votar(p_actor uuid, p_id uuid, p_voto text); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.gobernanza_votar(p_actor uuid, p_id uuid, p_voto text) FROM PUBLIC;


--
-- Name: FUNCTION incidencia_json(p_id_incidencia uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.incidencia_json(p_id_incidencia uuid) FROM PUBLIC;


--
-- Name: FUNCTION insertar_fila_avistamiento(p_id_avistamiento uuid, p_id_animal uuid, p_usuario uuid, p_longitud double precision, p_latitud double precision, p_precision_gps_m numeric, p_observaciones text, p_fecha_avistamiento timestamp with time zone); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.insertar_fila_avistamiento(p_id_avistamiento uuid, p_id_animal uuid, p_usuario uuid, p_longitud double precision, p_latitud double precision, p_precision_gps_m numeric, p_observaciones text, p_fecha_avistamiento timestamp with time zone) FROM PUBLIC;


--
-- Name: FUNCTION interoperabilidad_referencia_vigente(p_entidad text, p_id_entidad uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.interoperabilidad_referencia_vigente(p_entidad text, p_id_entidad uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.interoperabilidad_referencia_vigente(p_entidad text, p_id_entidad uuid) TO authenticated;


--
-- Name: FUNCTION latitud_avistamiento(p_id_avistamiento uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.latitud_avistamiento(p_id_avistamiento uuid) FROM PUBLIC;


--
-- Name: FUNCTION listar_geocercas_rf11(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.listar_geocercas_rf11() FROM PUBLIC;
GRANT ALL ON FUNCTION privado.listar_geocercas_rf11() TO authenticated;


--
-- Name: FUNCTION listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer) TO authenticated;


--
-- Name: FUNCTION longitud_avistamiento(p_id_avistamiento uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.longitud_avistamiento(p_id_avistamiento uuid) FROM PUBLIC;


--
-- Name: FUNCTION notificacion_referencia_vigente(p_id_incidencia uuid, p_id_avistamiento uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.notificacion_referencia_vigente(p_id_incidencia uuid, p_id_avistamiento uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.notificacion_referencia_vigente(p_id_incidencia uuid, p_id_avistamiento uuid) TO authenticated;


--
-- Name: FUNCTION proteger_actualizacion_notificacion(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_actualizacion_notificacion() FROM PUBLIC;


--
-- Name: FUNCTION proteger_animal_escritura(p_id_animal uuid, p_exigir_activa boolean); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_animal_escritura(p_id_animal uuid, p_exigir_activa boolean) FROM PUBLIC;


--
-- Name: FUNCTION proteger_avistamiento_escritura(p_id_avistamiento uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_avistamiento_escritura(p_id_avistamiento uuid) FROM PUBLIC;


--
-- Name: FUNCTION proteger_identidad_avistamiento_con_incidencia(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_identidad_avistamiento_con_incidencia() FROM PUBLIC;


--
-- Name: FUNCTION proteger_incidencia_escritura(p_id_incidencia uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_incidencia_escritura(p_id_incidencia uuid) FROM PUBLIC;


--
-- Name: FUNCTION proteger_reclamo_notificacion_fcm(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_reclamo_notificacion_fcm() FROM PUBLIC;


--
-- Name: FUNCTION proteger_reclamo_sincronizacion_incidencia(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_reclamo_sincronizacion_incidencia() FROM PUBLIC;


--
-- Name: FUNCTION proteger_referencias_notificacion(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_referencias_notificacion() FROM PUBLIC;


--
-- Name: FUNCTION proteger_ultimo_admin_en_perfil(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_ultimo_admin_en_perfil() FROM PUBLIC;


--
-- Name: FUNCTION proteger_usuario_roles(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.proteger_usuario_roles() FROM PUBLIC;


--
-- Name: FUNCTION reclamar_aviso_telegram_general(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.reclamar_aviso_telegram_general() FROM PUBLIC;
GRANT ALL ON FUNCTION privado.reclamar_aviso_telegram_general() TO service_role;


--
-- Name: FUNCTION reclamar_aviso_telegram_piloto(p_id_reportante uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.reclamar_aviso_telegram_piloto(p_id_reportante uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.reclamar_aviso_telegram_piloto(p_id_reportante uuid) TO service_role;


--
-- Name: FUNCTION reclamar_notificaciones_fcm_pendientes(p_id_incidencia uuid, p_max_reintentos integer, p_segundos_expiracion_procesando integer); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.reclamar_notificaciones_fcm_pendientes(p_id_incidencia uuid, p_max_reintentos integer, p_segundos_expiracion_procesando integer) FROM PUBLIC;


--
-- Name: FUNCTION recuperar_analisis_gemini_abandonados(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.recuperar_analisis_gemini_abandonados() FROM PUBLIC;


--
-- Name: FUNCTION recuperar_avisos_telegram_abandonados(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.recuperar_avisos_telegram_abandonados() FROM PUBLIC;


--
-- Name: FUNCTION recuperar_reclamaciones_fcm(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.recuperar_reclamaciones_fcm() FROM PUBLIC;


--
-- Name: FUNCTION referencia_animal_no_eliminada(p_id_animal uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.referencia_animal_no_eliminada(p_id_animal uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.referencia_animal_no_eliminada(p_id_animal uuid) TO authenticated;


--
-- Name: FUNCTION referencia_avistamiento_no_eliminada(p_id_avistamiento uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.referencia_avistamiento_no_eliminada(p_id_avistamiento uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.referencia_avistamiento_no_eliminada(p_id_avistamiento uuid) TO authenticated;


--
-- Name: FUNCTION referencia_reevaluacion_no_eliminada(p_id_reevaluacion uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.referencia_reevaluacion_no_eliminada(p_id_reevaluacion uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION privado.referencia_reevaluacion_no_eliminada(p_id_reevaluacion uuid) TO authenticated;


--
-- Name: FUNCTION ubicacion_dentro_campus(p_ubicacion extensions.geometry); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.ubicacion_dentro_campus(p_ubicacion extensions.geometry) FROM PUBLIC;


--
-- Name: FUNCTION usuario_administracion_json(p_id_usuario uuid); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.usuario_administracion_json(p_id_usuario uuid) FROM PUBLIC;


--
-- Name: FUNCTION validar_campus_avistamiento(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.validar_campus_avistamiento() FROM PUBLIC;


--
-- Name: FUNCTION validar_eliminacion_sin_operaciones_pendientes(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.validar_eliminacion_sin_operaciones_pendientes() FROM PUBLIC;


--
-- Name: FUNCTION validar_rol_seleccionado_perfil(); Type: ACL; Schema: privado; Owner: postgres
--

REVOKE ALL ON FUNCTION privado.validar_rol_seleccionado_perfil() FROM PUBLIC;


--
-- Name: FUNCTION actualizar_estado_incidencia(p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.actualizar_estado_incidencia(p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.actualizar_estado_incidencia(p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text) TO anon;
GRANT ALL ON FUNCTION public.actualizar_estado_incidencia(p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text) TO authenticated;
GRANT ALL ON FUNCTION public.actualizar_estado_incidencia(p_id_incidencia uuid, p_estado_esperado text, p_nuevo_estado text) TO service_role;


--
-- Name: FUNCTION actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.actualizar_incidencia_desde_telegram(p_id_incidencia uuid, p_id_mensaje bigint, p_telegram_user_id bigint, p_estado_esperado text, p_nuevo_estado text) TO service_role;


--
-- Name: FUNCTION actualizar_mi_avatar(p_avatar_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.actualizar_mi_avatar(p_avatar_id integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.actualizar_mi_avatar(p_avatar_id integer) TO authenticated;


--
-- Name: FUNCTION agregar_rol_usuario(p_id_usuario uuid, p_id_rol smallint); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.agregar_rol_usuario(p_id_usuario uuid, p_id_rol smallint) FROM PUBLIC;
GRANT ALL ON FUNCTION public.agregar_rol_usuario(p_id_usuario uuid, p_id_rol smallint) TO authenticated;


--
-- Name: FUNCTION archivar_ficha_animal(p_id_animal uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.archivar_ficha_animal(p_id_animal uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.archivar_ficha_animal(p_id_animal uuid) TO authenticated;


--
-- Name: FUNCTION asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) FROM PUBLIC;
GRANT ALL ON FUNCTION public.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) TO anon;
GRANT ALL ON FUNCTION public.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) TO authenticated;
GRANT ALL ON FUNCTION public.asignar_rol_usuario(p_id_usuario uuid, p_id_rol smallint, p_rol_esperado smallint) TO service_role;


--
-- Name: FUNCTION asignar_zona_habitual(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.asignar_zona_habitual(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.asignar_zona_habitual(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) TO anon;
GRANT ALL ON FUNCTION public.asignar_zona_habitual(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) TO authenticated;
GRANT ALL ON FUNCTION public.asignar_zona_habitual(p_id_animal uuid, p_id_zona uuid, p_zona_esperada uuid) TO service_role;


--
-- Name: FUNCTION aviso_telegram_disponible(p_id_sincronizacion uuid, p_id_incidencia uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.aviso_telegram_disponible(p_id_sincronizacion uuid, p_id_incidencia uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.aviso_telegram_disponible(p_id_sincronizacion uuid, p_id_incidencia uuid) TO service_role;


--
-- Name: FUNCTION confirmar_identificacion_fotografica(p_id_avistamiento uuid, p_id_coincidencia uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.confirmar_identificacion_fotografica(p_id_avistamiento uuid, p_id_coincidencia uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.confirmar_identificacion_fotografica(p_id_avistamiento uuid, p_id_coincidencia uuid) TO anon;
GRANT ALL ON FUNCTION public.confirmar_identificacion_fotografica(p_id_avistamiento uuid, p_id_coincidencia uuid) TO authenticated;
GRANT ALL ON FUNCTION public.confirmar_identificacion_fotografica(p_id_avistamiento uuid, p_id_coincidencia uuid) TO service_role;


--
-- Name: FUNCTION consultar_gobernanza(p_id uuid, p_limite integer, p_desplazamiento integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.consultar_gobernanza(p_id uuid, p_limite integer, p_desplazamiento integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.consultar_gobernanza(p_id uuid, p_limite integer, p_desplazamiento integer) TO authenticated;


--
-- Name: FUNCTION consultar_identificacion_fotografica(p_id_avistamiento uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.consultar_identificacion_fotografica(p_id_avistamiento uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.consultar_identificacion_fotografica(p_id_avistamiento uuid) TO anon;
GRANT ALL ON FUNCTION public.consultar_identificacion_fotografica(p_id_avistamiento uuid) TO authenticated;
GRANT ALL ON FUNCTION public.consultar_identificacion_fotografica(p_id_avistamiento uuid) TO service_role;


--
-- Name: FUNCTION crear_solicitud_gobernanza(p_afectado uuid, p_tipo text, p_motivo text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.crear_solicitud_gobernanza(p_afectado uuid, p_tipo text, p_motivo text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.crear_solicitud_gobernanza(p_afectado uuid, p_tipo text, p_motivo text) TO authenticated;


--
-- Name: FUNCTION desarchivar_ficha_animal(p_id_animal uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.desarchivar_ficha_animal(p_id_animal uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.desarchivar_ficha_animal(p_id_animal uuid) TO authenticated;


--
-- Name: FUNCTION descartar_identificacion_fotografica(p_id_avistamiento uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.descartar_identificacion_fotografica(p_id_avistamiento uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.descartar_identificacion_fotografica(p_id_avistamiento uuid) TO anon;
GRANT ALL ON FUNCTION public.descartar_identificacion_fotografica(p_id_avistamiento uuid) TO authenticated;
GRANT ALL ON FUNCTION public.descartar_identificacion_fotografica(p_id_avistamiento uuid) TO service_role;


--
-- Name: FUNCTION desvincular_dispositivo_fcm(p_token_fcm text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.desvincular_dispositivo_fcm(p_token_fcm text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.desvincular_dispositivo_fcm(p_token_fcm text) TO authenticated;


--
-- Name: FUNCTION ejecutar_gobernanza_identidad_servidor(p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text, p_sesion_actual uuid, p_sesion_verificada uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.ejecutar_gobernanza_identidad_servidor(p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text, p_sesion_actual uuid, p_sesion_verificada uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.ejecutar_gobernanza_identidad_servidor(p_id uuid, p_actor uuid, p_afectado uuid, p_tipo text, p_motivo text, p_sesion_actual uuid, p_sesion_verificada uuid) TO service_role;


--
-- Name: FUNCTION eliminar_ficha_animal(p_id_animal uuid, p_motivo text, p_confirmacion text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.eliminar_ficha_animal(p_id_animal uuid, p_motivo text, p_confirmacion text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.eliminar_ficha_animal(p_id_animal uuid, p_motivo text, p_confirmacion text) TO authenticated;


--
-- Name: FUNCTION finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.finalizar_aviso_telegram_piloto(p_id_sincronizacion uuid, p_id_mensaje bigint, p_error text) TO service_role;


--
-- Name: FUNCTION finalizar_correo_gobernanza(p_id uuid, p_intento integer, p_resultado text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.finalizar_correo_gobernanza(p_id uuid, p_intento integer, p_resultado text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.finalizar_correo_gobernanza(p_id uuid, p_intento integer, p_resultado text) TO service_role;


--
-- Name: FUNCTION finalizar_identificacion_fotografica(p_id_analisis uuid, p_id_usuario uuid, p_coincidencias jsonb, p_error text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.finalizar_identificacion_fotografica(p_id_analisis uuid, p_id_usuario uuid, p_coincidencias jsonb, p_error text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.finalizar_identificacion_fotografica(p_id_analisis uuid, p_id_usuario uuid, p_coincidencias jsonb, p_error text) TO anon;
GRANT ALL ON FUNCTION public.finalizar_identificacion_fotografica(p_id_analisis uuid, p_id_usuario uuid, p_coincidencias jsonb, p_error text) TO authenticated;
GRANT ALL ON FUNCTION public.finalizar_identificacion_fotografica(p_id_analisis uuid, p_id_usuario uuid, p_coincidencias jsonb, p_error text) TO service_role;


--
-- Name: FUNCTION finalizar_notificacion_fcm(p_id_notificacion uuid, p_id_reclamo uuid, p_estado text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.finalizar_notificacion_fcm(p_id_notificacion uuid, p_id_reclamo uuid, p_estado text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.finalizar_notificacion_fcm(p_id_notificacion uuid, p_id_reclamo uuid, p_estado text) TO service_role;


--
-- Name: FUNCTION finalizar_push_gobernanza(p_id uuid, p_intento integer, p_resultado text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.finalizar_push_gobernanza(p_id uuid, p_intento integer, p_resultado text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.finalizar_push_gobernanza(p_id uuid, p_intento integer, p_resultado text) TO service_role;


--
-- Name: FUNCTION fn_crear_reevaluacion_comportamiento(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_crear_reevaluacion_comportamiento() FROM PUBLIC;


--
-- Name: FUNCTION incidencia_fcm_disponible(p_id_incidencia uuid, p_id_notificacion uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.incidencia_fcm_disponible(p_id_incidencia uuid, p_id_notificacion uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.incidencia_fcm_disponible(p_id_incidencia uuid, p_id_notificacion uuid) TO service_role;


--
-- Name: FUNCTION iniciar_identificacion_fotografica(p_id_avistamiento uuid, p_id_usuario uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.iniciar_identificacion_fotografica(p_id_avistamiento uuid, p_id_usuario uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.iniciar_identificacion_fotografica(p_id_avistamiento uuid, p_id_usuario uuid) TO anon;
GRANT ALL ON FUNCTION public.iniciar_identificacion_fotografica(p_id_avistamiento uuid, p_id_usuario uuid) TO authenticated;
GRANT ALL ON FUNCTION public.iniciar_identificacion_fotografica(p_id_avistamiento uuid, p_id_usuario uuid) TO service_role;


--
-- Name: FUNCTION iniciar_reevaluacion_comportamiento(p_id_reevaluacion uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.iniciar_reevaluacion_comportamiento(p_id_reevaluacion uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.iniciar_reevaluacion_comportamiento(p_id_reevaluacion uuid) TO authenticated;


--
-- Name: FUNCTION listar_avistamientos_recientes(p_id_animal uuid, p_limite integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.listar_avistamientos_recientes(p_id_animal uuid, p_limite integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.listar_avistamientos_recientes(p_id_animal uuid, p_limite integer) TO anon;
GRANT ALL ON FUNCTION public.listar_avistamientos_recientes(p_id_animal uuid, p_limite integer) TO authenticated;
GRANT ALL ON FUNCTION public.listar_avistamientos_recientes(p_id_animal uuid, p_limite integer) TO service_role;


--
-- Name: FUNCTION listar_fichas_animales(p_solo_propios boolean); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.listar_fichas_animales(p_solo_propios boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION public.listar_fichas_animales(p_solo_propios boolean) TO anon;
GRANT ALL ON FUNCTION public.listar_fichas_animales(p_solo_propios boolean) TO authenticated;
GRANT ALL ON FUNCTION public.listar_fichas_animales(p_solo_propios boolean) TO service_role;


--
-- Name: FUNCTION listar_geocercas(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.listar_geocercas() FROM PUBLIC;
GRANT ALL ON FUNCTION public.listar_geocercas() TO anon;
GRANT ALL ON FUNCTION public.listar_geocercas() TO authenticated;
GRANT ALL ON FUNCTION public.listar_geocercas() TO service_role;


--
-- Name: FUNCTION listar_incidencias(p_estado text, p_id_animal uuid, p_limite integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.listar_incidencias(p_estado text, p_id_animal uuid, p_limite integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.listar_incidencias(p_estado text, p_id_animal uuid, p_limite integer) TO anon;
GRANT ALL ON FUNCTION public.listar_incidencias(p_estado text, p_id_animal uuid, p_limite integer) TO authenticated;
GRANT ALL ON FUNCTION public.listar_incidencias(p_estado text, p_id_animal uuid, p_limite integer) TO service_role;


--
-- Name: FUNCTION listar_incidencias_fcm_elegibles(p_limite integer, p_max_reintentos integer, p_segundos_expiracion_procesando integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.listar_incidencias_fcm_elegibles(p_limite integer, p_max_reintentos integer, p_segundos_expiracion_procesando integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.listar_incidencias_fcm_elegibles(p_limite integer, p_max_reintentos integer, p_segundos_expiracion_procesando integer) TO service_role;


--
-- Name: FUNCTION listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer) TO anon;
GRANT ALL ON FUNCTION public.listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer) TO authenticated;
GRANT ALL ON FUNCTION public.listar_usuarios_administracion(p_busqueda text, p_limite integer, p_desplazamiento integer) TO service_role;


--
-- Name: FUNCTION obtener_avistamiento(p_id_avistamiento uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.obtener_avistamiento(p_id_avistamiento uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.obtener_avistamiento(p_id_avistamiento uuid) TO anon;
GRANT ALL ON FUNCTION public.obtener_avistamiento(p_id_avistamiento uuid) TO authenticated;
GRANT ALL ON FUNCTION public.obtener_avistamiento(p_id_avistamiento uuid) TO service_role;


--
-- Name: FUNCTION obtener_detalle_incidencia(p_id_incidencia uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.obtener_detalle_incidencia(p_id_incidencia uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.obtener_detalle_incidencia(p_id_incidencia uuid) TO anon;
GRANT ALL ON FUNCTION public.obtener_detalle_incidencia(p_id_incidencia uuid) TO authenticated;
GRANT ALL ON FUNCTION public.obtener_detalle_incidencia(p_id_incidencia uuid) TO service_role;


--
-- Name: FUNCTION obtener_ficha_animal(p_id_animal uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.obtener_ficha_animal(p_id_animal uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.obtener_ficha_animal(p_id_animal uuid) TO anon;
GRANT ALL ON FUNCTION public.obtener_ficha_animal(p_id_animal uuid) TO authenticated;
GRANT ALL ON FUNCTION public.obtener_ficha_animal(p_id_animal uuid) TO service_role;


--
-- Name: FUNCTION obtener_mi_avatar(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.obtener_mi_avatar() FROM PUBLIC;
GRANT ALL ON FUNCTION public.obtener_mi_avatar() TO authenticated;


--
-- Name: FUNCTION obtener_mis_roles_asignados(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.obtener_mis_roles_asignados() FROM PUBLIC;
GRANT ALL ON FUNCTION public.obtener_mis_roles_asignados() TO authenticated;


--
-- Name: FUNCTION oponerse_solicitud_gobernanza(p_id uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.oponerse_solicitud_gobernanza(p_id uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.oponerse_solicitud_gobernanza(p_id uuid) TO authenticated;


--
-- Name: FUNCTION patitas_marcar_notificacion_leida(p_id_notificacion uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.patitas_marcar_notificacion_leida(p_id_notificacion uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.patitas_marcar_notificacion_leida(p_id_notificacion uuid) TO anon;
GRANT ALL ON FUNCTION public.patitas_marcar_notificacion_leida(p_id_notificacion uuid) TO authenticated;
GRANT ALL ON FUNCTION public.patitas_marcar_notificacion_leida(p_id_notificacion uuid) TO service_role;


--
-- Name: FUNCTION patitas_marcar_todas_leidas(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.patitas_marcar_todas_leidas() FROM PUBLIC;
GRANT ALL ON FUNCTION public.patitas_marcar_todas_leidas() TO anon;
GRANT ALL ON FUNCTION public.patitas_marcar_todas_leidas() TO authenticated;
GRANT ALL ON FUNCTION public.patitas_marcar_todas_leidas() TO service_role;


--
-- Name: FUNCTION preparar_avistamiento(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.preparar_avistamiento(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.preparar_avistamiento(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text) TO service_role;


--
-- Name: FUNCTION procesar_avisos_gobernanza_aplicacion(p_limite integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.procesar_avisos_gobernanza_aplicacion(p_limite integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.procesar_avisos_gobernanza_aplicacion(p_limite integer) TO service_role;


--
-- Name: FUNCTION procesar_plazos_gobernanza(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.procesar_plazos_gobernanza() FROM PUBLIC;
GRANT ALL ON FUNCTION public.procesar_plazos_gobernanza() TO service_role;


--
-- Name: FUNCTION reclamar_aviso_telegram_general(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.reclamar_aviso_telegram_general() FROM PUBLIC;
GRANT ALL ON FUNCTION public.reclamar_aviso_telegram_general() TO service_role;


--
-- Name: FUNCTION reclamar_aviso_telegram_piloto(p_id_reportante uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.reclamar_aviso_telegram_piloto(p_id_reportante uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.reclamar_aviso_telegram_piloto(p_id_reportante uuid) TO service_role;


--
-- Name: FUNCTION reclamar_correos_gobernanza(p_limite integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.reclamar_correos_gobernanza(p_limite integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.reclamar_correos_gobernanza(p_limite integer) TO service_role;


--
-- Name: FUNCTION reclamar_notificaciones_fcm_pendientes(p_id_incidencia uuid, p_max_reintentos integer, p_segundos_expiracion_procesando integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.reclamar_notificaciones_fcm_pendientes(p_id_incidencia uuid, p_max_reintentos integer, p_segundos_expiracion_procesando integer) FROM PUBLIC;


--
-- Name: FUNCTION reclamar_notificaciones_fcm_v2(p_id_incidencia uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.reclamar_notificaciones_fcm_v2(p_id_incidencia uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.reclamar_notificaciones_fcm_v2(p_id_incidencia uuid) TO service_role;


--
-- Name: FUNCTION reclamar_push_gobernanza(p_limite integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.reclamar_push_gobernanza(p_limite integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.reclamar_push_gobernanza(p_limite integer) TO service_role;


--
-- Name: FUNCTION reclamo_fcm_vigente(p_id_incidencia uuid, p_id_notificacion uuid, p_id_reclamo uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.reclamo_fcm_vigente(p_id_incidencia uuid, p_id_notificacion uuid, p_id_reclamo uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.reclamo_fcm_vigente(p_id_incidencia uuid, p_id_notificacion uuid, p_id_reclamo uuid) TO service_role;


--
-- Name: FUNCTION registrar_animal_con_foto(p_usuario uuid, p_id_animal uuid, p_nombre text, p_especie text, p_raza text, p_sexo text, p_descripcion text, p_url_fotografia text, p_public_id text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.registrar_animal_con_foto(p_usuario uuid, p_id_animal uuid, p_nombre text, p_especie text, p_raza text, p_sexo text, p_descripcion text, p_url_fotografia text, p_public_id text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.registrar_animal_con_foto(p_usuario uuid, p_id_animal uuid, p_nombre text, p_especie text, p_raza text, p_sexo text, p_descripcion text, p_url_fotografia text, p_public_id text) TO anon;
GRANT ALL ON FUNCTION public.registrar_animal_con_foto(p_usuario uuid, p_id_animal uuid, p_nombre text, p_especie text, p_raza text, p_sexo text, p_descripcion text, p_url_fotografia text, p_public_id text) TO authenticated;
GRANT ALL ON FUNCTION public.registrar_animal_con_foto(p_usuario uuid, p_id_animal uuid, p_nombre text, p_especie text, p_raza text, p_sexo text, p_descripcion text, p_url_fotografia text, p_public_id text) TO service_role;


--
-- Name: FUNCTION registrar_avistamiento_con_foto(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text, p_url_fotografia text, p_public_id text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.registrar_avistamiento_con_foto(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text, p_url_fotografia text, p_public_id text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.registrar_avistamiento_con_foto(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text, p_url_fotografia text, p_public_id text) TO anon;
GRANT ALL ON FUNCTION public.registrar_avistamiento_con_foto(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text, p_url_fotografia text, p_public_id text) TO authenticated;
GRANT ALL ON FUNCTION public.registrar_avistamiento_con_foto(p_usuario uuid, p_id_avistamiento uuid, p_id_animal uuid, p_latitud double precision, p_longitud double precision, p_precision_gps_m numeric, p_fecha_avistamiento timestamp with time zone, p_observaciones text, p_url_fotografia text, p_public_id text) TO service_role;


--
-- Name: FUNCTION registrar_dispositivo_fcm(p_token_fcm text, p_tipo_dispositivo text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.registrar_dispositivo_fcm(p_token_fcm text, p_tipo_dispositivo text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.registrar_dispositivo_fcm(p_token_fcm text, p_tipo_dispositivo text) TO authenticated;


--
-- Name: FUNCTION registrar_incidencia(p_id_incidencia uuid, p_id_animal uuid, p_tipo text, p_descripcion text, p_latitud double precision, p_longitud double precision, p_id_avistamiento uuid); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.registrar_incidencia(p_id_incidencia uuid, p_id_animal uuid, p_tipo text, p_descripcion text, p_latitud double precision, p_longitud double precision, p_id_avistamiento uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.registrar_incidencia(p_id_incidencia uuid, p_id_animal uuid, p_tipo text, p_descripcion text, p_latitud double precision, p_longitud double precision, p_id_avistamiento uuid) TO authenticated;


--
-- Name: FUNCTION registrar_reevaluacion_comportamiento(p_id_reevaluacion uuid, p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.registrar_reevaluacion_comportamiento(p_id_reevaluacion uuid, p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.registrar_reevaluacion_comportamiento(p_id_reevaluacion uuid, p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text) TO authenticated;


--
-- Name: FUNCTION resolver_reevaluacion_sin_nueva_evaluacion(p_id_reevaluacion uuid, p_observaciones text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.resolver_reevaluacion_sin_nueva_evaluacion(p_id_reevaluacion uuid, p_observaciones text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.resolver_reevaluacion_sin_nueva_evaluacion(p_id_reevaluacion uuid, p_observaciones text) TO authenticated;


--
-- Name: FUNCTION retirar_rol_usuario(p_id_usuario uuid, p_id_rol smallint); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.retirar_rol_usuario(p_id_usuario uuid, p_id_rol smallint) FROM PUBLIC;
GRANT ALL ON FUNCTION public.retirar_rol_usuario(p_id_usuario uuid, p_id_rol smallint) TO authenticated;


--
-- Name: FUNCTION revisar_registro_animal(p_id_animal uuid, p_resultado text, p_observacion text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.revisar_registro_animal(p_id_animal uuid, p_resultado text, p_observacion text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.revisar_registro_animal(p_id_animal uuid, p_resultado text, p_observacion text) TO anon;
GRANT ALL ON FUNCTION public.revisar_registro_animal(p_id_animal uuid, p_resultado text, p_observacion text) TO authenticated;
GRANT ALL ON FUNCTION public.revisar_registro_animal(p_id_animal uuid, p_resultado text, p_observacion text) TO service_role;


--
-- Name: FUNCTION rls_auto_enable(); Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON FUNCTION public.rls_auto_enable() TO anon;
GRANT ALL ON FUNCTION public.rls_auto_enable() TO authenticated;
GRANT ALL ON FUNCTION public.rls_auto_enable() TO service_role;


--
-- Name: FUNCTION seleccionar_rol_activo(p_id_rol smallint); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.seleccionar_rol_activo(p_id_rol smallint) FROM PUBLIC;
GRANT ALL ON FUNCTION public.seleccionar_rol_activo(p_id_rol smallint) TO authenticated;


--
-- Name: FUNCTION validar_comportamiento_animal(p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.validar_comportamiento_animal(p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.validar_comportamiento_animal(p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text) TO anon;
GRANT ALL ON FUNCTION public.validar_comportamiento_animal(p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text) TO authenticated;
GRANT ALL ON FUNCTION public.validar_comportamiento_animal(p_id_animal uuid, p_estado text, p_descripcion text, p_recomendaciones text) TO service_role;


--
-- Name: FUNCTION validar_correo_espoch(event jsonb); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.validar_correo_espoch(event jsonb) FROM PUBLIC;
GRANT ALL ON FUNCTION public.validar_correo_espoch(event jsonb) TO anon;
GRANT ALL ON FUNCTION public.validar_correo_espoch(event jsonb) TO authenticated;
GRANT ALL ON FUNCTION public.validar_correo_espoch(event jsonb) TO service_role;
GRANT ALL ON FUNCTION public.validar_correo_espoch(event jsonb) TO supabase_auth_admin;


--
-- Name: FUNCTION validar_vacunacion_animal(p_id_animal uuid, p_estado text, p_observaciones text, p_id_vacunacion uuid, p_nombre_vacuna text, p_fecha date, p_proxima_dosis date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.validar_vacunacion_animal(p_id_animal uuid, p_estado text, p_observaciones text, p_id_vacunacion uuid, p_nombre_vacuna text, p_fecha date, p_proxima_dosis date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.validar_vacunacion_animal(p_id_animal uuid, p_estado text, p_observaciones text, p_id_vacunacion uuid, p_nombre_vacuna text, p_fecha date, p_proxima_dosis date) TO anon;
GRANT ALL ON FUNCTION public.validar_vacunacion_animal(p_id_animal uuid, p_estado text, p_observaciones text, p_id_vacunacion uuid, p_nombre_vacuna text, p_fecha date, p_proxima_dosis date) TO authenticated;
GRANT ALL ON FUNCTION public.validar_vacunacion_animal(p_id_animal uuid, p_estado text, p_observaciones text, p_id_vacunacion uuid, p_nombre_vacuna text, p_fecha date, p_proxima_dosis date) TO service_role;


--
-- Name: FUNCTION votar_solicitud_gobernanza(p_id uuid, p_voto text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.votar_solicitud_gobernanza(p_id uuid, p_voto text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.votar_solicitud_gobernanza(p_id uuid, p_voto text) TO authenticated;


--
-- Name: TABLE animales; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.animales TO anon;
GRANT ALL ON TABLE public.animales TO authenticated;
GRANT ALL ON TABLE public.animales TO service_role;


--
-- Name: TABLE avistamientos; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.avistamientos TO anon;
GRANT ALL ON TABLE public.avistamientos TO authenticated;
GRANT ALL ON TABLE public.avistamientos TO service_role;


--
-- Name: TABLE bitacora_archivo_animales; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.bitacora_archivo_animales TO service_role;
GRANT SELECT ON TABLE public.bitacora_archivo_animales TO authenticated;


--
-- Name: SEQUENCE bitacora_archivo_animales_id_registro_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.bitacora_archivo_animales_id_registro_seq TO anon;
GRANT ALL ON SEQUENCE public.bitacora_archivo_animales_id_registro_seq TO authenticated;
GRANT ALL ON SEQUENCE public.bitacora_archivo_animales_id_registro_seq TO service_role;


--
-- Name: TABLE bitacora_cambio_roles; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.bitacora_cambio_roles TO service_role;
GRANT SELECT ON TABLE public.bitacora_cambio_roles TO authenticated;


--
-- Name: SEQUENCE bitacora_cambio_roles_id_registro_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.bitacora_cambio_roles_id_registro_seq TO anon;
GRANT ALL ON SEQUENCE public.bitacora_cambio_roles_id_registro_seq TO authenticated;
GRANT ALL ON SEQUENCE public.bitacora_cambio_roles_id_registro_seq TO service_role;


--
-- Name: TABLE coincidencias_fotograficas; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.coincidencias_fotograficas TO anon;
GRANT ALL ON TABLE public.coincidencias_fotograficas TO authenticated;
GRANT ALL ON TABLE public.coincidencias_fotograficas TO service_role;


--
-- Name: TABLE comportamientos; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.comportamientos TO anon;
GRANT ALL ON TABLE public.comportamientos TO authenticated;
GRANT ALL ON TABLE public.comportamientos TO service_role;


--
-- Name: TABLE dispositivos_fcm; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.dispositivos_fcm TO anon;
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.dispositivos_fcm TO authenticated;
GRANT ALL ON TABLE public.dispositivos_fcm TO service_role;


--
-- Name: TABLE fotografias; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.fotografias TO anon;
GRANT ALL ON TABLE public.fotografias TO authenticated;
GRANT ALL ON TABLE public.fotografias TO service_role;


--
-- Name: TABLE historial_estados_incidencias; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.historial_estados_incidencias TO anon;
GRANT ALL ON TABLE public.historial_estados_incidencias TO authenticated;
GRANT ALL ON TABLE public.historial_estados_incidencias TO service_role;


--
-- Name: TABLE incidencias; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.incidencias TO anon;
GRANT ALL ON TABLE public.incidencias TO authenticated;
GRANT ALL ON TABLE public.incidencias TO service_role;


--
-- Name: TABLE notificaciones; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.notificaciones TO anon;
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.notificaciones TO authenticated;
GRANT SELECT,INSERT,REFERENCES,DELETE,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.notificaciones TO service_role;


--
-- Name: COLUMN notificaciones.id_notificacion; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(id_notificacion) ON TABLE public.notificaciones TO service_role;


--
-- Name: COLUMN notificaciones.id_usuario; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(id_usuario) ON TABLE public.notificaciones TO service_role;


--
-- Name: COLUMN notificaciones.id_incidencia; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(id_incidencia) ON TABLE public.notificaciones TO service_role;


--
-- Name: COLUMN notificaciones.id_avistamiento; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(id_avistamiento) ON TABLE public.notificaciones TO service_role;


--
-- Name: COLUMN notificaciones.titulo; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(titulo) ON TABLE public.notificaciones TO service_role;


--
-- Name: COLUMN notificaciones.mensaje; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(mensaje) ON TABLE public.notificaciones TO service_role;


--
-- Name: COLUMN notificaciones.leida; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(leida) ON TABLE public.notificaciones TO service_role;


--
-- Name: COLUMN notificaciones.fecha_envio; Type: ACL; Schema: public; Owner: postgres
--

GRANT UPDATE(fecha_envio) ON TABLE public.notificaciones TO service_role;


--
-- Name: TABLE perfiles_usuario; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.perfiles_usuario TO anon;
GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE public.perfiles_usuario TO authenticated;
GRANT ALL ON TABLE public.perfiles_usuario TO service_role;


--
-- Name: TABLE reevaluaciones_comportamiento; Type: ACL; Schema: public; Owner: postgres
--

GRANT SELECT ON TABLE public.reevaluaciones_comportamiento TO authenticated;


--
-- Name: TABLE registros_interoperabilidad; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.registros_interoperabilidad TO anon;
GRANT ALL ON TABLE public.registros_interoperabilidad TO authenticated;
GRANT ALL ON TABLE public.registros_interoperabilidad TO service_role;


--
-- Name: TABLE roles; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.roles TO anon;
GRANT ALL ON TABLE public.roles TO authenticated;
GRANT ALL ON TABLE public.roles TO service_role;


--
-- Name: TABLE sincronizaciones_incidencias; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.sincronizaciones_incidencias TO anon;
GRANT ALL ON TABLE public.sincronizaciones_incidencias TO authenticated;
GRANT ALL ON TABLE public.sincronizaciones_incidencias TO service_role;


--
-- Name: TABLE usuario_roles; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.usuario_roles TO service_role;
GRANT SELECT ON TABLE public.usuario_roles TO authenticated;


--
-- Name: TABLE vacunaciones; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.vacunaciones TO anon;
GRANT ALL ON TABLE public.vacunaciones TO authenticated;
GRANT ALL ON TABLE public.vacunaciones TO service_role;


--
-- Name: TABLE vacunas; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.vacunas TO anon;
GRANT ALL ON TABLE public.vacunas TO authenticated;
GRANT ALL ON TABLE public.vacunas TO service_role;


--
-- Name: SEQUENCE vacunas_id_vacuna_seq; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON SEQUENCE public.vacunas_id_vacuna_seq TO anon;
GRANT ALL ON SEQUENCE public.vacunas_id_vacuna_seq TO authenticated;
GRANT ALL ON SEQUENCE public.vacunas_id_vacuna_seq TO service_role;


--
-- Name: TABLE vinculaciones_telegram; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.vinculaciones_telegram TO anon;
GRANT ALL ON TABLE public.vinculaciones_telegram TO authenticated;
GRANT ALL ON TABLE public.vinculaciones_telegram TO service_role;


--
-- Name: TABLE zonas; Type: ACL; Schema: public; Owner: postgres
--

GRANT ALL ON TABLE public.zonas TO anon;
GRANT ALL ON TABLE public.zonas TO authenticated;
GRANT ALL ON TABLE public.zonas TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON SEQUENCES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: supabase_admin
--







--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON FUNCTIONS TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: public; Owner: supabase_admin
--







--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO anon;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT ALL ON TABLES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: supabase_admin
--







--
-- PostgreSQL database dump complete
--

\unrestrict VAkpnA04PSadeOgCMehPRqwkIdOnGtv6FHHGSejiuGzaQdGM4ErJ0xAoukai21h
