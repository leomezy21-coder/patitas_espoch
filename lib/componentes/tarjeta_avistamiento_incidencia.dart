import 'package:flutter/material.dart';

import '../modelos/avistamiento_modelo.dart';
import '../modelos/incidencia_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../pantallas/pantalla_detalle_avistamiento.dart';
import '../servicios/servicio_avistamientos.dart';
import '../tema/tema_patitas.dart';

class TarjetaAvistamientoIncidencia extends StatefulWidget {
  final IncidenciaModelo incidencia;
  final PerfilUsuarioModelo perfil;
  final bool estiloPersonal;

  const TarjetaAvistamientoIncidencia({
    super.key,
    required this.incidencia,
    required this.perfil,
    this.estiloPersonal = false,
  });

  @override
  State<TarjetaAvistamientoIncidencia> createState() =>
      _TarjetaAvistamientoIncidenciaEstado();
}

class _TarjetaAvistamientoIncidenciaEstado
    extends State<TarjetaAvistamientoIncidencia> {
  late Future<AvistamientoModelo?> _consulta;

  bool get _tieneAsociado => widget.incidencia.tieneAvistamientoAsociado;

  // SQL 119 garantiza un origen de incidencia cuando una alerta
  // automatica de geocerca no tiene avistamiento asociado.
  bool get _procedeDeIncidencia =>
      widget.incidencia.generadaAutomaticamente &&
      widget.incidencia.tipo == TipoIncidencia.fueraZona &&
      !_tieneAsociado;

  @override
  void initState() {
    super.initState();
    _consulta = _consultar();
  }

  @override
  void didUpdateWidget(covariant TarjetaAvistamientoIncidencia oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.incidencia.id != widget.incidencia.id ||
        oldWidget.incidencia.idAnimal != widget.incidencia.idAnimal ||
        oldWidget.incidencia.idAvistamiento !=
            widget.incidencia.idAvistamiento ||
        oldWidget.incidencia.generadaAutomaticamente !=
            widget.incidencia.generadaAutomaticamente ||
        oldWidget.incidencia.tipo != widget.incidencia.tipo ||
        oldWidget.perfil.idUsuario != widget.perfil.idUsuario ||
        oldWidget.perfil.activo != widget.perfil.activo ||
        oldWidget.perfil.rolActivo != widget.perfil.rolActivo) {
      _consulta = _consultar();
    }
  }

  Future<AvistamientoModelo?> _consultar() async {
    if (!widget.perfil.activo) {
      throw const ErrorAvistamientos(
        'Tu cuenta no tiene acceso a los avistamientos.',
      );
    }

    final idAnimal = widget.incidencia.idAnimal;
    final idAvistamiento = widget.incidencia.idAvistamiento?.trim();

    if (idAvistamiento != null && idAvistamiento.isNotEmpty) {
      final reporte = await ServicioAvistamientos.proveedor.obtenerPorId(
        idAvistamiento,
      );

      if (reporte.id != idAvistamiento || reporte.idAnimal != idAnimal) {
        throw const ErrorAvistamientos(
          'El avistamiento no corresponde a esta incidencia.',
        );
      }

      return reporte;
    }

    if (_procedeDeIncidencia) {
      return null;
    }

    // Otras incidencias automaticas requieren avistamiento.
    if (widget.incidencia.generadaAutomaticamente) {
      throw const ErrorAvistamientos(
        'La incidencia automática no tiene un avistamiento asociado.',
      );
    }

    // Para incidencias manuales sin relacion,
    // mostrar el ultimo reporte como referencia.
    final reportes = await ServicioAvistamientos.proveedor.listar(
      idAnimal: idAnimal,
      limite: 1,
    );

    if (reportes.isEmpty) {
      return null;
    }

    final reporte = reportes.first;

    if (reporte.idAnimal != idAnimal) {
      throw const ErrorAvistamientos(
        'El avistamiento no corresponde al animal.',
      );
    }

    return reporte;
  }

  void _reintentar() {
    setState(() {
      _consulta = _consultar();
    });
  }

  Future<void> _abrirAvistamiento(AvistamientoModelo avistamiento) async {
    if (!widget.perfil.activo) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PantallaDetalleAvistamiento(
          avistamiento: avistamiento,
          perfil: widget.perfil,
          soloConsulta: true,
        ),
      ),
    );
  }

  Widget _fotografia(AvistamientoModelo reporte) {
    final url = reporte.urlFotografia?.trim();

    if (url == null || url.isEmpty) {
      return _imagenAlternativa();
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        url,
        width: 76,
        height: 76,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _imagenAlternativa(),
      ),
    );
  }

  Widget _imagenAlternativa() {
    return Container(
      width: 76,
      height: 76,
      decoration: BoxDecoration(
        color: const Color(0xFFF5F0E7),
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Icon(
        Icons.pets_rounded,
        color: TemaPatitas.colorMarronOscuro,
        size: 30,
      ),
    );
  }

  String _fechaPersonal(DateTime fecha) {
    final local = fecha.toLocal();
    const meses = [
      'ene.',
      'feb.',
      'mar.',
      'abr.',
      'may.',
      'jun.',
      'jul.',
      'ago.',
      'sep.',
      'oct.',
      'nov.',
      'dic.',
    ];
    String dos(int valor) => valor.toString().padLeft(2, '0');
    return '${local.day} ${meses[local.month - 1]} ${local.year} · ${dos(local.hour)}:${dos(local.minute)}';
  }

  Widget _contenido(AvistamientoModelo reporte) {
    final colorZona = reporte.fueraZonaHabitual == true
        ? Colors.red.shade700
        : TemaPatitas.colorTextoSecundario;

    final String etiquetaZona;

    if (reporte.fueraZonaHabitual == true) {
      etiquetaZona = 'Fuera de su zona habitual';
    } else if (reporte.fueraZonaHabitual == false) {
      etiquetaZona = 'Dentro de su zona habitual';
    } else {
      etiquetaZona = 'Sin comparación de zona disponible';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _fotografia(reporte),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    reporte.nombreAnimal,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: TemaPatitas.colorMarronOscuro,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.estiloPersonal
                        ? _fechaPersonal(reporte.fecha)
                        : reporte.fechaVisible,
                    style: const TextStyle(
                      color: TemaPatitas.colorTextoSecundario,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    etiquetaZona,
                    style: TextStyle(
                      color: colorZona,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                  if (reporte.dentroCampus == false) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Fuera del campus',
                      style: TextStyle(
                        color: Colors.red.shade700,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  if (reporte.tieneCoordenadasValidas &&
                      !widget.estiloPersonal) ...[
                    const SizedBox(height: 4),
                    Text(
                      reporte.coordenadas,
                      style: const TextStyle(
                        fontSize: 11,
                        color: TemaPatitas.colorTextoSecundario,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const ValueKey('incidencia_ver_avistamiento'),
            onPressed: () => _abrirAvistamiento(reporte),
            icon: const Icon(Icons.visibility_outlined),
            label: const Text('Ver avistamiento'),
          ),
        ),

        const SizedBox(height: 6),

        const Text(
          'La ubicación corresponde al momento del reporte '
          'y no representa un seguimiento en tiempo real.',
          style: TextStyle(
            fontSize: 11,
            color: TemaPatitas.colorTextoSecundario,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFAF2),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFD0A2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _procedeDeIncidencia
                ? 'Incidencia de origen'
                : _tieneAsociado || widget.incidencia.generadaAutomaticamente
                ? 'Avistamiento asociado'
                : 'Último avistamiento del animal',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
          const SizedBox(height: 8),

          if (!_tieneAsociado &&
              !widget.incidencia.generadaAutomaticamente) ...[
            const Text(
              'Esta incidencia no tiene un avistamiento '
              'vinculado. El reporte se muestra únicamente '
              'como referencia de ubicación.',
              style: TextStyle(
                fontSize: 12,
                color: TemaPatitas.colorTextoSecundario,
              ),
            ),
            const SizedBox(height: 10),
          ],

          if (_procedeDeIncidencia && widget.perfil.activo)
            const Text(
              'Esta alerta se generó automáticamente a partir de '
              'una incidencia registrada fuera de la zona habitual. '
              'No requiere un avistamiento asociado.',
              style: TextStyle(
                fontSize: 12,
                color: TemaPatitas.colorTextoSecundario,
              ),
            )
          else
            FutureBuilder<AvistamientoModelo?>(
              future: _consulta,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.all(14),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }

                if (snapshot.hasError) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ServicioAvistamientos.mensajeError(snapshot.error!),
                        style: TextStyle(
                          color: Colors.red.shade700,
                          fontSize: 12,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _reintentar,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Reintentar'),
                      ),
                    ],
                  );
                }

                final reporte = snapshot.data;

                if (reporte == null) {
                  return const Text(
                    'No hay avistamientos disponibles '
                    'para este animal.',
                    style: TextStyle(
                      fontSize: 12,
                      color: TemaPatitas.colorTextoSecundario,
                    ),
                  );
                }

                return _contenido(reporte);
              },
            ),
        ],
      ),
    );
  }
}
