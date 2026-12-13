import 'package:flutter/material.dart';

import '../servicios/servicio_perfil_usuario.dart';
import '../tema/tema_patitas.dart';

class ContadoresPerfil extends StatefulWidget {
  final String idUsuario;
  final Future<void> Function() alAbrirAvistamientos;
  final Future<void> Function() alAbrirIncidencias;
  final Future<void> Function() alAbrirAnimales;
  final Future<EstadisticasPerfil> Function(String) obtenerEstadisticas;

  const ContadoresPerfil({
    super.key,
    required this.idUsuario,
    required this.alAbrirAvistamientos,
    required this.alAbrirIncidencias,
    required this.alAbrirAnimales,
    this.obtenerEstadisticas = ServicioPerfilUsuario.obtenerEstadisticas,
  });

  @override
  State<ContadoresPerfil> createState() => _ContadoresPerfilEstado();
}

class _ContadoresPerfilEstado extends State<ContadoresPerfil> {
  late Future<EstadisticasPerfil> _estadisticas;
  bool _abriendoRegistro = false;

  Future<EstadisticasPerfil> _consultarEstadisticas() =>
      Future<EstadisticasPerfil>.sync(
        () => widget.obtenerEstadisticas(widget.idUsuario),
      );

  @override
  void initState() {
    super.initState();
    _estadisticas = _consultarEstadisticas();
  }

  @override
  void didUpdateWidget(covariant ContadoresPerfil oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.idUsuario != widget.idUsuario ||
        oldWidget.obtenerEstadisticas != widget.obtenerEstadisticas) {
      _estadisticas = _consultarEstadisticas();
    }
  }

  void _recargarEstadisticas() {
    final nuevaConsulta = _consultarEstadisticas();

    setState(() {
      _estadisticas = nuevaConsulta;
    });
  }

  Future<void> _abrirRegistro(Future<void> Function() abrir) async {
    if (_abriendoRegistro) return;
    final usuario = widget.idUsuario;
    setState(() => _abriendoRegistro = true);
    try {
      await abrir();
    } finally {
      if (mounted) {
        setState(() {
          _abriendoRegistro = false;
          if (widget.idUsuario == usuario) {
            _estadisticas = _consultarEstadisticas();
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Mis contribuciones',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: TemaPatitas.colorMarronOscuro,
                ),
              ),
            ),
            IconButton(
              onPressed: _recargarEstadisticas,
              tooltip: 'Actualizar contribuciones',
              icon: const Icon(
                Icons.refresh_rounded,
                color: TemaPatitas.colorVerdeEsmeralda,
              ),
            ),
          ],
        ),
        const Text(
          'Pulsa una tarjeta para consultar tus registros.',
          style: TextStyle(color: TemaPatitas.colorTextoSecundario),
        ),
        const SizedBox(height: 12),
        FutureBuilder<EstadisticasPerfil>(
          future: _estadisticas,
          builder: (context, snapshot) {
            final cargando =
                snapshot.connectionState == ConnectionState.waiting;
            final error = !cargando && (snapshot.hasError || !snapshot.hasData);
            final datos = cargando || error ? null : snapshot.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (cargando)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('Cargando contribuciones...'),
                  ),
                if (error) ...[
                  const Text('No se pudieron cargar tus contribuciones.'),
                  TextButton(
                    onPressed: _recargarEstadisticas,
                    child: const Text('Reintentar'),
                  ),
                ],
                LayoutBuilder(
                  builder: (context, restricciones) {
                    final vertical =
                        restricciones.maxWidth < 320 ||
                        MediaQuery.textScalerOf(context).scale(14) > 17.5;
                    final tarjetas = [
                      _construirTarjeta(
                        clave: const ValueKey('contador_perfil_avistamientos'),
                        titulo: 'Avistamientos',
                        cantidad: datos?.avistamientos,
                        icono: Icons.location_on_outlined,
                        color: TemaPatitas.colorVerdeEsmeralda,
                        fondo: const Color(0xFFD4F0E0),
                        vertical: vertical,
                        abrir: widget.alAbrirAvistamientos,
                      ),
                      _construirTarjeta(
                        clave: const ValueKey('boton_perfil_incidencias'),
                        titulo: 'Incidencias',
                        cantidad: datos?.incidencias,
                        icono: Icons.warning_amber_rounded,
                        color: const Color(0xFF975208),
                        fondo: const Color(0xFFFFF0D8),
                        vertical: vertical,
                        abrir: widget.alAbrirIncidencias,
                      ),
                      _construirTarjeta(
                        clave: const ValueKey('contador_perfil_animales'),
                        titulo: 'Animales',
                        cantidad: datos?.animales,
                        icono: Icons.pets_rounded,
                        color: const Color(0xFF326A99),
                        fondo: const Color(0xFFE2EDF8),
                        vertical: vertical,
                        abrir: widget.alAbrirAnimales,
                      ),
                    ];
                    if (vertical) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < tarjetas.length; i++) ...[
                            if (i > 0) const SizedBox(height: 8),
                            tarjetas[i],
                          ],
                        ],
                      );
                    }
                    return IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < tarjetas.length; i++) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Expanded(child: tarjetas[i]),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 8),
        const Text(
          'Se contabilizan únicamente tus registros y animales activos.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            color: TemaPatitas.colorTextoSecundario,
          ),
        ),
      ],
    );
  }

  Widget _construirTarjeta({
    required Key clave,
    required String titulo,
    required int? cantidad,
    required IconData icono,
    required Color color,
    required Color fondo,
    required bool vertical,
    required Future<void> Function() abrir,
  }) {
    final borde = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(color: color.withValues(alpha: 0.35)),
    );
    final contenido = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: vertical
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          cantidad?.toString() ?? '—',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
        Text(
          titulo,
          textAlign: vertical ? TextAlign.start : TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          alignment: vertical ? WrapAlignment.start : WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Text(
              'Ver historial',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
            Icon(Icons.arrow_forward_rounded, color: color, size: 16),
          ],
        ),
      ],
    );
    return Semantics(
      button: true,
      child: Material(
        color: fondo,
        shape: borde,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: clave,
          customBorder: borde,
          onTap: _abriendoRegistro ? null : () => _abrirRegistro(abrir),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            child: vertical
                ? Row(
                    children: [
                      Icon(icono, size: 28, color: color),
                      const SizedBox(width: 12),
                      Expanded(child: contenido),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icono, size: 28, color: color),
                      const SizedBox(height: 8),
                      contenido,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
