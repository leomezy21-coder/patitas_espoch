import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../modelos/animal_modelo.dart';
import '../modelos/revision_animal_modelo.dart';
import 'configuracion_supabase.dart';
import 'servicio_animales.dart';

typedef EjecutorRpcRevision = Future<dynamic> Function(
  String funcion,
  Map<String, dynamic> parametros,
);

abstract final class ServicioRevisionAnimales {
  static EjecutorRpcRevision _ejecutor = _ejecutarSupabase;

  static final Set<String> _operacionesEnCurso = <String>{};

  static Future<dynamic> _ejecutarSupabase(
    String funcion,
    Map<String, dynamic> parametros,
  ) async {
    if (!ConfiguracionSupabase.estaInicializado) {
      throw const ErrorAnimales('El servicio de revision no esta conectado.');
    }

    return await Supabase.instance.client.rpc(funcion, params: parametros);
  }

  @visibleForTesting
  static void configurarEjecutorPrueba(EjecutorRpcRevision ejecutor) {
    _ejecutor = ejecutor;
  }

  @visibleForTesting
  static void restaurarEjecutor() {
    _ejecutor = _ejecutarSupabase;
  }

  static Future<dynamic> _rpc(
    String funcion,
    Map<String, dynamic> parametros,
  ) async {
    try {
      return await _ejecutor(funcion, parametros);
    } catch (error) {
      throw ErrorAnimales(ServicioAnimales.mensajeError(error));
    }
  }

  static String _validarId(String id) {
    final limpio = id.trim();

    if (limpio.isEmpty) {
      throw const ErrorAnimales('Selecciona una ficha valida.');
    }

    return limpio;
  }

  static String _textoObligatorio(String valor, String campo) {
    final limpio = valor.trim();

    if (limpio.isEmpty) {
      throw ErrorAnimales('Debes completar el campo $campo.');
    }

    return limpio;
  }

  static String? _textoOpcional(String? valor) {
    final limpio = valor?.trim();

    return limpio == null || limpio.isEmpty ? null : limpio;
  }

  static Map<String, dynamic> _parametrosFicha(
    String idAnimal,
    int versionEsperada,
  ) {
    if (versionEsperada < 1) {
      throw const ErrorAnimales('La version de la ficha no es valida.');
    }

    return {
      'p_id_animal': _validarId(idAnimal),
      'p_version_esperada': versionEsperada,
    };
  }

  static bool operacionEnCurso(String idAnimal) =>
      _operacionesEnCurso.contains(idAnimal.trim());

  static Future<T> _ejecutarOperacion<T>(
    String idAnimal,
    Future<T> Function() operacion,
  ) async {
    final id = _validarId(idAnimal);

    if (!_operacionesEnCurso.add(id)) {
      throw const ErrorAnimales(
        'Ya existe una operacion en curso para esta ficha.',
      );
    }

    try {
      final resultado = await operacion();

      ServicioAnimales.notificarCambio();

      return resultado;
    } finally {
      _operacionesEnCurso.remove(id);
    }
  }

  static Map<String, dynamic> _convertirMapa(dynamic respuesta) {
    if (respuesta is! Map) {
      throw const ErrorAnimales(
        'El servidor no devolvio una respuesta valida.',
      );
    }

    return Map<String, dynamic>.from(respuesta);
  }

  static List<Map<String, dynamic>> _convertirHistorial(dynamic respuesta) {
    if (respuesta is! List || respuesta.any((elemento) => elemento is! Map)) {
      throw const ErrorAnimales('El servidor no devolvio un historial valido.');
    }

    return respuesta
        .map((elemento) => Map<String, dynamic>.from(elemento as Map))
        .toList(growable: false);
  }

  static String _convertirIdentificador(dynamic respuesta) {
    if (respuesta is! String || respuesta.trim().isEmpty) {
      throw const ErrorAnimales(
        'No se pudo confirmar el identificador del registro.',
      );
    }

    return respuesta;
  }

  // ==================================================
  // EDICION DE DATOS
  // ==================================================

