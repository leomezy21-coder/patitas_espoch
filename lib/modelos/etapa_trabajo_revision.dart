import 'animal_modelo.dart';

/// Etapas de presentaciÃ³n, no nuevos estados persistidos de Supabase.
enum EtapaTrabajoRevision {
  asignacion,
  verificar,
  corregir,
  volverAVerificar,
  evaluarVacunacion,
  evaluarComportamiento,
  recomendar,
  identidadNoConfirmada,
  decision,
  finalizada,
  consulta,
}

Map<String, dynamic> datosVerificacionTrabajo(Map<String, dynamic> respuesta) {
  final datos = respuesta['verificacion'];
  return datos is Map ? Map<String, dynamic>.from(datos) : respuesta;
}

/// Una verificaciÃ³n de otra versiÃ³n, ciclo o responsable no habilita acciones.
bool verificacionActualTrabajo(
  AnimalModelo animal,
  Map<String, dynamic> respuesta,
) {
  final datos = datosVerificacionTrabajo(respuesta);
  if (!animal.tieneRevisionAsignada ||
      datos['realizado_por'] != animal.revisionAsignadaA ||
      datos['ciclo_revision'] != animal.cicloRevision) {
    return false;
  }
  if (!respuesta.containsKey('continuidad')) {
    return respuesta['vigente'] == true &&
        datos['version_ficha'] == animal.versionFicha;
  }
  final c = respuesta['continuidad'];
  return c is Map &&
      c['vigente'] == true &&
      datos['id_verificacion'] is String &&
      c['id_verificacion'] == datos['id_verificacion'] &&
      c['ciclo_revision'] == animal.cicloRevision &&
      c['version_actual'] == animal.versionFicha &&
      respuesta['version_actual'] == animal.versionFicha &&
      c['version_verificacion'] == datos['version_ficha'] &&
      c['resultado_original'] == datos['resultado'];
}

/// Solo la continuidad autorizada por el servidor permite omitir otra visita.
bool requiereConfirmacionObservacionesTrabajo(
  AnimalModelo animal,
  Map<String, dynamic> respuesta,
) {
  if (!verificacionActualTrabajo(animal, respuesta)) return false;
  final c = respuesta['continuidad'];
  return c is Map &&
      c['resultado_original'] == 'con_observaciones' &&
      c['animal_localizado'] == true &&
      c['continuidad_por_correccion'] == true &&
      c['datos_pendientes'] == false &&
      c['fotografia_pendiente'] == false &&
      c['requiere_confirmacion_observaciones'] == true;
}

bool correccionPendienteTrabajo(
  AnimalModelo animal,
  Map<String, dynamic> respuesta, {
  required bool fotografia,
}) {
  if (!verificacionActualTrabajo(animal, respuesta) ||
      datosVerificacionTrabajo(respuesta)['resultado'] != 'con_observaciones') {
    return false;
  }
  final c = respuesta['continuidad'];
  if (c is Map) {
    return c[fotografia ? 'fotografia_pendiente' : 'datos_pendientes'] == true;
  }
  // Clientes conectados a un servidor anterior: usar las observaciones originales.
  return datosVerificacionTrabajo(respuesta)[fotografia
          ? 'coincide_fotografia'
          : 'coincide_caracteristicas'] ==
      false;
}

EtapaTrabajoRevision etapaEvaluacionesIniciales(
  AnimalModelo animal, {
  bool vacunacionCompletada = false,
  bool comportamientoCompletado = false,
}) {
  final vacunacionEvaluada =
      vacunacionCompletada ||
      animal.estadoVacunacion == 'favorable' ||
      animal.estadoVacunacion == 'desfavorable';

  final comportamientoEvaluado =
      comportamientoCompletado ||
      animal.estadoComportamiento == 'favorable' ||
      animal.estadoComportamiento == 'desfavorable';

  if (!vacunacionEvaluada) {
    return EtapaTrabajoRevision.evaluarVacunacion;
  }

  if (!comportamientoEvaluado) {
    return EtapaTrabajoRevision.evaluarComportamiento;
  }

  return EtapaTrabajoRevision.recomendar;
}

