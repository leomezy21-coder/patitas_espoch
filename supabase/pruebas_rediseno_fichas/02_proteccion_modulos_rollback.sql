-- =====================================================
-- PATITAS ESPOCH
-- 76b_pruebas_complementarias_eliminacion_rollback.sql
--
-- Pruebas de consultas, avistamientos, fotografias,
-- identificacion fotografica y reintentos.
--
-- Requiere los scripts 66 al 76.
-- NO reemplazar ROLLBACK por COMMIT.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';


-- =====================================================
-- 1. RESULTADOS TEMPORALES
-- =====================================================

CREATE TEMP TABLE resultados_eliminacion_76b (
    orden bigint GENERATED ALWAYS AS IDENTITY,
    prueba text NOT NULL,
    resultado text NOT NULL
) ON COMMIT DROP;


-- =====================================================
-- 2. FUNCIONES AUXILIARES
-- =====================================================

CREATE OR REPLACE FUNCTION pg_temp.simular_usuario(
    p_usuario uuid,
    p_rol text DEFAULT 'authenticated'
)
RETURNS void
LANGUAGE plpgsql
AS $function$
BEGIN

    PERFORM set_config(
        'request.jwt.claim.sub',
        p_usuario::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claim.role',
        p_rol,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', p_usuario,
            'role', p_rol
        )::text,
        true
    );

END;
$function$;


CREATE OR REPLACE FUNCTION pg_temp.comprobar(
    p_condicion boolean,
    p_prueba text
)
RETURNS void
LANGUAGE plpgsql
AS $function$
BEGIN

    IF p_condicion IS DISTINCT FROM true THEN

        RAISE EXCEPTION
            'PRUEBA FALLIDA: %',
            p_prueba;

    END IF;

END;
$function$;


