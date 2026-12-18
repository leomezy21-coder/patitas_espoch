import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/etapa_trabajo_revision.dart';

void main() {
  final animal = AnimalModelo(
    id: 'animal',
    identificador: 'CAN-001',
    nombre: 'Prueba',
    especie: 'Perro',
    caracteristicasFisicas: '',
    zonaHabitual: '',
    comportamiento: '',
    recomendaciones: '',
    vacunasAplicadas: const [],
    ultimoAvistamiento: '',
    revisionAdministrativa: 'pendiente_decision',
    activo: true,
    revisionAsignadaA: 'responsable',
    versionFicha: 3,
  );
  late Map<String, dynamic> v;
  late Map<String, dynamic> c;
  late Map<String, dynamic> r;
  setUp(() {
    c = {
      'vigente': true,
      'id_verificacion': 'visita',
      'ciclo_revision': 1,
      'version_actual': 3,
      'version_verificacion': 2,
      'resultado_original': 'con_observaciones',
      'animal_localizado': true,
      'continuidad_por_correccion': true,
      'datos_pendientes': false,
      'fotografia_pendiente': false,
      'requiere_confirmacion_observaciones': true,
    };
    v = {
      'vigente': false,
      'id_verificacion': 'visita',
      'ciclo_revision': 1,
      'version_ficha': 2,
      'version_actual': 3,
      'realizado_por': 'responsable',
      'resultado': 'con_observaciones',
      'animal_localizado': true,
      'continuidad': c,
    };
    r = {
      'id_verificacion': 'visita',
      'recomendacion': 'favorable',
      'observaciones_resueltas_confirmadas': true,
    };
  });
  bool aprobar() => evidenciaPermiteAprobacion(animal, v, r);
  test(
    'Correccion completa confirmada permite aprobar',
    () => expect(aprobar(), isTrue),
  );
  test('Sin confirmacion no permite aprobar', () {
    r.remove('observaciones_resueltas_confirmadas');
    expect(aprobar(), isFalse);
  });
  test('Confirmacion falsa no permite aprobar', () {
    r['observaciones_resueltas_confirmadas'] = false;
    expect(aprobar(), isFalse);
  });
  test('Correccion parcial no permite aprobar', () {
    c['fotografia_pendiente'] = true;
    expect(aprobar(), isFalse);
  });
  test('Continuidad invalidada bloquea toda decision', () {
    c['vigente'] = false;
    expect(evidenciaDecisionVigente(animal, v, r), isFalse);
  });
  test('Evidencia distinta bloquea decision', () {
    r['id_verificacion'] = 'otra';
    expect(evidenciaDecisionVigente(animal, v, r), isFalse);
  });
  test('Version distinta bloquea decision', () {
    c['version_actual'] = 4;
    expect(aprobar(), isFalse);
  });
  test('Responsable distinto bloquea decision', () {
    v['realizado_por'] = 'otro';
    expect(aprobar(), isFalse);
  });
  test('Recomendacion desfavorable no permite aprobar', () {
    r['recomendacion'] = 'desfavorable';
    expect(aprobar(), isFalse);
    expect(evidenciaDecisionVigente(animal, v, r), isTrue);
  });
  for (final resultado in ['no_localizada', 'no_coincide']) {
    test('$resultado no permite aprobar', () {
      v['resultado'] = resultado;
      c['resultado_original'] = resultado;
      expect(aprobar(), isFalse);
    });
  }
  test('Verificacion directa con contrato anterior permite aprobar', () {
    v.remove('continuidad');
    v['vigente'] = true;
    v['version_ficha'] = 3;
    v['resultado'] = 'verificada';
    r.remove('observaciones_resueltas_confirmadas');
    expect(aprobar(), isTrue);
  });
}
