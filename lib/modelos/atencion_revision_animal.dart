import 'animal_modelo.dart';
import 'perfil_usuario_modelo.dart';

/// Criterio de presentación compartido por Inicio y el filtro Por atender.
/// No concede permisos: las operaciones continúan validándose en el backend.
bool requiereAtencionRevision(AnimalModelo animal, PerfilUsuarioModelo perfil) {
  if (!perfil.activo || !animal.activo || animal.esDemostracion) return false;
  final rol = perfil.rolActivo;
  if (rol != RolUsuario.personalAutorizado && rol != RolUsuario.administrador) {
    return false;
  }
  if (animal.estaPendienteDecision) return rol == RolUsuario.administrador;
  if (!(animal.estaPendiente || animal.estaEnRevision || animal.estaDevuelta)) {
    return false;
  }
  return !animal.tieneRevisionAsignada ||
      animal.revisionAsignadaAlUsuario(perfil.idUsuario);
}

List<AnimalModelo> fichasUnicasPorAtender(
  Iterable<AnimalModelo> animales,
  PerfilUsuarioModelo perfil,
) {
  final porId = <String, AnimalModelo>{};
  for (final animal in animales) {
    porId[animal.id] = animal;
  }
  return porId.values
      .where((animal) => requiereAtencionRevision(animal, perfil))
      .toList(growable: false);
}

/// Cola de revisión: excluye las fichas que ya esperan una decisión.
List<AnimalModelo> fichasUnicasPorRevisar(
  Iterable<AnimalModelo> animales,
  PerfilUsuarioModelo perfil,
) => fichasUnicasPorAtender(
  animales,
  perfil,
).where((animal) => !animal.estaPendienteDecision).toList(growable: false);

/// Cola administrativa independiente, sin duplicados ni fichas de demostración.
List<AnimalModelo> fichasUnicasPorDecidir(
  Iterable<AnimalModelo> animales,
  PerfilUsuarioModelo perfil,
) {
  if (!perfil.activo || perfil.rolActivo != RolUsuario.administrador) {
    return const <AnimalModelo>[];
  }
  return <String, AnimalModelo>{
    for (final animal in animales) animal.id: animal,
  }.values.where((animal) => animal.permiteDecisionAdministrativa).toList();
}
