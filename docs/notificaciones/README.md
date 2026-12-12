# Patitas ESPOCH — cierre técnico del centro de notificaciones (NOT)

Fecha: 12 de diciembre de 2026. Rama: `feature/p07-mejoras-usabilidad`. Punto de partida de Flutter: `5f1c14b`.

## Scripts SQL conservados para trazabilidad

| Archivo | Finalidad |
|---|---|
| `patitas_NOT07_NOT08_auditoria.sql` | Auditoría de estructura, políticas, permisos y funciones (lectura). |
| `patitas_NOT09_NOT11_migracion.sql` | Migración transaccional original: campo de retiro lógico, restricción, trigger y dos RPC. |
| `patitas_NOT09_verificacion.sql` | Verificación posterior de estructura, permisos y conteos (lectura). |
| `patitas_NOT09_NOT11_pruebas_seguridad.sql` | Pruebas con dos perfiles dedicados, en entorno de pruebas; revierte escrituras. |

Los cuatro archivos son copias de los scripts entregados durante el desarrollo, sin incorporar UUID de usuarios reales, credenciales ni resultados de auditoría con datos de usuarios. La migración ya se aplicó en Supabase según la verificación compartida; **no volver a ejecutarla en esa instancia**. No es idempotente. Para reproducirla en otra instancia, esta debe disponer del esquema, funciones, permisos y triggers previos auditados. Realizar respaldo y validar en un entorno de pruebas. Los UUID del archivo de pruebas deben configurarse allí; no ejecutar sobre cuentas reales. Guardar estos archivos en el repositorio no ejecuta SQL.

## Contrato técnico

- `eliminada_en timestamptz NULL`: fecha de retiro del centro personal. Restricción: `eliminada_en IS NULL OR leida IS TRUE`.
- `patitas_eliminar_notificacion_leida(p_id_notificacion uuid) → boolean`: retira únicamente un aviso propio, leído, vigente y no retirado.
- `patitas_eliminar_notificaciones_leidas() → integer`: retira los avisos propios leídos y vigentes aún visibles; devuelve cantidad afectada.
- Las RPC verifican identidad y cuenta activa; solo `authenticated` tiene ejecución entre los roles cliente auditados. No se conceden permisos directos UPDATE ni DELETE.
- RLS original y referencias permanecen; el retiro es lógico, no cancela FCM ni modifica los registros asociados. Flutter filtra las filas retiradas. Las versiones antiguas pueden seguir mostrándolas.
- NOT-13 consulta páginas de hasta 200 avisos visibles, con cursor por UUID; ordena la lista recuperada por fecha descendente, con desempate por UUID. Realtime sirve para invalidar y volver a consultar; se agrupan eventos. La lista visible completa se carga en memoria.

## Evidencia y límites

- Auditoría posterior: campo, restricción, RPC, permisos y publicación Realtime confirmados por la salida compartida.
- Pruebas SQL: el usuario compartió `Success. No rows returned` para el bloque de pruebas; la reversión es parte del bloque. No constituye una revisión independiente de todos los caminos de seguridad.
- Flutter: `flutter analyze` sin observaciones; 30 pruebas específicas y 246 generales exitosas, según terminal compartida (NOT-13).
- Prueba de paginación simulada: 1.505 registros, 1.001 retirados y 504 visibles; comprobación de cursor, orden, errores y agrupación de eventos.
- Edge: capturas muestran eliminación individual de 27 a 26 avisos y limpieza masiva de 26 a 0, con estado vacío.
- Android: APK de 91.919.274 bytes (12/12/2026 18:50:42); usuario confirmó funcionamiento general. No se dispone aquí de evidencia separada de recepción push real ni sincronización simultánea en dos dispositivos.
- Pendientes: política de retención y limpieza automática, compatibilidad de APK antiguos, rendimiento con miles de avisos visibles y prueba específica de sincronización multidispositivo/push real.

## Documentación

`requerimientos_NOT.md` es una adenda propuesta al documento de requerimientos actualizado; no sustituye el PDF académico ni renumera el catálogo general.
