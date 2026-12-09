import 'package:supabase_flutter/supabase_flutter.dart';

abstract final class ServicioGoogleSheets {
  static Future<int> exportarIncidencias() async {
    final cliente = Supabase.instance.client;

    if (cliente.auth.currentSession == null) {
      throw StateError('Debes iniciar sesion.');
    }

    final respuesta = await cliente.functions.invoke(
      'exportar-incidencias-sheets',
      body: {'accion': 'exportar'},
    );

    final datos = respuesta.data;

    if (respuesta.status != 200 ||
        datos is! Map ||
        datos['exito'] != true ||
        datos['verificadas'] != true ||
        datos['duplicados'] != false ||
        datos['exportadas'] is! int) {
      throw StateError('No se pudo verificar la exportacion.');
    }

    return datos['exportadas'] as int;
  }
}
