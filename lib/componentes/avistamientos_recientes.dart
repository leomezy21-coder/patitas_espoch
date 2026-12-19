import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../modelos/avistamiento_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../pantallas/pantalla_detalle_avistamiento.dart';
import '../pantallas/vista_mapa_campus.dart';
import '../servicios/servicio_avistamientos.dart';
import '../servicios/servicio_rutas.dart';
import '../servicios/servicio_ubicacion_campus.dart';
import '../tema/tema_patitas.dart';

/// Consulta remota reutilizada por Inicio, Mapa e historial por animal.
class AvistamientosRecientes extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final String? idAnimal;
  final int limite;
  final int maximoVisible;
  final bool estiloInicio;
  final String titulo;
  final bool mostrarAccionRuta;
  final String? idAvistamientoDestino;
  final String descripcionTarjetas;
  final String avisoTarjetas;
  final ValueChanged<List<AvistamientoModelo>>? alCargar;
  final TileProvider? proveedorTeselasMapa;

  const AvistamientosRecientes({
    super.key,
    required this.perfil,
    this.idAnimal,
    this.limite = 5,
    this.maximoVisible = 5,
    this.estiloInicio = false,
    this.titulo = 'Últimos Avistamientos',
    this.mostrarAccionRuta = true,
    this.idAvistamientoDestino,
    this.descripcionTarjetas =
        'Descubre dónde fueron vistos nuestros amigos del campus.',
    this.avisoTarjetas = 'Observaciones fechadas de la comunidad; no son posiciones en tiempo real.',
    this.alCargar,
    this.proveedorTeselasMapa,
  });

  @override
  State<AvistamientosRecientes> createState() =>
      _EstadoAvistamientosRecientes();
}

class _EstadoAvistamientosRecientes extends State<AvistamientosRecientes> {
  List<AvistamientoModelo> _lista = [];
  String? _error;
  bool _cargando = true;
  int _consulta = 0;
  String? _idCalculandoRuta;
  bool _expandido = false;

  @override
  void initState() {
    super.initState();
    ServicioAvistamientos.cambios.addListener(_cargar);
    _cargar();
  }

  @override
  void didUpdateWidget(covariant AvistamientosRecientes anterior) {
    super.didUpdateWidget(anterior);
    if (anterior.idAnimal != widget.idAnimal ||
        anterior.perfil.idUsuario != widget.perfil.idUsuario) {
      _expandido = false;
      _cargar();
    }
  }

  @override
  void dispose() {
    ServicioAvistamientos.cambios.removeListener(_cargar);
    super.dispose();
  }

