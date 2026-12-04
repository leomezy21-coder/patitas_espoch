import 'package:flutter/material.dart';

import '../modelos/perfil_usuario_modelo.dart';
import '../tema/tema_patitas.dart';

/// Solo muestra las asignaciones verificadas; nunca otorga permisos localmente.
class SelectorRolPerfil extends StatelessWidget {
  final PerfilUsuarioModelo perfil;
  final ValueChanged<RolUsuario> alSeleccionar;

  const SelectorRolPerfil({
    super.key,
    required this.perfil,
    required this.alSeleccionar,
  });

  @override
  Widget build(BuildContext context) {
    final roles = perfil.rolesAsignados.toSet().toList();
    if (!perfil.activo ||
        !perfil.tieneDatosMultirrol ||
        roles.length < 2 ||
        !roles.contains(perfil.rol) ||
        !roles.contains(RolUsuario.usuarioGeneral)) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Cambiar rol activo',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: TemaPatitas.colorMarronOscuro,
          ),
        ),
        const SizedBox(height: 8),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: TemaPatitas.colorBordeCampo),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<RolUsuario>(
                key: const ValueKey('selector_rol_activo'),
                isExpanded: true,
                value: perfil.rol,
                items: roles
                    .map(
                      (rol) => DropdownMenuItem<RolUsuario>(
                        value: rol,
                        child: Text(rol.etiquetaVisible),
                      ),
                    )
                    .toList(),
                onChanged: (rol) {
                  if (rol != null && rol != perfil.rol && roles.contains(rol)) {
                    alSeleccionar(rol);
                  }
                },
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Puedes cambiar de rol sin cerrar sesión.',
          style: TextStyle(
            fontSize: 12,
            color: TemaPatitas.colorTextoSecundario,
          ),
        ),
      ],
    );
  }
}
