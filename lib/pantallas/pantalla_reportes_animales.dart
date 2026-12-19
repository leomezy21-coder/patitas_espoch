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
  final bool iniciarPorAtender;
  final bool soloDecisionesPendientes;
  final bool soloFichasPendientesSalud;
  final bool soloRegistrosPendientesRevision;
  final SeccionRevisionAnimal seccionInicialRevision;

  const PantallaReportesAnimales({
    super.key,
    required this.perfil,
    this.soloPropios = false,
    this.soloMisRevisiones = false,
    this.iniciarPorAtender = false,
    this.soloDecisionesPendientes = false,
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
    if (widget.soloDecisionesPendientes &&
        (!widget.perfil.activo ||
            widget.perfil.rolActivo != RolUsuario.administrador)) {
      return Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: TemaPatitas.colorMarronOscuro,
          surfaceTintColor: Colors.transparent,
          title: const Text('Decisiones pendientes'),
        ),
        body: const Center(child: Text('Acceso reservado a administradores.')),
      );
    }
    final titulo = widget.soloDecisionesPendientes
        ? 'Decisiones pendientes'
        : widget.soloMisRevisiones
        ? 'Mis revisiones asignadas'
        : widget.soloPropios
        ? 'Mis animales registrados'
        : widget.soloFichasPendientesSalud
        ? 'Datos de salud por completar'
        : widget.soloRegistrosPendientesRevision
        ? 'Registros pendientes'
        : 'Revisión de fichas';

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
      backgroundColor: TemaPatitas.colorCremaFondo,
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
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: TemaPatitas.colorMarronOscuro,
        surfaceTintColor: Colors.transparent,
        actions: [
          // Conserva el acceso sanitario anterior sin duplicar tarjetas en Inicio.
          if (revision &&
              widget.iniciarPorAtender &&
              widget.perfil.rolActivo == RolUsuario.personalAutorizado)
            PopupMenuButton<String>(
              tooltip: 'Más opciones de fichas',
              onSelected: (_) async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => PantallaReportesAnimales(
                      perfil: widget.perfil,
                      soloFichasPendientesSalud: true,
                    ),
                  ),
                );
                if (mounted) {
                  await _catalogo.currentState?.actualizarDesdeBarra();
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'salud',
                  child: Text('Datos de salud por completar'),
                ),
              ],
            ),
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
          iniciarPorAtender: widget.iniciarPorAtender,
          soloDecisionesPendientes: widget.soloDecisionesPendientes,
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
