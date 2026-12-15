import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../modelos/animal_modelo.dart';
import 'configuracion_entorno.dart';
import 'servicio_animales.dart';

class SolicitudSustitucionFotografia {
  final String idAnimal;
  final String idFotografia;
  final int versionEsperada;
  final String motivo;
  final Uint8List fotografia;

  const SolicitudSustitucionFotografia({
    required this.idAnimal,
    required this.idFotografia,
    required this.versionEsperada,
    required this.motivo,
    required this.fotografia,
  });

  Map<String, dynamic> get datos => {
    'id_animal': idAnimal,
    'id_fotografia': idFotografia,
    'version_esperada': versionEsperada,
    'motivo': motivo.trim(),
  };
}

class ResultadoSustitucionFotografia {
  final String idAnimal;
  final String idFotografia;
  final String urlFotografia;
  final bool reintento;

  const ResultadoSustitucionFotografia({
    required this.idAnimal,
    required this.idFotografia,
    required this.urlFotografia,
    required this.reintento,
  });
}

class ErrorFotografiaAnimal implements Exception {
  final String mensaje;

  const ErrorFotografiaAnimal(this.mensaje);

  @override
  String toString() => mensaje;
}

typedef EjecutorSustitucionFotografia = Future<Map<String, dynamic>> Function(
  SolicitudSustitucionFotografia solicitud,
);

abstract final class ServicioFotografiasAnimales {
  static const int limiteFotografia = 5 * 1024 * 1024;

  static final RegExp _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  static final Set<String> _operaciones = {};

  static EjecutorSustitucionFotografia _ejecutor = _ejecutarSupabase;

  static bool operacionEnCurso(String idAnimal) =>
      _operaciones.contains(idAnimal.toLowerCase());

  static void configurarEjecutorPrueba(EjecutorSustitucionFotografia ejecutor) {
    _ejecutor = ejecutor;
  }

  static void restaurarEjecutor() {
    _ejecutor = _ejecutarSupabase;
  }

  static bool permiteSustitucion(AnimalModelo animal, String idUsuario) {
    return !animal.esDemostracion &&
        animal.activo &&
        animal.permiteEdicionDuranteRevision &&
        animal.revisionAsignadaAlUsuario(idUsuario);
  }

  static String detectarFormato(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const ErrorFotografiaAnimal('La fotografía está vacía.');
    }

    if (bytes.length > limiteFotografia) {
      throw const ErrorFotografiaAnimal(
        'La fotografía no puede superar los 5 MB.',
      );
    }

    final esJpeg =
        bytes.length >= 3 &&
        bytes[0] == 255 &&
        bytes[1] == 216 &&
        bytes[2] == 255;

    if (esJpeg) return 'jpg';

    final esPng =
        bytes.length >= 8 &&
        bytes[0] == 137 &&
        bytes[1] == 80 &&
        bytes[2] == 78 &&
        bytes[3] == 71 &&
        bytes[4] == 13 &&
        bytes[5] == 10 &&
        bytes[6] == 26 &&
        bytes[7] == 10;

    if (esPng) return 'png';

    final esWebp =
        bytes.length >= 12 &&
        bytes[0] == 82 &&
        bytes[1] == 73 &&
        bytes[2] == 70 &&
        bytes[3] == 70 &&
        bytes[8] == 87 &&
        bytes[9] == 69 &&
        bytes[10] == 66 &&
        bytes[11] == 80;

    if (esWebp) return 'webp';

