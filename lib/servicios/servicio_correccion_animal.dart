import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../modelos/revision_animal_modelo.dart';
import 'configuracion_entorno.dart';
import 'servicio_animales.dart';
import 'servicio_fotografias_animales.dart';

class ErrorCorreccionAnimal implements Exception {
  final String mensaje;
  final String codigo;
  final int? estadoHttp;
  final DateTime? reintentarDespues;

  const ErrorCorreccionAnimal(
    this.mensaje, {
    this.codigo = 'ERROR_INTERNO',
    this.estadoHttp,
    this.reintentarDespues,
  });

  @override
  String toString() => mensaje;
}

class SolicitudCorreccionAnimal {
  final String idSolicitud;
  final String idAnimal;
  final int versionEsperada;
  final String motivo;
  final SolicitudEdicionFichaAnimal? datos;
  final Uint8List? _fotografia;
  String? _usuarioPropietario;

  void vincularUsuario(String usuario) {
    if (_usuarioPropietario != null && _usuarioPropietario != usuario) {
      throw const ErrorCorreccionAnimal(
        'La solicitud pertenece a otra sesión de usuario.',
        codigo: 'PERMISOS_RETIRADOS',
      );
    }

    _usuarioPropietario = usuario;
  }

  SolicitudCorreccionAnimal({
    required this.idSolicitud,
    required this.idAnimal,
    required this.versionEsperada,
    required this.motivo,
    this.datos,
    Uint8List? fotografia,
  }) : _fotografia = fotografia == null ? null : Uint8List.fromList(fotografia);

  bool get corregirDatos => datos != null;
  bool get corregirFotografia => _fotografia != null;

  Uint8List? get fotografia =>
      _fotografia == null ? null : Uint8List.fromList(_fotografia);

  Map<String, dynamic> get contenido {
    final d = datos;

    return {
      'id_solicitud': idSolicitud,
      'id_animal': idAnimal,
      'version_esperada': versionEsperada,
      'corregir_datos': corregirDatos,
      'corregir_fotografia': corregirFotografia,
      'motivo': motivo.trim(),
      'datos': d == null
          ? null
          : {
              'nombre': d.nombre.trim(),
              'especie': d.especie,
              'raza': _opcional(d.raza),
              'sexo': d.sexo,
              'caracteristicas_fisicas': _opcional(d.caracteristicasFisicas),
              'observaciones': _opcional(d.observaciones),
            },
    };
  }

  static String? _opcional(String valor) {
    final texto = valor.trim();
    return texto.isEmpty ? null : texto;
  }
}

class ResultadoCorreccionAnimal {
  final String idSolicitud;
  final String idAnimal;
  final int versionAnterior;
  final int versionResultante;
  final String? idFotografia;

  const ResultadoCorreccionAnimal({
    required this.idSolicitud,
    required this.idAnimal,
    required this.versionAnterior,
    required this.versionResultante,
    required this.idFotografia,
  });

  bool get requiereVerificacion => true;
}

typedef EjecutorCorreccionAnimal = Future<Map<String, dynamic>> Function(
  SolicitudCorreccionAnimal solicitud,
);

abstract final class ServicioCorreccionAnimal {
  static final Set<String> _operaciones = {};

  static final RegExp _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  static EjecutorCorreccionAnimal _ejecutor = _ejecutarSupabase;

  static void configurarEjecutorPrueba(EjecutorCorreccionAnimal ejecutor) {
    _ejecutor = ejecutor;
  }

  static void restaurarEjecutor() {
    _ejecutor = _ejecutarSupabase;
  }

  static bool operacionEnCurso(String idAnimal) =>
      _operaciones.contains(idAnimal.toLowerCase());

  static void _validarSolicitud(SolicitudCorreccionAnimal solicitud) {
    if (!_uuid.hasMatch(solicitud.idSolicitud) ||
        !_uuid.hasMatch(solicitud.idAnimal) ||
        solicitud.versionEsperada < 1 ||
        solicitud.motivo.trim().isEmpty ||
        (!solicitud.corregirDatos && !solicitud.corregirFotografia)) {
      throw const ErrorCorreccionAnimal(
        'La solicitud de corrección no es válida.',
        codigo: 'DATOS_INVALIDOS',
      );
    }

    final datos = solicitud.datos;

    if (datos != null &&
        (datos.idAnimal != solicitud.idAnimal ||
            datos.versionEsperada != solicitud.versionEsperada ||
            datos.motivo.trim() != solicitud.motivo.trim())) {
      throw const ErrorCorreccionAnimal(
        'Los datos no corresponden a la solicitud.',
        codigo: 'DATOS_INVALIDOS',
      );
    }

    final foto = solicitud.fotografia;

    if (foto != null) {
      ServicioFotografiasAnimales.detectarFormato(foto);
    }
  }

  static Never _respuestaInvalida() {
    throw const ErrorCorreccionAnimal(
      'No se pudo confirmar el resultado. '
      'Conserva la solicitud para reintentar.',
      codigo: 'ERROR_POSTGRESQL',
    );
  }

