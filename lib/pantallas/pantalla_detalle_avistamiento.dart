import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../componentes/componentes_listados_patitas.dart';
import '../componentes/tarjeta_identificacion_fotografica.dart';
import '../componentes/tarjeta_validacion_campus.dart';
import '../modelos/avistamiento_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_rutas.dart';
import '../servicios/servicio_ubicacion_campus.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_ficha_animal.dart';
import 'pantalla_registro_avistamiento.dart';
import 'vista_mapa_campus.dart';

class PantallaDetalleAvistamiento extends StatefulWidget {
  final AvistamientoModelo avistamiento;
  final PerfilUsuarioModelo perfil;
  final TileProvider? proveedorTeselasMapa;
  final bool soloConsulta;

  const PantallaDetalleAvistamiento({
    super.key,
    required this.avistamiento,
    required this.perfil,
    this.proveedorTeselasMapa,
    this.soloConsulta = false,
  });

  @override
  State<PantallaDetalleAvistamiento> createState() =>
      _EstadoDetalleAvistamiento();
}

class _EstadoDetalleAvistamiento extends State<PantallaDetalleAvistamiento> {
  late AvistamientoModelo _reporte;
  bool _cargando = false;
  bool _calculandoRuta = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reporte = widget.avistamiento;
  }

  Future<void> _completarFoto() async {
    if (widget.soloConsulta) return;
    if (_cargando) return;
    setState(() => _cargando = true);
    final confirmado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PantallaRegistroAvistamiento(
          perfil: widget.perfil,
          avistamientoPendiente: _reporte,
        ),
      ),
    );
    if (!mounted) return;
    if (confirmado == true) {
      Navigator.pop(context);
      return;
    }
    setState(() => _cargando = false);
  }

  Future<void> _abrirFicha() async {
    if (_cargando) return;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final animal = await ServicioAnimales.proveedor.obtener(
        _reporte.idAnimal,
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PantallaFichaAnimal(
            animal: animal,
            perfil: widget.perfil,
            recargarAlIniciar: false,
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = ServicioAnimales.mensajeError(error));
      }
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _trazarRutaAvistamiento() async {
    if (_calculandoRuta) return;

    if (!_reporte.tieneCoordenadasValidas) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Este avistamiento no cuenta con coordenadas válidas para trazar una ruta.',
          ),
        ),
      );
      return;
    }

    setState(() => _calculandoRuta = true);

    try {
      final resultadoUbicacion =
          await ServicioUbicacionCampus.solicitarUbicacionActual();

      if (!mounted) return;

      if (!resultadoUbicacion.exito || resultadoUbicacion.ubicacion == null) {
        final mensaje =
            resultadoUbicacion.mensajeError ??
            'No se pudo obtener tu ubicación actual para calcular la ruta.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(mensaje),
            backgroundColor: Colors.red.shade700,
          ),
        );
        return;
      }

      final origen = resultadoUbicacion.ubicacion!.coordenadas;
      final destino = LatLng(_reporte.latitud, _reporte.longitud);

      final ruta = await ServicioRutas.calcular(
        origen: origen,
        destino: destino,
      );

      if (!mounted) return;

      setState(() => _calculandoRuta = false);

      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text('Ruta hacia ${_reporte.nombreAnimal}')),
            body: VistaMapaCampus(
              perfil: widget.perfil,
              proveedorTeselas: widget.proveedorTeselasMapa,
              rutaInicial: ruta,
              nombreAnimalRuta: _reporte.nombreAnimal,
              detalleAvistamientoRuta:
                  '${_reporte.fechaVisible} (${_reporte.coordenadas})',
              avistamientoRuta: _reporte,
            ),
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No se pudo trazar la ruta: ${ServicioRutas.mensajeError(error)}',
          ),
          backgroundColor: Colors.red.shade700,
        ),
      );
    } finally {
      if (mounted && _calculandoRuta) {
        setState(() => _calculandoRuta = false);
      }
    }
  }

  Widget _tarjeta(List<Widget> contenido) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: EstiloListadoPatitas.borde, width: 1.2),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: contenido,
    ),
  );

  Widget _titulo(IconData icono, String texto) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icono, color: TemaPatitas.colorMarronOscuro, size: 22),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          texto,
          style: const TextStyle(
            color: TemaPatitas.colorMarronOscuro,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ],
  );

  Widget _foto(String url) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: ColoredBox(
      color: TemaPatitas.colorCremaCampo,
      child: Image.network(
        url,
        fit: BoxFit.contain,
        errorBuilder: (_, error, traza) => const Center(
          child: Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'La fotografía no se pudo cargar.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
        semanticLabel: 'Fotografía del avistamiento',
      ),
    ),
  );

  Future<void> _ampliarFoto(String url) => showDialog<void>(
    context: context,
    builder: (contexto) => Dialog(
      backgroundColor: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: InteractiveViewer(child: _foto(url))),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.pop(contexto),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _encabezado(AvistamientoModelo reporte) {
    final tieneFoto = reporte.urlFotografia?.isNotEmpty ?? false;
    final informacion = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          reporte.nombreAnimal,
          style: const TextStyle(
            color: TemaPatitas.colorMarronOscuro,
            fontSize: 23,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        DatoListadoPatitas(
          icono: Icons.calendar_today_outlined,
          colorIcono: EstiloListadoPatitas.naranja,
          texto: 'Avistado: ${reporte.fechaVisible}',
          destacado: true,
        ),
        if (reporte.sedeDetectada != null) ...[
          const SizedBox(height: 5),
          DatoListadoPatitas(
            icono: Icons.location_on_outlined,
            colorIcono: EstiloListadoPatitas.naranja,
            texto: reporte.sedeDetectada!,
          ),
        ],
      ],
    );
    if (!tieneFoto) {
      return _tarjeta([
        informacion,
        const SizedBox(height: 10),
        const DatoListadoPatitas(
          icono: Icons.image_not_supported_outlined,
          colorIcono: TemaPatitas.colorTextoSecundario,
          texto: 'Fotografía pendiente de confirmación.',
        ),
        if (reporte.idUsuario == widget.perfil.idUsuario) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _cargando ? null : _completarFoto,
            icon: const Icon(Icons.add_a_photo_outlined),
            label: const Text('Completar foto pendiente'),
          ),
        ],
      ]);
    }
    final url = reporte.urlFotografia!;
    return _tarjeta([
      LayoutBuilder(
        builder: (context, limites) {
          final apilar =
              limites.maxWidth < 345 ||
              MediaQuery.textScalerOf(context).scale(14) > 19;
          final foto = SizedBox(
            width: apilar ? double.infinity : limites.maxWidth * 0.43,
            height: apilar ? 200 : 156,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _foto(url),
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: IconButton(
                    tooltip: 'Ampliar fotografía',
                    onPressed: () => _ampliarFoto(url),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xB31F2937),
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.fullscreen),
                  ),
                ),
              ],
            ),
          );
          return apilar
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [foto, const SizedBox(height: 12), informacion],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    foto,
                    const SizedBox(width: 12),
                    Expanded(child: informacion),
                  ],
                );
        },
      ),
    ]);
  }

  Widget _ubicacion(AvistamientoModelo reporte) => _tarjeta([
    _titulo(Icons.location_on_outlined, 'Ubicación del avistamiento'),
    const SizedBox(height: 10),
    TarjetaValidacionCampus(
      dentroCampus: reporte.dentroCampus,
      sedeDetectada: reporte.sedeDetectada,
      zonaDetectada: reporte.zonaDetectada,
      fueraZonaHabitual: reporte.fueraZonaHabitual,
      zonaHabitualReferencia: reporte.zonaHabitualReferencia,
      presentacionDetalle: true,
    ),
    if (reporte.tieneCoordenadasValidas) ...[
      const SizedBox(height: 12),
      OutlinedButton.icon(
        key: const ValueKey('como_llegar_detalle_avistamiento'),
        onPressed: _calculandoRuta ? null : _trazarRutaAvistamiento,
        style: OutlinedButton.styleFrom(
          foregroundColor: TemaPatitas.colorVerdeEsmeralda,
          backgroundColor: TemaPatitas.colorVerdeClaro,
          minimumSize: const Size(0, 48),
          side: const BorderSide(color: TemaPatitas.colorVerdeEsmeralda),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: _calculandoRuta
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.directions_walk_rounded),
        label: Text(_calculandoRuta ? 'Calculando ruta…' : 'Cómo llegar'),
      ),
    ],
    const SizedBox(height: 10),
    DecoratedBox(
      decoration: BoxDecoration(
        color: EstiloListadoPatitas.crema,
        border: Border.all(color: EstiloListadoPatitas.borde),
        borderRadius: BorderRadius.circular(14),
      ),
      child: ExpansionTile(
        key: const ValueKey('datos_tecnicos_avistamiento'),
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        textColor: TemaPatitas.colorMarronOscuro,
        collapsedTextColor: TemaPatitas.colorMarronOscuro,
        iconColor: TemaPatitas.colorMarronOscuro,
        collapsedIconColor: TemaPatitas.colorMarronOscuro,
        leading: const Icon(
          Icons.settings_outlined,
          color: EstiloListadoPatitas.naranja,
        ),
        title: const Text(
          'Datos técnicos del reporte',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Coordenadas del reporte: ${reporte.coordenadas}'),
          if (reporte.precisionMetros != null) ...[
            const SizedBox(height: 6),
            Text(
              'Precisión registrada: ±${reporte.precisionMetros!.toStringAsFixed(1)} m',
            ),
          ],
          const SizedBox(height: 8),
          Text(
            TarjetaValidacionCampus.explicacionTecnica(reporte.dentroCampus),
          ),
          const SizedBox(height: 6),
          const Text(
            'La sede y el sector corresponden a la coordenada registrada. La comparación queda pendiente cuando no existe una zona habitual de referencia para ese reporte.',
          ),
        ],
      ),
    ),
  ]);

  @override
  Widget build(BuildContext context) {
    final reporte = _reporte;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Detalle del avistamiento'),
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: TemaPatitas.colorMarronOscuro,
      ),
      body: FondoListadoPatitas(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _encabezado(reporte),
                const SizedBox(height: 12),
                _ubicacion(reporte),
                const SizedBox(height: 12),
                _tarjeta([
                  _titulo(
                    Icons.chat_bubble_outline,
                    'Observaciones del reporte',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    reporte.observaciones.isEmpty
                        ? 'Sin observaciones adicionales.'
                        : reporte.observaciones,
                  ),
                ]),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE4F2FC),
                    border: Border.all(color: const Color(0xFF9FCDEE)),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, color: Color(0xFF164E83)),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'La ubicación corresponde al momento del avistamiento, no a la posición actual del animal.',
                          style: TextStyle(color: Color(0xFF164E83)),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.perfil.activo &&
                    reporte.idUsuario == widget.perfil.idUsuario &&
                    (reporte.urlFotografia?.isNotEmpty ?? false)) ...[
                  const SizedBox(height: 12),
                  TarjetaIdentificacionFotografica(
                    idAvistamiento: reporte.id,
                    alConfirmar: (actualizado) =>
                        setState(() => _reporte = actualizado),
                  ),
                ],
                if (_error != null)
                  Text(_error!, style: const TextStyle(color: Colors.red)),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _cargando ? null : _abrirFicha,
                  style: FilledButton.styleFrom(
                    backgroundColor: EstiloListadoPatitas.naranja,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.pets),
                  label: Text(
                    _cargando ? 'Consultando…' : 'Abrir ficha del animal',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
