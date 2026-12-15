-- =====================================================
-- PATITAS ESPOCH
-- AUT-09F4G: PRIVACIDAD DE AVISTAMIENTOS
-- Ejecutor independiente.
-- =====================================================

\set ON_ERROR_STOP on

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- Verificar entorno de pruebas.

DO $entorno$
BEGIN

    IF current_database() <> 'patitas_concurrencia' THEN

        RAISE EXCEPTION
            'Base de datos incorrecta: %',
            current_database();

    END IF;

END;
$entorno$;

-- Activar preparacion historica.

\set aut09_preparar_avistamientos true

-- Crear usuarios, animales y avistamientos.
-- Posteriormente archivar y eliminar las fichas.

\ir 09a_preparar_visibilidad.sql

-- Desactivar preparacion adicional.

\unset aut09_preparar_avistamientos

-- Pruebas pendientes de implementacion.

-- \ir 09f4g2_visibilidad_rls.sql
-- \ir 09f4g3_privacidad_responsable.sql
-- \ir 09f4g4_privacidad_public_id.sql
-- \ir 09f4g5_privacidad_url.sql
-- \ir 09f4g6_privacidad_listado.sql
-- \ir 09f4g7_privacidad_detalle.sql
-- \ir 09f4g8_proteccion_eliminados.sql
-- \ir 09f4g9_integridad_avistamientos.sql
-- AUT-09F4G7: Privacidad del detalle RPC.

\ir 09f4g7_privacidad_detalle.sql

-- AUT-09F4G8: Proteccion de eliminados.

\ir 09f4g8_proteccion_eliminados.sql

ROLLBACK;