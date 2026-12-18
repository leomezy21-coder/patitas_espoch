import 'dart:convert';
import 'dart:typed_data';

import '../modelos/revision_animal_modelo.dart';
import 'servicio_correccion_animal.dart';

class ErrorPersistenciaCorreccion implements Exception {
  final String mensaje;

  const ErrorPersistenciaCorreccion(this.mensaje);

  @override
  String toString() => mensaje;
}

class CorreccionPendiente {
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  final String usuario;
  final SolicitudCorreccionAnimal solicitud;
  final DateTime creadaEn;
  final DateTime? reintentarDespues;

  CorreccionPendiente({
    required this.usuario,
    required this.solicitud,
    required this.creadaEn,
    this.reintentarDespues,
  }) {
    validarIdentificador(usuario);
    validarIdentificador(solicitud.idAnimal);
    validarIdentificador(solicitud.idSolicitud);

    solicitud.vincularUsuario(usuario);
  }

  static void validarIdentificador(String valor) {
    if (!_uuid.hasMatch(valor)) {
      throw const ErrorPersistenciaCorreccion(
        'Identificador de almacenamiento inválido.',
      );
    }
  }

  CorreccionPendiente conEspera(DateTime? fecha) {
    return CorreccionPendiente(
      usuario: usuario,
      solicitud: solicitud,
      creadaEn: creadaEn,
      reintentarDespues: fecha,
    );
  }

  Map<String, dynamic> serializar() {
    final fotografia = solicitud.fotografia;

    return {
      'esquema': 1,
      'usuario': usuario,
      'creada_en': creadaEn.toUtc().toIso8601String(),
      'reintentar_despues': reintentarDespues?.toUtc().toIso8601String(),
      'contenido': solicitud.contenido,
      'fotografia': fotografia == null ? null : base64Encode(fotografia),
    };
  }

  factory CorreccionPendiente.deserializar(Map<String, dynamic> registro) {
    try {
      if (registro['esquema'] != 1) {
        throw const FormatException('Esquema incompatible');
      }

      final usuario = registro['usuario'] as String;

      final contenido = Map<String, dynamic>.from(registro['contenido'] as Map);

      final idAnimal = contenido['id_animal'] as String;
      final version = contenido['version_esperada'] as int;
      final motivo = contenido['motivo'] as String;

      final corregirDatos = contenido['corregir_datos'] as bool;

      final corregirFotografia = contenido['corregir_fotografia'] as bool;

      SolicitudEdicionFichaAnimal? datos;
      Uint8List? fotografia;

      if (!corregirDatos && !corregirFotografia) {
        throw const FormatException('Solicitud vacía');
      }

      if (version < 1 || motivo.trim().isEmpty) {
        throw const FormatException('Contenido inválido');
      }

      if (corregirDatos) {
        final valores = Map<String, dynamic>.from(contenido['datos'] as Map);

        datos = SolicitudEdicionFichaAnimal(
          idAnimal: idAnimal,
          versionEsperada: version,
          nombre: valores['nombre'] as String,
          especie: valores['especie'] as String,
          raza: valores['raza'] as String? ?? '',
          sexo: valores['sexo'] as String,
          caracteristicasFisicas:
              valores['caracteristicas_fisicas'] as String? ?? '',
          observaciones: valores['observaciones'] as String? ?? '',
          motivo: motivo,
        );
      } else if (contenido['datos'] != null) {
        throw const FormatException('Datos inconsistentes');
      }

      if (corregirFotografia) {
        final codificada = registro['fotografia'] as String;

        if (codificada.length > 6990508) {
          throw const FormatException('Fotografía demasiado grande');
        }

        fotografia = base64Decode(codificada);

        if (fotografia.isEmpty || fotografia.length > 5 * 1024 * 1024) {
          throw const FormatException('Fotografía inválida');
        }
      } else if (registro['fotografia'] != null) {
        throw const FormatException('Fotografía inconsistente');
      }

      final solicitud = SolicitudCorreccionAnimal(
        idSolicitud: contenido['id_solicitud'] as String,
        idAnimal: idAnimal,
        versionEsperada: version,
        motivo: motivo,
        datos: datos,
        fotografia: fotografia,
      );

      final fechaEspera = registro['reintentar_despues'];

      return CorreccionPendiente(
        usuario: usuario,
        solicitud: solicitud,
        creadaEn: DateTime.parse(registro['creada_en'] as String).toUtc(),
        reintentarDespues: fechaEspera == null
            ? null
            : DateTime.parse(fechaEspera as String).toUtc(),
      );
    } catch (_) {
      throw const ErrorPersistenciaCorreccion(
        'La solicitud almacenada está dañada o es incompatible.',
      );
    }
  }
}

abstract class AlmacenCorreccionesPendientes {
  Future<void> guardar(CorreccionPendiente pendiente);

  Future<CorreccionPendiente?> recuperar({
    required String usuario,
    required String idAnimal,
  });

  Future<void> retirar({
    required String usuario,
    required String idAnimal,
    required String idSolicitud,
  });
}
