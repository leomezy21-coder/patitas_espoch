import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/etapa_trabajo_revision.dart';

import 'atencion_revision_animal_test.dart' show ficha;

void main() {
  final animal = ficha('animal', 'en_revision', responsable: 'yo');
  Map<String, dynamic> respuesta({bool pendiente = false}) => {
    'vigente': false,
    'id_verificacion': 'visita',
    'realizado_por': 'yo',
    'ciclo_revision': animal.cicloRevision,
    'version_ficha': animal.versionFicha - 1,
    'version_actual': animal.versionFicha,
    'resultado': 'con_observaciones',
    'continuidad': <String, dynamic>{
      'vigente': true,
      'id_verificacion': 'visita',
      'ciclo_revision': animal.cicloRevision,
      'version_verificacion': animal.versionFicha - 1,
      'version_actual': animal.versionFicha,
      'resultado_original': 'con_observaciones',
      'animal_localizado': true,
      'continuidad_por_correccion': true,
      'datos_pendientes': false,
      'fotografia_pendiente': pendiente,
      'requiere_confirmacion_observaciones': true,
    },
  };
  test('continuidad completa permite recomendar con confirmación', () {
    final r = respuesta();
    expect(etapaTrabajoRevision(animal, r), EtapaTrabajoRevision.recomendar);
    expect(requiereConfirmacionObservacionesTrabajo(animal, r), isTrue);
  });
  test('corrección parcial conserva únicamente fotografía pendiente', () {
    final r = respuesta(pendiente: true);
    expect(etapaTrabajoRevision(animal, r), EtapaTrabajoRevision.corregir);
    expect(correccionPendienteTrabajo(animal, r, fotografia: true), isTrue);
    expect(correccionPendienteTrabajo(animal, r, fotografia: false), isFalse);
    expect(requiereConfirmacionObservacionesTrabajo(animal, r), isFalse);
  });
  test('continuidad inválida no se sustituye por vigencia antigua', () {
    final r = respuesta()..['vigente'] = true;
    (r['continuidad'] as Map)['vigente'] = false;
    expect(etapaTrabajoRevision(animal, r), EtapaTrabajoRevision.verificar);
  });
  test('responsable diferente invalida continuidad', () {
    final r = respuesta()..['realizado_por'] = 'otro';
    expect(verificacionActualTrabajo(animal, r), isFalse);
  });
  test('versión desactualizada invalida continuidad', () {
    final r = respuesta();
    (r['continuidad'] as Map)['version_actual'] = animal.versionFicha + 1;
    expect(verificacionActualTrabajo(animal, r), isFalse);
  });
}