  static Future<Map<String, dynamic>> editarDatos(
    SolicitudEdicionFichaAnimal solicitud,
  ) {
    final parametros = {
      ..._parametrosFicha(solicitud.idAnimal, solicitud.versionEsperada),
      'p_nombre': _textoObligatorio(solicitud.nombre, 'nombre'),
      'p_especie': solicitud.especie.trim(),
      'p_raza': solicitud.raza.trim(),
      'p_sexo': solicitud.sexo.trim(),
      'p_caracteristicas_fisicas': solicitud.caracteristicasFisicas.trim(),
      'p_observaciones': solicitud.observaciones.trim(),
      'p_motivo': _textoObligatorio(solicitud.motivo, 'motivo de edicion'),
    };

    return _ejecutarOperacion(solicitud.idAnimal, () async {
      final respuesta = await _rpc('editar_datos_ficha_animal', parametros);

      return _convertirMapa(respuesta);
    });
  }

  // ==================================================
  // ASIGNACION DE RESPONSABLES
  // ==================================================

  static Future<Map<String, dynamic>> tomarRevision(AnimalModelo animal) {
    final parametros = _parametrosFicha(animal.id, animal.versionFicha);

    return _ejecutarOperacion(animal.id, () async {
      final respuesta = await _rpc('tomar_revision_animal', parametros);

      return _convertirMapa(respuesta);
    });
  }

  static Future<Map<String, dynamic>> asignarRevision({
    required AnimalModelo animal,
    required String idResponsable,
    required String motivo,
  }) {
    final parametros = {
      ..._parametrosFicha(animal.id, animal.versionFicha),
      'p_responsable': _textoObligatorio(idResponsable, 'responsable'),
      'p_motivo': _textoObligatorio(motivo, 'motivo de asignacion'),
    };

    return _ejecutarOperacion(animal.id, () async {
      final respuesta = await _rpc('asignar_revision_animal', parametros);

      return _convertirMapa(respuesta);
    });
  }

  static Future<Map<String, dynamic>> liberarRevision({
    required AnimalModelo animal,
    required String motivo,
  }) {
    final parametros = {
      ..._parametrosFicha(animal.id, animal.versionFicha),
      'p_motivo': _textoObligatorio(motivo, 'motivo de liberacion'),
    };

    return _ejecutarOperacion(animal.id, () async {
      final respuesta = await _rpc('liberar_revision_animal', parametros);

      return _convertirMapa(respuesta);
    });
  }

  // ==================================================
  // VERIFICACION FISICA
  // ==================================================

  static Future<String> registrarVerificacion(
    SolicitudVerificacionFisica solicitud,
  ) {
    final noLocalizada =
        solicitud.resultado == ResultadoVerificacionFisica.noLocalizada;

    if (noLocalizada &&
        (solicitud.animalLocalizado ||
            solicitud.coincideCaracteristicas != null ||
            solicitud.coincideFotografia != null)) {
      throw const ErrorAnimales(
        'Si el animal no fue localizado, no se pueden '
        'confirmar sus caracteristicas ni su fotografia.',
      );
    }

    if (!noLocalizada && !solicitud.animalLocalizado) {
      throw const ErrorAnimales(
        'Debes confirmar que el animal fue localizado.',
      );
    }

    if (solicitud.resultado == ResultadoVerificacionFisica.verificada &&
        (solicitud.coincideCaracteristicas != true ||
            solicitud.coincideFotografia != true)) {
      throw const ErrorAnimales(
        'Una verificacion completa requiere confirmar '
        'las caracteristicas y la fotografia.',
      );
    }

    final parametros = {
      ..._parametrosFicha(solicitud.idAnimal, solicitud.versionEsperada),
      'p_resultado': solicitud.resultado.valor,
      'p_animal_localizado': solicitud.animalLocalizado,
      'p_coincide_caracteristicas': solicitud.coincideCaracteristicas,
      'p_coincide_fotografia': solicitud.coincideFotografia,
      'p_observaciones': solicitud.observaciones.trim(),
    };

    return _ejecutarOperacion(solicitud.idAnimal, () async {
      final respuesta = await _rpc(
        'registrar_verificacion_fisica_animal',
        parametros,
      );

      return _convertirIdentificador(respuesta);
    });
  }

  static Future<Map<String, dynamic>> obtenerVerificacion(
    String idAnimal,
  ) async {
    final respuesta = await _rpc('obtener_verificacion_fisica_animal', {
      'p_id_animal': _validarId(idAnimal),
    });

    return _convertirMapa(respuesta);
  }

