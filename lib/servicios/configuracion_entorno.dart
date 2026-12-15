/// Configuracion central de los entornos de Patitas ESPOCH.
class ConfiguracionEntorno {
  ConfiguracionEntorno._();

  static const String entorno = String.fromEnvironment(
    'ENTORNO_APP',
    defaultValue: 'produccion',
  );

  static const bool _habilitarFcm = bool.fromEnvironment(
    'HABILITAR_FCM',
    defaultValue: true,
  );

  static bool get esLocal => entorno == 'local';

  static bool get esProduccion => entorno == 'produccion';

  static bool get habilitarFcm => esProduccion && _habilitarFcm;

  static bool get habilitarServiciosExternos => esProduccion;

  static String get nombreEntorno => esLocal ? 'LOCAL' : 'PRODUCCION';

  static void validar() {
    if (!esLocal && !esProduccion) {
      throw StateError('ENTORNO_APP invalido. Utilice local o produccion.');
    }
  }

  static void validarUrlSupabase(String url) {
    validar();

    final uri = Uri.tryParse(url.trim());

    if (uri == null || !uri.hasAuthority) {
      throw StateError('URL de Supabase invalida.');
    }

    final esServidorLocal = <String>{
      'localhost',
      '127.0.0.1',
      '10.0.2.2',
      '::1',
    }.contains(uri.host);

    if (esLocal) {
      if (!esServidorLocal || uri.scheme != 'http' || uri.port != 54321) {
        throw StateError(
          'El entorno local requiere Supabase local en el puerto 54321.',
        );
      }
    }

    if (esProduccion) {
      if (esServidorLocal || uri.scheme != 'https') {
        throw StateError(
          'El entorno de produccion requiere una URL HTTPS remota.',
        );
      }
    }
  }
}
