import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/modelos/incidencia_modelo.dart';

void main() {
  Map<String, dynamic> datosBase() => {
    'id_incidencia': 'incidencia-prueba',
    'id_animal': 'animal-prueba',
    'nombre_animal': 'Enner Violencia',
    'tipo': 'fuera_zona',
    'descripcion': 'Reporte de prueba fuera de zona.',
    'estado': 'reportada',
    'fecha_registro': '2026-12-07T03:31:48Z',
  };

  group('Origen de incidencias', () {
    test('Reconoce una incidencia automatica', () {
      final datos = datosBase();

      datos['generada_automaticamente'] = true;
      datos['id_avistamiento'] = 'avistamiento-prueba';

      final incidencia = IncidenciaModelo.desdeMapa(datos);

      expect(incidencia.generadaAutomaticamente, isTrue);

      expect(incidencia.origenVisible, 'Detección automática por geocerca');

      expect(incidencia.tieneAvistamientoAsociado, isTrue);

      expect(incidencia.idAvistamiento, 'avistamiento-prueba');
    });

    test('Reconoce una incidencia manual', () {
      final datos = datosBase();

      datos['generada_automaticamente'] = false;

      final incidencia = IncidenciaModelo.desdeMapa(datos);

      expect(incidencia.generadaAutomaticamente, isFalse);
      expect(incidencia.origenVisible, 'Reporte manual');

      expect(incidencia.tieneAvistamientoAsociado, isFalse);
    });

    test('Mantiene compatibilidad con respuestas antiguas', () {
      final incidencia = IncidenciaModelo.desdeMapa(datosBase());

      expect(incidencia.generadaAutomaticamente, isFalse);
      expect(incidencia.origenVisible, 'Reporte manual');
      expect(incidencia.estaActiva, isTrue);
    });
  });
}
