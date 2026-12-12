import 'package:flutter/material.dart';

import '../modelos/perfil_usuario_modelo.dart';
import '../tema/tema_patitas.dart';
import 'vista_catalogo_animales.dart';

/// Reutiliza el catalogo y su consulta remota; no duplica las fichas.
/// - Cuando [soloPropios] es `true`, muestra "Mis reportes".
/// - Cuando [soloFichasPendientesSalud] es `true`, filtra unicamente las fichas
///   activas con vacunacion o comportamiento pendiente para `personal_autorizado`.
/// - Cuando [soloRegistrosPendientesRevision] es `true`, filtra unicamente los
///   registros basicos activos con `revision_administrativa == 'pendiente'` para el
///   acceso del inicio de `administrador` ("Registros pendientes").
/// - Por defecto conserva "Revision de animales" con el listado completo.
class PantallaReportesAnimales extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final bool soloPropios;
  final bool soloFichasPendientesSalud;
  final bool soloRegistrosPendientesRevision;

  const PantallaReportesAnimales({
    super.key,
    required this.perfil,
    this.soloPropios = false,
    this.soloFichasPendientesSalud = false,
    this.soloRegistrosPendientesRevision = false,
  });

  @override
  State<PantallaReportesAnimales> createState() =>
      _PantallaReportesAnimalesEstado();
}

class _PantallaReportesAnimalesEstado extends State<PantallaReportesAnimales> {
  final _catalogo = GlobalKey<VistaCatalogoAnimalesEstado>();

  @override
  Widget build(BuildContext context) {
    final titulo = widget.soloPropios
        ? 'Mis reportes'
        : widget.soloFichasPendientesSalud
        ? 'Fichas pendientes'
        : widget.soloRegistrosPendientesRevision
        ? 'Registros pendientes'
        : 'Revisión de animales';

    return Scaffold(
      appBar: AppBar(
        title: Text(titulo),
        backgroundColor: widget.soloRegistrosPendientesRevision
            ? TemaPatitas.colorCremaFondo
            : null,
        foregroundColor: widget.soloRegistrosPendientesRevision
            ? TemaPatitas.colorMarronOscuro
            : null,
        actions: [
          if (widget.soloRegistrosPendientesRevision)
            IconButton(
              key: const ValueKey('registros_pendientes_recargar'),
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
          key: widget.soloRegistrosPendientesRevision ? _catalogo : null,
          perfil: widget.perfil,
          soloPropios: widget.soloPropios,
          soloFichasPendientesSalud: widget.soloFichasPendientesSalud,
          soloRegistrosPendientesRevision:
              widget.soloRegistrosPendientesRevision,
          actualizarEnBarra: widget.soloRegistrosPendientesRevision,
        ),
      ),
    );
  }
}
