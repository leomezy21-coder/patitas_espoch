import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'almacen_correcciones_pendientes.dart';

class AlmacenCorreccionesArchivos implements AlmacenCorreccionesPendientes {
  final Directory directorio;

  static final Map<String, Future<void>> _colas = {};

  static const _limiteRegistro = 8 * 1024 * 1024;

  AlmacenCorreccionesArchivos(this.directorio);

  File _archivo(String usuario, String idAnimal) {
    CorreccionPendiente.validarIdentificador(usuario);
    CorreccionPendiente.validarIdentificador(idAnimal);

    final separador = Platform.pathSeparator;

    return File(
      '${directorio.absolute.path}'
      '${separador}correcciones_v1'
      '$separador$usuario'
      '$separador$idAnimal.json',
    );
  }

  Future<T> _serializar<T>(File archivo, Future<T> Function() operacion) async {
    final clave = archivo.absolute.path;
    final anterior = _colas[clave] ?? Future<void>.value();
    final turno = Completer<void>();

    _colas[clave] = turno.future;

    await anterior;

    try {
      return await operacion();
    } finally {
      turno.complete();

      if (identical(_colas[clave], turno.future)) {
        _colas.remove(clave);
      }
    }
  }

  Future<CorreccionPendiente?> _leer(
    File archivo,
    String usuario,
    String idAnimal,
  ) async {
    if (!await archivo.exists()) {
      return null;
    }

    try {
      if (await archivo.length() > _limiteRegistro) {
        throw const FormatException('Registro demasiado grande');
      }

      final contenido = await archivo.readAsString();

      final registro = CorreccionPendiente.deserializar(
        Map<String, dynamic>.from(jsonDecode(contenido) as Map),
      );

      if (registro.usuario != usuario ||
          registro.solicitud.idAnimal != idAnimal) {
        throw const FormatException('Identidad inconsistente');
      }

      return registro;
    } catch (_) {
      throw const ErrorPersistenciaCorreccion(
        'No se pudo recuperar la solicitud pendiente. '
        'El archivo original se ha conservado.',
      );
    }
  }

  @override
  Future<CorreccionPendiente?> recuperar({
    required String usuario,
    required String idAnimal,
  }) {
    final archivo = _archivo(usuario, idAnimal);

    return _serializar(archivo, () => _leer(archivo, usuario, idAnimal));
  }

  @override
  Future<void> guardar(CorreccionPendiente pendiente) {
    final usuario = pendiente.usuario;
    final idAnimal = pendiente.solicitud.idAnimal;

    final archivo = _archivo(usuario, idAnimal);

    return _serializar(archivo, () async {
      final existente = await _leer(archivo, usuario, idAnimal);

      if (existente != null) {
        if (existente.solicitud.idSolicitud !=
            pendiente.solicitud.idSolicitud) {
          throw const ErrorPersistenciaCorreccion(
            'Ya existe otra corrección pendiente para este animal.',
          );
        }

        final anterior = existente.serializar();
        final nuevo = pendiente.serializar();

        if (jsonEncode(anterior['contenido']) !=
                jsonEncode(nuevo['contenido']) ||
            anterior['fotografia'] != nuevo['fotografia'] ||
            anterior['creada_en'] != nuevo['creada_en']) {
          throw const ErrorPersistenciaCorreccion(
            'No se puede modificar una solicitud pendiente.',
          );
        }
      }

      final contenido = jsonEncode(pendiente.serializar());

      if (utf8.encode(contenido).length > _limiteRegistro) {
        throw const ErrorPersistenciaCorreccion(
          'La solicitud supera el límite de almacenamiento.',
        );
      }

      await archivo.parent.create(recursive: true);

      final temporal = File('${archivo.path}.tmp');

      try {
        await temporal.writeAsString(contenido, flush: true);

        await temporal.rename(archivo.path);
      } catch (_) {
        throw const ErrorPersistenciaCorreccion(
          'No se pudo guardar la solicitud pendiente.',
        );
      } finally {
        if (await temporal.exists()) {
          await temporal.delete();
        }
      }
    });
  }

  @override
  Future<void> retirar({
    required String usuario,
    required String idAnimal,
    required String idSolicitud,
  }) {
    CorreccionPendiente.validarIdentificador(idSolicitud);

    final archivo = _archivo(usuario, idAnimal);

    return _serializar(archivo, () async {
      final existente = await _leer(archivo, usuario, idAnimal);

      if (existente == null) return;

      if (existente.solicitud.idSolicitud != idSolicitud) {
        throw const ErrorPersistenciaCorreccion(
          'No se puede retirar una solicitud diferente.',
        );
      }

      await archivo.delete();
    });
  }
}
