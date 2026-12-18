import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'configuracion_supabase.dart';

typedef InvocarGobernanza = Future<dynamic> Function(
  String nombre,
  Map<String, dynamic> parametros,
);

class ServicioGobernanza {
  final InvocarGobernanza? invocar;
  const ServicioGobernanza({this.invocar});

  Future<dynamic> _rpc(String nombre, Map<String, dynamic> parametros) async {
    if (invocar != null) return invocar!(nombre, parametros);
    if (!ConfiguracionSupabase.estaInicializado) {
      throw StateError('Servidor no conectado');
    }
    return Supabase.instance.client.rpc(nombre, params: parametros);
  }

  Future<Map<String, dynamic>> consultar({int pagina = 0}) async {
    final datos = await _rpc('consultar_gobernanza', {
      'p_limite': 20,
      'p_desplazamiento': pagina * 20,
    });
    if (datos is! Map ||
        datos['solicitudes'] is! List ||
        datos['es_administrador'] is! bool) {
      throw const FormatException('Consulta inválida');
    }
    return Map<String, dynamic>.from(datos);
  }

  static final RegExp _patronUuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  static bool esUuidValido(String valor) => _patronUuid.hasMatch(valor.trim());

  // PostgreSQL no admite el carácter NUL dentro de un texto.
  static String normalizarMotivo(String motivo) =>
      motivo.replaceAll('\u0000', '').trim();

  Future<void> crear({
    required String afectado,
    required String tipo,
    required String motivo,
  }) async {
    final limpio = normalizarMotivo(motivo);
    if (!esUuidValido(afectado) ||
        !['nombramiento', 'destitucion'].contains(tipo) ||
        limpio.isEmpty ||
        limpio.runes.length > 2000) {
      throw const FormatException('Solicitud inválida');
    }
    final datos = await _rpc('crear_solicitud_gobernanza', {
      'p_afectado': afectado.trim(),
      'p_tipo': tipo,
      'p_motivo': limpio,
    });
    if (datos is! String || datos.isEmpty) throw const FormatException();
  }

  Future<bool> oponerse(String id) async {
    if (!esUuidValido(id)) {
      throw const FormatException('Solicitud inválida');
    }
    final datos = await _rpc('oponerse_solicitud_gobernanza', {
      'p_id': id.trim(),
    });
    if (datos is! bool) throw const FormatException();
    return datos;
  }

  Future<String> votar(String id, String voto) async {
    if (!esUuidValido(id) || !['a_favor', 'en_contra'].contains(voto)) {
      throw const FormatException('Solicitud inválida');
    }
    final datos = await _rpc('votar_solicitud_gobernanza', {
      'p_id': id.trim(),
      'p_voto': voto,
    });
    if (datos is! String ||
        !['pendiente', 'aprobada', 'rechazada', 'cerrada'].contains(datos)) {
      throw const FormatException();
    }
    return datos;
  }

  // UUID v4 local; no se almacena la contraseña ni se cambia la sesión de Flutter.
  static String nuevoIdOperacion() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<void> ejecutarIndividual({
    required String idOperacion,
    required String afectado,
    required String tipo,
    required String motivo,
    required String contrasena,
  }) async {
    final limpio = normalizarMotivo(motivo);
    if (!esUuidValido(idOperacion) ||
        !esUuidValido(afectado) ||
        !['renuncia', 'nombramiento'].contains(tipo) ||
        limpio.isEmpty ||
        limpio.runes.length > 2000 ||
        contrasena.isEmpty ||
        contrasena.length > 1024) {
      throw const FormatException('Datos de operación inválidos.');
    }
    if (!ConfiguracionSupabase.estaInicializado) {
      throw StateError('Servidor no conectado');
    }
    final cliente = Supabase.instance.client;
    final sesion = cliente.auth.currentSession;
    if (sesion == null) throw StateError('Sesión requerida');
    try {
      final resultado = await cliente.functions.invoke(
        'gobernanza-identidad',
        headers: {'Authorization': 'Bearer ${sesion.accessToken}'},
        body: {
          'id_operacion': idOperacion,
          'id_afectado': afectado,
          'tipo': tipo,
          'motivo': limpio,
          'contrasena': contrasena,
        },
      );
      final datos = resultado.data;
      if (resultado.status != 200 ||
          datos is! Map ||
          datos['id_operacion'] != idOperacion ||
          datos['estado'] != 'ejecutada') {
        throw StateError('Resultado no confirmado');
      }
    } catch (_) {
      // Una respuesta perdida no demuestra que la operación haya fallado.
      // Consultar por la misma referencia; no volver a invocar automáticamente.
      final comprobacion = await _rpc('consultar_gobernanza', {
        'p_id': idOperacion,
        'p_limite': 1,
        'p_desplazamiento': 0,
      });
      if (comprobacion is Map && comprobacion['solicitudes'] is List) {
        final filas = comprobacion['solicitudes'] as List;
        if (filas.any(
          (fila) =>
              fila is Map &&
              fila['id_solicitud'] == idOperacion &&
              fila['estado'] == 'ejecutada' &&
              fila['tipo'] == tipo &&
              fila['id_afectado'] == afectado,
        )) {
          return;
        }
      }
      rethrow;
    }
  }

  static String mensajeError(Object error) {
    if (error is FormatException) {
      return 'Los datos ingresados no son válidos. Revisa el motivo y los identificadores.';
    }
    if (error is FunctionException) {
      switch (error.status) {
        case 401:
          return 'No se pudo verificar la contraseña o la sesión.';
        case 403:
          return 'No tienes autorización para esta operación.';
        case 409:
          return 'La operación no está permitida por las reglas de gobernanza.';
        case 429:
          return 'Demasiados intentos. Reintenta más tarde.';
      }
    }
    if (error is PostgrestException) {
      switch (error.code) {
        case '42501':
          return 'No tienes autorización o tu sesión ya no es válida. Actualiza tu perfil.';
        case '22023':
          return 'La operación no está disponible. Revisa el plazo, los permisos y las solicitudes abiertas.';
        case 'PGRST202':
        case '42883':
          return 'El módulo administrativo todavía no está configurado en el servidor.';
        case 'PT409':
          return 'La decisi\u00f3n cambi\u00f3. Actualiza las solicitudes antes de reintentar.';
        case '40001':
        case '55P03':
        case '40P01':
          return 'Hay otra operación en curso. Actualiza antes de reintentar.';
      }
    }
    return 'No se pudo confirmar la operación. Actualiza antes de reintentar.';
  }
}
