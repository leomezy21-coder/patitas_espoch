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
