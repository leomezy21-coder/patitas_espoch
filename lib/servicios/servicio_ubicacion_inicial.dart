import 'package:supabase_flutter/supabase_flutter.dart';

import 'configuracion_supabase.dart';
import 'servicio_ubicacion_campus.dart';

typedef DatosUbicacionInicial = Map<String, dynamic>;

/// Referencia puntual de una ficha. No se añade a AnimalModelo ni al catálogo.
abstract final class ServicioUbicacionInicial {
  static DatosUbicacionInicial gps(UbicacionUsuarioCampus punto) {
    final precision = punto.precisionMetros;
    if (!punto.coordenadasValidas ||
        (punto.latitud == 0 && punto.longitud == 0)) {
      throw const FormatException('Posición inválida.');
    }
    return {
      'origen': 'gps',
      'fecha': punto.fechaCaptura.toUtc().toIso8601String(),
      'latitud': punto.latitud,
      'longitud': punto.longitud,
      if (precision != null && precision.isFinite && precision >= 0)
        'precision_m': precision,
    };
  }

  static Future<DatosUbicacionInicial> previsualizar(
    DatosUbicacionInicial punto,
  ) async {
    final datos = await Supabase.instance.client.rpc(
      'validar_ubicacion_inicial',
      params: {'p_ubicacion': punto, 'p_previa': true},
    );
    return Map<String, dynamic>.from(datos as Map);
  }

  static Future<DatosUbicacionInicial?> consultar(String idAnimal) async {
    if (!ConfiguracionSupabase.estaInicializado) {
      throw StateError('Servicio no disponible.');
    }
    final datos = await Supabase.instance.client.rpc(
      'consultar_ubicacion_inicial',
      params: {'p_id_animal': idAnimal},
    );
    return datos == null ? null : Map<String, dynamic>.from(datos as Map);
  }

  static String fechaVisible(Object? valor) {
    final fecha = DateTime.tryParse(valor?.toString() ?? '')?.toLocal();
    if (fecha == null) return 'Fecha no disponible';
    String dos(int n) => n.toString().padLeft(2, '0');
    return '${dos(fecha.day)}/${dos(fecha.month)}/${fecha.year} · ${dos(fecha.hour)}:${dos(fecha.minute)}';
  }
}
