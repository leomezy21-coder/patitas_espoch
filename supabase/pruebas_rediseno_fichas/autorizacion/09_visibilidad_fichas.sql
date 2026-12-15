-- =====================================================
-- PATITAS ESPOCH
-- AUT-09: Ejecutor principal
-- =====================================================

\set ON_ERROR_STOP on

BEGIN;

SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '120s';

-- Preparacion.

\ir 09a_preparar_visibilidad.sql

-- Pruebas de visibilidad.

\ir 09b_visibilidad_listado.sql
\ir 09c_visibilidad_detalle.sql
\ir 09d_visibilidad_rls.sql
\ir 09e_visibilidad_relaciones.sql

-- Privacidad.

\ir 09f_privacidad_identidades.sql

-- Bloque pendiente.

-- \ir 09g_integridad_visibilidad.sql

ROLLBACK;