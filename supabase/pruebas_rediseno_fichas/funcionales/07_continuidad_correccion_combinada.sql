-- PATITAS ESPOCH - F07: continuidad de correccion combinada.
-- SOLO en una base local. Datos ficticios con ROLLBACK.
-- Requiere los SQL 99 al 114d instalados en una base local.
-- Datos ficticios. No utiliza Cloudinary.

\set ON_ERROR_STOP on

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE FUNCTION pg_temp.f06_fallo_fotografico()
RETURNS trigger
LANGUAGE plpgsql
AS $f06$
BEGIN
    IF NEW.id_fotografia::text =
        current_setting('patitas.f06.fotografia', true)
    THEN
        IF EXISTS (
            SELECT 1
            FROM public.animales
            WHERE id_animal = NEW.id_animal
              AND nombre = 'Animal F06 corregido'
        ) THEN
            RAISE EXCEPTION
                'F06_FALLO_FOTOGRAFICO_CONTROLADO'
                USING ERRCODE = 'P0001';
        END IF;

        RAISE EXCEPTION
            'F06: la edicion de datos no precedio a la fotografia'
            USING ERRCODE = 'P0002';
    END IF;

    RETURN NEW;
END;
$f06$;

DO $$
DECLARE

    v_admin uuid := gen_random_uuid();
    v_personal uuid := gen_random_uuid();
    v_general uuid := gen_random_uuid();

    v_animal uuid := gen_random_uuid();
    v_solicitud uuid := gen_random_uuid();
    v_verificacion uuid;

    v_version bigint;
    v_ciclo integer;

    v_inicio jsonb;
    v_resultado jsonb;
    v_reintento jsonb;

    v_token uuid;
    v_huella text;

    v_contenido jsonb;
    v_total integer;

    v_foto_original uuid;
    v_public_id text;
    v_url_fotografia text;
    v_huella_fotografia text;
    v_confirmacion_foto jsonb;
    v_datos_originales jsonb;
    v_datos_finales jsonb;
    v_fallo_controlado boolean := false;
    v_ficha_previa jsonb;
    v_solicitud_previa jsonb;
    v_historial_previo bigint;

    v_continuidad jsonb;
    v_consulta jsonb;
    v_id_recomendacion uuid;

BEGIN

    -- Validaciones de la prueba.

    -- =====================================================
    -- F06-01. PROTEGER EL ENTORNO
    -- =====================================================

    IF current_database() <> 'postgres' THEN
        RAISE EXCEPTION 'F06: base de datos incorrecta';
    END IF;

   IF EXISTS (
    SELECT 1
    FROM auth.users
    WHERE id IN (v_admin, v_personal, v_general)
       OR email IN (
           'f06.admin@espoch.edu.ec',
           'f06.personal@espoch.edu.ec',
           'f06.general@espoch.edu.ec'
       )
)
OR EXISTS (
    SELECT 1
    FROM public.animales
    WHERE id_animal = v_animal
)
OR EXISTS (
    SELECT 1
    FROM privado.solicitudes_correccion_animal
    WHERE id_solicitud = v_solicitud
)
THEN
    RAISE EXCEPTION
        'F06: conflicto con los identificadores de prueba';
