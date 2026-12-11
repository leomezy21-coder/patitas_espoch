# Patitas ESPOCH - Reconstruccion T18

Fecha de validacion: 8 de diciembre de 2026.

## Objetivo

Permitir la reconstruccion de la base de datos del proyecto
en un entorno local independiente, conservando sus estructuras,
funciones, restricciones y permisos.

## Requisitos

- Docker Desktop.
- Supabase CLI 3.5.0 (version utilizada).
- PostgreSQL 17.
- Base local Supabase vacia, previamente inicializada.

## Orden obligatorio de instalacion

1. 00_extensiones.sql
2. 01_esquema_base.sql
3. 02_corregir_permisos.sql
4. 03_permisos_columnas.sql
5. 04_datos_iniciales.sql
6. 05_autenticacion_y_cron.sql
7. 06_editar_nombre_usuario.sql

Ejecutar mediante psql como postgres, con ON_ERROR_STOP=1
y --single-transaction por cada archivo.

No ejecutar sobre una base existente ni sobre produccion.
No ejecutar nuevamente los scripts historicos 01 a 78
sobre esta base consolidada.

## Actualizaciones posteriores a T18

Para una reconstruccion nueva, despues de instalar los
archivos 00 a 06, aplicar en este orden:

1. ../sql/79_p02_correccion_permisos.sql
2. ../sql/80_p02_correccion_privacidad.sql
3. ../sql/81_p02_correccion_rpc_perfil.sql
4. ../sql/82_i05_resumen_incidencias_sheets.sql
5. ../sql/83_p05_consistencia_datos.sql
6. ../sql/85_p08_correccion_permisos.sql

Estos archivos contienen sus propias transacciones.
Ejecutarlos individualmente mediante psql como postgres,
con ON_ERROR_STOP=1 y sin --single-transaction adicional.

El script 80 debe ejecutarse una sola vez sobre la base
consolidada original, pues modifica funciones existentes
y crea nuevas RPC.

El script 84 y los demas scripts rollback corresponden
exclusivamente a pruebas locales, no a la instalacion.

Validacion actualizada: 10 de diciembre de 2026.

- Reconstruccion independiente con Supabase CLI 3.5.0.
- Instalacion correcta de los 13 archivos SQL.
- 29 tablas coincidentes entre los esquemas public y privado.
- 27 tablas publicas con RLS habilitado.
- Sin diferencias en nombres de tablas ni estado de RLS.
- Sin usuarios, animales ni incidencias iniciales.
- 3 procesos programados.
- Permisos P08 verificados.
- Pruebas P05 aprobadas en sus 6 modulos.
- Regresion en la base original: 27/27 scripts SQL,
  198/198 pruebas Flutter y 101/101 pruebas Node.js.

La reconstruccion actualizada fue validada localmente.

## Resultados comprobados

- 29 tablas con RLS habilitado.
- 138 funciones SQL en la validacion inicial.
- Una funcion adicional de edicion del nombre, validada posteriormente en el entorno local.
- 3 roles iniciales.
- 19 zonas y 19 geocercas.
- Creacion automatica de perfiles institucionales.
- Actualizacion de avatares.
- 3 procesos automaticos de recuperacion.
- Equivalencia de permisos con la base local original.
- Dos reconstrucciones independientes verificadas.

## Seguridad y alcance

No se incluyen usuarios, animales, incidencias ni credenciales.

Las claves externas, el administrador inicial y la configuracion
de servicios externos deben prepararse por separado.

No se habilitan programadores de envios externos.

Este paquete corresponde a una base SQL consolidada y versionada.
No constituye un historial nativo de migraciones de Supabase CLI.

Las pruebas fueron realizadas localmente.
No representan una validacion de produccion ni de entregas externas.