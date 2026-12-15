import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'configuracion_entorno.dart';

/// Gestiona la configuracion del cliente de Supabase.
class ConfiguracionSupabase {
  static const String urlSupabase = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: '',
  );

  static const String claveAnonimaSupabase = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  static const String _urlRecuperacionConfigurada = String.fromEnvironment(
    'SUPABASE_URL_RECUPERACION_WEB',
    defaultValue: '',
  );

  static String get urlRecuperacionWeb {
    final configurada = _urlRecuperacionConfigurada.trim();

    if (ConfiguracionEntorno.esLocal) {
      final url = configurada.isNotEmpty
          ? configurada
          : 'http://localhost:8080/';

      final uri = Uri.tryParse(url);

      if (uri == null ||
          uri.scheme != 'http' ||
          !const {'localhost', '127.0.0.1', '::1'}.contains(uri.host) ||
          uri.port != 8080 ||
          uri.userInfo.isNotEmpty) {
        throw StateError(
          'La recuperacion local requiere una URL local '
          'en el puerto 8080.',
        );
      }

      return url;
    }

    return configurada.isNotEmpty
        ? configurada
        : 'https://patitas-espoch.web.app/';
  }

  static bool get estaConfigurado =>
      urlSupabase.trim().isNotEmpty && claveAnonimaSupabase.trim().isNotEmpty;

  static bool estaInicializado = false;

  static FlutterAuthClientOptions _opcionesAutenticacion() {
    if (ConfiguracionEntorno.esLocal) {
      return FlutterAuthClientOptions(
        authFlowType: AuthFlowType.pkce,
        localStorage: SharedPreferencesLocalStorage(
          persistSessionKey: 'patitas_espoch_local_auth_v1',
        ),
      );
    }

    return const FlutterAuthClientOptions(authFlowType: AuthFlowType.pkce);
  }

  static Future<void> inicializar() async {
    ConfiguracionEntorno.validar();

    if (!estaConfigurado) {
      if (ConfiguracionEntorno.esLocal) {
        throw StateError('Falta configurar Supabase local.');
      }

      if (kDebugMode) {
        debugPrint('Configuracion de Supabase pendiente.');
      }

      estaInicializado = false;
      return;
    }

    ConfiguracionEntorno.validarUrlSupabase(urlSupabase);

    // Validar la recuperacion antes de inicializar el cliente.
    if (ConfiguracionEntorno.esLocal) {
      final url = urlRecuperacionWeb;

      if (kDebugMode) {
        debugPrint('Recuperacion local: $url');
      }
    }

    try {
      await Supabase.initialize(
        url: urlSupabase.trim(),
        publishableKey: claveAnonimaSupabase.trim(),
        authOptions: _opcionesAutenticacion(),
      );

      estaInicializado = true;

      if (kDebugMode) {
        debugPrint(
          'Supabase inicializado: '
          '${ConfiguracionEntorno.nombreEntorno}',
        );
      }
    } catch (_) {
      estaInicializado = false;

      if (ConfiguracionEntorno.esLocal) {
        rethrow;
      }

      if (kDebugMode) {
        debugPrint('No se pudo inicializar Supabase.');
      }
    }
  }
}