  Future<void> _cargar() async {
    final consulta = ++_consulta;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final lista = await ServicioAvistamientos.proveedor.listar(
        idAnimal: widget.idAnimal,
        limite: widget.limite,
      );
      if (!mounted || consulta != _consulta) return;
      setState(() => _lista = lista);
      widget.alCargar?.call(lista);
    } catch (error) {
      if (!mounted || consulta != _consulta) return;
      setState(() {
        _lista = [];
        _error = ServicioAvistamientos.mensajeError(error);
      });
      widget.alCargar?.call([]);
    } finally {
      if (mounted && consulta == _consulta) setState(() => _cargando = false);
    }
  }

  Future<void> _trazarRutaAvistamiento(AvistamientoModelo reporte) async {
    if (_idCalculandoRuta != null) return;

    if (!reporte.tieneCoordenadasValidas) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Este avistamiento no cuenta con coordenadas válidas para trazar una ruta.',
          ),
        ),
      );
      return;
    }

    setState(() => _idCalculandoRuta = reporte.id);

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
      final destino = LatLng(reporte.latitud, reporte.longitud);

      final ruta = await ServicioRutas.calcular(
        origen: origen,
        destino: destino,
      );

      if (!mounted) return;

      setState(() => _idCalculandoRuta = null);

      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: Text('Ruta hacia ${reporte.nombreAnimal}')),
            body: VistaMapaCampus(
              perfil: widget.perfil,
              proveedorTeselas: widget.proveedorTeselasMapa,
              rutaInicial: ruta,
              nombreAnimalRuta: reporte.nombreAnimal,
              detalleAvistamientoRuta:
                  '${reporte.fechaVisible} (${reporte.coordenadas})',
              avistamientoRuta: reporte,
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
      if (mounted && _idCalculandoRuta != null) {
        setState(() => _idCalculandoRuta = null);
      }
    }
  }

  Widget _datoInicio(IconData icono, String texto) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icono, size: 18, color: const Color(0xFFB84705)),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          texto,
          style: const TextStyle(
            fontSize: 14,
            color: TemaPatitas.colorTextoSecundario,
          ),
        ),
      ),
    ],
  );

  String _fechaInicio(AvistamientoModelo reporte) {
    final fecha = reporte.fecha.toLocal();
    const meses = [
      'ene.',
      'feb.',
      'mar.',
      'abr.',
      'may.',
      'jun.',
      'jul.',
      'ago.',
      'sept.',
      'oct.',
      'nov.',
      'dic.',
    ];
    String dos(int valor) => valor.toString().padLeft(2, '0');
    return '${fecha.day} ${meses[fecha.month - 1]} ${fecha.year} · '
        '${dos(fecha.hour)}:${dos(fecha.minute)}';
  }

  String _sectorInicio(AvistamientoModelo reporte) {
    final sede = reporte.sedeDetectada?.trim() ?? '';
    final zona = reporte.zonaDetectada?.trim() ?? '';
    if (sede.isNotEmpty && zona.isNotEmpty) {
      return '$sede · $zona';
    }
    if (zona.isNotEmpty) {
      return zona;
    }
    if (sede.isNotEmpty) {
      return sede;
    }
    return 'Sin sector registrado';
  }

  Widget _fotoInicio(AvistamientoModelo reporte) {
    final uri = Uri.tryParse(reporte.urlFotografia?.trim() ?? '');
    const alternativa = Center(
      child: Icon(
        Icons.pets_rounded,
        size: 32,
        color: TemaPatitas.colorVerdeEsmeralda,
      ),
    );
    final valida =
        uri != null &&
        uri.host.isNotEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http');
    return Semantics(
      image: true,
      label: valida
          ? 'Fotografía del avistamiento'
          : 'Sin fotografía del avistamiento',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 84,
          height: 84,
          child: ColoredBox(
            color: TemaPatitas.colorVerdeClaro,
            child: valida
                ? Image.network(
                    uri.toString(),
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) => alternativa,
                    loadingBuilder: (_, imagen, avance) =>
                        avance == null ? imagen : alternativa,
                  )
                : alternativa,
          ),
        ),
      ),
    );
  }

  void _abrirDetalleInicio(AvistamientoModelo reporte) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PantallaDetalleAvistamiento(
          avistamiento: reporte,
          perfil: widget.perfil,
          proveedorTeselasMapa: widget.proveedorTeselasMapa,
        ),
      ),
    );
  }

  Widget _tarjetaInicio(AvistamientoModelo reporte) => Container(
    key: ValueKey('avistamiento_${reporte.id}'),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFF1C99E)),
    ),
    child: LayoutBuilder(
      builder: (context, limites) {
        final texto = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              reporte.nombreAnimal,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: TemaPatitas.colorMarronOscuro,
              ),
            ),
            const SizedBox(height: 5),
            _datoInicio(Icons.calendar_today_outlined, _fechaInicio(reporte)),
            const SizedBox(height: 5),
            _datoInicio(Icons.location_on_outlined, _sectorInicio(reporte)),
            if (widget.idAvistamientoDestino == reporte.id) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: TemaPatitas.colorVerdeClaro,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.flag_rounded,
                      size: 16,
                      color: TemaPatitas.colorVerdeEsmeralda,
                    ),
                    SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Avistamiento de destino',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: TemaPatitas.colorVerdeEsmeralda,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
        final detalle = OutlinedButton.icon(
          key: ValueKey('detalle_avistamiento_${reporte.id}'),
          onPressed: () => _abrirDetalleInicio(reporte),
          icon: const Icon(Icons.find_in_page_outlined, size: 19),
          label: const Text('Ver detalle', textAlign: TextAlign.center),
          style: OutlinedButton.styleFrom(
            foregroundColor: TemaPatitas.colorVerdeEsmeralda,
            backgroundColor: TemaPatitas.colorVerdeClaro,
            side: const BorderSide(color: TemaPatitas.colorVerdeEsmeralda),
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        );
        final ruta = FilledButton.icon(
          key: ValueKey('como_llegar_avistamiento_${reporte.id}'),
          onPressed: _idCalculandoRuta != null
              ? null
              : () => _trazarRutaAvistamiento(reporte),
          icon: _idCalculandoRuta == reporte.id
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.directions_walk_rounded, size: 19),
          label: Text(
            _idCalculandoRuta == reporte.id
                ? 'Calculando ruta…'
                : 'Cómo llegar',
            textAlign: TextAlign.center,
          ),
          style: FilledButton.styleFrom(
            backgroundColor: TemaPatitas.colorVerdeEsmeralda,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        );
        final apilado =
            limites.maxWidth < 240 ||
            MediaQuery.textScalerOf(context).scale(1) > 1.4;
        final accionesEnFila = limites.maxWidth >= 300 && !apilado;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (apilado) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: _fotoInicio(reporte),
              ),
              const SizedBox(height: 8),
              texto,
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _fotoInicio(reporte),
                  const SizedBox(width: 12),
                  Expanded(child: texto),
                ],
              ),
            const SizedBox(height: 10),
            if (!widget.mostrarAccionRuta || !reporte.tieneCoordenadasValidas)
              detalle
            else if (accionesEnFila)
              Row(
                children: [
                  Expanded(child: detalle),
                  const SizedBox(width: 8),
                  Expanded(child: ruta),
                ],
              )
            else ...[
              detalle,
              const SizedBox(height: 8),
              ruta,
            ],
          ],
        );
      },
    ),
  );

  Widget _construirInicio() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: TemaPatitas.colorVerdeClaro,
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Icon(
              Icons.pets_rounded,
              color: TemaPatitas.colorVerdeEsmeralda,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.titulo,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  widget.descripcionTarjetas,
                  style: const TextStyle(
                    fontSize: 14,
                    color: TemaPatitas.colorTextoSecundario,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Actualizar avistamientos',
            onPressed: _cargando ? null : _cargar,
            color: TemaPatitas.colorVerdeEsmeralda,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (_cargando)
        const LinearProgressIndicator()
      else if (_error != null) ...[
        Text(_error!),
        TextButton(
          onPressed: _cargar,
          child: const Text('Reintentar avistamientos'),
        ),
      ] else if (_lista.isEmpty)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text('No hay avistamientos registrados disponibles.'),
        )
      else ...[
        for (final reporte in _lista.take(
          _expandido ? _lista.length : widget.maximoVisible,
        )) ...[_tarjetaInicio(reporte), const SizedBox(height: 12)],
        if (_lista.length > widget.maximoVisible)
          OutlinedButton.icon(
            key: const ValueKey('alternar_avistamientos_inicio'),
            onPressed: () => setState(() => _expandido = !_expandido),
            icon: Icon(_expandido ? Icons.expand_less : Icons.expand_more),
            label: Text(
              _expandido ? 'Ver menos avistamientos' : 'Ver más avistamientos',
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              foregroundColor: TemaPatitas.colorVerdeEsmeralda,
            ),
          ),
      ],
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFE1F0FC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFA8D5F5)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.info_outline, color: Color(0xFF164B80), size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.avisoTarjetas,
                style: const TextStyle(fontSize: 14, color: Color(0xFF164B80)),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => widget.estiloInicio
      ? _construirInicio()
      : Card(
          margin: widget.estiloInicio ? EdgeInsets.zero : null,
          elevation: widget.estiloInicio ? 0 : null,
          shape: widget.estiloInicio
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: const BorderSide(color: TemaPatitas.colorBordeCampo),
                )
              : null,
          child: Padding(
            padding: EdgeInsets.all(widget.estiloInicio ? 14 : 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.titulo,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: widget.estiloInicio
                              ? TemaPatitas.colorMarronOscuro
                              : null,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Actualizar avistamientos',
                      onPressed: _cargando ? null : _cargar,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                if (_cargando)
                  const LinearProgressIndicator()
                else if (_error != null) ...[
                  Text(_error!),
                  TextButton(
                    onPressed: _cargar,
                    child: const Text('Reintentar avistamientos'),
                  ),
                ] else if (_lista.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text(
                      'No hay avistamientos registrados disponibles.',
                    ),
                  )
                else
                  ..._lista
                      .take(widget.maximoVisible)
                      .map(
                        (reporte) => Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ListTile(
                              key: ValueKey('avistamiento_${reporte.id}'),
                              contentPadding: EdgeInsets.zero,
                              leading: widget.estiloInicio
                                  ? Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: TemaPatitas.colorVerdeClaro,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: const Icon(
                                        Icons.location_on_outlined,
                                        color: TemaPatitas.colorVerdeEsmeralda,
                                      ),
                                    )
                                  : const Icon(Icons.location_on_outlined),
                              title: Text(
                                reporte.nombreAnimal,
                                style: widget.estiloInicio
                                    ? const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: TemaPatitas.colorMarronOscuro,
                                      )
                                    : null,
                              ),
                              subtitle: Text(
                                '${reporte.fechaVisible}\n${reporte.coordenadas}${reporte.urlFotografia == null ? '\nFoto pendiente' : ''}',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => PantallaDetalleAvistamiento(
                                    avistamiento: reporte,
                                    perfil: widget.perfil,
                                    proveedorTeselasMapa:
                                        widget.proveedorTeselasMapa,
                                  ),
                                ),
                              ),
                            ),
                            if (widget.mostrarAccionRuta &&
                                reporte.tieneCoordenadasValidas)
                              Padding(
                                padding: EdgeInsets.only(
                                  left: widget.estiloInicio ? 0 : 36,
                                  right: widget.estiloInicio ? 0 : 4,
                                  bottom: widget.estiloInicio ? 10 : 8,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: OutlinedButton.icon(
                                    key: ValueKey(
                                      'como_llegar_avistamiento_${reporte.id}',
                                    ),
                                    onPressed: _idCalculandoRuta != null
                                        ? null
                                        : () =>
                                              _trazarRutaAvistamiento(reporte),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor:
                                          TemaPatitas.colorVerdeEsmeralda,
                                      side: const BorderSide(
                                        color: TemaPatitas.colorVerdeEsmeralda,
                                      ),
                                      minimumSize: widget.estiloInicio
                                          ? const Size(double.infinity, 48)
                                          : null,
                                      visualDensity: widget.estiloInicio
                                          ? VisualDensity.standard
                                          : VisualDensity.compact,
                                    ),
                                    icon: _idCalculandoRuta == reporte.id
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.directions_walk_rounded,
                                            size: 18,
                                          ),
                                    label: Text(
                                      _idCalculandoRuta == reporte.id
                                          ? 'Calculando ruta…'
                                          : 'Cómo llegar',
                                    ),
                                  ),
                                ),
                              ),
                            Divider(height: widget.estiloInicio ? 16 : 1),
                          ],
                        ),
                      ),
                SizedBox(height: widget.estiloInicio ? 8 : 6),
                if (widget.estiloInicio)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: TemaPatitas.colorVerdeClaro,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline,
                          color: TemaPatitas.colorVerdeEsmeralda,
                          size: 20,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Observaciones fechadas de la comunidad; no son posiciones en tiempo real.',
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.35,
                              color: TemaPatitas.colorTextoSecundario,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  const Text(
                    'Observaciones fechadas de la comunidad; no son posiciones en tiempo real.',
                    style: TextStyle(fontSize: 12),
                  ),
              ],
            ),
          ),
        );
}