  /// Invalida la evidencia vigente sin cambiar el estado ni el ciclo.
  /// Requiere que SQL 99 este instalado en el servidor.
  static Future<Map<String, dynamic>> reabrirVerificacion({
    required String idAnimal,
    required int versionEsperada,
    required String idVerificacion,
    required String motivo,
  }) {
    final motivoLimpio = _textoObligatorio(motivo, 'motivo de reapertura');
    if (motivoLimpio.length > 2000) {
      throw const ErrorAnimales('El motivo no puede superar 2000 caracteres.');
    }
    final parametros = {
      ..._parametrosFicha(idAnimal, versionEsperada),
      'p_id_verificacion_esperada': _validarId(idVerificacion),
      'p_motivo': motivoLimpio,
    };

    return _ejecutarOperacion(idAnimal, () async {
      final respuesta = _convertirMapa(
        await _rpc('reabrir_verificacion_fisica_animal', parametros),
      );
      if (respuesta['id_animal'] != idAnimal.trim() ||
          respuesta['id_verificacion_invalidada'] != idVerificacion.trim() ||
          respuesta['version_actual'] != versionEsperada + 1 ||
          respuesta['vigente'] != false) {
        throw const ErrorAnimales(
          'No se pudo confirmar la reapertura. Actualiza la ficha.',
        );
      }
      return respuesta;
    });
  }

  // ==================================================
  // RECOMENDACIONES
  // ==================================================

  static Future<String> emitirRecomendacion(
    SolicitudRecomendacionRevision solicitud,
  ) {
    final aspectos = _textoOpcional(solicitud.aspectosPendientes);

    if (solicitud.recomendacion == TipoRecomendacionRevision.desfavorable &&
        aspectos == null) {
      throw const ErrorAnimales(
        'Describe los aspectos pendientes de la ficha.',
      );
    }

    final parametros = {
      ..._parametrosFicha(solicitud.idAnimal, solicitud.versionEsperada),
      'p_recomendacion': solicitud.recomendacion.valor,
      'p_motivo': _textoObligatorio(
        solicitud.motivo,
        'motivo de recomendacion',
      ),
      'p_aspectos_pendientes': aspectos,
      if (solicitud.observacionesConfirmadas)
        'p_observaciones_confirmadas': true,
    };

    return _ejecutarOperacion(solicitud.idAnimal, () async {
      final respuesta = await _rpc(
        'emitir_recomendacion_revision_animal',
        parametros,
      );

      return _convertirIdentificador(respuesta);
    });
  }

  static Future<Map<String, dynamic>> obtenerRecomendacion(
    String idAnimal,
  ) async {
    final respuesta = await _rpc('obtener_recomendacion_revision_animal', {
      'p_id_animal': _validarId(idAnimal),
    });

    return _convertirMapa(respuesta);
  }

  // ==================================================
  // DECISION ADMINISTRATIVA
  // ==================================================

  static Future<Map<String, dynamic>> decidirRevision(
    SolicitudDecisionAdministrativa solicitud,
  ) {
    final instrucciones = _textoOpcional(solicitud.instruccionesCorreccion);

    if (solicitud.decision == DecisionAdministrativaAnimal.rechazada &&
        solicitud.categoriaRechazo == null) {
      throw const ErrorAnimales('Selecciona una categoria de rechazo.');
    }

    if (solicitud.decision == DecisionAdministrativaAnimal.devuelta &&
        instrucciones == null) {
      throw const ErrorAnimales(
        'Indica las correcciones que deben realizarse.',
      );
    }

    final parametros = {
      ..._parametrosFicha(solicitud.idAnimal, solicitud.versionEsperada),
      'p_id_recomendacion': _textoObligatorio(
        solicitud.idRecomendacion,
        'recomendacion',
      ),
      'p_decision': solicitud.decision.valor,
      'p_motivo': _textoObligatorio(solicitud.motivo, 'motivo de decision'),
      'p_categoria_rechazo':
          solicitud.decision == DecisionAdministrativaAnimal.rechazada
          ? solicitud.categoriaRechazo?.valor
          : null,
      'p_instrucciones_correccion':
          solicitud.decision == DecisionAdministrativaAnimal.devuelta
          ? instrucciones
          : null,
    };

    return _ejecutarOperacion(solicitud.idAnimal, () async {
      final respuesta = await _rpc('decidir_revision_animal', parametros);

      return _convertirMapa(respuesta);
    });
  }

