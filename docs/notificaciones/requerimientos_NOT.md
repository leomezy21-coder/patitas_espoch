# Adenda de requerimientos — Centro de notificaciones (NOT)

**Base:** `Patitas_ESPOCH_Requerimientos_Actualizado.pdf`, sección 3.2, apartado H (RF-G76 a RF-G79), RF-G85 y sección 3.5. El documento base termina el desglose de usuario general en RF-G85. Las siguientes extensiones se proponen para ese desglose; el catálogo general RF-01 a RF-20 no se modifica. El personal autorizado y los administradores conservan las capacidades del rol base.

## Requerimientos funcionales propuestos

| Código propuesto | Requerimiento | Criterio de aceptación |
|---|---|---|
| RF-G86 | Consultar el centro personal con título, mensaje, fecha disponible y estado de lectura. | Solo aparecen avisos propios, vigentes y no retirados en el cliente actualizado. |
| RF-G87 | Consultar la cantidad de notificaciones sin leer y filtrar por Todas, No leídas y Leídas. | Los filtros muestran los estados correspondientes; el contador se actualiza tras cambios. |
| RF-G88 | Marcar una notificación propia como leída. | El estado cambia y el contador disminuye cuando corresponde. |
| RF-G89 | Marcar todas las notificaciones propias vigentes como leídas. | No se alteran avisos de otras cuentas. |
| RF-G90 | Retirar individualmente una notificación propia leída, previa confirmación. | Confirmar la retira del centro; cancelar no modifica registros. |
| RF-G91 | Retirar masivamente las notificaciones propias leídas, previa confirmación. | Las no leídas permanecen disponibles; se informa la cantidad retirada. |
| RF-G92 | Conservar el retiro lógico entre sesiones en clientes actualizados. | Tras volver a consultar el servidor, el aviso retirado no reaparece. |
| RF-G93 | Informar estados vacíos y errores de consulta u operación. | El centro distingue ausencia de avisos de fallos, y permite actualizar ante errores. |

Subtotal propuesto del rol base si se aprueba la adenda: 93 requisitos específicos. Se conservan RF-G76 a RF-G85 y los códigos de los otros roles. No se afirma que todas las funciones del catálogo original estén implementadas.

## Reglas de negocio del módulo

| Código local | Regla |
|---|---|
| RN-NOT-01 | Solo una cuenta activa autenticada puede retirar sus propios avisos, independientemente del rol. |
| RN-NOT-02 | Solo se retiran avisos leídos, vigentes y no retirados previamente. |
| RN-NOT-03 | El retiro individual y masivo requiere confirmación en la interfaz. |
| RN-NOT-04 | El retiro registra una fecha y no borra físicamente la fila ni modifica la incidencia, avistamiento o decisión asociada. |
| RN-NOT-05 | El retiro de un aviso no equivale a resolver la situación asociada ni afecta a los avisos de otras cuentas. |
| RN-NOT-06 | La escritura se realiza mediante RPC autorizadas; no se concede UPDATE o DELETE directo a usuarios autenticados. |
| RN-NOT-07 | El retiro del centro no cancela el despacho push existente. |

## Relación con requisitos no funcionales existentes

| Código | Aplicación y evidencia |
|---|---|
| RNF-01 Seguridad | Restricción de propiedad y lectura en backend, RLS y pruebas SQL. |
| RNF-02 Usabilidad | Filtros, contadores, tarjetas, confirmaciones, estado vacío; prueba de 320 × 568 con texto ampliado al 200 %. No se ha medido el indicador de 80 % de usuarios. |
| RNF-03 Integridad | Se preservan filas y referencias; restricción de retiro solo para avisos leídos. Esto no sustituye las pruebas de campos obligatorios del requisito original. |
| RNF-04 Interoperabilidad | Operaciones reales con Supabase observadas en Edge; regresión automatizada de Firebase superada. Prueba de entrega push real específica pendiente de evidencia. |
| RNF-05 Resiliencia (propuesta en el documento base) | Pruebas de fallo de consulta/operación y recuperación; no se presenta una lista parcial como completa. |

## Trazabilidad de aceptación

- `test/widget_test.dart`: estados, contador, marcado, filtros, confirmación y cancelación, eliminación y accesibilidad.
- `test/notificaciones_paginacion_test.dart`: paginación, orden, errores y agrupación de eventos.
- `test/notificaciones_fcm_test.dart`: regresión automatizada de push y navegación.
- `patitas_NOT09_NOT11_pruebas_seguridad.sql`: aislamiento entre usuarios, protección de no leídas, permisos y reversión.
- Evidencia manual: eliminación individual y masiva en Edge; funcionamiento general de Android confirmado por el usuario. Sincronización simultánea y push real requieren evidencia específica.

Fuera del alcance actual: limpieza automática por antigüedad, borrado físico, archivo recuperable por interfaz y cambios en Firebase. La numeración propuesta requiere aprobación documental del equipo antes de incorporarse al PDF formal.
