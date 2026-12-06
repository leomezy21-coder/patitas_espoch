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

  Future<void> crear({
    required String afectado,
    required String tipo,
    required String motivo,
  }) async {
    final limpio = motivo.trim();
    if (!['nombramiento', 'destitucion'].contains(tipo) ||
        limpio.isEmpty ||
        limpio.length > 2000) {
      throw const FormatException('Solicitud inválida');
    }
    final datos = await _rpc('crear_solicitud_gobernanza', {
      'p_afectado': afectado,
      'p_tipo': tipo,
      'p_motivo': limpio,
    });
    if (datos is! String || datos.isEmpty) throw const FormatException();
  }

  Future<bool> oponerse(String id) async {
    final datos = await _rpc('oponerse_solicitud_gobernanza', {'p_id': id});
    if (datos is! bool) throw const FormatException();
    return datos;
  }

  Future<String> votar(String id, String voto) async {
    if (!['a_favor', 'en_contra'].contains(voto)) throw const FormatException();
    final datos = await _rpc('votar_solicitud_gobernanza', {
      'p_id': id,
      'p_voto': voto,
    });
    if (datos is! String ||
        !['pendiente', 'aprobada', 'rechazada', 'cerrada'].contains(datos)) {
      throw const FormatException();
    }
    return datos;
  }

  static String mensajeError(Object error) {
    if (error is PostgrestException) {
      switch (error.code) {
        case '42501':
          return 'No tienes autorización o tu sesión ya no es válida. Actualiza tu perfil.';
        case '22023':
          return 'La operación no está disponible. Revisa el plazo, los permisos y las solicitudes abiertas.';
        case 'PGRST202':
        case '42883':
          return 'El módulo administrativo todavía no está configurado en el servidor.';
        case '55P03':
        case '40P01':
          return 'Hay otra operación en curso. Actualiza antes de reintentar.';
      }
    }
    return 'No se pudo confirmar la operación. Actualiza antes de reintentar.';
  }
}
