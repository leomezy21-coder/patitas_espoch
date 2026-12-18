BEGIN;

CREATE OR REPLACE FUNCTION privado.editar_datos_ficha_animal_interno(p_usuario uuid, p_id_animal uuid, p_version_esperada bigint, p_nombre text, p_especie text, p_raza text, p_sexo text, p_caracteristicas_fisicas text, p_observaciones text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

DECLARE

    v_usuario uuid := p_usuario;

    v_anterior public.animales%ROWTYPE;

    v_nuevo public.animales%ROWTYPE;

    v_datos_anteriores jsonb;

    v_datos_nuevos jsonb;

BEGIN

    v_anterior := privado.exigir_edicion_ficha_animal(
        v_usuario,
        p_id_animal,
        p_version_esperada
    );

    IF p_nombre IS NULL
        OR length(btrim(p_nombre))
            NOT BETWEEN 1 AND 100

        OR p_especie IS NULL
        OR p_especie NOT IN ('Perro', 'Gato')

        OR p_sexo IS NULL
        OR p_sexo NOT IN (
            'Macho',
            'Hembra',
            'No identificado'
        )

        OR length(coalesce(p_raza, '')) > 100

        OR length(
            coalesce(p_caracteristicas_fisicas, '')
        ) > 2000

        OR length(
            coalesce(p_observaciones, '')
        ) > 2000

        OR p_motivo IS NULL
        OR length(btrim(p_motivo))
            NOT BETWEEN 1 AND 2000
    THEN

        RAISE EXCEPTION
            'Revisa los datos y el motivo de modificacion.'
            USING ERRCODE = '22023';

    END IF;

    -- Los cambios criticos de una ficha aprobada
    -- requeriran un procedimiento especial posterior.

    IF v_anterior.revision_administrativa = 'aprobada'
        AND (
            p_especie IS DISTINCT FROM v_anterior.especie

            OR p_sexo IS DISTINCT FROM v_anterior.sexo

            OR nullif(btrim(p_raza), '')
                IS DISTINCT FROM v_anterior.raza

            OR nullif(
                btrim(p_caracteristicas_fisicas), ''
            ) IS DISTINCT FROM
                v_anterior.caracteristicas_fisicas
        )
    THEN

        RAISE EXCEPTION
            'Los cambios criticos requieren una nueva revision.'
            USING ERRCODE = '22023';

    END IF;

    v_datos_anteriores := jsonb_build_object(

        'nombre', v_anterior.nombre,

        'especie', v_anterior.especie,

        'raza', v_anterior.raza,

        'sexo', v_anterior.sexo,

        'caracteristicas_fisicas',
            v_anterior.caracteristicas_fisicas,

        'observaciones', v_anterior.observaciones

    );

    v_datos_nuevos := jsonb_build_object(

        'nombre', btrim(p_nombre),

        'especie', p_especie,

        'raza', nullif(btrim(p_raza), ''),

        'sexo', p_sexo,

        'caracteristicas_fisicas',
            nullif(
                btrim(p_caracteristicas_fisicas), ''
            ),

        'observaciones',
            nullif(btrim(p_observaciones), '')

    );

    -- No generar versiones innecesarias.

    IF v_datos_anteriores = v_datos_nuevos THEN

        RETURN privado.ficha_animal_json(
            p_id_animal
        );

    END IF;

    UPDATE public.animales

    SET

        nombre = btrim(p_nombre),

        especie = p_especie,

        raza = nullif(btrim(p_raza), ''),

        sexo = p_sexo,

        caracteristicas_fisicas = nullif(
            btrim(p_caracteristicas_fisicas), ''
        ),

        observaciones = nullif(
            btrim(p_observaciones), ''
        ),

        version_ficha = version_ficha + 1,

        revision_actualizada_en = clock_timestamp()

    WHERE id_animal = p_id_animal

    RETURNING *
    INTO v_nuevo;

    INSERT INTO public.historial_edicion_animales (

        id_animal,

        realizado_por,

        ciclo_revision,

        version_anterior,

        version_nueva,

        tipo_edicion,

        motivo,

        datos_anteriores,

        datos_nuevos

    )
    VALUES (

        p_id_animal,

        v_usuario,

        v_nuevo.ciclo_revision,

        v_anterior.version_ficha,

        v_nuevo.version_ficha,

        'datos',

        btrim(p_motivo),

        v_datos_anteriores,

        v_datos_nuevos

    );

    RETURN privado.ficha_animal_json(
        p_id_animal
    );

END;
$function$

;

REVOKE ALL ON FUNCTION
    privado.editar_datos_ficha_animal_interno(
        uuid,
        uuid,
        bigint,
        text,
        text,
        text,
        text,
        text,
        text,
        text
    )
FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
