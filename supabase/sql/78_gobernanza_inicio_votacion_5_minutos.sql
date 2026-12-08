BEGIN;

DO $ajuste$
DECLARE
    v_definicion text;
    v_anterior text :=
        'v_ahora:=clock_timestamp()+interval ''15 minutes'';';
    v_nuevo text :=
        'v_ahora:=clock_timestamp()+CASE WHEN s.mecanismo=''votacion'' THEN interval ''5 minutes'' ELSE interval ''15 minutes'' END;';
BEGIN
    SELECT pg_get_functiondef(
        'privado.gobernanza_iniciar_plazo(uuid,interval)'::regprocedure
    ) INTO v_definicion;

    IF strpos(v_definicion, v_nuevo) > 0 THEN
        RAISE NOTICE 'El ajuste ya esta instalado.';
    ELSIF strpos(v_definicion, v_anterior) > 0 THEN
        EXECUTE replace(
            v_definicion,
            v_anterior,
            v_nuevo
        );

        RAISE NOTICE 'Inicio de votacion actualizado a 5 minutos.';
    ELSE
        RAISE EXCEPTION 'Definicion inesperada. Revisar antes de modificar.';
    END IF;
END;
$ajuste$;

COMMIT;
