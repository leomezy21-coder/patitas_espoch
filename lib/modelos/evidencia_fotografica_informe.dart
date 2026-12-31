enum TipoEvidenciaFotografica {
  fotografiaActualAnimal,
  avistamiento,
  fotografiaHistorica,
  fotografiaAnterior,
  fotografiaPosterior,
  verificacionPresencial,
  otra,
}

/// Referencia a una fotografía existente para un informe PDF.
///
/// No almacena ni modifica fotografías en Supabase o Cloudinary.
class EvidenciaFotograficaInforme {
  final String id;
  final TipoEvidenciaFotografica tipo;
  final String titulo;
  final String url;
  final String origen;
  final String? descripcion;
  final DateTime? fecha;
  final String? idEvento;

  const EvidenciaFotograficaInforme({
    required this.id,
    required this.tipo,
    required this.titulo,
    required this.url,
    required this.origen,
    this.descripcion,
    this.fecha,
    this.idEvento,
  });

  bool get esFotografiaActual =>
      tipo == TipoEvidenciaFotografica.fotografiaActualAnimal;

  bool get perteneceAEvento => idEvento != null && idEvento!.trim().isNotEmpty;
}
