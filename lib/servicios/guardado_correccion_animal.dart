import '../modelos/revision_animal_modelo.dart';
import 'servicio_animales.dart';
import 'servicio_correccion_animal.dart';
import 'servicio_fotografias_animales.dart';

/// Conserva una única solicitud durante todos sus reintentos.
class GuardadoCorreccionAnimal {
  final SolicitudEdicionFichaAnimal? datos;
  final SolicitudSustitucionFotografia? fotografia;

  late final SolicitudCorreccionAnimal solicitud;

  ResultadoCorreccionAnimal? _resultado;
  DateTime? _reintentarDespues;
  bool _enCurso = false;

  GuardadoCorreccionAnimal({this.datos, this.fotografia}) {
    final d = datos;
    final f = fotografia;

    if (d == null && f == null) {
      throw const ErrorAnimales('No hay correcciones para guardar.');
    }

    if (d != null &&
        f != null &&
        (d.idAnimal != f.idAnimal ||
            d.versionEsperada != f.versionEsperada ||
            d.motivo.trim() != f.motivo.trim())) {
      throw const ErrorAnimales(
        'Las correcciones no corresponden a la misma ficha.',
      );
    }

    solicitud = SolicitudCorreccionAnimal(
      idSolicitud: f?.idFotografia ?? ServicioAnimales.nuevoIdentificador(),
      idAnimal: f?.idAnimal ?? d!.idAnimal,
      versionEsperada: f?.versionEsperada ?? d!.versionEsperada,
      motivo: f?.motivo ?? d!.motivo,
      datos: d,
      fotografia: f?.fotografia,
    );
  }

  bool get completa => _resultado != null;

  bool get fotoConfirmada => completa && solicitud.corregirFotografia;

  ResultadoCorreccionAnimal? get resultado => _resultado;

  Future<void> guardar() async {
    if (completa) return;

    if (_enCurso) {
      throw const ErrorAnimales('Ya se están guardando las correcciones.');
    }

    final espera = _reintentarDespues;

    if (espera != null && DateTime.now().isBefore(espera)) {
      throw ErrorCorreccionAnimal(
        'La solicitud continúa en procesamiento. '
        'Espera antes de reintentar.',
        codigo: 'SOLICITUD_OCUPADA',
        reintentarDespues: espera,
      );
    }

    _enCurso = true;

    try {
      _resultado = await ServicioCorreccionAnimal.corregir(solicitud);

      _reintentarDespues = null;
    } on ErrorCorreccionAnimal catch (error) {
      _reintentarDespues = error.reintentarDespues;
      rethrow;
    } finally {
      _enCurso = false;
    }
  }
}
