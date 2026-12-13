# Mi actividad comunitaria (MAC) — Patitas ESPOCH

Fecha de registro: 12 de diciembre de 2026. Rama: `feature/p07-mejoras-usabilidad`. Base: `88706b5`.

## Alcance

Contadores interactivos en perfil, historiales personales de avistamientos, incidencias y animales registrados, y detalle de incidencia. Sin pantalla independiente de registros vacíos. Se conservan las reglas de negocio, la navegación multirrol y las políticas RLS.

## Supabase: orden de despliegue y trazabilidad

La RPC `public.patitas_fotos_mis_avistamientos(uuid[])` recupera únicamente las URL de evidencias de reportes propios autorizados, en lotes de hasta 100 IDs. Usa `auth.uid()`, `privado.exigir_rol_animal` y `privado.avistamiento_json`; excluye animales eliminados y conserva la condición de disponibilidad del animal. La RPC no escribe registros. Se invoca mediante POST porque la validación de roles usa `SELECT FOR SHARE`.

**En la instancia actual ya se ejecutaron los cambios. No repetir la migración allí.** Estos scripts se guardan para trazabilidad y reproducción en un entorno nuevo que ya disponga de las tablas y funciones previas. Ejecutar preferentemente en pruebas:

1. `patitas_MAC114_fotos_migracion.sql`: migración original, conservada sin cambios para trazabilidad. Crea la RPC con `STABLE`; no utilizarla como estado final ni habilitar el cliente hasta completar el paso 2.
2. `patitas_MAC114_fotos_correccion_volatilidad.sql`: cambia a `VOLATILE` y solicita recargar la caché de PostgREST. Corrige HTTP 405 / SQLSTATE 25006 (`cannot execute SELECT FOR SHARE in a read-only transaction`).
3. `patitas_MAC114_fotos_verificacion.sql`: consulta de solo lectura actualizada al estado final. Esperar `VOLATILE`, `security_definer=true`, `search_path` vacío, `authenticated_ejecuta=true`, `anon_ejecuta=false`, `rls_fotografias=true`. En la instancia auditada existían dos políticas de fotografías.
4. `patitas_MAC116_pruebas_seguridad.sql`: reproduce las cuatro comprobaciones de aislamiento, respuesta vacía y límite de IDs. Requiere dos perfiles activos y una evidencia accesible del propietario. Simula sesiones SQL, no peticiones HTTP; usa `ROLLBACK`. No modifica registros ni expone identificadores ni URLs.

La migración original usa CREATE FUNCTION, no es idempotente. La corrección de volatilidad no modifica ACL, cuerpo de la función ni políticas RLS. La visibilidad de fotos por las RPC comunitarias existentes no cambia.

## Evidencia disponible al cierre de MAC-14

- Flutter analyze: 0 observaciones; suite completa: 262 pruebas exitosas (248 de base + 14).
- Supabase: verificación estructural y cuatro comprobaciones SQL reportadas exitosas; fotografías visibles en Edge después de la corrección.
- Android: funcionamiento confirmado en APK anterior a MAC-14; pendiente regenerar e instalar el APK que incluya MAC-14.
- Pendiente: comprobación visual del nuevo detalle, validación final en Android, revisión de Git y commit. La política de uso de teselas OpenStreetMap queda como revisión transversal pendiente.

No almacenar APK, tokens, claves ni configuración privada en esta carpeta.
