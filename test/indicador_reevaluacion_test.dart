import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';

AnimalModelo ficha({
  bool? abierta,
  String conducta = 'favorable',
  String vacunas = 'favorable',
  String revision = 'aprobada',
}) => AnimalModelo.desdeSupabase({
  'id_animal': '11111111-1111-4111-8111-111111111111',
  'nombre': 'Animal de prueba',
  'especie': 'Perro',
  'activo': true,
  'revision_administrativa': revision,
  'estado_vacunacion': vacunas,
  'estado_comportamiento': conducta,
  'estado_general': 'seguro',
  'reevaluacion_pendiente': ?abierta,
});

void main() {
  test(
    'REE-01: indicador abierto cambia clasificación y conserva visibilidad',
    () {
      final animal = ficha(abierta: true);
      expect(animal.reevaluacionPendiente, isTrue);
      expect(animal.estadoGeneral, 'precaucion');
      expect(animal.disponibleParaComunidad, isTrue);
      expect(animal.estadoComportamiento, 'favorable');
    },
  );
  test('REE-03: indicador cerrado recupera clasificación', () {
    expect(ficha(abierta: false).estadoGeneral, 'seguro');
  });
  test('REE-05: evaluación desfavorable conserva prioridad', () {
    for (final animal in [
      ficha(abierta: true, conducta: 'desfavorable'),
      ficha(abierta: true, vacunas: 'desfavorable'),
    ]) {
      expect(animal.estadoGeneral, 'requiere_atencion');
      expect(animal.reevaluacionPendiente, isTrue);
    }
  });
  test('REE-06: respuesta anterior sin indicador conserva compatibilidad', () {
    expect(ficha().reevaluacionPendiente, isFalse);
    expect(ficha().estadoGeneral, 'seguro');
  });
  test('REE: indicador no publica fichas sin aprobación', () {
    final animal = ficha(abierta: true, revision: 'en_revision');
    expect(animal.estadoGeneral, 'pendiente');
    expect(animal.disponibleParaComunidad, isFalse);
    expect(
      ficha(abierta: true, revision: 'rechazada').estadoGeneral,
      'rechazado',
    );
  });
}
