import 'evento_trazabilidad.dart';
import 'evidencia_fotografica_informe.dart';

/// Documento de trazabilidad independiente del módulo de origen.
class InformeTrazabilidad {
  final String titulo;
  final String modulo;
  final String identificador;
  final DateTime fechaGeneracion;
  final Map<String, String> datosGenerales;
  final List<EventoTrazabilidad> eventos;
  final List<String> observaciones;
  final List<EvidenciaFotograficaInforme> evidencias;

  InformeTrazabilidad({
    required this.titulo,
    required this.modulo,
    required this.identificador,
    required this.fechaGeneracion,
    required Iterable<EventoTrazabilidad> eventos,
    Map<String, String> datosGenerales = const {},
    List<String> observaciones = const [],
    List<EvidenciaFotograficaInforme> evidencias = const [],
  }) : datosGenerales = Map.unmodifiable(datosGenerales),
       eventos = EventoTrazabilidad.ordenarCronologicamente(eventos),
       observaciones = List.unmodifiable(observaciones),
       evidencias = List.unmodifiable(evidencias);

  int get totalEventos => eventos.length;

  int get eventosSinFecha =>
      eventos.where((evento) => evento.fecha == null).length;

  int get totalEvidencias => evidencias.length;

  bool get tieneEventos => eventos.isNotEmpty;

  bool get tieneEvidencias => evidencias.isNotEmpty;

  Iterable<EvidenciaFotograficaInforme> get fotografiasActuales =>
      evidencias.where((evidencia) => evidencia.esFotografiaActual);

  Iterable<EvidenciaFotograficaInforme> get evidenciasGenerales =>
      evidencias.where(
        (evidencia) =>
            !evidencia.esFotografiaActual && !evidencia.perteneceAEvento,
      );

  List<EvidenciaFotograficaInforme> evidenciasDeEvento(String idEvento) {
    return List.unmodifiable(
      evidencias.where((evidencia) => evidencia.idEvento == idEvento),
    );
  }
}