  static ResultadoCorreccionAnimal _validarResultado(
    SolicitudCorreccionAnimal solicitud,
    Map<String, dynamic> respuesta,
  ) {
    if (respuesta['id_solicitud'] != solicitud.idSolicitud) {
      _respuestaInvalida();
    }

    if (respuesta['estado'] == 'ocupada') {
      if (respuesta['correcto'] != false) {
        _respuestaInvalida();
      }
      final valor = respuesta['reintentar_despues'];
      final fecha = valor is String ? DateTime.tryParse(valor) : null;

      if (fecha == null) {
        _respuestaInvalida();
      }

      throw ErrorCorreccionAnimal(
        'La solicitud todavía está siendo procesada. '
        'Espera antes de reintentar.',
        codigo: 'SOLICITUD_OCUPADA',
        reintentarDespues: fecha,
      );
    }

    final version = respuesta['version_resultante'];

    final incrementoMaximo =
        (solicitud.corregirDatos ? 1 : 0) +
        (solicitud.corregirFotografia ? 1 : 0);

    final idFotografiaEsperado = solicitud.corregirFotografia
        ? solicitud.idSolicitud
        : null;

    if (respuesta['correcto'] != true ||
        respuesta['estado'] != 'completada' ||
        respuesta['id_animal'] != solicitud.idAnimal ||
        respuesta['version_anterior'] != solicitud.versionEsperada ||
        version is! int ||
        version <= solicitud.versionEsperada ||
        version > solicitud.versionEsperada + incrementoMaximo ||
        respuesta['requiere_verificacion'] != true ||
        !respuesta.containsKey('id_fotografia') ||
        respuesta['id_fotografia'] != idFotografiaEsperado) {
      _respuestaInvalida();
    }

    return ResultadoCorreccionAnimal(
      idSolicitud: solicitud.idSolicitud,
      idAnimal: solicitud.idAnimal,
      versionAnterior: solicitud.versionEsperada,
      versionResultante: version,
      idFotografia: idFotografiaEsperado,
    );
  }

  static Future<ResultadoCorreccionAnimal> corregir(
    SolicitudCorreccionAnimal solicitud,
  ) async {
    _validarSolicitud(solicitud);

    final clave = solicitud.idAnimal.toLowerCase();

    if (!_operaciones.add(clave)) {
      throw const ErrorCorreccionAnimal(
        'Ya existe una corrección en curso para esta ficha.',
        codigo: 'OPERACION_EN_CURSO',
      );
    }

    try {
      final respuesta = await _ejecutor(solicitud);

      final resultado = _validarResultado(solicitud, respuesta);

      ServicioAnimales.notificarCambio();

      return resultado;
    } finally {
      _operaciones.remove(clave);
    }
  }

  static Future<Map<String, dynamic>> _ejecutarSupabase(
    SolicitudCorreccionAnimal solicitud,
  ) async {
    final cliente = Supabase.instance.client;

    final sesion = cliente.auth.currentSession;

    if (sesion == null) {
      throw const ErrorCorreccionAnimal(
        'Debes iniciar sesión.',
        codigo: 'SESION_INVALIDA',
        estadoHttp: 401,
      );
    }

    solicitud.vincularUsuario(sesion.user.id);

    final foto = solicitud.fotografia;

    if (foto != null && !ConfiguracionEntorno.habilitarServiciosExternos) {
      throw const ErrorCorreccionAnimal(
        'Las subidas de fotografías están deshabilitadas.',
        codigo: 'ERROR_CLOUDINARY',
      );
    }

    final archivos = <MultipartFile>[];

    if (foto != null) {
      final extension = ServicioFotografiasAnimales.detectarFormato(foto);

      archivos.add(
        MultipartFile.fromBytes(
          'fotografia',
          foto,
          filename: 'fotografia.$extension',
        ),
      );
    }

    try {
      final respuesta = await cliente.functions.invoke(
        'corregir-ficha-animal',
        headers: {'Authorization': 'Bearer ${sesion.accessToken}'},
        body: {'datos': jsonEncode(solicitud.contenido)},
        files: archivos,
      );

      if (cliente.auth.currentSession?.user.id != sesion.user.id) {
        throw const ErrorCorreccionAnimal(
          'La sesión cambió durante la corrección. '
          'No se puede confirmar el resultado en esta sesión.',
          codigo: 'PERMISOS_RETIRADOS',
        );
      }

      if (respuesta.data is! Map) {
        _respuestaInvalida();
      }

      return Map<String, dynamic>.from(respuesta.data as Map);
    } on FunctionException catch (error) {
      final detalles = error.details;

      if (error.status == 409 &&
          detalles is Map &&
          detalles['estado'] == 'ocupada') {
        return Map<String, dynamic>.from(detalles);
      }

      final codigo = detalles is Map && detalles['codigo'] is String
          ? detalles['codigo'] as String
          : switch (error.status) {
              400 || 413 || 415 || 422 => 'DATOS_INVALIDOS',
              401 => 'SESION_INVALIDA',
              403 => 'PERMISOS_RETIRADOS',
              429 || 503 || 504 => 'ERROR_CONEXION',
              _ => 'ERROR_POSTGRESQL',
            };

      final mensaje = detalles is Map && detalles['error'] is String
          ? detalles['error'] as String
          : 'No se pudo confirmar la corrección.';

      throw ErrorCorreccionAnimal(
        mensaje,
        codigo: codigo,
        estadoHttp: error.status,
      );
    } on ErrorCorreccionAnimal {
      rethrow;
    } on Exception {
      throw const ErrorCorreccionAnimal(
        'No se pudo confirmar la comunicación. '
        'Reintenta utilizando la misma solicitud.',
        codigo: 'ERROR_CONEXION',
      );
    }
  }
}
