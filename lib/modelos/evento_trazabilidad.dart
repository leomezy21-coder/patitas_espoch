/// Categorías de eventos que pueden integrar un informe de trazabilidad.
enum TipoEventoTrazabilidad {
  registro,
  asignacion,
  verificacion,
  modificacion,
  vacunacion,
  comportamiento,
  recomendacion,
  decisionAdministrativa,
  cambioEstado,
  reapertura,
  archivado,
  avistamiento,
  incidencia,
  interoperabilidad,
  cambioRol,
  otro,
}

/// Representación común de un evento histórico existente.
class EventoTrazabilidad {
  final String id;
  final DateTime? fecha;
  final TipoEventoTrazabilidad tipo;
  final String titulo;
  final String descripcion;
  final String? responsable;
  final String? rolResponsable;
  final String? estadoAnterior;
  final String? estadoNuevo;
  final String origen;
  final Map<String, String> detalles;

  EventoTrazabilidad({
    required this.id,
    required this.fecha,
    required this.tipo,
    required this.titulo,
    required this.descripcion,
    required this.origen,
    this.responsable,
    this.rolResponsable,
    this.estadoAnterior,
    this.estadoNuevo,
    Map<String, String> detalles = const {},
  }) : detalles = Map<String, String>.unmodifiable(detalles);

  String get responsableVisible {
    final nombre = responsable?.trim();

    if (nombre == null || nombre.isEmpty) {
      return 'Responsable no registrado';
    }

    return nombre;
  }

  bool get tieneCambioEstado => estadoAnterior != null || estadoNuevo != null;

  /// Ordena cronológicamente los eventos sin inventar fechas ausentes.
  /// Los eventos sin fecha se colocan al final.
  static List<EventoTrazabilidad> ordenarCronologicamente(
    Iterable<EventoTrazabilidad> eventos,
  ) {
    final resultado = eventos.toList();

    resultado.sort((a, b) {
      final fechaA = a.fecha;
      final fechaB = b.fecha;

      if (fechaA == null && fechaB == null) {
        return a.id.compareTo(b.id);
      }

      if (fechaA == null) return 1;
      if (fechaB == null) return -1;

      final comparacion = fechaA.compareTo(fechaB);

      return comparacion != 0 ? comparacion : a.id.compareTo(b.id);
    });

    return List<EventoTrazabilidad>.unmodifiable(resultado);
  }
}
