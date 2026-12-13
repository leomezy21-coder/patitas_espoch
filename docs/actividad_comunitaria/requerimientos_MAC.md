# Requerimientos del bloque MAC

Identificadores internos del bloque, no reemplazan la numeración RF/RNF oficial. Alcance implementado según el plan aprobado; la aceptación manual completa queda pendiente al cierre técnico de MAC-14.

| ID | Requerimiento | Criterio de aceptación |
|---|---|---|
| MAC-10 | Contadores interactivos | Abren sus historiales incluso en cero o ante error de estadísticas. Se elimina la sección Mi actividad redundante; se preserva el selector de roles. |
| MAC-11 | Historial de avistamientos propios | Buscar por nombre, filtrar dentro/fuera del campus, diferenciar ubicación no verificada, mostrar fecha, observaciones y detalle. |
| MAC-11.4 | Evidencia fotográfica | Recuperar URL real en lotes de hasta 100 IDs con la RPC personal, conservar RLS y mostrar aviso si falla la información complementaria. |
| MAC-12 | Historial de incidencias propias | Buscar por nombre o tipo; filtrar reportadas, en atención, resueltas y activas; consultar detalle sin añadir permisos de gestión. |
| MAC-13 | Animales registrados | Buscar por nombre, zona o rasgo; filtrar especie, abrir ficha, mostrar fotos y estados existentes. Aclarar diferencia entre fichas disponibles e indicador de activos cuando proceda. |
| MAC-14 | Detalle e historial | Organizar datos reales, mostrar fechas en español, información técnica desplegable, avistamiento asociado o de referencia e historial real sin etapas inventadas. |
| MAC-RNF-01 | Consistencia y accesibilidad | Identidad institucional, controles legibles, desplazamiento en pantallas pequeñas y texto ampliado. |
| MAC-RNF-02 | Manejo de errores | Distinguir carga, ausencia de registros, ausencia de coincidencias y fallo de consulta; ofrecer reintento cuando corresponda. |
| MAC-RNF-03 | Seguridad | Mantener permisos y RLS, limitar RPC personal al propietario y los animales disponibles; denegar ejecución a anon. |
| MAC-RNF-04 | Compatibilidad | No introducir dependencias ni alterar el catálogo comunitario o la gestión administrativa intencionalmente. Validar suite, Edge y Android. |

## Validación

Suite completa reportada: 262/262. Analizador: 0 observaciones. Pruebas SQL reportadas: cuatro comprobaciones superadas. No se considera que estos resultados por sí solos acrediten una auditoría completa de seguridad o todas las pruebas manuales.
