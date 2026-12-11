-- =====================================================
-- PATITAS ESPOCH
-- 76d_pruebas_finales_eliminacion_rollback.sql
-- Pruebas finales de consultas y candidatos Gemini.
-- =====================================================

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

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

DO $prueba$

DECLARE

    v_animal uuid := gen_random_uuid();
    u_general uuid := gen_random_uuid();
    u_personal uuid := gen_random_uuid();
    u_candidato uuid := gen_random_uuid();
    u_avistamiento uuid := gen_random_uuid();
    u_incidencia uuid := gen_random_uuid();
    v_trabajo jsonb;

    v_admin uuid;
    v_incidencia uuid;
    v_avistamiento uuid;
    v_propietario uuid;

    v_resultado jsonb;
    v_candidatos text := 'OMITIDO';

    v_completada boolean := false;

BEGIN

    -- P08: Preparacion ficticia 76d.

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
        u_general,v_animal,'Ficha temporal P08D',
        'Perro','','Macho','Prueba complementaria',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'||u_general::text||'/'||v_animal::text
    );

    PERFORM public.registrar_animal_con_foto(
        u_general,u_candidato,'Candidato temporal P08D',
        'Perro','','Macho','Candidato ficticio',
        'https://res.cloudinary.com/prueba/image/upload/candidato.png',
        'patitas_espoch/animales/'||u_general::text||'/'||u_candidato::text
    );

    PERFORM public.preparar_avistamiento(
        u_general,u_avistamiento,u_candidato,
        -1.65440,-78.67990,8.5,
        now()-interval '2 minutes','Avistamiento temporal P08D'
    );

    PERFORM public.registrar_avistamiento_con_foto(
        u_general,u_avistamiento,u_candidato,
        -1.65440,-78.67990,8.5,
        now()-interval '2 minutes','Avistamiento temporal P08D',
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
                'id_animal',v_animal,
                'explicacion','Coincidencia ficticia P08D'
            )
        )
    );

    RESET ROLE;

    PERFORM pg_temp.comprobar(
        EXISTS (
            SELECT 1 FROM public.coincidencias_fotograficas
            WHERE id_avistamiento=u_avistamiento
            AND id_animal_candidato=v_animal
        ),
        'Coincidencia fotografica ficticia creada'
    );

    PERFORM pg_temp.simular_usuario(u_general);

    SET LOCAL ROLE authenticated;

    PERFORM public.registrar_incidencia(
        u_incidencia,v_animal,'herido',
        'Incidencia temporal para prueba P08D',
        NULL,NULL,NULL
    );

    RESET ROLE;

    PERFORM pg_temp.simular_usuario(u_personal);

    SET LOCAL ROLE authenticated;

    PERFORM public.actualizar_estado_incidencia(
        u_incidencia,'reportada','en_atencion'
    );

    PERFORM public.actualizar_estado_incidencia(
        u_incidencia,'en_atencion','resuelta'
    );

    RESET ROLE;

    v_incidencia := u_incidencia;

    PERFORM pg_temp.simular_usuario(v_admin);

    SET LOCAL ROLE authenticated;

    PERFORM public.archivar_ficha_animal(v_animal);

    RESET ROLE;

    RAISE NOTICE 'Datos ficticios P08D preparados correctamente';

    -- 3. Simular identidad del administrador.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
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
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        true
    );


    -- 4. Verificar consulta antes de eliminar.

    EXECUTE 'SET LOCAL ROLE authenticated';

    v_resultado :=
        public.obtener_detalle_incidencia(v_incidencia);

    IF v_resultado->>'id_incidencia'
        IS DISTINCT FROM v_incidencia::text THEN

        RAISE EXCEPTION
            'No se pudo consultar la incidencia original.';

    END IF;

    EXECUTE 'RESET ROLE';


    -- 5. Buscar un analisis vigente de otro animal
    -- donde Copito aparezca como candidato.

    SELECT
        v.id_avistamiento,
        v.id_usuario

    INTO
        v_avistamiento,
        v_propietario

    FROM public.coincidencias_fotograficas c

    JOIN public.avistamientos v
        ON v.id_avistamiento = c.id_avistamiento

    JOIN public.perfiles_usuario p
        ON p.id_usuario = v.id_usuario

    JOIN LATERAL (

        SELECT r.fecha_registro

        FROM public.registros_interoperabilidad r

        WHERE r.servicio = 'Gemini'
          AND r.operacion = 'identificar_fotografia'
          AND r.id_entidad = v.id_avistamiento

        ORDER BY r.fecha_registro DESC, r.id_registro

        LIMIT 1

    ) ultimo ON ultimo.fecha_registro = c.fecha_analisis

    WHERE c.id_animal_candidato = v_animal
      AND v.id_avistamiento = u_avistamiento
      AND v.id_animal <> v_animal
      AND p.activo IS TRUE
      AND p.id_rol IN (1, 2, 3)

    LIMIT 1;


    IF v_avistamiento IS NULL THEN
        RAISE EXCEPTION 'No se encontro el candidato ficticio.';
    END IF;

    -- 6. Verificar que Copito aparece como candidato
    -- antes de su eliminacion.

    IF v_avistamiento IS NOT NULL THEN

        PERFORM set_config(
            'request.jwt.claim.sub',
            v_propietario::text,
            true
        );

        PERFORM set_config(
            'request.jwt.claims',
            jsonb_build_object(
                'sub', v_propietario,
                'role', 'authenticated'
            )::text,
            true
        );

        EXECUTE 'SET LOCAL ROLE authenticated';

        v_resultado :=
            public.consultar_identificacion_fotografica(
                v_avistamiento
            );

        IF NOT EXISTS (
            SELECT 1
            FROM jsonb_array_elements(
                v_resultado->'candidatos'
            ) x
            WHERE x->>'id_animal' = v_animal::text
        ) THEN

            RAISE EXCEPTION
                'Copito no aparece en el analisis original.';

        END IF;

        EXECUTE 'RESET ROLE';

    END IF;


    -- 7. Recuperar identidad del administrador.

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_admin::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_admin,
            'role', 'authenticated'
        )::text,
        true
    );


    -- 8. Subtransaccion reversible.

    BEGIN

        v_resultado := public.eliminar_ficha_animal(
            v_animal,
            'Prueba final SQL 76d - rollback',
            'ELIMINAR'
        );

        IF v_resultado->>'eliminado'
            IS DISTINCT FROM 'true' THEN

            RAISE EXCEPTION
                'No se completo la eliminacion temporal.';

        END IF;


        -- 9. Comprobar bloqueo del detalle de incidencia.

        EXECUTE 'SET LOCAL ROLE authenticated';

        BEGIN

            PERFORM public.obtener_detalle_incidencia(
                v_incidencia
            );

            RAISE EXCEPTION
                'FALLO: se pudo consultar la incidencia eliminada.';

        EXCEPTION

            WHEN insufficient_privilege THEN

                IF strpos(
                    SQLERRM,
                    'no esta disponible'
                ) = 0 THEN

                    RAISE;

                END IF;

        END;

        EXECUTE 'RESET ROLE';


        -- 10. Verificar que Copito desaparece
        -- de los candidatos de otros avistamientos.

        IF v_avistamiento IS NOT NULL THEN

            PERFORM set_config(
                'request.jwt.claim.sub',
                v_propietario::text,
                true
            );

            PERFORM set_config(
                'request.jwt.claims',
                jsonb_build_object(
                    'sub', v_propietario,
                    'role', 'authenticated'
                )::text,
                true
            );

            EXECUTE 'SET LOCAL ROLE authenticated';

            v_resultado :=
                public.consultar_identificacion_fotografica(
                    v_avistamiento
                );

            IF EXISTS (
                SELECT 1
                FROM jsonb_array_elements(
                    v_resultado->'candidatos'
                ) x
                WHERE x->>'id_animal' = v_animal::text
            ) THEN

                RAISE EXCEPTION
                    'FALLO: Gemini sigue mostrando al animal eliminado.';

            END IF;

            EXECUTE 'RESET ROLE';

            v_candidatos := 'APROBADO';

        END IF;


        v_completada := true;

        RAISE SQLSTATE 'P76D1'
            USING MESSAGE = 'Rollback intencional.';

    EXCEPTION

        WHEN SQLSTATE 'P76D1' THEN

            IF NOT v_completada THEN
                RAISE EXCEPTION
                    'Las pruebas no finalizaron.';
            END IF;

    END;


    -- 11. Verificar conservacion de Copito.

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND activo IS FALSE
          AND eliminado IS FALSE
          AND eliminado_por IS NULL
          AND fecha_eliminacion IS NULL
          AND motivo_eliminacion IS NULL
    ) THEN

        RAISE EXCEPTION
            'FALLO: Copito no recupero su estado original.';

    END IF;


    PERFORM set_config(
        'patitas.resultado_detalle',
        'APROBADO',
        true
    );

    PERFORM set_config(
        'patitas.resultado_candidatos',
        v_candidatos,
        true
    );

END;

$prueba$;


SELECT
    current_setting(
        'patitas.resultado_detalle'
    ) AS detalle_incidencia,

    current_setting(
        'patitas.resultado_candidatos'
    ) AS candidatos_gemini,

    'APROBADO' AS rollback;


ROLLBACK;