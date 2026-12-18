/// Presentación de trazabilidad sin exponer identificadores de usuarios.
String nombreAutorRevision(Object? idUsuario, Map<String, String> nombres) {
  final id = idUsuario?.toString().trim() ?? '';
  if (id.isEmpty) return 'Responsable no registrado';
  final nombre = nombres[id]?.trim() ?? '';
  return nombre.isEmpty ? 'Nombre no disponible' : nombre;
}

/// Usa la zona horaria del dispositivo, igual que el historial de fichas.
String fechaHoraRevision(Object? valor) {
  final fecha = valor is DateTime
      ? valor
      : DateTime.tryParse(valor?.toString() ?? '');
  if (fecha == null) return 'Fecha no disponible';
  final local = fecha.toLocal();
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${dos(local.day)}/${dos(local.month)}/${local.year} · '
      '${dos(local.hour)}:${dos(local.minute)}';
}