  // ==================================================
  // REAPERTURA DE FICHAS
  // ==================================================

  static Future<Map<String, dynamic>> reabrirFicha(
    SolicitudReaperturaFicha solicitud,
  ) {
    final parametros = {
      ..._parametrosFicha(solicitud.idAnimal, solicitud.versionEsperada),
      'p_motivo': _textoObligatorio(solicitud.motivo, 'motivo de reapertura'),
      'p_instrucciones': _textoObligatorio(
        solicitud.instrucciones,
        'instrucciones',
      ),
      'p_aspectos_revision': _textoObligatorio(
        solicitud.aspectosRevision,
        'aspectos de revision',
      ),
    };

    return _ejecutarOperacion(solicitud.idAnimal, () async {
      final respuesta = await _rpc('reabrir_ficha_animal', parametros);

      return _convertirMapa(respuesta);
    });
  }

  // ==================================================
  // HISTORIALES
  // ==================================================

  static Future<List<Map<String, dynamic>>> _historial(
    String funcion,
    String idAnimal,
  ) async {
    final respuesta = await _rpc(funcion, {
      'p_id_animal': _validarId(idAnimal),
    });

    return _convertirHistorial(respuesta);
  }

  static Future<List<Map<String, dynamic>>> historialRevision(
    String idAnimal,
  ) => _historial('obtener_historial_revision_animal', idAnimal);

  static Future<List<Map<String, dynamic>>> historialEdicion(String idAnimal) =>
      _historial('obtener_historial_edicion_animal', idAnimal);

  static Future<List<Map<String, dynamic>>> historialFotografias(
    String idAnimal,
  ) => _historial('obtener_historial_fotografias_animal', idAnimal);

  static Future<List<Map<String, dynamic>>> historialVerificaciones(
    String idAnimal,
  ) => _historial('obtener_historial_verificacion_fisica_animal', idAnimal);

  static Future<List<Map<String, dynamic>>> historialRecomendaciones(
    String idAnimal,
  ) => _historial('obtener_historial_recomendaciones_animal', idAnimal);

  static Future<List<Map<String, dynamic>>> historialDecisiones(
    String idAnimal,
  ) => _historial('obtener_historial_decisiones_animal', idAnimal);

  static Future<List<Map<String, dynamic>>> historialReaperturas(
    String idAnimal,
  ) => _historial('obtener_historial_reaperturas_animal', idAnimal);

  /// Consulta por lotes de fichas, no por usuario ni por tarjeta.
  static Future<Map<String, String>> obtenerResponsablesBandeja(
    Iterable<String> idsAnimales,
  ) async {
    final ids = idsAnimales
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final responsables = <String, String>{};
    const limite = 100;
    for (var inicio = 0; inicio < ids.length; inicio += limite) {
      final fin = inicio + limite < ids.length ? inicio + limite : ids.length;
      final respuesta = await _rpc('obtener_responsables_bandeja_animal', {
        'p_ids_animales': ids.sublist(inicio, fin),
      });
      if (respuesta is! Map) {
        throw const FormatException(
          'La respuesta de responsables no es valida.',
        );
      }
      for (final entrada in respuesta.entries) {
        final id = entrada.key;
        final nombre = entrada.value;
        if (id is String && nombre is String && nombre.trim().isNotEmpty) {
          responsables[id] = nombre.trim();
        }
      }
    }
    return Map<String, String>.unmodifiable(responsables);
  }

  static Future<Map<String, String>> obtenerResponsablesHistorial(
    String idAnimal,
  ) async {
    if (idAnimal.trim().isEmpty) {
      throw ArgumentError('El identificador del animal es obligatorio.');
    }

    final respuesta = await _rpc('obtener_responsables_historial_animal', {
      'p_id_animal': _validarId(idAnimal),
    });

    if (respuesta is! Map) {
      throw const FormatException('La respuesta de responsables no es valida.');
    }

    final responsables = <String, String>{};

    for (final entrada in respuesta.entries) {
      final id = entrada.key;
      final nombre = entrada.value;

      if (id is String && nombre is String && nombre.trim().isNotEmpty) {
        responsables[id] = nombre.trim();
      }
    }

    return Map<String, String>.unmodifiable(responsables);
  }
}
