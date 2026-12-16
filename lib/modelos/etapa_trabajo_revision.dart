import 'animal_modelo.dart';

/// Etapas de presentación, no nuevos estados persistidos de Supabase.
enum EtapaTrabajoRevision {
  asignacion,
  verificar,
  corregir,
  volverAVerificar,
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

/// Una verificación de otra versión, ciclo o responsable no habilita acciones.
bool verificacionActualTrabajo(
  AnimalModelo animal,
  Map<String, dynamic> respuesta,
) {
  final datos = datosVerificacionTrabajo(respuesta);
  return respuesta['vigente'] == true &&
      animal.tieneRevisionAsignada &&
      datos['realizado_por'] == animal.revisionAsignadaA &&
      datos['ciclo_revision'] == animal.cicloRevision &&
      datos['version_ficha'] == animal.versionFicha;
}

EtapaTrabajoRevision etapaTrabajoRevision(
  AnimalModelo animal,
  Map<String, dynamic> verificacion,
) {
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
  return switch (datosVerificacionTrabajo(verificacion)['resultado']) {
    'verificada' => EtapaTrabajoRevision.recomendar,
    'con_observaciones' => EtapaTrabajoRevision.corregir,
    'no_localizada' => EtapaTrabajoRevision.volverAVerificar,
    'no_coincide' => EtapaTrabajoRevision.identidadNoConfirmada,
    _ => EtapaTrabajoRevision.verificar,
  };
}

/// Avanza solo después de un guardado confirmado y una nueva lectura del servidor.
EtapaTrabajoRevision? siguienteEtapaAutomatica(
  EtapaTrabajoRevision completada,
  EtapaTrabajoRevision actual,
) {
  if ((completada == EtapaTrabajoRevision.verificar ||
          completada == EtapaTrabajoRevision.volverAVerificar) &&
      (actual == EtapaTrabajoRevision.corregir ||
          actual == EtapaTrabajoRevision.recomendar ||
          actual == EtapaTrabajoRevision.identidadNoConfirmada)) {
    return actual;
  }
  if (completada == EtapaTrabajoRevision.corregir &&
      actual == EtapaTrabajoRevision.verificar) {
    return actual;
  }
  if ((completada == EtapaTrabajoRevision.recomendar ||
          completada == EtapaTrabajoRevision.identidadNoConfirmada) &&
      actual == EtapaTrabajoRevision.decision) {
    return actual;
  }
  return null;
}
