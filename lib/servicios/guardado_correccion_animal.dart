import '../modelos/revision_animal_modelo.dart';
import 'servicio_animales.dart';
import 'servicio_fotografias_animales.dart';
import 'servicio_revision_animales.dart';

/// Coordina las dos operaciones existentes. No es una transacción distribuida.
/// Conserva el mismo identificador de foto y no repite pasos confirmados.
class GuardadoCorreccionAnimal {
  final SolicitudEdicionFichaAnimal? datos;
  final SolicitudSustitucionFotografia? fotografia;
  bool _fotoConfirmada = false;
  bool _datosConfirmados = false;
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
            d.versionEsperada != f.versionEsperada + 1 ||
            d.motivo != f.motivo)) {
      throw const ErrorAnimales(
        'Las correcciones no corresponden a la misma ficha.',
      );
    }
  }

  bool get fotoConfirmada => _fotoConfirmada;
  bool get completa =>
      (fotografia == null || _fotoConfirmada) &&
      (datos == null || _datosConfirmados);

  Future<void> guardar() async {
    if (_enCurso) {
      throw const ErrorAnimales('Ya se están guardando las correcciones.');
    }
    _enCurso = true;
    try {
      final f = fotografia;
      if (f != null && !_fotoConfirmada) {
        await ServicioFotografiasAnimales.sustituir(f);
        _fotoConfirmada = true;
      }
      final d = datos;
      if (d != null && !_datosConfirmados) {
        await ServicioRevisionAnimales.editarDatos(d);
        _datosConfirmados = true;
      }
    } finally {
      _enCurso = false;
    }
  }
}
