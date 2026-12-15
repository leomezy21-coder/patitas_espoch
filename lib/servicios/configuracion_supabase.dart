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
    if (_urlRecuperacionConfigurada.trim().isNotEmpty) {
      return _urlRecuperacionConfigurada.trim();
    }

    if (ConfiguracionEntorno.esLocal) {
      return 'http://localhost:8080/';
    }

    return 'https://patitas-espoch.web.app/';
  }

  static bool get estaConfigurado =>
      urlSupabase.trim().isNotEmpty && claveAnonimaSupabase.trim().isNotEmpty;

  static bool estaInicializado = false;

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

    try {
      await Supabase.initialize(
        url: urlSupabase.trim(),
        publishableKey: claveAnonimaSupabase.trim(),
        authOptions: const FlutterAuthClientOptions(
          authFlowType: AuthFlowType.pkce,
        ),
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
