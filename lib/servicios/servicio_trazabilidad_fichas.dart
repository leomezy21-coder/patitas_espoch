import '../modelos/animal_modelo.dart';
import 'servicio_animales.dart';
import 'servicio_revision_animales.dart';
import 'servicio_seguridad_informes.dart';

/// Informacion de solo lectura utilizada para construir
/// el informe administrativo de una ficha animal.
class DatosTrazabilidadFicha {
  final AnimalModelo animal;

  final List<Map<String, dynamic>> revision;
  final List<Map<String, dynamic>> ediciones;
  final List<Map<String, dynamic>> fotografias;
  final List<Map<String, dynamic>> verificaciones;
  final List<Map<String, dynamic>> recomendaciones;
  final List<Map<String, dynamic>> decisiones;
  final List<Map<String, dynamic>> reaperturas;

  final Map<String, String> responsables;

  DatosTrazabilidadFicha({
    required this.animal,
    required List<Map<String, dynamic>> revision,
    required List<Map<String, dynamic>> ediciones,
    required List<Map<String, dynamic>> fotografias,
    required List<Map<String, dynamic>> verificaciones,
    required List<Map<String, dynamic>> recomendaciones,
    required List<Map<String, dynamic>> decisiones,
    required List<Map<String, dynamic>> reaperturas,
    required Map<String, String> responsables,
  }) : revision = _proteger(revision),
       ediciones = _proteger(ediciones),
       fotografias = _proteger(fotografias),
       verificaciones = _proteger(verificaciones),
       recomendaciones = _proteger(recomendaciones),
       decisiones = _proteger(decisiones),
       reaperturas = _proteger(reaperturas),
       responsables = Map.unmodifiable(responsables);

  static List<Map<String, dynamic>> _proteger(
    List<Map<String, dynamic>> registros,
  ) {
    return List.unmodifiable(
      registros.map((registro) => Map<String, dynamic>.unmodifiable(registro)),
    );
  }

  int get totalRegistrosConsultados =>
      revision.length +
      ediciones.length +
      fotografias.length +
      verificaciones.length +
      recomendaciones.length +
      decisiones.length +
      reaperturas.length;
}

/// Recupera los historiales existentes sin modificar
/// fichas, estados, responsables ni notificaciones.
abstract final class ServicioTrazabilidadFichas {
  static const Duration tiempoMaximoConsulta = Duration(seconds: 20);

  static Future<T> _consultar<T>({
    required String idUsuarioEsperado,
    required Future<T> Function() consulta,
  }) async {
    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    final resultado = await consulta().timeout(tiempoMaximoConsulta);

    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    return resultado;
  }

  static Future<DatosTrazabilidadFicha> obtenerDatos({
    required String idAnimal,
    required String idUsuarioEsperado,
  }) async {
    final id = idAnimal.trim();

    if (id.isEmpty) {
      throw ArgumentError('El identificador del animal es obligatorio.');
    }

    final animal = await _consultar(
      idUsuarioEsperado: idUsuarioEsperado,
      consulta: () => ServicioAnimales.proveedor.obtener(id),
    );

    if (animal.id != id) {
      throw const FormatException(
        'La ficha consultada no corresponde al animal solicitado.',
      );
    }

    final revision = await _consultar(
      idUsuarioEsperado: idUsuarioEsperado,
      consulta: () => ServicioRevisionAnimales.historialRevision(id),
    );

    final ediciones = await _consultar(
      idUsuarioEsperado: idUsuarioEsperado,
      consulta: () => ServicioRevisionAnimales.historialEdicion(id),
    );

    final fotografias = await _consultar(
      idUsuarioEsperado: idUsuarioEsperado,
      consulta: () => ServicioRevisionAnimales.historialFotografias(id),
    );

    final verificaciones = await _consultar(
      idUsuarioEsperado: idUsuarioEsperado,
      consulta: () => ServicioRevisionAnimales.historialVerificaciones(id),
    );

    final recomendaciones = await _consultar(
      idUsuarioEsperado: idUsuarioEsperado,
      consulta: () => ServicioRevisionAnimales.historialRecomendaciones(id),
    );

    final decisiones = await _consultar(
      idUsuarioEsperado: idUsuarioEsperado,
      consulta: () => ServicioRevisionAnimales.historialDecisiones(id),
    );

    final reaperturas = await _consultar(
      idUsuarioEsperado: idUsuarioEsperado,
      consulta: () => ServicioRevisionAnimales.historialReaperturas(id),
    );

    final responsables = await _consultar(
      idUsuarioEsperado: idUsuarioEsperado,
      consulta: () => ServicioRevisionAnimales.obtenerResponsablesHistorial(id),
    );

    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    return DatosTrazabilidadFicha(
      animal: animal,
      revision: revision,
      ediciones: ediciones,
      fotografias: fotografias,
      verificaciones: verificaciones,
      recomendaciones: recomendaciones,
      decisiones: decisiones,
      reaperturas: reaperturas,
      responsables: responsables,
    );
  }
}