EtapaTrabajoRevision etapaTrabajoRevision(
  AnimalModelo animal,
  Map<String, dynamic> verificacion, {
  bool integrarEvaluaciones = false,
  bool vacunacionCompletada = false,
  bool comportamientoCompletado = false,
}) {
  if (!animal.activo || animal.estaAprobada || animal.estaRechazada) {
    return EtapaTrabajoRevision.finalizada;
  }
  if (animal.estaPendienteDecision) return EtapaTrabajoRevision.decision;
  if ((animal.estaPendiente || animal.estaEnRevision || animal.estaDevuelta) &&
      !animal.tieneRevisionAsignada) {
    return EtapaTrabajoRevision.asignacion;
  }
  if (!animal.permiteVerificacionFisica) return EtapaTrabajoRevision.consulta;
  if (!verificacionActualTrabajo(animal, verificacion)) {
    return EtapaTrabajoRevision.verificar;
  }
  final etapaPosterior = integrarEvaluaciones
      ? etapaEvaluacionesIniciales(
          animal,
          vacunacionCompletada: vacunacionCompletada,
          comportamientoCompletado: comportamientoCompletado,
        )
      : EtapaTrabajoRevision.recomendar;

  return switch (datosVerificacionTrabajo(verificacion)['resultado']) {
    'verificada' => etapaPosterior,
    'con_observaciones' =>
      requiereConfirmacionObservacionesTrabajo(animal, verificacion)
          ? etapaPosterior
          : EtapaTrabajoRevision.corregir,
    'no_localizada' => EtapaTrabajoRevision.volverAVerificar,
    'no_coincide' => EtapaTrabajoRevision.identidadNoConfirmada,
    _ => EtapaTrabajoRevision.verificar,
  };
}

/// Avanza solo despuÃ©s de un guardado confirmado y una nueva lectura del servidor.
EtapaTrabajoRevision? siguienteEtapaAutomatica(
  EtapaTrabajoRevision completada,
  EtapaTrabajoRevision actual,
) {
  if ((completada == EtapaTrabajoRevision.verificar ||
          completada == EtapaTrabajoRevision.volverAVerificar ||
          completada == EtapaTrabajoRevision.corregir) &&
      (actual == EtapaTrabajoRevision.evaluarVacunacion ||
          actual == EtapaTrabajoRevision.evaluarComportamiento)) {
    return actual;
  }

  if (completada == EtapaTrabajoRevision.evaluarVacunacion &&
      (actual == EtapaTrabajoRevision.evaluarComportamiento ||
          actual == EtapaTrabajoRevision.recomendar)) {
    return actual;
  }

  if (completada == EtapaTrabajoRevision.evaluarComportamiento &&
      actual == EtapaTrabajoRevision.recomendar) {
    return actual;
  }
  if ((completada == EtapaTrabajoRevision.verificar ||
          completada == EtapaTrabajoRevision.volverAVerificar) &&
      (actual == EtapaTrabajoRevision.corregir ||
          actual == EtapaTrabajoRevision.recomendar ||
          actual == EtapaTrabajoRevision.identidadNoConfirmada)) {
    return actual;
  }
  if (completada == EtapaTrabajoRevision.corregir &&
      (actual == EtapaTrabajoRevision.verificar ||
          actual == EtapaTrabajoRevision.recomendar ||
          actual == EtapaTrabajoRevision.corregir)) {
    return actual;
  }
  if ((completada == EtapaTrabajoRevision.recomendar ||
          completada == EtapaTrabajoRevision.identidadNoConfirmada) &&
      actual == EtapaTrabajoRevision.decision) {
    return actual;
  }
  return null;
}

/// La evidencia original debe corresponder a la recomendación vigente.
bool evidenciaDecisionVigente(
  AnimalModelo animal,
  Map<String, dynamic> verificacion,
  Map<String, dynamic> recomendacion,
) {
  final datos = datosVerificacionTrabajo(verificacion);
  return animal.permiteDecisionAdministrativa &&
      verificacionActualTrabajo(animal, verificacion) &&
      datos['id_verificacion'] is String &&
      (datos['id_verificacion'] as String).trim().isNotEmpty &&
      datos['id_verificacion'] == recomendacion['id_verificacion'];
}

bool evidenciaPermiteAprobacion(
  AnimalModelo animal,
  Map<String, dynamic> verificacion,
  Map<String, dynamic> recomendacion,
) {
  if (!evidenciaDecisionVigente(animal, verificacion, recomendacion) ||
      recomendacion['recomendacion'] != 'favorable') {
    return false;
  }
  final datos = datosVerificacionTrabajo(verificacion);
  if (datos['animal_localizado'] != true) return false;
  return datos['resultado'] == 'verificada' ||
      (requiereConfirmacionObservacionesTrabajo(animal, verificacion) &&
          recomendacion['observaciones_resueltas_confirmadas'] == true);
}
