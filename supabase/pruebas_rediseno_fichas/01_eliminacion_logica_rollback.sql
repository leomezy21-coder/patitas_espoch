-- =====================================================
-- PATITAS ESPOCH
-- 76_pruebas_eliminacion_fichas_rollback.sql
--
-- Pruebas de seguridad de eliminacion logica.
-- Requiere los scripts 66 al 75.
--
-- Todas las modificaciones de prueba se revierten.
-- No habilita la RPC para usuarios de la aplicacion.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';

SET LOCAL statement_timeout = '60s';


-- =====================================================
-- 1. FUNCIONES AUXILIARES TEMPORALES DE PRUEBA
-- =====================================================

CREATE TEMP TABLE resultados_eliminacion_76 (
    orden bigint GENERATED ALWAYS AS IDENTITY,
    prueba text NOT NULL,
    resultado text NOT NULL,
    detalle text
) ON COMMIT DROP;


CREATE OR REPLACE FUNCTION pg_temp.simular_usuario(
    p_usuario uuid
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
        'authenticated',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', p_usuario,
            'role', 'authenticated'
        )::text,
        true
    );

END;
$function$;


CREATE OR REPLACE FUNCTION pg_temp.esperar_rechazo(
    p_sql text,
    p_codigo text,
    p_fragmento text DEFAULT NULL
)
RETURNS text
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
                'El rechazo no corresponde a la regla esperada: %',
                v_mensaje;

        END IF;

        RETURN v_mensaje;

    END;

    RAISE EXCEPTION
        'FALLO DE SEGURIDAD: la operacion debia ser rechazada.';

END;

$function$;


-- =====================================================
-- 2. EJECUTAR PRUEBAS
-- =====================================================

DO $pruebas$

DECLARE

    v_admin uuid;

    v_general uuid;

    v_personal uuid;

    v_propietario uuid;

    v_copito uuid := gen_random_uuid();

    v_toffe uuid := gen_random_uuid();

    v_jack uuid := gen_random_uuid();

    v_incidencia uuid;
    v_avistamiento uuid := gen_random_uuid();
    v_incidencia_activa uuid := gen_random_uuid();
    v_animal_temporal uuid;
    v_trabajo jsonb;

    v_notificacion uuid;

    v_sincronizacion uuid;

    v_analisis uuid;

    v_reevaluacion uuid;

    v_resultado jsonb;

    v_detalle text;

    v_total_antes bigint;

    v_total_despues bigint;

    v_historial_antes bigint;

    v_historial_despues bigint;

    v_visible bigint;

    v_prueba_completa boolean := false;