    throw const ErrorFotografiaAnimal('Selecciona una imagen JPG, PNG o WebP.');
  }

  static void validarSolicitud(SolicitudSustitucionFotografia solicitud) {
    if (!_uuid.hasMatch(solicitud.idAnimal)) {
      throw const ErrorFotografiaAnimal(
        'El identificador del animal no es válido.',
      );
    }

    if (!_uuid.hasMatch(solicitud.idFotografia)) {
      throw const ErrorFotografiaAnimal(
        'El identificador de fotografía no es válido.',
      );
    }

    if (solicitud.versionEsperada < 1 ||
        solicitud.versionEsperada > 9007199254740991) {
      throw const ErrorFotografiaAnimal('La versión de la ficha no es válida.');
    }

    final motivo = solicitud.motivo.trim();

    if (motivo.isEmpty || motivo.runes.length > 500) {
      throw const ErrorFotografiaAnimal(
        'Ingresa un motivo de entre 1 y 500 caracteres.',
      );
    }

    detectarFormato(solicitud.fotografia);
  }

  static Future<ResultadoSustitucionFotografia> sustituir(
    SolicitudSustitucionFotografia solicitud,
  ) async {
    validarSolicitud(solicitud);

    final idAnimal = solicitud.idAnimal.toLowerCase();
    final idFotografia = solicitud.idFotografia.toLowerCase();

    if (!_operaciones.add(idAnimal)) {
      throw const ErrorFotografiaAnimal(
        'Ya existe una actualización de fotografía en curso.',
      );
    }

    try {
      final datos = await _ejecutor(solicitud);

      if (datos['correcto'] != true ||
          datos['id_animal'] != idAnimal ||
          datos['id_fotografia'] != idFotografia) {
        throw const ErrorFotografiaAnimal(
          'No se pudo confirmar la sustitución.',
        );
      }

      final url = datos['url_fotografia'];

      if (url is! String || url.isEmpty) {
        throw const ErrorFotografiaAnimal(
          'No se recibió una fotografía válida.',
        );
      }

      final uri = Uri.tryParse(url);

      if (uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'res.cloudinary.com' ||
          uri.userInfo.isNotEmpty ||
          uri.hasPort ||
          uri.hasQuery ||
          uri.hasFragment) {
        throw const ErrorFotografiaAnimal(
          'La dirección de la fotografía no es válida.',
        );
      }

      final rutaEsperada = RegExp(
        r'^/[^/]+/image/upload/v[0-9]+/'
        'patitas_espoch/animales/$idAnimal/'
        '$idFotografia'
        r'\.(jpg|jpeg|png|webp)$',
      );

      if (!rutaEsperada.hasMatch(uri.path)) {
        throw const ErrorFotografiaAnimal(
          'La fotografía recibida no corresponde a la ficha.',
        );
      }

      final resultado = ResultadoSustitucionFotografia(
        idAnimal: idAnimal,
        idFotografia: idFotografia,
        urlFotografia: url,
        reintento: datos['reintento'] == true,
      );

      ServicioAnimales.notificarCambio();

      return resultado;
    } finally {
      _operaciones.remove(idAnimal);
    }
  }

  static Future<Map<String, dynamic>> _ejecutarSupabase(
    SolicitudSustitucionFotografia solicitud,
  ) async {
    if (!ConfiguracionEntorno.habilitarServiciosExternos) {
      throw const ErrorFotografiaAnimal(
        'Las subidas de fotografías están deshabilitadas '
        'en el entorno local.',
      );
    }

    final cliente = Supabase.instance.client;

    if (cliente.auth.currentSession == null) {
      throw const ErrorFotografiaAnimal('Debes iniciar sesión.');
    }

    final extension = detectarFormato(solicitud.fotografia);

    try {
      final respuesta = await cliente.functions.invoke(
        'actualizar-fotografia-animal',
        body: {'datos': jsonEncode(solicitud.datos)},
        files: [
          MultipartFile.fromBytes(
            'fotografia',
            solicitud.fotografia,
            filename: 'fotografia.$extension',
          ),
        ],
      );

      if (respuesta.status != 200 || respuesta.data is! Map) {
        throw const ErrorFotografiaAnimal(
          'No se pudo actualizar la fotografía.',
        );
      }

      return Map<String, dynamic>.from(respuesta.data as Map);
    } on FunctionException catch (error) {
      final detalles = error.details;

      if (detalles is Map && detalles['error'] is String) {
        throw ErrorFotografiaAnimal(detalles['error'] as String);
      }

      switch (error.status) {
        case 401:
          throw const ErrorFotografiaAnimal('Tu sesión no es válida.');

        case 403:
          throw const ErrorFotografiaAnimal(
            'No tienes permisos para sustituir la fotografía.',
          );

        case 409:
          throw const ErrorFotografiaAnimal(
            'La ficha cambió o la operación ya fue realizada. '
            'Actualiza la información.',
          );

        case 413:
          throw const ErrorFotografiaAnimal(
            'La fotografía supera el tamaño permitido.',
          );

        case 503:
          throw const ErrorFotografiaAnimal(
            'El almacenamiento de fotografías no está disponible.',
          );

        default:
          throw const ErrorFotografiaAnimal(
            'No se pudo confirmar la sustitución. '
            'Comprueba la ficha antes de volver a intentarlo.',
          );
      }
    }
  }
}