CREATE OR REPLACE FUNCTION pg_temp.esperar_rechazo(
    p_sql text,
    p_codigo text,
    p_fragmento text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
AS $function$

DECLARE

    v_codigo text;
    v_mensaje text;

BEGIN

    BEGIN

        EXECUTE p_sql;

    EXCEPTION WHEN OTHERS THEN

        GET STACKED DIAGNOSTICS
            v_codigo = RETURNED_SQLSTATE,
            v_mensaje = MESSAGE_TEXT;

        IF v_codigo IS DISTINCT FROM p_codigo THEN

            RAISE EXCEPTION
                'Error inesperado. Esperado: %. Recibido: %. Mensaje: %',
                p_codigo,
                v_codigo,
                v_mensaje;

        END IF;

        IF p_fragmento IS NOT NULL

           AND strpos(
               lower(v_mensaje),
               lower(p_fragmento)
           ) = 0 THEN

            RAISE EXCEPTION
                'Motivo de rechazo inesperado: %',
                v_mensaje;

        END IF;

        RETURN;

    END;

    RAISE EXCEPTION
        'La operacion debia ser rechazada: %',
        p_sql;

END;

$function$;


-- =====================================================
-- 3. PRUEBAS COMPLEMENTARIAS
-- =====================================================

DO $pruebas$

DECLARE

    v_animal uuid := gen_random_uuid();
    u_general uuid := gen_random_uuid();
    u_personal uuid := gen_random_uuid();
    u_candidato uuid := gen_random_uuid();
    u_avistamiento uuid := gen_random_uuid();
    u_incidencia uuid := gen_random_uuid();
    v_trabajo jsonb;

    v_admin uuid;

    v_ficha public.animales%ROWTYPE;

    v_avistamiento public.avistamientos%ROWTYPE;

    v_incidencia public.incidencias%ROWTYPE;

    v_foto public.fotografias%ROWTYPE;

    v_id_avistamiento uuid;

    v_id_coincidencia uuid;

    v_ids_avistamientos uuid[];

    v_ids_incidencias uuid[];

    v_latitud double precision;

    v_longitud double precision;

    v_resultado jsonb;

    v_total bigint;

    v_antes jsonb;

    v_despues jsonb;

    v_aprobadas text[] := ARRAY[]::text[];

    v_omitidas text[] := ARRAY[]::text[];

    v_prueba text;

    v_completada boolean := false;

BEGIN

    -- =================================================
    -- A. COMPROBAR EL ENTORNO
    -- =================================================

    -- P08: Preparacion complementaria ficticia.

    IF EXISTS (
        SELECT 1 FROM public.solicitudes_administrativas
        WHERE estado IN ('pendiente','aprobada')
    ) THEN
        RAISE EXCEPTION 'Existe una solicitud administrativa abierta';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.registros_interoperabilidad
        WHERE servicio='Gemini'
        AND operacion='identificar_fotografia'
        AND resultado='en_curso'
    ) THEN
        RAISE EXCEPTION 'Existe un analisis Gemini en curso';
    END IF;

    v_admin := gen_random_uuid();

    INSERT INTO auth.users(id,email) VALUES
      (v_admin,'p08b-admin-'||v_admin::text||'@espoch.edu.ec'),
      (u_general,'p08b-general-'||u_general::text||'@espoch.edu.ec'),
      (u_personal,'p08b-personal-'||u_personal::text||'@espoch.edu.ec');

    INSERT INTO public.usuario_roles
      (id_usuario,id_rol,asignado_por,activo)
    VALUES
      (v_admin,3,v_admin,true),
      (v_admin,2,v_admin,true),
      (u_personal,2,v_admin,true)
    ON CONFLICT (id_usuario,id_rol)
    DO UPDATE SET activo=true;

    UPDATE public.perfiles_usuario SET id_rol=3,activo=true
    WHERE id_usuario=v_admin;

    UPDATE public.perfiles_usuario SET id_rol=2,activo=true
    WHERE id_usuario=u_personal;

    UPDATE public.perfiles_usuario SET id_rol=1,activo=true
    WHERE id_usuario=u_general;

    PERFORM public.registrar_animal_con_foto(
        u_general,v_animal,'Ficha temporal P08B',
        'Perro','','Macho','Prueba complementaria',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'||u_general::text||'/'||v_animal::text
    );

    PERFORM public.registrar_animal_con_foto(
        u_general,u_candidato,'Candidato temporal P08B',
        'Perro','','Macho','Candidato ficticio',
        'https://res.cloudinary.com/prueba/image/upload/candidato.png',
        'patitas_espoch/animales/'||u_general::text||'/'||u_candidato::text
    );

    PERFORM public.preparar_avistamiento(
        u_general,u_avistamiento,v_animal,
        -1.65440,-78.67990,8.5,
        now()-interval '2 minutes','Avistamiento temporal P08B'
    );

    PERFORM public.registrar_avistamiento_con_foto(
        u_general,u_avistamiento,v_animal,
        -1.65440,-78.67990,8.5,
        now()-interval '2 minutes','Avistamiento temporal P08B',
        'https://res.cloudinary.com/prueba/image/upload/avistamiento.png',
        'patitas_espoch/avistamientos/'||u_general::text||'/'||u_avistamiento::text
    );

    PERFORM pg_temp.simular_usuario(u_general,'service_role');

    SET LOCAL ROLE service_role;

    v_trabajo := public.iniciar_identificacion_fotografica(
        u_avistamiento,u_general
    );

    PERFORM public.finalizar_identificacion_fotografica(
        (v_trabajo->>'id_analisis')::uuid,
        u_general,
        jsonb_build_array(
            jsonb_build_object(
                'id_animal',u_candidato,
                'explicacion','Coincidencia ficticia P08B'
            )
        )
    );

    RESET ROLE;

    PERFORM pg_temp.comprobar(
        EXISTS (
            SELECT 1 FROM public.coincidencias_fotograficas
            WHERE id_avistamiento=u_avistamiento
            AND id_animal_candidato=u_candidato
        ),
        'Coincidencia fotografica ficticia creada'
    );

    PERFORM pg_temp.simular_usuario(u_general);

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_incidencia(
        u_incidencia,v_animal,'herido',
        'Incidencia temporal para prueba P08B',
        NULL,NULL,NULL
    );

    RESET ROLE;

    PERFORM pg_temp.simular_usuario(v_admin);

    SET LOCAL ROLE authenticated;

    PERFORM public.archivar_ficha_animal(v_animal);

    RESET ROLE;

    RAISE NOTICE 'Datos ficticios P08B preparados correctamente';


    PERFORM pg_temp.comprobar(
        v_admin IS NOT NULL,
        'Existe un administrador activo'
    );


    SELECT *
    INTO v_ficha
    FROM public.animales
    WHERE id_animal = v_animal;

    PERFORM pg_temp.comprobar(
        v_ficha.id_animal IS NOT NULL
        AND v_ficha.activo IS FALSE
        AND v_ficha.eliminado IS FALSE,
        'Ficha de prueba archivada y disponible'
    );


    PERFORM pg_temp.comprobar(
        has_function_privilege(
            'authenticated',
            'public.eliminar_ficha_animal(uuid,text,text)',
            'EXECUTE'
        )
        AND NOT has_function_privilege(
            'anon',
            'public.eliminar_ficha_animal(uuid,text,text)',
            'EXECUTE'
        )
        AND NOT has_function_privilege(
            'service_role',
            'public.eliminar_ficha_animal(uuid,text,text)',
            'EXECUTE'
        ),
        'RPC de eliminacion con permisos restringidos correctamente'
    );


    PERFORM pg_temp.simular_usuario(v_admin);


    SELECT array_agg(id_avistamiento)
    INTO v_ids_avistamientos
    FROM public.avistamientos
    WHERE id_animal = v_animal;

    PERFORM pg_temp.comprobar(
        cardinality(v_ids_avistamientos) > 0,
        'Existen avistamientos para comprobar'
    );

    v_id_avistamiento := v_ids_avistamientos[1];


    SELECT array_agg(id_incidencia)
    INTO v_ids_incidencias
    FROM public.incidencias
    WHERE id_animal = v_animal
       OR id_avistamiento = ANY(v_ids_avistamientos);


    -- Capturar cantidades y estados originales.

    SELECT jsonb_build_object(

        'animales', (
            SELECT count(*)
            FROM public.animales
        ),

        'avistamientos', (
            SELECT count(*)
            FROM public.avistamientos
            WHERE id_animal = v_animal
        ),

        'fotografias', (
            SELECT count(*)
            FROM public.fotografias
            WHERE id_animal = v_animal
               OR id_avistamiento = ANY(v_ids_avistamientos)
        ),

        'coincidencias', (
            SELECT count(*)
            FROM public.coincidencias_fotograficas
            WHERE id_animal_candidato = v_animal
               OR id_avistamiento = ANY(v_ids_avistamientos)
        ),

        'registros_gemini', (
            SELECT count(*)
            FROM public.registros_interoperabilidad
            WHERE entidad_afectada = 'avistamientos'
              AND id_entidad = ANY(v_ids_avistamientos)
        ),

        'incidencias_activas', (
            SELECT count(*)
            FROM public.incidencias
            WHERE id_incidencia = ANY(v_ids_incidencias)
              AND estado IN ('reportada', 'en_atencion')
        ),

        'reevaluaciones_pendientes', (
            SELECT count(*)
            FROM public.reevaluaciones_comportamiento
            WHERE id_animal = v_animal
              AND estado IN ('pendiente', 'en_revision')
        )

    )
    INTO v_antes;


    -- Comprobar que el administrador puede consultar
    -- la ficha antes de la eliminacion.

    EXECUTE 'SET LOCAL ROLE authenticated';

    v_resultado := public.obtener_ficha_animal(v_animal);

    PERFORM pg_temp.comprobar(
        v_resultado IS NOT NULL,
        'Consulta inicial de ficha archivada'
    );

    v_resultado := public.listar_avistamientos_recientes(
        v_animal,
        100
    );

    PERFORM pg_temp.comprobar(
        jsonb_array_length(v_resultado) > 0,
        'Consulta inicial de avistamientos'
    );

    EXECUTE 'RESET ROLE';

    v_aprobadas := array_append(
        v_aprobadas,
        'Entorno y consultas iniciales disponibles'
    );


    -- =================================================
    -- B. SUBTRANSACCION REVERSIBLE
    -- =================================================

    BEGIN

        -- Activacion interna temporal.
        -- No modifica la bitacora de archivado.

        UPDATE public.animales
        SET activo = true
        WHERE id_animal = v_animal;


        -- Simular la resolucion de incidencias.
        -- No se invocan servicios externos.

        UPDATE public.incidencias
        SET estado = 'resuelta',
            id_usuario_responsable =
                coalesce(id_usuario_responsable, v_admin),
            fecha_actualizacion = clock_timestamp(),
            fecha_resolucion = clock_timestamp()
        WHERE id_incidencia = ANY(v_ids_incidencias)
          AND estado IN ('reportada', 'en_atencion');


        -- Simular la resolucion de reevaluaciones.

        UPDATE public.reevaluaciones_comportamiento
        SET estado = 'resuelto',
            id_usuario_revisor =
                coalesce(id_usuario_revisor, v_admin),
            fecha_actualizacion = clock_timestamp(),
            fecha_resolucion = clock_timestamp()
        WHERE id_animal = v_animal
          AND estado IN ('pendiente', 'en_revision');


        -- Recuperar la condicion de archivado original.

        UPDATE public.animales
        SET activo = false
        WHERE id_animal = v_animal;


        -- Eliminar temporalmente mediante la RPC.

        v_resultado := public.eliminar_ficha_animal(
            v_animal,
            'Prueba complementaria SQL 76b - rollback',
            'ELIMINAR'
        );

        PERFORM pg_temp.comprobar(
            v_resultado->>'eliminado' = 'true',
            'Eliminacion logica temporal'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'Eliminacion logica temporal'
        );


        -- =============================================
        -- C. CONSULTAS Y RLS
        -- =============================================

        EXECUTE 'SET LOCAL ROLE authenticated';

        PERFORM pg_temp.comprobar(
            current_user = 'authenticated'
            AND row_security_active(
                'public.animales'::regclass
            ),
            'Contexto real de RLS'
        );


        -- Catalogo de animales.

        v_resultado := public.listar_fichas_animales(false);

        PERFORM pg_temp.comprobar(
            jsonb_typeof(v_resultado) = 'array'
            AND NOT EXISTS (
                SELECT 1
                FROM jsonb_array_elements(v_resultado) x
                WHERE x->>'id_animal' = v_animal::text
            ),
            'Ficha ausente del catalogo'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'Ficha ausente del catalogo'
        );


        -- Consulta individual de ficha.

        PERFORM pg_temp.esperar_rechazo(
            format(
                'SELECT public.obtener_ficha_animal(%L::uuid)',
                v_animal
            ),
            '42501',
            'no esta disponible'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'Consulta individual de ficha rechazada'
        );


        -- Desarchivar mediante RPC.

        PERFORM pg_temp.esperar_rechazo(
            format(
                'SELECT public.desarchivar_ficha_animal(%L::uuid)',
                v_animal
            ),
            '22023',
            'fue eliminada'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'RPC de desarchivado rechazada'
        );


        -- Archivar nuevamente mediante RPC.

        PERFORM pg_temp.esperar_rechazo(
            format(
                'SELECT public.archivar_ficha_animal(%L::uuid)',
                v_animal
            ),
            '22023',
            'fue eliminada'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'RPC de archivado rechazada'
        );


        -- Listado de avistamientos.

        PERFORM pg_temp.comprobar(
            public.listar_avistamientos_recientes(
                v_animal,
                100
            ) = '[]'::jsonb,
            'Listado de avistamientos vacio'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'Listado de avistamientos vacio'
        );


        -- Consulta individual de avistamientos.

        PERFORM pg_temp.esperar_rechazo(
            format(
                'SELECT public.obtener_avistamiento(%L::uuid)',
                v_id_avistamiento
            ),
            '42501',
            'no esta disponible'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'Detalle de avistamiento rechazado'
        );


        -- Listado de incidencias.

        PERFORM pg_temp.comprobar(
            public.listar_incidencias(
                NULL::text,
                v_animal,
                100
            ) = '[]'::jsonb,
            'Listado de incidencias vacio'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'Listado de incidencias vacio'
        );


        -- Acceso directo a avistamientos.

        SELECT count(*)
        INTO v_total
        FROM public.avistamientos
        WHERE id_avistamiento = ANY(v_ids_avistamientos);

        PERFORM pg_temp.comprobar(
            v_total = 0,
            'RLS de avistamientos'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'RLS oculta avistamientos'
        );


        -- Acceso directo a fotografias.

        SELECT count(*)
        INTO v_total
        FROM public.fotografias
        WHERE id_animal = v_animal
           OR id_avistamiento = ANY(v_ids_avistamientos);

        PERFORM pg_temp.comprobar(
            v_total = 0,
            'RLS de fotografias'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'RLS oculta fotografias'
        );


        -- Acceso directo a coincidencias.

        SELECT count(*)
        INTO v_total
        FROM public.coincidencias_fotograficas
        WHERE id_animal_candidato = v_animal
           OR id_avistamiento = ANY(v_ids_avistamientos);

        PERFORM pg_temp.comprobar(
            v_total = 0,
            'RLS de coincidencias fotograficas'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'RLS oculta coincidencias fotograficas'
        );


        -- Acceso directo a registros de Gemini.

        SELECT count(*)
        INTO v_total
        FROM public.registros_interoperabilidad
        WHERE entidad_afectada = 'avistamientos'
          AND id_entidad = ANY(v_ids_avistamientos);

        PERFORM pg_temp.comprobar(
            v_total = 0,
            'RLS de interoperabilidad'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'RLS oculta registros de Gemini'
        );


        EXECUTE 'RESET ROLE';


        -- =============================================
        -- D. FUNCIONES JSON INTERNAS
        -- =============================================

        PERFORM pg_temp.comprobar(
            privado.ficha_animal_json(v_animal) IS NULL,
            'JSON interno de ficha'
        );

        PERFORM pg_temp.comprobar(
            privado.avistamiento_json(
                v_id_avistamiento
            ) IS NULL,
            'JSON interno de avistamiento'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'JSON internos no devuelven datos eliminados'
        );


        -- =============================================
        -- E. REINTENTO DE REGISTRO DE ANIMAL
        -- =============================================

        IF EXISTS (
            SELECT 1
            FROM public.perfiles_usuario
            WHERE id_usuario = v_ficha.registrado_por
              AND activo IS TRUE
              AND id_rol IN (1, 2, 3)
        ) THEN

            PERFORM pg_temp.simular_usuario(
                v_ficha.registrado_por,
                'service_role'
            );

            PERFORM pg_temp.esperar_rechazo(
                format(
                    'SELECT public.registrar_animal_con_foto(
                        %L::uuid,
                        %L::uuid,
                        NULL::text,
                        NULL::text,
                        NULL::text,
                        NULL::text,
                        NULL::text,
                        NULL::text,
                        NULL::text
                    )',
                    v_ficha.registrado_por,
                    v_animal
                ),
                '22023',
                'ficha eliminada'
            );

            v_aprobadas := array_append(
                v_aprobadas,
                'Reintento de registro de animal rechazado'
            );

        ELSE

            v_omitidas := array_append(
                v_omitidas,
                'Reintento de animal: propietario no activo'
            );

        END IF;


        -- =============================================
        -- F. REINTENTOS DE AVISTAMIENTOS
        -- =============================================

        SELECT v.*
        INTO v_avistamiento
        FROM public.avistamientos v
        JOIN public.perfiles_usuario p
            ON p.id_usuario = v.id_usuario
        WHERE v.id_animal = v_animal
          AND p.activo IS TRUE
          AND p.id_rol IN (1, 2, 3)
        ORDER BY v.id_avistamiento
        LIMIT 1;


        IF v_avistamiento.id_avistamiento IS NOT NULL THEN

            v_latitud := privado.latitud_avistamiento(
                v_avistamiento.id_avistamiento
            );

            v_longitud := privado.longitud_avistamiento(
                v_avistamiento.id_avistamiento
            );

            PERFORM pg_temp.simular_usuario(
                v_avistamiento.id_usuario,
                'service_role'
            );


            PERFORM pg_temp.esperar_rechazo(
                format(
                    'SELECT public.preparar_avistamiento(
                        %L::uuid,
                        %L::uuid,
                        %L::uuid,
                        %L::double precision,
                        %L::double precision,
                        %L::numeric,
                        %L::timestamptz,
                        %L::text
                    )',
                    v_avistamiento.id_usuario,
                    v_avistamiento.id_avistamiento,
                    v_animal,
                    v_latitud,
                    v_longitud,
                    v_avistamiento.precision_gps_m,
                    v_avistamiento.fecha_avistamiento,
                    v_avistamiento.observaciones
                ),
                '22023',
                'ficha eliminada'
            );

            v_aprobadas := array_append(
                v_aprobadas,
                'Reintento de avistamiento rechazado'
            );


            -- Reintento con fotografia existente.

            SELECT f.*
            INTO v_foto
            FROM public.fotografias f
            WHERE f.id_avistamiento =
                v_avistamiento.id_avistamiento
              AND f.url_fotografia ~
                  '^https://res\.cloudinary\.com/[A-Za-z0-9_-]+/image/upload/'
            LIMIT 1;


            IF v_foto.id_fotografia IS NOT NULL THEN

                PERFORM pg_temp.esperar_rechazo(
                    format(
                        'SELECT public.registrar_avistamiento_con_foto(
                            %L::uuid,
                            %L::uuid,
                            %L::uuid,
                            %L::double precision,
                            %L::double precision,
                            %L::numeric,
                            %L::timestamptz,
                            %L::text,
                            %L::text,
                            %L::text
                        )',
                        v_avistamiento.id_usuario,
                        v_avistamiento.id_avistamiento,
                        v_animal,
                        v_latitud,
                        v_longitud,
                        v_avistamiento.precision_gps_m,
                        v_avistamiento.fecha_avistamiento,
                        v_avistamiento.observaciones,
                        v_foto.url_fotografia,
                        'patitas_espoch/avistamientos/'
                        || v_avistamiento.id_usuario::text
                        || '/'
                        || v_avistamiento.id_avistamiento::text
                    ),
                    '22023',
                    'ficha eliminada'
                );

                v_aprobadas := array_append(
                    v_aprobadas,
                    'Reintento de avistamiento con foto rechazado'
                );

            ELSE

                v_omitidas := array_append(
                    v_omitidas,
                    'Reintento con foto: fotografia no disponible'
                );

            END IF;


            -- =========================================
            -- G. IDENTIFICACION FOTOGRAFICA
            -- =========================================

            PERFORM pg_temp.simular_usuario(
                v_avistamiento.id_usuario
            );


            PERFORM pg_temp.esperar_rechazo(
                format(
                    'SELECT public.consultar_identificacion_fotografica(%L::uuid)',
                    v_avistamiento.id_avistamiento
                ),
                '42501'
            );

            v_aprobadas := array_append(
                v_aprobadas,
                'Consulta de identificacion fotografica rechazada'
            );


            SELECT id_coincidencia
            INTO v_id_coincidencia
            FROM public.coincidencias_fotograficas
            WHERE id_avistamiento =
                v_avistamiento.id_avistamiento
            LIMIT 1;


            PERFORM pg_temp.esperar_rechazo(
                format(
                    'SELECT public.confirmar_identificacion_fotografica(%L::uuid,%L::uuid)',
                    v_avistamiento.id_avistamiento,
                    v_id_coincidencia
                ),
                '22023',
                'ficha eliminada'
            );

            v_aprobadas := array_append(
                v_aprobadas,
                'Confirmacion de identificacion rechazada'
            );


            PERFORM pg_temp.esperar_rechazo(
                format(
                    'SELECT public.descartar_identificacion_fotografica(%L::uuid)',
                    v_avistamiento.id_avistamiento
                ),
                '22023',
                'ficha eliminada'
            );

            v_aprobadas := array_append(
                v_aprobadas,
                'Descarte de identificacion rechazado'
            );


            PERFORM pg_temp.simular_usuario(
                v_avistamiento.id_usuario,
                'service_role'
            );

            PERFORM pg_temp.esperar_rechazo(
                format(
                    'SELECT public.iniciar_identificacion_fotografica(%L::uuid,%L::uuid)',
                    v_avistamiento.id_avistamiento,
                    v_avistamiento.id_usuario
                ),
                '22023',
                'ficha eliminada'
            );

            v_aprobadas := array_append(
                v_aprobadas,
                'Inicio de analisis Gemini rechazado'
            );

        ELSE

            v_omitidas := array_append(
                v_omitidas,
                'Reintentos e identificacion: sin reportante activo'
            );

        END IF;


        -- =============================================
        -- H. REINTENTO DE INCIDENCIA
        -- =============================================

        SELECT i.*
        INTO v_incidencia
        FROM public.incidencias i
        JOIN public.perfiles_usuario p
            ON p.id_usuario = i.id_usuario_reporta
        WHERE i.id_animal = v_animal
          AND i.generada_automaticamente IS FALSE
          AND p.activo IS TRUE
          AND p.id_rol IN (1, 2, 3)
          AND i.tipo IN (
              'herido',
              'desorientado',
              'fuera_zona',
              'atencion',
              'comportamiento'
          )
          AND char_length(i.descripcion) BETWEEN 5 AND 2000
        ORDER BY i.id_incidencia
        LIMIT 1;


        IF v_incidencia.id_incidencia IS NOT NULL THEN

            PERFORM pg_temp.simular_usuario(
                v_incidencia.id_usuario_reporta
            );

            v_latitud := CASE
                WHEN v_incidencia.ubicacion IS NULL THEN NULL
                ELSE extensions.ST_Y(
                    v_incidencia.ubicacion::extensions.geometry
                )::double precision
            END;

            v_longitud := CASE
                WHEN v_incidencia.ubicacion IS NULL THEN NULL
                ELSE extensions.ST_X(
                    v_incidencia.ubicacion::extensions.geometry
                )::double precision
            END;


            PERFORM pg_temp.esperar_rechazo(
                format(
                    'SELECT public.registrar_incidencia(
                        %L::uuid,
                        %L::uuid,
                        %L::text,
                        %L::text,
                        %L::double precision,
                        %L::double precision,
                        %L::uuid
                    )',
                    v_incidencia.id_incidencia,
                    v_animal,
                    v_incidencia.tipo,
                    v_incidencia.descripcion,
                    v_latitud,
                    v_longitud,
                    v_incidencia.id_avistamiento
                ),
                '22023',
                'ficha eliminada'
            );

            v_aprobadas := array_append(
                v_aprobadas,
                'Reintento de incidencia rechazado'
            );

        ELSE

            v_omitidas := array_append(
                v_omitidas,
                'Reintento de incidencia: sin reportante activo compatible'
            );

        END IF;


        -- =============================================
        -- I. CONSERVACION FISICA DE DATOS
        -- =============================================

        SELECT count(*)
        INTO v_total
        FROM public.avistamientos
        WHERE id_animal = v_animal;

        PERFORM pg_temp.comprobar(
            v_total = (v_antes->>'avistamientos')::bigint,
            'Conservacion fisica de avistamientos'
        );


        SELECT count(*)
        INTO v_total
        FROM public.fotografias
        WHERE id_animal = v_animal
           OR id_avistamiento = ANY(v_ids_avistamientos);

        PERFORM pg_temp.comprobar(
            v_total = (v_antes->>'fotografias')::bigint,
            'Conservacion fisica de fotografias'
        );


        SELECT count(*)
        INTO v_total
        FROM public.coincidencias_fotograficas
        WHERE id_animal_candidato = v_animal
           OR id_avistamiento = ANY(v_ids_avistamientos);

        PERFORM pg_temp.comprobar(
            v_total = (v_antes->>'coincidencias')::bigint,
            'Conservacion fisica de coincidencias'
        );


        SELECT count(*)
        INTO v_total
        FROM public.registros_interoperabilidad
        WHERE entidad_afectada = 'avistamientos'
          AND id_entidad = ANY(v_ids_avistamientos);

        PERFORM pg_temp.comprobar(
            v_total = (v_antes->>'registros_gemini')::bigint,
            'Conservacion fisica de registros Gemini'
        );

        v_aprobadas := array_append(
            v_aprobadas,
            'Datos relacionados conservados fisicamente'
        );


        -- =============================================
        -- J. ROLLBACK INTERNO OBLIGATORIO
        -- =============================================

        v_completada := true;

        RAISE SQLSTATE 'P76B1'
            USING MESSAGE = 'Rollback complementario intencional.';

    EXCEPTION

        WHEN SQLSTATE 'P76B1' THEN

            IF NOT v_completada THEN
                RAISE EXCEPTION
                    'Las pruebas no finalizaron correctamente.';
            END IF;

    END;


    -- =================================================
    -- K. VERIFICAR RESTAURACION DEL ESTADO ORIGINAL
    -- =================================================

    PERFORM pg_temp.comprobar(
        EXISTS (
            SELECT 1
            FROM public.animales
            WHERE id_animal = v_animal
              AND activo IS FALSE
              AND eliminado IS FALSE
              AND eliminado_por IS NULL
              AND fecha_eliminacion IS NULL
              AND motivo_eliminacion IS NULL
        ),
        'Ficha restaurada mediante rollback'
    );


    SELECT jsonb_build_object(

        'animales', (
            SELECT count(*)
            FROM public.animales
        ),

        'avistamientos', (
            SELECT count(*)
            FROM public.avistamientos
            WHERE id_animal = v_animal
        ),

        'fotografias', (
            SELECT count(*)
            FROM public.fotografias
            WHERE id_animal = v_animal
               OR id_avistamiento = ANY(v_ids_avistamientos)
        ),

        'coincidencias', (
            SELECT count(*)
            FROM public.coincidencias_fotograficas
            WHERE id_animal_candidato = v_animal
               OR id_avistamiento = ANY(v_ids_avistamientos)
        ),

        'registros_gemini', (
            SELECT count(*)
            FROM public.registros_interoperabilidad
            WHERE entidad_afectada = 'avistamientos'
              AND id_entidad = ANY(v_ids_avistamientos)
        ),

        'incidencias_activas', (
            SELECT count(*)
            FROM public.incidencias
            WHERE id_incidencia = ANY(v_ids_incidencias)
              AND estado IN ('reportada', 'en_atencion')
        ),

        'reevaluaciones_pendientes', (
            SELECT count(*)
            FROM public.reevaluaciones_comportamiento
            WHERE id_animal = v_animal
              AND estado IN ('pendiente', 'en_revision')
        )

    )
    INTO v_despues;


    PERFORM pg_temp.comprobar(
        v_antes = v_despues,
        'Cantidades y estados originales restaurados'
    );

    v_aprobadas := array_append(
        v_aprobadas,
        'Rollback conserva datos e incidencias pendientes'
    );


    -- Pruebas que requieren personal autorizado activo.

    IF NOT EXISTS (
        SELECT 1
        FROM public.perfiles_usuario
        WHERE id_rol = 2
          AND activo IS TRUE
    ) THEN

        v_omitidas := array_append(
            v_omitidas,
            'Permisos de rol 2: no existe personal autorizado activo'
        );

        v_omitidas := array_append(
            v_omitidas,
            'Accion antigua de Telegram: sin personal autorizado activo'
        );

    END IF;


    IF cardinality(v_omitidas)>0 THEN
        RAISE EXCEPTION 'Existen pruebas omitidas: %',v_omitidas;
    END IF;

    -- Guardar resultados despues del rollback interno.

    FOREACH v_prueba IN ARRAY v_aprobadas
    LOOP

        INSERT INTO resultados_eliminacion_76b (
            prueba,
            resultado
        )
        VALUES (
            v_prueba,
            'APROBADO'
        );

    END LOOP;


    FOREACH v_prueba IN ARRAY v_omitidas
    LOOP

        INSERT INTO resultados_eliminacion_76b (
            prueba,
            resultado
        )
        VALUES (
            v_prueba,
            'OMITIDO'
        );

    END LOOP;

END;

$pruebas$;


-- =====================================================
-- 4. MOSTRAR RESULTADOS
-- =====================================================

SELECT
    orden,
    prueba,
    resultado
FROM resultados_eliminacion_76b
ORDER BY orden;


-- =====================================================
-- 5. REVERTIR TODA LA TRANSACCION
-- =====================================================

ROLLBACK;