BEGIN

    -- =================================================
    -- A. COMPROBAR ENTORNO DE PRUEBAS
    -- =================================================

    -- P08: Datos ficticios de eliminacion.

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
    v_general := gen_random_uuid();
    v_personal := gen_random_uuid();
    v_incidencia := gen_random_uuid();

    INSERT INTO auth.users(id,email) VALUES
      (v_admin,'p08-admin-'||v_admin::text||'@espoch.edu.ec'),
      (v_general,'p08-general-'||v_general::text||'@espoch.edu.ec'),
      (v_personal,'p08-personal-'||v_personal::text||'@espoch.edu.ec');

    INSERT INTO public.usuario_roles
      (id_usuario,id_rol,asignado_por,activo)
    VALUES
      (v_admin,3,v_admin,true),
      (v_admin,2,v_admin,true),
      (v_personal,2,v_admin,true)
    ON CONFLICT (id_usuario,id_rol)
    DO UPDATE SET activo=true;

    UPDATE public.perfiles_usuario SET id_rol=3,activo=true
    WHERE id_usuario=v_admin;

    UPDATE public.perfiles_usuario SET id_rol=2,activo=true
    WHERE id_usuario=v_personal;

    UPDATE public.perfiles_usuario SET id_rol=1,activo=true
    WHERE id_usuario=v_general;

    FOREACH v_animal_temporal IN ARRAY
        ARRAY[v_copito,v_toffe,v_jack]
    LOOP
        PERFORM public.registrar_animal_con_foto(
            v_general,v_animal_temporal,
            'Animal ficticio P08',
            'Perro','','Macho','Prueba de eliminacion',
            'https://res.cloudinary.com/prueba/image/upload/ficha.png',
            'patitas_espoch/animales/'||v_general::text||'/'||v_animal_temporal::text
        );
    END LOOP;

    PERFORM pg_temp.simular_usuario(v_general);
    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_incidencia(
        v_incidencia,v_copito,'herido',
        'Incidencia ficticia para prueba de eliminacion',
        NULL,NULL,NULL
    );

    PERFORM public.registrar_incidencia(
        v_incidencia_activa,v_toffe,'herido',
        'Incidencia activa ficticia',
        NULL,NULL,NULL
    );

    RESET ROLE;

    PERFORM pg_temp.simular_usuario(v_personal);
    SET LOCAL ROLE authenticated;

    PERFORM public.actualizar_estado_incidencia(
        v_incidencia,'reportada','en_atencion'
    );

    PERFORM public.actualizar_estado_incidencia(
        v_incidencia,'en_atencion','resuelta'
    );

    RESET ROLE;

    INSERT INTO public.sincronizaciones_incidencias(
        id_incidencia,servicio,estado,datos_enviados,
        fecha_envio,reintentos,respuesta
    )
    VALUES(
        v_incidencia,'telegram','enviado',
        jsonb_build_object(
            'operacion','aviso_prueba_i04',
            'modalidad','general'
        ),
        clock_timestamp(),0,'id_mensaje=987654321'
    );

    PERFORM public.preparar_avistamiento(
        v_general,v_avistamiento,v_jack,
        -1.65440,-78.67990,8.5,
        now()-interval '2 minutes','Avistamiento ficticio P08'
    );

    PERFORM public.registrar_avistamiento_con_foto(
        v_general,v_avistamiento,v_jack,
        -1.65440,-78.67990,8.5,
        now()-interval '2 minutes','Avistamiento ficticio P08',
        'https://res.cloudinary.com/prueba/image/upload/avistamiento.png',
        'patitas_espoch/avistamientos/'||v_general::text||'/'||v_avistamiento::text
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object('role','service_role')::text,true
    );

    PERFORM set_config(
        'request.jwt.claim.role','service_role',true
    );

    PERFORM set_config(
        'request.jwt.claim.sub',v_general::text,true
    );

    SET LOCAL ROLE service_role;

    v_trabajo := public.iniciar_identificacion_fotografica(
        v_avistamiento,v_general
    );

    v_analisis := (v_trabajo->>'id_analisis')::uuid;

    PERFORM public.finalizar_identificacion_fotografica(
        v_analisis,v_general,'[]'::jsonb,'cuota_gemini'
    );

    RESET ROLE;

    PERFORM pg_temp.simular_usuario(v_admin);

    SET LOCAL ROLE authenticated;

    PERFORM public.archivar_ficha_animal(v_copito);
    PERFORM public.archivar_ficha_animal(v_toffe);

    RESET ROLE;

    IF NOT EXISTS (
        SELECT 1 FROM public.notificaciones
        WHERE id_incidencia=v_incidencia
    ) THEN
        RAISE EXCEPTION 'No se generaron notificaciones ficticias';
    END IF;

    RAISE NOTICE 'Datos ficticios P08 preparados correctamente';

    IF v_admin IS NULL THEN

        RAISE EXCEPTION
            'No existe un administrador activo para las pruebas.';

    END IF;


    IF NOT EXISTS (

        SELECT 1

        FROM public.animales

        WHERE id_animal = v_copito

          AND activo IS FALSE

          AND eliminado IS FALSE

    ) THEN

        RAISE EXCEPTION
            'Copito debe estar archivado y no eliminado.';

    END IF;


    SELECT registrado_por INTO v_propietario

    FROM public.animales

    WHERE id_animal = v_copito;


    SELECT id_incidencia INTO v_incidencia

    FROM public.incidencias

    WHERE id_animal = v_copito

      AND estado = 'resuelta'

    ORDER BY id_incidencia

    LIMIT 1;


    IF v_incidencia IS NULL THEN

        RAISE EXCEPTION
            'Copito no tiene una incidencia resuelta para las pruebas.';

    END IF;


    SELECT count(*) INTO v_total_antes

    FROM public.animales;


    SELECT count(*) INTO v_historial_antes

    FROM public.historial_estados_incidencias h

    JOIN public.incidencias i
        ON i.id_incidencia = h.id_incidencia

    WHERE i.id_animal = v_copito;


    IF NOT has_function_privilege(
        'authenticated',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    )
    OR has_function_privilege(
        'anon',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    )
    OR has_function_privilege(
        'service_role',
        'public.eliminar_ficha_animal(uuid,text,text)',
        'EXECUTE'
    ) THEN
        RAISE EXCEPTION
            'Permisos incorrectos en la RPC de eliminacion.';
    END IF;


    INSERT INTO resultados_eliminacion_76
        (prueba, resultado, detalle)

    VALUES (
        'Entorno de pruebas',
        'APROBADO',
        'Administrador disponible y Copito archivado.'
    );


    -- =================================================
    -- B. VERIFICAR ROLES
    -- =================================================

    IF v_general IS NOT NULL THEN

        PERFORM pg_temp.simular_usuario(v_general);

        v_detalle := pg_temp.esperar_rechazo(

            format(
                'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
                v_copito,
                'Prueba rollback',
                'ELIMINAR'
            ),

            '42501'

        );

        INSERT INTO resultados_eliminacion_76
            (prueba, resultado, detalle)

        VALUES (
            'Usuario general no puede eliminar',
            'APROBADO',
            v_detalle
        );

    ELSE

        INSERT INTO resultados_eliminacion_76
            (prueba, resultado, detalle)

        VALUES (
            'Usuario general no puede eliminar',
            'OMITIDO',
            'No existe un usuario general activo.'
        );

    END IF;


    IF v_personal IS NOT NULL THEN

        PERFORM pg_temp.simular_usuario(v_personal);

        v_detalle := pg_temp.esperar_rechazo(

            format(
                'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
                v_copito,
                'Prueba rollback',
                'ELIMINAR'
            ),

            '42501'

        );

        INSERT INTO resultados_eliminacion_76
            (prueba, resultado, detalle)

        VALUES (
            'Personal autorizado no puede eliminar',
            'APROBADO',
            v_detalle
        );

    ELSE

        INSERT INTO resultados_eliminacion_76
            (prueba, resultado, detalle)

        VALUES (
            'Personal autorizado no puede eliminar',
            'OMITIDO',
            'No existe personal autorizado activo.'
        );

    END IF;


    -- Las siguientes pruebas utilizan un administrador.

    PERFORM pg_temp.simular_usuario(v_admin);


    -- =================================================
    -- C. VALIDAR FICHA ACTIVA
    -- =================================================

    v_detalle := pg_temp.esperar_rechazo(

        format(
            'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
            v_jack,
            'Prueba rollback',
            'ELIMINAR'
        ),

        '22023',

        'archivar'

    );

    INSERT INTO resultados_eliminacion_76
        (prueba, resultado, detalle)

    VALUES (
        'No eliminar ficha activa',
        'APROBADO',
        v_detalle
    );


    -- =================================================
    -- D. VALIDAR MOTIVO
    -- =================================================

    v_detalle := pg_temp.esperar_rechazo(

        format(
            'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
            v_copito,
            '   ',
            'ELIMINAR'
        ),

        '22023',

        'motivo'

    );

    INSERT INTO resultados_eliminacion_76
        (prueba, resultado, detalle)

    VALUES (
        'Motivo obligatorio',
        'APROBADO',
        v_detalle
    );


    v_detalle := pg_temp.esperar_rechazo(

        format(
            'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
            v_copito,
            repeat('x', 501),
            'ELIMINAR'
        ),

        '22023',

        '500'

    );

    INSERT INTO resultados_eliminacion_76
        (prueba, resultado, detalle)

    VALUES (
        'Limite de 500 caracteres del motivo',
        'APROBADO',
        v_detalle
    );


    -- =================================================
    -- E. VALIDAR CONFIRMACION
    -- =================================================

    v_detalle := pg_temp.esperar_rechazo(

        format(
            'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
            v_copito,
            'Prueba rollback',
            'eliminar'
        ),

        '22023',

        'ELIMINAR'

    );

    INSERT INTO resultados_eliminacion_76
        (prueba, resultado, detalle)

    VALUES (
        'Confirmacion exacta ELIMINAR',
        'APROBADO',
        v_detalle
    );


    -- =================================================
    -- F. VALIDAR INCIDENCIAS ACTIVAS
    -- =================================================

    v_detalle := pg_temp.esperar_rechazo(

        format(
            'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
            v_toffe,
            'Prueba rollback',
            'ELIMINAR'
        ),

        '22023',

        'incidencias activas'

    );

    INSERT INTO resultados_eliminacion_76
        (prueba, resultado, detalle)

    VALUES (
        'Ficha con incidencias activas',
        'APROBADO',
        v_detalle
    );


    -- =================================================
    -- G. SIMULAR REEVALUACION PENDIENTE
    --
    -- Se utilizan cambios internos temporales
    -- exclusivamente para construir el escenario.
    -- =================================================

    BEGIN

        UPDATE public.animales

        SET activo = true

        WHERE id_animal = v_copito;


        SELECT id_reevaluacion

        INTO v_reevaluacion

        FROM public.reevaluaciones_comportamiento

        WHERE id_animal = v_copito

        LIMIT 1;


        IF v_reevaluacion IS NULL THEN

            INSERT INTO public.reevaluaciones_comportamiento (
                id_animal,
                id_incidencia,
                estado
            )

            VALUES (
                v_copito,
                v_incidencia,
                'pendiente'
            )

            RETURNING id_reevaluacion
            INTO v_reevaluacion;

        ELSE

            UPDATE public.reevaluaciones_comportamiento

            SET estado = 'pendiente',
                fecha_resolucion = NULL

            WHERE id_reevaluacion = v_reevaluacion;

        END IF;


        UPDATE public.animales

        SET activo = false

        WHERE id_animal = v_copito;


        v_detalle := pg_temp.esperar_rechazo(

            format(
                'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
                v_copito,
                'Prueba rollback',
                'ELIMINAR'
            ),

            '22023',

            'reevaluaciones pendientes'

        );


        -- Revertir exclusivamente el escenario simulado.

        RAISE SQLSTATE 'P7601'
            USING MESSAGE = 'Rollback de reevaluacion.';

    EXCEPTION

        WHEN SQLSTATE 'P7601' THEN

            INSERT INTO resultados_eliminacion_76
                (prueba, resultado, detalle)

            VALUES (
                'Reevaluacion pendiente bloquea eliminacion',
                'APROBADO',
                v_detalle
            );

    END;


    -- =================================================
    -- H. SIMULAR ENVIO FCM EN PROCESAMIENTO
    -- =================================================

    SELECT n.id_notificacion

    INTO v_notificacion

    FROM public.notificaciones n

    JOIN public.incidencias i
        ON i.id_incidencia = n.id_incidencia

    WHERE i.id_animal = v_copito

    ORDER BY n.id_notificacion

    LIMIT 1;


    IF v_notificacion IS NOT NULL THEN

        BEGIN

            UPDATE public.notificaciones

            SET estado_envio = 'procesando'

            WHERE id_notificacion = v_notificacion;


            v_detalle := pg_temp.esperar_rechazo(

                format(
                    'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
                    v_copito,
                    'Prueba rollback',
                    'ELIMINAR'
                ),

                '55000',

                'Firebase'

            );


            RAISE SQLSTATE 'P7601'
                USING MESSAGE = 'Rollback de Firebase.';

        EXCEPTION

            WHEN SQLSTATE 'P7601' THEN

                INSERT INTO resultados_eliminacion_76
                    (prueba, resultado, detalle)

                VALUES (
                    'Firebase procesando bloquea eliminacion',
                    'APROBADO',
                    v_detalle
                );

        END;

    ELSE

        INSERT INTO resultados_eliminacion_76
            (prueba, resultado, detalle)

        VALUES (
            'Firebase procesando bloquea eliminacion',
            'OMITIDO',
            'Copito no tiene notificaciones FCM.'
        );

    END IF;


    -- =================================================
    -- I. SIMULAR AVISO TELEGRAM RECLAMADO
    -- =================================================

    SELECT s.id_sincronizacion

    INTO v_sincronizacion

    FROM public.sincronizaciones_incidencias s

    JOIN public.incidencias i
        ON i.id_incidencia = s.id_incidencia

    WHERE i.id_animal = v_copito

      AND s.servicio = 'telegram'

    ORDER BY s.id_sincronizacion

    LIMIT 1;


    IF v_sincronizacion IS NOT NULL THEN

        BEGIN

            UPDATE public.sincronizaciones_incidencias

            SET estado = 'reclamado'

            WHERE id_sincronizacion = v_sincronizacion;


            v_detalle := pg_temp.esperar_rechazo(

                format(
                    'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
                    v_copito,
                    'Prueba rollback',
                    'ELIMINAR'
                ),

                '55000',

                'Telegram'

            );


            RAISE SQLSTATE 'P7601'
                USING MESSAGE = 'Rollback de Telegram.';

        EXCEPTION

            WHEN SQLSTATE 'P7601' THEN

                INSERT INTO resultados_eliminacion_76
                    (prueba, resultado, detalle)

                VALUES (
                    'Telegram reclamado bloquea eliminacion',
                    'APROBADO',
                    v_detalle
                );

        END;

    ELSE

        INSERT INTO resultados_eliminacion_76
            (prueba, resultado, detalle)

        VALUES (
            'Telegram reclamado bloquea eliminacion',
            'OMITIDO',
            'Copito no tiene sincronizaciones Telegram.'
        );

    END IF;


    -- =================================================
    -- J. SIMULAR ANALISIS GEMINI EN CURSO
    -- =================================================

    -- Usar exclusivamente el analisis ficticio P08.


    IF v_analisis IS NOT NULL THEN

        BEGIN

            UPDATE public.registros_interoperabilidad

            SET resultado = 'en_curso'

            WHERE id_registro = v_analisis;


            v_detalle := pg_temp.esperar_rechazo(

                format(
                    'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
                    v_copito,
                    'Prueba rollback',
                    'ELIMINAR'
                ),

                '55000',

                'analisis fotografico'

            );


            RAISE SQLSTATE 'P7601'
                USING MESSAGE = 'Rollback de Gemini.';

        EXCEPTION

            WHEN SQLSTATE 'P7601' THEN

                INSERT INTO resultados_eliminacion_76
                    (prueba, resultado, detalle)

                VALUES (
                    'Gemini en curso bloquea eliminacion',
                    'APROBADO',
                    v_detalle
                );

        END;

    ELSE

        INSERT INTO resultados_eliminacion_76
            (prueba, resultado, detalle)

        VALUES (
            'Gemini en curso bloquea eliminacion',
            'OMITIDO',
            'No existen registros de analisis.'
        );

    END IF;


    -- =================================================
    -- K. ELIMINACION LOGICA TEMPORAL
    --
    -- Todas las comprobaciones de esta seccion
    -- se ejecutan dentro de una subtransaccion.
    -- =================================================

    BEGIN

        v_resultado := public.eliminar_ficha_animal(

            v_copito,

            'Prueba automatizada SQL 76 - rollback',

            'ELIMINAR'

        );


        IF v_resultado ->> 'eliminado'
            IS DISTINCT FROM 'true' THEN

            RAISE EXCEPTION
                'La RPC no confirmo la eliminacion.';

        END IF;


        -- Verificar datos de auditoria.

        IF NOT EXISTS (

            SELECT 1

            FROM public.animales

            WHERE id_animal = v_copito

              AND eliminado IS TRUE

              AND activo IS FALSE

              AND eliminado_por = v_admin

              AND fecha_eliminacion IS NOT NULL

              AND motivo_eliminacion =
                  'Prueba automatizada SQL 76 - rollback'

        ) THEN

            RAISE EXCEPTION
                'Los datos de auditoria no son correctos.';

        END IF;


        -- Verificar referencias protegidas.

        IF privado.referencia_animal_no_eliminada(
            v_copito
        ) IS DISTINCT FROM false THEN

            RAISE EXCEPTION
                'La referencia animal sigue disponible.';

        END IF;


        IF privado.notificacion_referencia_vigente(
            v_incidencia,
            NULL::uuid
        ) IS DISTINCT FROM false THEN

            RAISE EXCEPTION
                'La referencia de incidencia sigue disponible.';

        END IF;


        IF privado.incidencia_json(
            v_incidencia
        ) IS NOT NULL THEN

            RAISE EXCEPTION
                'El JSON interno expone una incidencia eliminada.';

        END IF;


        -- Verificar disponibilidad FCM.

        IF public.incidencia_fcm_disponible(
            v_incidencia,
            NULL::uuid
        ) IS DISTINCT FROM false THEN

            RAISE EXCEPTION
                'La incidencia eliminada sigue disponible para FCM.';

        END IF;


        -- Verificar el bloqueo de reclamaciones.

        IF v_notificacion IS NOT NULL THEN

            PERFORM pg_temp.esperar_rechazo(

                format(
                    'UPDATE public.notificaciones
                     SET estado_envio = %L
                     WHERE id_notificacion = %L::uuid',
                    'procesando',
                    v_notificacion
                ),

                '22023'

            );

        END IF;


        IF v_sincronizacion IS NOT NULL THEN

            PERFORM pg_temp.esperar_rechazo(

                format(
                    'UPDATE public.sincronizaciones_incidencias
                     SET estado = %L
                     WHERE id_sincronizacion = %L::uuid',
                    'reclamado',
                    v_sincronizacion
                ),

                '22023'

            );

        END IF;


        -- Impedir modificar una ficha eliminada.

        PERFORM pg_temp.esperar_rechazo(

            format(
                'UPDATE public.animales
                 SET nombre = %L
                 WHERE id_animal = %L::uuid',
                'Modificacion no permitida',
                v_copito
            ),

            '22023'

        );


        -- Impedir reactivar la ficha directamente.

        PERFORM pg_temp.esperar_rechazo(

            format(
                'UPDATE public.animales
                 SET activo = true
                 WHERE id_animal = %L::uuid',
                v_copito
            ),

            '22023'

        );


        -- Impedir eliminar nuevamente.

        PERFORM pg_temp.esperar_rechazo(

            format(
                'SELECT public.eliminar_ficha_animal(%L::uuid, %L, %L)',
                v_copito,
                'Segunda eliminacion',
                'ELIMINAR'
            ),

            '22023',

            'ya fue eliminada'

        );


        -- Impedir eliminacion fisica.

        PERFORM pg_temp.esperar_rechazo(

            format(
                'DELETE FROM public.animales
                 WHERE id_animal = %L::uuid',
                v_copito
            ),

            '22023'

        );


        -- =============================================
        -- L. VERIFICAR RLS COMO USUARIO AUTHENTICATED
        -- =============================================

        EXECUTE 'SET LOCAL ROLE authenticated';


        IF current_user <> 'authenticated'

           OR NOT row_security_active(
               'public.animales'::regclass
           ) THEN

            RAISE EXCEPTION
                'No se pudo activar el contexto RLS.';

        END IF;


        SELECT count(*) INTO v_visible

        FROM public.animales

        WHERE id_animal = v_copito;


        IF v_visible <> 0 THEN

            RAISE EXCEPTION
                'RLS permite consultar el animal eliminado.';

        END IF;


        SELECT count(*) INTO v_visible

        FROM public.incidencias

        WHERE id_animal = v_copito;


        IF v_visible <> 0 THEN

            RAISE EXCEPTION
                'RLS permite consultar incidencias eliminadas.';

        END IF;


        SELECT count(*) INTO v_visible

        FROM public.historial_estados_incidencias

        WHERE id_incidencia = v_incidencia;


        IF v_visible <> 0 THEN

            RAISE EXCEPTION
                'RLS permite consultar el historial eliminado.';

        END IF;


        SELECT count(*) INTO v_visible

        FROM public.sincronizaciones_incidencias

        WHERE id_incidencia = v_incidencia;


        IF v_visible <> 0 THEN

            RAISE EXCEPTION
                'RLS permite consultar sincronizaciones eliminadas.';

        END IF;


        SELECT count(*) INTO v_visible

        FROM public.notificaciones

        WHERE id_incidencia = v_incidencia;


        IF v_visible <> 0 THEN

            RAISE EXCEPTION
                'RLS permite consultar notificaciones eliminadas.';

        END IF;


        EXECUTE 'RESET ROLE';


        -- =============================================
        -- M. VERIFICAR CONSERVACION DEL HISTORIAL
        -- =============================================

        SELECT count(*) INTO v_total_despues

        FROM public.animales;


        IF v_total_antes <> v_total_despues THEN

            RAISE EXCEPTION
                'Se produjo una eliminacion fisica inesperada.';

        END IF;


        SELECT count(*) INTO v_historial_despues

        FROM public.historial_estados_incidencias h

        JOIN public.incidencias i
            ON i.id_incidencia = h.id_incidencia

        WHERE i.id_animal = v_copito;


        IF v_historial_antes <> v_historial_despues THEN

            RAISE EXCEPTION
                'Se perdieron registros historicos.';

        END IF;


        v_prueba_completa := true;


        -- =============================================
        -- N. REVERTIR LA ELIMINACION TEMPORAL
        -- =============================================

        RAISE SQLSTATE 'P7602'
            USING MESSAGE =
                'Rollback intencional de eliminacion.';


    EXCEPTION

        WHEN SQLSTATE 'P7602' THEN

            IF NOT v_prueba_completa THEN

                RAISE EXCEPTION
                    'Las pruebas de eliminacion no finalizaron.';

            END IF;


            INSERT INTO resultados_eliminacion_76
                (prueba, resultado, detalle)

            VALUES

                (
                    'Eliminacion logica de ficha archivada',
                    'APROBADO',
                    'La RPC devolvio eliminado=true.'
                ),

                (
                    'Auditoria de eliminacion',
                    'APROBADO',
                    'Autor, fecha y motivo correctos.'
                ),

                (
                    'Referencias y JSON interno',
                    'APROBADO',
                    'Incidencia eliminada no disponible.'
                ),

                (
                    'Disponibilidad FCM',
                    'APROBADO',
                    'Incidencia rechazada.'
                ),

                (
                    'Reclamacion FCM posterior',
                    CASE WHEN v_notificacion IS NULL
                        THEN 'OMITIDO'
                        ELSE 'APROBADO'
                    END,
                    'Proteccion de escritura.'
                ),

                (
                    'Reclamacion Telegram posterior',
                    CASE WHEN v_sincronizacion IS NULL
                        THEN 'OMITIDO'
                        ELSE 'APROBADO'
                    END,
                    'Proteccion de escritura.'
                ),

                (
                    'Modificar ficha eliminada',
                    'APROBADO',
                    'Operacion rechazada.'
                ),

                (
                    'Reactivar ficha eliminada',
                    'APROBADO',
                    'Operacion rechazada.'
                ),

                (
                    'Eliminar nuevamente',
                    'APROBADO',
                    'Operacion rechazada.'
                ),

                (
                    'Eliminar fisicamente',
                    'APROBADO',
                    'Operacion rechazada.'
                ),

                (
                    'Politicas RLS authenticated',
                    'APROBADO',
                    'Consultas verificadas sin filas visibles.'
                ),

                (
                    'Conservacion de registros',
                    'APROBADO',
                    'Conteos fisicos conservados.'
                );

    END;


    -- =================================================
    -- O. COMPROBAR QUE EL ROLLBACK FUNCIONO
    -- =================================================

    IF NOT EXISTS (

        SELECT 1

        FROM public.animales

        WHERE id_animal = v_copito

          AND activo IS FALSE

          AND eliminado IS FALSE

          AND eliminado_por IS NULL

          AND fecha_eliminacion IS NULL

          AND motivo_eliminacion IS NULL

    ) THEN

        RAISE EXCEPTION
            'Copito no recupero su estado original.';

    END IF;


    IF EXISTS (

        SELECT 1

        FROM public.animales

        WHERE eliminado IS TRUE
          AND id_animal IN (v_copito,v_toffe,v_jack)

    ) THEN

        RAISE EXCEPTION
            'Existe una ficha eliminada inesperadamente.';

    END IF;


    INSERT INTO resultados_eliminacion_76
        (prueba, resultado, detalle)

    VALUES (
        'Rollback de la eliminacion',
        'APROBADO',
        'Copito permanece archivado y no eliminado.'
    );


    RAISE NOTICE
        'SQL 76: pruebas finalizadas. Se ejecutara ROLLBACK.';

END;

$pruebas$;


-- =====================================================
-- 3. MOSTRAR RESULTADOS
-- =====================================================

SELECT
    orden,
    prueba,
    resultado,
    detalle

FROM resultados_eliminacion_76

ORDER BY orden;


-- =====================================================
-- 4. REVERTIR TODA LA TRANSACCION
--
-- NO REEMPLAZAR POR COMMIT.
-- =====================================================

ROLLBACK;