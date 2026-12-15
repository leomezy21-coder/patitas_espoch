-- =====================================================
-- PATITAS ESPOCH
-- 76e_pruebas_telegram_gemini_rollback.sql
--
-- Telegram: rechazo de acciones antiguas.
-- Gemini: rechazo de candidatos eliminados.
-- Gemini: rechazo de finalizaciones tardias.
--
-- NO reemplazar ROLLBACK por COMMIT.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';


-- =====================================================
-- 1. FUNCIONES TEMPORALES DE PRUEBA
-- =====================================================

CREATE OR REPLACE FUNCTION pg_temp.simular_identidad(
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
    p_mensaje text
)
RETURNS void
LANGUAGE plpgsql
AS $function$
BEGIN

    IF p_condicion IS DISTINCT FROM true THEN

        RAISE EXCEPTION
            'PRUEBA FALLIDA: %',
            p_mensaje;

    END IF;

END;
$function$;


CREATE OR REPLACE FUNCTION pg_temp.esperar_rechazo(
    p_sql text,
    p_codigo text,
    p_fragmento text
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

        IF v_codigo IS DISTINCT FROM p_codigo

           OR strpos(
               lower(v_mensaje),
               lower(p_fragmento)
           ) = 0 THEN

            RAISE EXCEPTION
                'Rechazo inesperado: % - %',
                v_codigo,
                v_mensaje;

        END IF;

        RETURN;

    END;

    RAISE EXCEPTION
        'La operacion debia ser rechazada.';

END;
$function$;


-- =====================================================
-- 2. EJECUTAR PRUEBAS
-- =====================================================

DO $pruebas$

DECLARE

    v_copito uuid := gen_random_uuid();

    v_animal_prueba uuid := gen_random_uuid();

    v_admin uuid;
    u_general uuid := gen_random_uuid();
    u_personal uuid := gen_random_uuid();
    u_avistamiento uuid := gen_random_uuid();
    u_incidencia uuid := gen_random_uuid();
    v_trabajo jsonb;
    v_personal uuid;

    v_incidencia uuid;
    v_mensaje bigint;

    v_vinculacion uuid;
    v_telegram bigint;

    v_log public.registros_interoperabilidad%ROWTYPE;

    v_resultado jsonb;
    v_finalizacion boolean;

    v_ids_incidencias uuid[];

    v_telegram_aprobado boolean := false;
    v_candidato_aprobado boolean := false;
    v_finalizacion_aprobada boolean := false;
    v_error_aprobado boolean := false;

    v_tipo_vinculacion text;

    v_total_vinculaciones bigint;
    v_total_registros bigint;

BEGIN

    -- =================================================
    -- A. COMPROBAR ENTORNO
    -- =================================================

    -- P08: Preparacion ficticia 76e.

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
        u_general,v_copito,'Ficha temporal P08E',
        'Perro','','Macho','Prueba complementaria',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'||u_general::text||'/'||v_copito::text
    );

    PERFORM public.registrar_animal_con_foto(
        u_general,v_animal_prueba,'Candidato temporal P08E',
        'Perro','','Macho','Candidato ficticio',
        'https://res.cloudinary.com/prueba/image/upload/candidato.png',
        'patitas_espoch/animales/'||u_general::text||'/'||v_animal_prueba::text
    );

    PERFORM public.preparar_avistamiento(
        u_general,u_avistamiento,v_animal_prueba,
        -1.65440,-78.67990,8.5,
        now()-interval '2 minutes','Avistamiento temporal P08E'
    );

    PERFORM public.registrar_avistamiento_con_foto(
        u_general,u_avistamiento,v_animal_prueba,
        -1.65440,-78.67990,8.5,
        now()-interval '2 minutes','Avistamiento temporal P08E',
        'https://res.cloudinary.com/prueba/image/upload/avistamiento.png',
        'patitas_espoch/avistamientos/'||u_general::text||'/'||u_avistamiento::text
    );

    PERFORM pg_temp.simular_identidad(u_general,'service_role');

    SET LOCAL ROLE service_role;

    v_trabajo := public.iniciar_identificacion_fotografica(
        u_avistamiento,u_general
    );

    PERFORM public.finalizar_identificacion_fotografica(
        (v_trabajo->>'id_analisis')::uuid,
        u_general,
        jsonb_build_array(
            jsonb_build_object(
                'id_animal',v_copito,
                'explicacion','Coincidencia ficticia P08E'
            )
        )
    );

    RESET ROLE;

    PERFORM pg_temp.comprobar(
        EXISTS (
            SELECT 1 FROM public.coincidencias_fotograficas
            WHERE id_avistamiento=u_avistamiento
            AND id_animal_candidato=v_copito
        ),
        'Coincidencia fotografica ficticia creada'
    );

    PERFORM pg_temp.simular_identidad(u_general);

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_incidencia(
        u_incidencia,v_copito,'herido',
        'Incidencia temporal para prueba P08E',
        NULL,NULL,NULL
    );

    RESET ROLE;

    PERFORM pg_temp.simular_identidad(u_personal);

    SET LOCAL ROLE authenticated;

    PERFORM public.actualizar_estado_incidencia(
        u_incidencia,'reportada','en_atencion'
    );

    PERFORM public.actualizar_estado_incidencia(
        u_incidencia,'en_atencion','resuelta'
    );

    RESET ROLE;

    v_incidencia := u_incidencia;

    PERFORM pg_temp.simular_identidad(v_admin);

    SET LOCAL ROLE authenticated;

    PERFORM public.archivar_ficha_animal(v_copito);
    PERFORM public.archivar_ficha_animal(v_animal_prueba);

    RESET ROLE;

    v_personal := u_personal;

    INSERT INTO public.sincronizaciones_incidencias(
        id_incidencia,servicio,estado,datos_enviados,
        fecha_envio,reintentos,respuesta
    )
    VALUES(
        u_incidencia,'telegram','enviado',
        jsonb_build_object(
            'operacion','aviso_prueba_i04',
            'modalidad','general'
        ),
        clock_timestamp(),0,'id_mensaje=987654321'
    );

    RAISE NOTICE 'Datos ficticios P08E preparados correctamente';

    PERFORM pg_temp.comprobar(
        v_admin IS NOT NULL,
        'Administrador activo disponible'
    );

    PERFORM pg_temp.comprobar(
        v_personal IS NOT NULL,
        'Personal autorizado con rol 2 asignado'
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


    -- Guardar cantidades originales.

    SELECT count(*)
    INTO v_total_vinculaciones
    FROM public.vinculaciones_telegram;

    SELECT count(*)
    INTO v_total_registros
    FROM public.registros_interoperabilidad;


    -- Buscar una incidencia resuelta de Copito
    -- que tenga un mensaje historico de Telegram.

    SELECT
        i.id_incidencia,
        split_part(s.respuesta, '=', 2)::bigint

    INTO
        v_incidencia,
        v_mensaje

    FROM public.incidencias i

    JOIN public.sincronizaciones_incidencias s
        ON s.id_incidencia = i.id_incidencia

    WHERE i.id_animal = v_copito
      AND i.estado = 'resuelta'

      AND s.servicio = 'telegram'
      AND s.estado = 'enviado'

      AND s.datos_enviados->>'operacion'
          = 'aviso_prueba_i04'

      AND s.respuesta ~ '^id_mensaje=[1-9][0-9]*$'

    LIMIT 1;


    PERFORM pg_temp.comprobar(
        v_incidencia IS NOT NULL
        AND v_mensaje IS NOT NULL,
        'Mensaje historico Telegram disponible'
    );


    -- Buscar un analisis real perteneciente
    -- a un reportante activo de Prueba de registro.

    SELECT r.*
    INTO v_log

    FROM public.registros_interoperabilidad r

    JOIN public.avistamientos v
        ON v.id_avistamiento = r.id_entidad

    JOIN public.perfiles_usuario p
        ON p.id_usuario = v.id_usuario

    WHERE v.id_animal = v_animal_prueba
      AND r.servicio = 'Gemini'
      AND r.operacion = 'identificar_fotografia'
      AND r.entidad_afectada = 'avistamientos'
      AND r.usuario_relacionado = v.id_usuario
      AND p.activo IS TRUE
      AND p.id_rol IN (1, 2, 3)
      AND r.resultado IN ('exito', 'error')

    ORDER BY r.fecha_registro DESC

    LIMIT 1;


    PERFORM pg_temp.comprobar(
        v_log.id_registro IS NOT NULL,
        'Analisis Gemini compatible disponible'
    );


    PERFORM pg_temp.simular_identidad(v_admin);


    -- =================================================
    -- B. TELEGRAM Y CANDIDATO ELIMINADO
    -- =================================================

    BEGIN

        -- Utilizar una vinculacion activa existente.

        SELECT id_vinculacion, telegram_user_id

        INTO v_vinculacion, v_telegram

        FROM public.vinculaciones_telegram

        WHERE id_usuario = v_personal
          AND activo IS TRUE

        LIMIT 1;


        IF v_telegram IS NOT NULL THEN

            v_tipo_vinculacion := 'EXISTENTE';

        ELSE

            -- Si no existe vinculacion activa,
            -- construir una exclusivamente de prueba.
            -- Todo se revierte en esta subtransaccion.

            SELECT id_vinculacion, telegram_user_id

            INTO v_vinculacion, v_telegram

            FROM public.vinculaciones_telegram

            WHERE id_usuario = v_personal

            LIMIT 1;


            IF v_vinculacion IS NOT NULL THEN

                UPDATE public.vinculaciones_telegram

                SET activo = true

                WHERE id_vinculacion = v_vinculacion;

                v_tipo_vinculacion :=
                    'REACTIVADA TEMPORALMENTE';

            ELSE

                v_telegram := 9000000000000;

                WHILE EXISTS (
                    SELECT 1
                    FROM public.vinculaciones_telegram
                    WHERE telegram_user_id = v_telegram
                )
                LOOP

                    v_telegram := v_telegram + 1;

                END LOOP;


                INSERT INTO public.vinculaciones_telegram (
                    id_vinculacion,
                    id_usuario,
                    telegram_user_id,
                    fecha_vinculacion,
                    activo
                )
                VALUES (
                    gen_random_uuid(),
                    v_personal,
                    v_telegram,
                    clock_timestamp(),
                    true
                );

                v_tipo_vinculacion :=
                    'SIMULADA CON ROLLBACK';

            END IF;

        END IF;


        -- Confirmar que el usuario supera
        -- la validacion real del rol de Telegram.

        PERFORM pg_temp.comprobar(
            privado.exigir_rol_asignado(
                v_personal,
                ARRAY[2]::smallint[]
            ) = 2,
            'Personal autorizado valido para Telegram'
        );


        -- Eliminar temporalmente a Copito.

        v_resultado := public.eliminar_ficha_animal(
            v_copito,
            'Prueba Telegram y Gemini SQL 76e',
            'ELIMINAR'
        );

        PERFORM pg_temp.comprobar(
            v_resultado->>'eliminado' = 'true',
            'Eliminacion temporal de Copito'
        );


        -- =============================================
        -- B1. ACCION ANTIGUA DE TELEGRAM
        -- =============================================

        PERFORM pg_temp.simular_identidad(
            v_personal,
            'service_role'
        );

        EXECUTE 'SET LOCAL ROLE service_role';


        PERFORM pg_temp.esperar_rechazo(

            format(
                'SELECT public.actualizar_incidencia_desde_telegram(
                    %L::uuid,
                    %L::bigint,
                    %L::bigint,
                    %L::text,
                    %L::text
                )',
                v_incidencia,
                v_mensaje,
                v_telegram,
                'en_atencion',
                'resuelta'
            ),

            '42501',

            'La incidencia ya no esta disponible'

        );


        EXECUTE 'RESET ROLE';

        v_telegram_aprobado := true;


        -- =============================================
        -- B2. GEMINI DEVUELVE UN CANDIDATO ELIMINADO
        -- =============================================

        -- Simular una respuesta externa tardia.

        UPDATE public.registros_interoperabilidad

        SET resultado = 'en_curso',
            detalle_error = NULL

        WHERE id_registro = v_log.id_registro;


        PERFORM pg_temp.simular_identidad(
            v_log.usuario_relacionado,
            'service_role'
        );

        EXECUTE 'SET LOCAL ROLE service_role';


        PERFORM pg_temp.esperar_rechazo(

            format(
                'SELECT public.finalizar_identificacion_fotografica(
                    %L::uuid,
                    %L::uuid,
                    %L::jsonb,
                    NULL::text
                )',

                v_log.id_registro,

                v_log.usuario_relacionado,

                jsonb_build_array(
                    jsonb_build_object(
                        'id_animal', v_copito,
                        'explicacion',
                        'Candidato simulado para prueba'
                    )
                )::text
            ),

            'P0001',

            'Candidato invalido'

        );


        EXECUTE 'RESET ROLE';

        v_candidato_aprobado := true;


        -- Revertir eliminacion, vinculacion y analisis.

        RAISE SQLSTATE 'P76E1'
            USING MESSAGE = 'Rollback Telegram y candidato.';

    EXCEPTION

        WHEN SQLSTATE 'P76E1' THEN

            PERFORM pg_temp.comprobar(
                v_telegram_aprobado
                AND v_candidato_aprobado,
                'Pruebas Telegram y candidato completas'
            );

    END;


    -- =================================================
    -- C. FINALIZACION SOBRE AVISTAMIENTO ELIMINADO
    -- =================================================

    PERFORM pg_temp.simular_identidad(v_admin);


    BEGIN

        -- Preparar temporalmente Prueba de registro.

        UPDATE public.animales

        SET activo = true

        WHERE id_animal = v_animal_prueba;


        SELECT array_agg(i.id_incidencia)

        INTO v_ids_incidencias

        FROM public.incidencias i

        WHERE i.id_animal = v_animal_prueba

           OR i.id_avistamiento IN (
               SELECT v.id_avistamiento
               FROM public.avistamientos v
               WHERE v.id_animal = v_animal_prueba
           );


        -- Simular la resolucion de incidencias.

        UPDATE public.incidencias

        SET estado = 'resuelta',

            id_usuario_responsable =
                coalesce(id_usuario_responsable, v_admin),

            fecha_actualizacion = clock_timestamp(),

            fecha_resolucion = clock_timestamp()

        WHERE id_incidencia = ANY(v_ids_incidencias)

          AND estado IN (
              'reportada',
              'en_atencion'
          );


        -- Simular la resolucion de reevaluaciones.

        UPDATE public.reevaluaciones_comportamiento

        SET estado = 'resuelto',

            id_usuario_revisor =
                coalesce(id_usuario_revisor, v_admin),

            fecha_actualizacion = clock_timestamp(),

            fecha_resolucion = clock_timestamp()

        WHERE (
            id_animal = v_animal_prueba
            OR id_incidencia = ANY(v_ids_incidencias)
        )

        AND estado IN (
            'pendiente',
            'en_revision'
        );


        UPDATE public.animales

        SET activo = false

        WHERE id_animal = v_animal_prueba;


        -- Eliminar mediante la RPC real.

        v_resultado := public.eliminar_ficha_animal(
            v_animal_prueba,
            'Prueba finalizacion Gemini SQL 76e',
            'ELIMINAR'
        );


        PERFORM pg_temp.comprobar(
            v_resultado->>'eliminado' = 'true',
            'Eliminacion temporal del animal del reporte'
        );


        -- Recrear artificialmente un analisis tardio.
        -- En condiciones normales el SQL 75 impediria
        -- eliminar mientras existe un analisis en curso.

        UPDATE public.registros_interoperabilidad

        SET resultado = 'en_curso',

            detalle_error = NULL

        WHERE id_registro = v_log.id_registro;


        PERFORM pg_temp.simular_identidad(
            v_log.usuario_relacionado,
            'service_role'
        );

        EXECUTE 'SET LOCAL ROLE service_role';


        -- =============================================
        -- C1. RECHAZAR FINALIZACION EXITOSA
        -- =============================================

        PERFORM pg_temp.esperar_rechazo(

            format(
                'SELECT public.finalizar_identificacion_fotografica(
                    %L::uuid,
                    %L::uuid,
                    %L::jsonb,
                    NULL::text
                )',

                v_log.id_registro,

                v_log.usuario_relacionado,

                '[]'
            ),

            '22023',

            'ficha eliminada'

        );


        v_finalizacion_aprobada := true;


        -- =============================================
        -- C2. PERMITIR REGISTRAR EL ERROR DE AUDITORIA
        -- =============================================

        v_finalizacion :=
            public.finalizar_identificacion_fotografica(
                v_log.id_registro,
                v_log.usuario_relacionado,
                '[]'::jsonb,
                'foto_no_disponible'
            );


        PERFORM pg_temp.comprobar(
            v_finalizacion IS TRUE,
            'Registro de error permitido'
        );


        EXECUTE 'RESET ROLE';


        PERFORM pg_temp.comprobar(

            EXISTS (
                SELECT 1
                FROM public.registros_interoperabilidad
                WHERE id_registro = v_log.id_registro
                  AND resultado = 'error'
                  AND detalle_error = 'foto_no_disponible'
            ),

            'Error registrado correctamente'

        );


        v_error_aprobado := true;


        RAISE SQLSTATE 'P76E2'
            USING MESSAGE = 'Rollback finalizacion Gemini.';

    EXCEPTION

        WHEN SQLSTATE 'P76E2' THEN

            PERFORM pg_temp.comprobar(
                v_finalizacion_aprobada
                AND v_error_aprobado,
                'Pruebas de finalizacion completas'
            );

    END;


    -- =================================================
    -- D. VERIFICAR CONSERVACION DE DATOS
    -- =================================================

    PERFORM pg_temp.comprobar(

        (
            SELECT count(*)
            FROM public.animales
            WHERE id_animal IN (
                v_copito,
                v_animal_prueba
            )
              AND activo IS FALSE
              AND eliminado IS FALSE
              AND eliminado_por IS NULL
              AND fecha_eliminacion IS NULL
              AND motivo_eliminacion IS NULL
        ) = 2,

        'Ambos animales conservan su estado original'

    );


    PERFORM pg_temp.comprobar(

        (
            SELECT count(*)
            FROM public.vinculaciones_telegram
        ) = v_total_vinculaciones,

        'Vinculaciones Telegram conservadas'

    );


    PERFORM pg_temp.comprobar(

        (
            SELECT count(*)
            FROM public.registros_interoperabilidad
        ) = v_total_registros,

        'Registros Gemini conservados'

    );


    PERFORM pg_temp.comprobar(

        EXISTS (
            SELECT 1
            FROM public.registros_interoperabilidad r
            WHERE r.id_registro = v_log.id_registro
              AND to_jsonb(r) = to_jsonb(v_log)
        ),

        'Analisis Gemini restaurado completamente'

    );


    PERFORM set_config(
        'patitas.tipo_vinculacion',
        v_tipo_vinculacion,
        true
    );


    PERFORM set_config(
        'patitas.pruebas_76e',
        'APROBADO',
        true
    );

END;

$pruebas$;


-- =====================================================
-- 3. MOSTRAR RESULTADOS
-- =====================================================

SELECT

    current_setting('patitas.pruebas_76e')
        AS accion_antigua_telegram,

    current_setting('patitas.pruebas_76e')
        AS candidato_eliminado_gemini,

    current_setting('patitas.pruebas_76e')
        AS finalizacion_gemini,

    current_setting('patitas.pruebas_76e')
        AS auditoria_error,

    current_setting('patitas.tipo_vinculacion')
        AS vinculacion_utilizada,

    'APROBADO' AS rollback;


-- =====================================================
-- 4. REVERTIR TODA LA TRANSACCION
-- =====================================================

ROLLBACK;