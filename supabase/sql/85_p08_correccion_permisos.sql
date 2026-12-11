-- P08: Restauracion de permisos de seguridad.
-- Validar inicialmente en Supabase local (Docker).
BEGIN;

REVOKE INSERT, UPDATE, DELETE ON TABLE
    public.animales,
    public.fotografias,
    public.comportamientos,
    public.vacunaciones,
    public.vacunas,
    public.avistamientos,
    public.coincidencias_fotograficas
FROM PUBLIC, anon, authenticated;

REVOKE EXECUTE ON FUNCTION
    public.registrar_animal_con_foto(uuid,uuid,text,text,text,text,text,text,text),
    public.registrar_avistamiento_con_foto(uuid,uuid,uuid,double precision,double precision,numeric,timestamptz,text,text,text),
    public.iniciar_identificacion_fotografica(uuid,uuid),
    public.finalizar_identificacion_fotografica(uuid,uuid,jsonb,text)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
    public.registrar_animal_con_foto(uuid,uuid,text,text,text,text,text,text,text),
    public.registrar_avistamiento_con_foto(uuid,uuid,uuid,double precision,double precision,numeric,timestamptz,text,text,text),
    public.iniciar_identificacion_fotografica(uuid,uuid),
    public.finalizar_identificacion_fotografica(uuid,uuid,jsonb,text)
TO service_role;

REVOKE EXECUTE ON FUNCTION
    public.listar_avistamientos_recientes(uuid,integer),
    public.obtener_avistamiento(uuid),
    public.listar_geocercas(),
    public.asignar_zona_habitual(uuid,uuid,uuid),
    public.confirmar_identificacion_fotografica(uuid,uuid),
    public.consultar_identificacion_fotografica(uuid),
    public.descartar_identificacion_fotografica(uuid),
    public.listar_usuarios_administracion(text,integer,integer),
    public.asignar_rol_usuario(uuid,smallint,smallint)
FROM PUBLIC, anon;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM unnest(ARRAY[
            'public.animales',
            'public.fotografias',
            'public.comportamientos',
            'public.vacunaciones',
            'public.vacunas',
            'public.avistamientos',
            'public.coincidencias_fotograficas'
        ]) AS tabla
        CROSS JOIN unnest(ARRAY[
            'anon','authenticated'
        ]) AS rol
        WHERE has_any_column_privilege(rol,tabla,'INSERT')
           OR has_any_column_privilege(rol,tabla,'UPDATE')
           OR has_table_privilege(rol,tabla,'DELETE')
    ) THEN
        RAISE EXCEPTION 'Persisten permisos de escritura excesivos';
    END IF;

    RAISE NOTICE 'P08: Permisos de escritura de las siete tablas verificados';
END $$;

-- P08: Mantener deshabilitada la eliminacion segun SQL 76i.
REVOKE ALL ON FUNCTION
    public.eliminar_ficha_animal(uuid,text,text)
FROM PUBLIC, anon, authenticated, service_role;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM unnest(ARRAY['anon','authenticated','service_role']) AS rol
        WHERE has_function_privilege(
            rol,
            'public.eliminar_ficha_animal(uuid,text,text)',
            'EXECUTE'
        )
    ) THEN
        RAISE EXCEPTION 'La eliminacion sigue habilitada';
    END IF;

    RAISE NOTICE 'Eliminacion deshabilitada correctamente: OK';
END $$;

-- P08: Verificacion integral de permisos RPC.
DO $$
DECLARE
    funcion text;
BEGIN
    FOREACH funcion IN ARRAY ARRAY[
        'public.registrar_animal_con_foto(uuid,uuid,text,text,text,text,text,text,text)',
        'public.registrar_avistamiento_con_foto(uuid,uuid,uuid,double precision,double precision,numeric,timestamptz,text,text,text)',
        'public.iniciar_identificacion_fotografica(uuid,uuid)',
        'public.finalizar_identificacion_fotografica(uuid,uuid,jsonb,text)'
    ]
    LOOP
        IF has_function_privilege('anon',funcion,'EXECUTE')
           OR has_function_privilege('authenticated',funcion,'EXECUTE')
           OR NOT has_function_privilege('service_role',funcion,'EXECUTE')
        THEN
            RAISE EXCEPTION 'Permisos incorrectos en RPC interna: %',funcion;
        END IF;

        RAISE NOTICE 'RPC interna protegida: %',funcion;
    END LOOP;

    FOREACH funcion IN ARRAY ARRAY[
        'public.listar_avistamientos_recientes(uuid,integer)',
        'public.obtener_avistamiento(uuid)',
        'public.listar_geocercas()',
        'public.asignar_zona_habitual(uuid,uuid,uuid)',
        'public.confirmar_identificacion_fotografica(uuid,uuid)',
        'public.consultar_identificacion_fotografica(uuid)',
        'public.descartar_identificacion_fotografica(uuid)',
        'public.listar_usuarios_administracion(text,integer,integer)',
        'public.asignar_rol_usuario(uuid,smallint,smallint)'
    ]
    LOOP
        IF has_function_privilege('anon',funcion,'EXECUTE')
           OR NOT has_function_privilege('authenticated',funcion,'EXECUTE')
        THEN
            RAISE EXCEPTION 'Permisos incorrectos en RPC autenticada: %',funcion;
        END IF;

        RAISE NOTICE 'RPC autenticada protegida: %',funcion;
    END LOOP;

    RAISE NOTICE 'P08: Verificacion integral de RPC aprobada';
END $$;

-- P08: Restringir mantenimiento de tablas en PostgreSQL 17.
DO $$
BEGIN
    IF current_setting('server_version_num')::integer >= 170000 THEN

        EXECUTE 'REVOKE MAINTAIN ON ALL TABLES IN SCHEMA public FROM PUBLIC, anon, authenticated';

        IF EXISTS (
            SELECT 1
            FROM pg_class c
            JOIN pg_namespace n ON n.oid=c.relnamespace
            CROSS JOIN unnest(
                ARRAY['anon','authenticated']
            ) AS rol
            WHERE n.nspname='public'
              AND c.relkind IN ('r','p')
              AND has_table_privilege(rol,c.oid,'MAINTAIN')
        ) THEN
            RAISE EXCEPTION 'Persisten permisos de mantenimiento';
        END IF;

        RAISE NOTICE 'P08: Permisos MAINTAIN corregidos';
    END IF;
END $$;

COMMIT;