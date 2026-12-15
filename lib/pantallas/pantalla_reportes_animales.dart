import 'package:flutter/material.dart';

import '../modelos/perfil_usuario_modelo.dart';
import '../componentes/componentes_revision_animal.dart';
import '../tema/tema_patitas.dart';
import 'vista_catalogo_animales.dart';

/// Reutiliza el catalogo y su consulta remota; no duplica las fichas.
/// - Cuando [soloPropios] es `true`, muestra "Mis animales registrados".
/// - Cuando [soloFichasPendientesSalud] es `true`, filtra unicamente las fichas
///   activas con vacunacion o comportamiento pendiente para `personal_autorizado`.
/// - Cuando [soloRegistrosPendientesRevision] es `true`, filtra unicamente los
///   registros basicos activos con `revision_administrativa == 'pendiente'` para el
///   acceso del inicio de `administrador` ("Registros pendientes").
/// - Por defecto conserva "Revision de animales" con el listado completo.
class PantallaReportesAnimales extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final bool soloPropios;
  final bool soloMisRevisiones;
  final bool soloFichasPendientesSalud;
  final bool soloRegistrosPendientesRevision;
  final SeccionRevisionAnimal seccionInicialRevision;

  const PantallaReportesAnimales({
    super.key,
    required this.perfil,
    this.soloPropios = false,
    this.soloMisRevisiones = false,
    this.soloFichasPendientesSalud = false,
    this.soloRegistrosPendientesRevision = false,
    this.seccionInicialRevision = SeccionRevisionAnimal.pendientes,
  });

  @override
  State<PantallaReportesAnimales> createState() =>
      _PantallaReportesAnimalesEstado();
}

class _PantallaReportesAnimalesEstado extends State<PantallaReportesAnimales> {
  final _catalogo = GlobalKey<VistaCatalogoAnimalesEstado>();

  @override
  Widget build(BuildContext context) {
    final titulo = widget.soloMisRevisiones
        ? 'Mis revisiones asignadas'
        : widget.soloPropios
        ? 'Mis animales registrados'
        : widget.soloFichasPendientesSalud
        ? 'Fichas pendientes'
        : widget.soloRegistrosPendientesRevision
        ? 'Registros pendientes'
        : 'Revisión de animales';

    final personal = widget.soloPropios;
    final revision =
        !personal &&
        !widget.soloFichasPendientesSalud &&
        !widget.soloRegistrosPendientesRevision &&
        widget.perfil.activo &&
        (widget.perfil.rolActivo == RolUsuario.administrador ||
            widget.perfil.rolActivo == RolUsuario.personalAutorizado);
    final actualizarEnBarra =
        personal || revision || widget.soloRegistrosPendientesRevision;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: personal || revision
            ? (MediaQuery.textScalerOf(context).scale(18) > 24 ? 112 : 64)
            : null,
        title: personal || revision
            ? Text(
                titulo,
                maxLines: 3,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              )
            : Text(titulo),
        backgroundColor: actualizarEnBarra ? TemaPatitas.colorCremaFondo : null,
        foregroundColor: actualizarEnBarra
            ? TemaPatitas.colorMarronOscuro
            : null,
        actions: [
          if (personal)
            IconButton(
              key: const ValueKey('mis_animales_recargar'),
              tooltip: 'Actualizar mis animales',
              onPressed: () async {
                await _catalogo.currentState?.actualizarDesdeBarra();
              },
              icon: const Icon(Icons.refresh_rounded),
            )
          else if (revision || widget.soloRegistrosPendientesRevision)
            IconButton(
              key: ValueKey(
                revision
                    ? 'revision_animales_recargar'
                    : 'registros_pendientes_recargar',
              ),
              tooltip: 'Actualizar catálogo',
              onPressed: () async {
                await _catalogo.currentState?.actualizarDesdeBarra();
              },
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: VistaCatalogoAnimales(
          key: actualizarEnBarra ? _catalogo : null,
          perfil: widget.perfil,
          soloPropios: widget.soloPropios,
          soloMisRevisiones: widget.soloMisRevisiones,
          soloFichasPendientesSalud: widget.soloFichasPendientesSalud,
          soloRegistrosPendientesRevision:
              widget.soloRegistrosPendientesRevision,
          actualizarEnBarra: actualizarEnBarra,
          revisionCompleta: revision,
          seccionInicialRevision: widget.seccionInicialRevision,
        ),
      ),
    );
  }
}