END IF;

    RAISE NOTICE 'F06-01 OK: entorno protegido';

    -- =====================================================
    -- F06-02. CREAR USUARIOS FICTICIOS
    -- =====================================================

    INSERT INTO auth.users (id, email)
    VALUES
        (v_admin, 'f06.admin@espoch.edu.ec'),
        (v_personal, 'f06.personal@espoch.edu.ec'),
        (v_general, 'f06.general@espoch.edu.ec');

    INSERT INTO public.usuario_roles (
        id_usuario,
        id_rol
    )
    VALUES
        (v_admin, 2),
        (v_admin, 3),
        (v_personal, 2)
    ON CONFLICT DO NOTHING;

    UPDATE public.perfiles_usuario
    SET id_rol = 3, activo = true
    WHERE id_usuario = v_admin;

    UPDATE public.perfiles_usuario
    SET id_rol = 2, activo = true
    WHERE id_usuario = v_personal;

    UPDATE public.perfiles_usuario
    SET id_rol = 1, activo = true
    WHERE id_usuario = v_general;

    RAISE NOTICE 'F06-02 OK: usuarios preparados';

    -- =====================================================
    -- F06-03. REGISTRAR ANIMAL
    -- =====================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_general::text,
        true
    );

    PERFORM set_config(
        'request.jwt.claim.role',
        'service_role',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_general,
            'role', 'service_role'
        )::text,
        true
    );

    SET LOCAL ROLE service_role;

    PERFORM public.registrar_animal_con_foto(
        v_general,
        v_animal,
        'Animal F06',
        'Perro',
        '',
        'Macho',
        'Caracteristicas originales',
        'https://res.cloudinary.com/prueba/image/upload/ficha.png',
        'patitas_espoch/animales/'
            || v_general::text
            || '/'
            || v_animal::text
    );

    RESET ROLE;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F06-03 OK: animal registrado';

    -- =====================================================
    -- F06-04. ASIGNAR REVISION
    -- =====================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_personal::text,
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
            'sub', v_personal,
            'role', 'authenticated'
        )::text,
        true
    );

    SET LOCAL ROLE authenticated;

    PERFORM public.tomar_revision_animal(
        v_animal,
        v_version
    );

    RESET ROLE;

    SELECT version_ficha, ciclo_revision
    INTO STRICT v_version, v_ciclo
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F06-04 OK: revision asignada';

       -- =====================================================
    -- F06-05. CONSERVAR DATOS Y FOTOGRAFIA ORIGINAL
    -- =====================================================

    SELECT id_fotografia
    INTO STRICT v_foto_original
    FROM public.fotografias
    WHERE id_animal = v_animal
      AND id_avistamiento IS NULL;

    SELECT jsonb_build_object(
        'nombre', nombre,
        'especie', especie,
        'raza', raza,
        'sexo', sexo,
        'caracteristicas_fisicas', caracteristicas_fisicas,
        'observaciones', observaciones
    )
    INTO STRICT v_datos_originales
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F06-05 OK: evidencia original conservada';

    -- =====================================================
    -- F06-06. VERIFICACION CON OBSERVACIONES FOTOGRAFICAS
    -- =====================================================

    SET LOCAL ROLE authenticated;

    v_verificacion :=
        public.registrar_verificacion_fisica_animal(
            v_animal,
            v_version,
            'con_observaciones', true, false, false,
            'Se requiere corregir los datos y la fotografia'
        );

    RESET ROLE;

    IF v_verificacion IS NULL THEN
        RAISE EXCEPTION
            'F06: no se registro la verificacion';
    END IF;

    SELECT version_ficha
    INTO STRICT v_version
    FROM public.animales
    WHERE id_animal = v_animal;

    RAISE NOTICE 'F06-06 OK: verificacion registrada';

    -- =====================================================
    -- F06-07. PREPARAR REFERENCIA FOTOGRAFICA FICTICIA
    -- =====================================================

    v_public_id :=
        'patitas_espoch/animales/'
        || v_animal::text
        || '/'
        || v_solicitud::text;

    v_url_fotografia :=
        'https://res.cloudinary.com/prueba/image/upload/v1234567890/'
        || v_public_id
        || '.jpg';

    -- Huella ficticia con formato SHA-256.
    v_huella_fotografia := repeat('a', 64);

    RAISE NOTICE 'F06-07 OK: referencia preparada';

    -- =====================================================
    -- F06-08. INICIAR CORRECCION FOTOGRAFICA
    -- =====================================================

    PERFORM set_config(
        'request.jwt.claim.role',
        'service_role',
        true
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_personal,
            'role', 'service_role'
        )::text,
        true
    );

    SET LOCAL ROLE service_role;

    v_inicio :=
        public.iniciar_correccion_animal_con_contenido(
            v_personal,
            v_solicitud,
            v_animal,
            v_version,
            true,
            true,
            'Animal F06 corregido',
            'Perro',
            '',
            'Macho',
            'Caracteristicas combinadas corregidas',
            'Observaciones combinadas corregidas',
            'Correccion combinada de datos y fotografia',
            v_huella_fotografia
        );

    RESET ROLE;

    IF v_inicio ->> 'estado'
        IS DISTINCT FROM 'procesando'
    THEN
        RAISE EXCEPTION
            'F06: inicio incorrecto: %',
            v_inicio;
    END IF;

    SELECT
        token_procesamiento,
        huella_solicitud,
        contenido_solicitud
    INTO STRICT
        v_token,
        v_huella,
        v_contenido
    FROM privado.solicitudes_correccion_animal
    WHERE id_solicitud = v_solicitud;

    IF v_token IS NULL
        OR v_huella IS NULL
        OR v_contenido IS NULL
    THEN
        RAISE EXCEPTION
            'F06: solicitud incompleta';
    END IF;

    RAISE NOTICE 'F06-08 OK: solicitud iniciada';

    -- =====================================================
    -- F06-09. COMPROBAR CONTENIDO Y HUELLA
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND id_verificacion = v_verificacion
          AND id_animal = v_animal
          AND id_usuario = v_personal
          AND corregir_datos IS TRUE
          AND corregir_fotografia IS TRUE
          AND huella_fotografia = v_huella_fotografia
    ) THEN
        RAISE EXCEPTION
            'F06: contenido fotografico incorrecto';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;

    RAISE NOTICE 'F06-09 OK: contenido persistido';

    -- =====================================================
    -- F06-10. IMPEDIR GUARDADO SIN FOTOGRAFIA CONFIRMADA
    -- =====================================================

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.confirmar_correccion_animal_persistida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella
        );

        RAISE EXCEPTION
            'F06: se guardo sin confirmar la fotografia';

    EXCEPTION
        WHEN SQLSTATE '22023' OR SQLSTATE '42501' THEN
            NULL;
    END;

    RESET ROLE;

    IF EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_solicitud
    ) THEN
        RAISE EXCEPTION
            'F06: se registro una fotografia prematuramente';
    END IF;

    RAISE NOTICE 'F06-10 OK: guardado prematuro bloqueado';

    -- =====================================================
    -- F06-11. RECHAZAR IDENTIFICADOR INCORRECTO
    -- =====================================================

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            'patitas_espoch/fotografia_incorrecta',
            v_url_fotografia
        );

        RAISE EXCEPTION
            'F06: se acepto una referencia incorrecta';

    EXCEPTION
        WHEN SQLSTATE '22023' THEN
            NULL;
    END;

    RESET ROLE;

    RAISE NOTICE 'F06-11 OK: referencia incorrecta rechazada';

    -- =====================================================
    -- F06-12. CONFIRMAR FOTOGRAFIA
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_confirmacion_foto :=
        public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            v_public_id,
            v_url_fotografia
        );

    RESET ROLE;

    IF v_confirmacion_foto ->> 'estado'
        IS DISTINCT FROM 'fotografia_subida'
    THEN
        RAISE EXCEPTION
            'F06: confirmacion incorrecta: %',
            v_confirmacion_foto;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND estado = 'fotografia_subida'
          AND fotografia_public_id = v_public_id
          AND fotografia_url = v_url_fotografia
    ) THEN
        RAISE EXCEPTION
            'F06: referencia no persistida';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_solicitud
    ) THEN
        RAISE EXCEPTION
            'F06: fotografia registrada antes del guardado';
    END IF;

    RAISE NOTICE 'F06-12 OK: fotografia confirmada';

    -- =====================================================
    -- F06-13. IMPEDIR SUSTITUCION DE REFERENCIA
    -- =====================================================

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            v_public_id,
            replace(
                v_url_fotografia,
                '/v1234567890/',
                '/v9999999999/'
            )
        );

        RAISE EXCEPTION
            'F06: se permitio sustituir la fotografia';

    EXCEPTION
        WHEN SQLSTATE '42501' THEN
            NULL;
    END;

    RESET ROLE;

    RAISE NOTICE 'F06-13 OK: referencia protegida';

    -- =====================================================
    -- F06-20. COMPROBAR ATOMICIDAD ANTE FALLO FOTOGRAFICO.

    SELECT to_jsonb(a)
    INTO STRICT v_ficha_previa
    FROM public.animales a
    WHERE a.id_animal = v_animal;

    SELECT to_jsonb(s)
    INTO STRICT v_solicitud_previa
    FROM privado.solicitudes_correccion_animal s
    WHERE s.id_solicitud = v_solicitud;

    SELECT count(*)
    INTO v_historial_previo
    FROM public.historial_edicion_animales
    WHERE id_animal = v_animal;

    PERFORM set_config(
        'patitas.f06.fotografia',
        v_solicitud::text,
        true
    );

    CREATE TRIGGER trg_f06_fallo_controlado
    BEFORE INSERT ON public.fotografias
    FOR EACH ROW
    EXECUTE FUNCTION pg_temp.f06_fallo_fotografico();

    SET LOCAL ROLE service_role;

    BEGIN

        PERFORM public.confirmar_correccion_animal_persistida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella
        );

    EXCEPTION
        WHEN SQLSTATE 'P0001' THEN

            IF SQLERRM IS DISTINCT FROM
                'F06_FALLO_FOTOGRAFICO_CONTROLADO'
            THEN
                RAISE;
            END IF;

            v_fallo_controlado := true;

    END;

    RESET ROLE;

    DROP TRIGGER trg_f06_fallo_controlado
    ON public.fotografias;

    IF v_fallo_controlado IS NOT TRUE THEN
        RAISE EXCEPTION
            'F06: no se produjo el fallo fotografico esperado';
    END IF;

    IF (
        SELECT to_jsonb(a)
        FROM public.animales a
        WHERE a.id_animal = v_animal
    ) IS DISTINCT FROM v_ficha_previa THEN
        RAISE EXCEPTION
            'F06: la ficha conservo cambios parciales';
    END IF;

    IF (
        SELECT to_jsonb(s)
        FROM privado.solicitudes_correccion_animal s
        WHERE s.id_solicitud = v_solicitud
    ) IS DISTINCT FROM v_solicitud_previa THEN
        RAISE EXCEPTION
            'F06: la solicitud conservo cambios parciales';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_solicitud
    ) THEN
        RAISE EXCEPTION
            'F06: quedo una fotografia parcial';
    END IF;

    IF (
        SELECT count(*)
        FROM public.historial_edicion_animales
        WHERE id_animal = v_animal
    ) IS DISTINCT FROM v_historial_previo THEN
        RAISE EXCEPTION
            'F06: quedo historial parcial';
    END IF;

    RAISE NOTICE 'F06-20 OK: atomicidad comprobada';

    -- F06-14. GUARDADO TRANSACCIONAL
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_resultado :=
        public.confirmar_correccion_animal_persistida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella
        );

    RESET ROLE;

    IF v_resultado ->> 'estado'
        IS DISTINCT FROM 'completada'
    THEN
        RAISE EXCEPTION
            'F06: guardado incorrecto: %',
            v_resultado;
    END IF;

    RAISE NOTICE 'F06-14 OK: correccion completada';

    -- =====================================================
    -- F06-15. COMPROBAR FOTOGRAFIA REGISTRADA
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_solicitud
          AND id_animal = v_animal
          AND id_avistamiento IS NULL
          AND subida_por = v_personal
          AND public_id_cloudinary = v_public_id
          AND url_fotografia = v_url_fotografia
    ) THEN
        RAISE EXCEPTION
            'F06: fotografia nueva incorrecta';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.fotografias
        WHERE id_fotografia = v_foto_original
          AND id_animal = v_animal
    ) THEN
        RAISE EXCEPTION
            'F06: se perdio la fotografia anterior';
    END IF;

    RAISE NOTICE 'F06-15 OK: ambas fotografias conservadas';

    -- =====================================================
    -- F06-16. COMPROBAR VERSION Y DATOS
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND version_ficha = v_version + 2
          AND ciclo_revision = v_ciclo
          AND revision_asignada_a = v_personal
          AND revision_administrativa = 'en_revision'
    ) THEN
        RAISE EXCEPTION
            'F06: version o estado incorrectos';
    END IF;

    SELECT jsonb_build_object(
        'nombre', nombre,
        'especie', especie,
        'raza', raza,
        'sexo', sexo,
        'caracteristicas_fisicas', caracteristicas_fisicas,
        'observaciones', observaciones
    )
    INTO STRICT v_datos_finales
    FROM public.animales
    WHERE id_animal = v_animal;

    IF v_datos_finales IS DISTINCT FROM jsonb_build_object(
        'nombre', 'Animal F06 corregido',
        'especie', v_datos_originales -> 'especie',
        'raza', v_datos_originales -> 'raza',
        'sexo', v_datos_originales -> 'sexo',
        'caracteristicas_fisicas',
            'Caracteristicas combinadas corregidas',
        'observaciones',
            'Observaciones combinadas corregidas'
    ) THEN
        RAISE EXCEPTION
            'F06: los datos combinados son incorrectos: %',
            v_datos_finales;
    END IF;

    RAISE NOTICE 'F06-16 OK: version y datos correctos';

    -- =====================================================
    -- F06-17. COMPROBAR HISTORIAL FOTOGRAFICO
    -- =====================================================

    SELECT count(*)
    INTO v_total
    FROM public.historial_edicion_animales
    WHERE id_animal = v_animal
      AND realizado_por = v_personal
      AND ciclo_revision = v_ciclo
      AND tipo_edicion = 'fotografia'
      AND version_anterior = v_version + 1
      AND version_nueva = v_version + 2
      AND datos_anteriores ->> 'id_fotografia'
          = v_foto_original::text
      AND datos_nuevos ->> 'id_fotografia'
          = v_solicitud::text;

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'F06: historial fotografico incorrecto';
    END IF;

    RAISE NOTICE 'F06-17 OK: trazabilidad fotografica';

    -- =====================================================
    -- F06-18. COMPROBAR SOLICITUD FINALIZADA
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM privado.solicitudes_correccion_animal
        WHERE id_solicitud = v_solicitud
          AND estado = 'completada'
          AND token_procesamiento IS NULL
          AND procesamiento_hasta IS NULL
          AND contenido_solicitud = v_contenido
          AND resultado = v_resultado
          AND huella_fotografia = v_huella_fotografia
    ) THEN
        RAISE EXCEPTION
            'F06: solicitud final incorrecta';
    END IF;

    RAISE NOTICE 'F06-18 OK: resultado persistido';

    -- =====================================================
    -- F06-19. COMPROBAR REINTENTOS IDEMPOTENTES
    -- =====================================================

    SET LOCAL ROLE service_role;

    v_reintento :=
        public.confirmar_correccion_animal_persistida(
            v_personal,
            v_solicitud,
            v_token,
            v_huella
        );

    IF v_reintento IS DISTINCT FROM v_resultado THEN
        RAISE EXCEPTION
            'F06: reintento de guardado incorrecto';
    END IF;

    v_reintento :=
        public.confirmar_fotografia_correccion_animal(
            v_personal,
            v_solicitud,
            v_token,
            v_huella,
            v_public_id,
            v_url_fotografia
        );

    RESET ROLE;

    IF v_reintento IS DISTINCT FROM v_resultado THEN
        RAISE EXCEPTION
            'F06: reintento fotografico incorrecto';
    END IF;

    SELECT count(*)
    INTO v_total
    FROM public.fotografias
    WHERE id_animal = v_animal
      AND id_avistamiento IS NULL;

    IF v_total <> 2 THEN
        RAISE EXCEPTION
            'F06: fotografias duplicadas o perdidas';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND version_ficha = v_version + 2
    ) THEN
        RAISE EXCEPTION
            'F06: el reintento modifico la version';
    END IF;

    SELECT count(*)
    INTO v_total
    FROM public.historial_edicion_animales
    WHERE id_animal = v_animal
      AND tipo_edicion = 'fotografia'
      AND datos_nuevos ->> 'id_fotografia'
          = v_solicitud::text;

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'F06: historial fotografico duplicado';
    END IF;

    RAISE NOTICE 'F06-19 OK: reintentos sin duplicacion';

    SET CONSTRAINTS ALL IMMEDIATE;

    -- F06-21. HISTORIAL DE DATOS Y RESULTADO COMBINADO.

    SELECT count(*)
    INTO v_total
    FROM public.historial_edicion_animales
    WHERE id_animal = v_animal
      AND realizado_por = v_personal
      AND ciclo_revision = v_ciclo
      AND tipo_edicion = 'datos'
      AND version_anterior = v_version
      AND version_nueva = v_version + 1
      AND datos_nuevos ->> 'nombre' = 'Animal F06 corregido';

    IF v_total <> 1 THEN
        RAISE EXCEPTION
            'F06: historial de datos incorrecto';
    END IF;

    IF (v_resultado ->> 'version_anterior')::bigint
            IS DISTINCT FROM v_version
        OR (v_resultado ->> 'version_resultante')::bigint
            IS DISTINCT FROM (v_version + 2)
        OR v_resultado ->> 'id_fotografia'
            IS DISTINCT FROM v_solicitud::text
        OR (v_resultado ->> 'requiere_verificacion')::boolean
            IS DISTINCT FROM true
    THEN
        RAISE EXCEPTION
            'F06: resultado combinado incorrecto';
    END IF;

    RAISE NOTICE 'F06-21 OK: historial y resultado combinado';


    -- =====================================================
    -- COR-114C-12. CONTINUIDAD DE CORRECCION COMBINADA
    -- =====================================================

    v_continuidad :=
        privado.evaluar_continuidad_verificacion_animal(
            v_animal
        );

    IF (v_continuidad ->> 'vigente')::boolean
        IS DISTINCT FROM TRUE

        OR (v_continuidad ->> 'id_verificacion')::uuid
            IS DISTINCT FROM v_verificacion

        OR (v_continuidad ->> 'version_verificacion')::bigint
            IS DISTINCT FROM v_version

        OR (v_continuidad ->> 'version_actual')::bigint
            IS DISTINCT FROM v_version + 2

        OR (v_continuidad ->> 'cantidad_correcciones')::integer
            IS DISTINCT FROM 1
    THEN
        RAISE EXCEPTION
            'COR-114C-12 FALLIDA: %',
            v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-12 OK';

    -- =====================================================
    -- COR-114C-13. CATEGORIAS CORREGIDAS
    -- =====================================================

    IF (v_continuidad ->> 'datos_corregidos')::boolean
        IS DISTINCT FROM TRUE

        OR (v_continuidad ->> 'fotografia_corregida')::boolean
            IS DISTINCT FROM TRUE

        OR (v_continuidad ->> 'datos_pendientes')::boolean
            IS DISTINCT FROM FALSE

        OR (v_continuidad ->> 'fotografia_pendiente')::boolean
            IS DISTINCT FROM FALSE
    THEN
        RAISE EXCEPTION
            'COR-114C-13 FALLIDA: %',
            v_continuidad;
    END IF;

    RAISE NOTICE 'COR-114C-13 OK';

    -- =====================================================
    -- COR-114C-14. CONSERVAR RESULTADO PRESENCIAL
    -- =====================================================

    IF v_continuidad ->> 'resultado_original'
        IS DISTINCT FROM 'con_observaciones'

        OR (v_continuidad ->> 'continuidad_por_correccion')::boolean
            IS DISTINCT FROM TRUE

        OR (
            v_continuidad
                ->> 'requiere_confirmacion_observaciones'
        )::boolean IS DISTINCT FROM TRUE
    THEN
        RAISE EXCEPTION
            'COR-114C-14 FALLIDA';
    END IF;

    RAISE NOTICE 'COR-114C-14 OK';

    -- =====================================================
    -- COR-114C-15. CONSULTA RPC AUTENTICADA
    -- =====================================================

    PERFORM set_config(
        'request.jwt.claim.sub',
        v_personal::text,
        TRUE
    );

    PERFORM set_config(
        'request.jwt.claim.role',
        'authenticated',
        TRUE
    );

    PERFORM set_config(
        'request.jwt.claims',
        jsonb_build_object(
            'sub', v_personal,
            'role', 'authenticated'
        )::text,
        TRUE
    );

    SET LOCAL ROLE authenticated;

    v_consulta :=
        public.obtener_verificacion_fisica_animal(
            v_animal
        );

    RESET ROLE;

    IF (v_consulta ->> 'existe')::boolean
        IS DISTINCT FROM TRUE

        OR v_consulta -> 'continuidad'
            IS DISTINCT FROM v_continuidad

        OR (v_consulta ->> 'vigente')::boolean
            IS DISTINCT FROM FALSE
    THEN
        RAISE EXCEPTION
            'COR-114C-15 FALLIDA: %',
            v_consulta;
    END IF;

    RAISE NOTICE 'COR-114C-15 OK';

    -- =====================================================
    -- COR-114D-28. CONFIRMACION OBLIGATORIA
    -- =====================================================

    IF privado.puede_recomendar_favorablemente_animal(
        v_animal,
        v_verificacion,
        FALSE
    ) IS DISTINCT FROM FALSE

        OR privado.puede_recomendar_favorablemente_animal(
            v_animal,
            v_verificacion,
            TRUE
        ) IS DISTINCT FROM TRUE
    THEN
        RAISE EXCEPTION
            'COR-114D-28 FALLIDA';
    END IF;

    RAISE NOTICE 'COR-114D-28 OK';

    -- =====================================================
    -- COR-114D-29. RECOMENDACION RPC AUTENTICADA
    -- =====================================================

    SET LOCAL ROLE authenticated;

    v_id_recomendacion :=
        public.emitir_recomendacion_revision_animal(
            v_animal,
            v_version + 2,
            'favorable',
            'Correccion combinada completada y confirmada.',
            NULL,
            TRUE
        );

    RESET ROLE;

    IF v_id_recomendacion IS NULL THEN
        RAISE EXCEPTION
            'COR-114D-29 FALLIDA';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.recomendaciones_revision_animales
        WHERE id_recomendacion = v_id_recomendacion
          AND id_animal = v_animal
          AND id_verificacion = v_verificacion
          AND realizado_por = v_personal
          AND version_ficha = v_version + 2
          AND observaciones_resueltas_confirmadas IS TRUE
          AND recomendacion = 'favorable'
    ) THEN
        RAISE EXCEPTION
            'COR-114D-29 FALLIDA: recomendacion incorrecta';
    END IF;

    RAISE NOTICE 'COR-114D-29 OK';

    -- =====================================================
    -- COR-114D-30. ESTADO Y EVIDENCIA ORIGINAL
    -- =====================================================

    IF NOT EXISTS (
        SELECT 1
        FROM public.animales
        WHERE id_animal = v_animal
          AND revision_administrativa = 'pendiente_decision'
          AND version_ficha = v_version + 2
          AND revision_asignada_a = v_personal
    ) THEN
        RAISE EXCEPTION
            'COR-114D-30 FALLIDA: estado incorrecto';
    END IF;

    IF (
        SELECT count(*)
        FROM public.verificaciones_fisicas_animales
        WHERE id_animal = v_animal
    ) <> 1 THEN
        RAISE EXCEPTION
            'COR-114D-30 FALLIDA: verificacion duplicada';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM public.verificaciones_fisicas_animales
        WHERE id_verificacion = v_verificacion
          AND resultado = 'con_observaciones'
          AND version_ficha = v_version
          AND coincide_caracteristicas IS FALSE
          AND coincide_fotografia IS FALSE
    ) THEN
        RAISE EXCEPTION
            'COR-114D-30 FALLIDA: evidencia alterada';
    END IF;

    SET CONSTRAINTS ALL IMMEDIATE;

    RAISE NOTICE 'COR-114D-30 OK';

    RAISE NOTICE 'F07: TODAS LAS PRUEBAS SUPERADAS';


END;
$$;

ROLLBACK;
