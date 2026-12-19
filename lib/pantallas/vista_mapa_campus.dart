import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../componentes/componentes_autenticacion_patitas.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_ubicacion_campus.dart';
import '../tema/tema_patitas.dart';
import '../componentes/avistamientos_recientes.dart';
import '../modelos/avistamiento_modelo.dart';
import '../modelos/geocerca_modelo.dart';
import '../servicios/servicio_geocercas.dart';
import 'pantalla_detalle_avistamiento.dart';
import '../componentes/componentes_listados_patitas.dart';
//openrouter
import '../servicios/servicio_rutas.dart';
import '../servicios/servicio_animales.dart';
import 'pantalla_ficha_animal.dart';

//fin openrouter
/// Vista interactiva del Mapa del Campus Matriz de la ESPOCH (Etapa 4).
///
/// Características principales:
/// - Muestra la cartografía de OpenStreetMap mediante `flutter_map` centrada
///   inicialmente en el Campus Matriz de la ESPOCH (Riobamba).
/// - Cumple la política de uso de teselas de OpenStreetMap: atribución visible
///   obligatoria (`© OpenStreetMap contributors (ODbL)`), identificador único
///   de aplicación (`ec.edu.espoch.patitas_espoch`) y sin descargas masivas.
/// - Permite consultar y recorrer el mapa libremente sin exigir permisos de
///   ubicación.
/// - Incluye el control "Mi ubicación" para solicitar bajo demanda la posición
///   puntual del teléfono mediante `Geolocator`, gestionando permisos,
///   servicio desactivado, tiempo de espera y errores sin seguimiento en
///   segundo plano.
/// - Consulta los reportes recientes y muestra el ultimo por animal.
///   Consulta los perímetros y sectores activos de Matriz y del área delimitada de Tunshi.
class VistaMapaCampus extends StatefulWidget {
  final PerfilUsuarioModelo perfil;

  //openrouter
  final RutaCalculada? rutaInicial;
  final String? nombreAnimalRuta;
  final String? detalleAvistamientoRuta;
  final AvistamientoModelo? avistamientoRuta;

  //fin openrouter

  /// Proveedor de teselas opcional (utilizado en pruebas de widgets para evitar
  /// solicitudes de red hacia servidores externos).
  final TileProvider? proveedorTeselas;

  /// Permite simular un estado inicial de fallo de carga de teselas en pruebas.
  final bool simularErrorInicialTeselas;

  const VistaMapaCampus({
    super.key,
    required this.perfil,
    this.proveedorTeselas,
    this.simularErrorInicialTeselas = false,

    //openrouter
    this.rutaInicial,
    this.nombreAnimalRuta,
    this.detalleAvistamientoRuta,
    this.avistamientoRuta,

    //fin openrouter
  });

  @override
  State<VistaMapaCampus> createState() => _VistaMapaCampusEstado();
}

class _VistaMapaCampusEstado extends State<VistaMapaCampus> {
  bool get _esModoRuta => widget.rutaInicial != null;
  late final MapController _controladorMapa;
  double _zoomActual = ServicioUbicacionCampus.zoomInicialCampus;
  int _versionCapaTeselas = 0;
  bool _errorCargaTeselas = false;

  List<AvistamientoModelo> _avistamientos = [];
  List<GeocercaModelo> _geocercas = [];
  String _sede = 'matriz';
  String? _errorGeocercas;
  bool _cargandoGeocercas = true;
  bool _mostrarSectores = true;
  GeocercaModelo? get _campusSeleccionado {
    for (final zona in _geocercas) {
      if (zona.esCampus && zona.sede == _sede) return zona;
    }
    return null;
  }

  LatLng get _centroSeleccionado {
    final centro = _campusSeleccionado?.centro;
    return centro == null
        ? ServicioUbicacionCampus.centroCampusMatriz
        : LatLng(centro.latitud, centro.longitud);
  }

  Future<void> _cargarGeocercas() async {
    setState(() {
      _cargandoGeocercas = true;
      _errorGeocercas = null;
    });
    try {
      final zonas = await ServicioGeocercas.proveedor.listar();
      if (mounted) setState(() => _geocercas = zonas);
    } catch (error) {
      if (mounted) {
        setState(() => _errorGeocercas = ServicioGeocercas.mensajeError(error));
      }
    } finally {
      if (mounted) setState(() => _cargandoGeocercas = false);
    }
  }

  // Paleta de presentación local; no altera el catálogo ni las geometrías.
  static const _coloresTunshi = <Color>[
    Color(0xFF377FC8),
    Color(0xFFE98A36),
    Color(0xFFD84F7F),
    Color(0xFF169D92),
    Color(0xFFD6A619),
    Color(0xFF659F47),
    Color(0xFF9560C4),
    Color(0xFF65B4DE),
    Color(0xFFAA7043),
    Color(0xFFD95150),
  ];

  List<GeocercaModelo> _sectoresDe(String sede) {
    final sectores = _geocercas
        .where((z) => !z.esCampus && z.sede == sede)
        .toList();
    if (sede == 'tunshi') {
      // Orden estable aun si el servidor cambia el orden de sus filas.
      int? numero(GeocercaModelo zona) {
        final coincidencia = RegExp(
          r'^T(\d+)$',
          caseSensitive: false,
        ).firstMatch(zona.codigo);
        return int.tryParse(coincidencia?.group(1) ?? '');
      }

      sectores.sort((a, b) {
        final na = numero(a);
        final nb = numero(b);
        if (na != null && nb != null && na != nb) return na.compareTo(nb);
        if (na != null && nb == null) return -1;
        if (na == null && nb != null) return 1;
        final codigo = a.codigo.compareTo(b.codigo);
        return codigo != 0 ? codigo : a.id.compareTo(b.id);
      });
    }
    return sectores;
  }

  Color _colorGeocerca(GeocercaModelo zona) {
    if (!zona.esCampus && zona.sede == 'tunshi') {
      final indice = _sectoresDe('tunshi').indexWhere((z) => z.id == zona.id);
      if (indice >= 0 && indice < _coloresTunshi.length) {
        return _coloresTunshi[indice];
      }
    }
    final valor = int.tryParse(zona.color.replaceFirst('#', ''), radix: 16);
    return Color(0xFF000000 | (valor ?? 0x17835B));
  }

  Widget _construirSelectorGeocercas() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_cargandoGeocercas) const LinearProgressIndicator(),
      if (_errorGeocercas != null) ...[
        Text(_errorGeocercas!),
        TextButton(
          onPressed: _cargarGeocercas,
          child: const Text('Reintentar geocercas'),
        ),
      ],
      if (!_cargandoGeocercas && _errorGeocercas == null && _geocercas.isEmpty)
        const Text('No hay geocercas activas disponibles.'),
      Wrap(
        spacing: 8,
        children: [
          for (final sede in ['matriz', 'tunshi'])
            ChoiceChip(
              key: ValueKey('sede_$sede'),
              label: Text(sede == 'matriz' ? 'Matriz' : 'Tunshi'),
              selected: _sede == sede,
              selectedColor: TemaPatitas.colorVerdeEsmeralda,
              backgroundColor: Colors.white,
              checkmarkColor: Colors.white,
              labelStyle: TextStyle(
                color: _sede == sede
                    ? Colors.white
                    : TemaPatitas.colorTextoPrincipal,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              onSelected: _geocercas.any((z) => z.esCampus && z.sede == sede)
                  ? (_) {
                      setState(() => _sede = sede);
                      _centrarEnCampusMatriz();
                    }
                  : null,
            ),
        ],
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Mostrar sectores'),
        value: _mostrarSectores,
        onChanged: (valor) => setState(() => _mostrarSectores = valor),
      ),
      if (_sede == 'tunshi')
        const Text(
          'Tunshi: únicamente el área delimitada en el trazado aprobado.',
        ),
    ],
  );
  Widget _construirBotonSectores() {
    final cantidad = _sectoresDe(_sede).length;
    return OutlinedButton.icon(
      key: const Key('boton_ver_sectores_mapa'),
      onPressed: _mostrarLeyendaSectores,
      icon: const Icon(Icons.layers_outlined, size: 20),
      label: Text('Ver sectores ($cantidad)'),
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: TemaPatitas.colorVerdeEsmeralda,
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
    );
  }

  Future<void> _mostrarLeyendaSectores() async {
    final sectores = _sectoresDe(_sede);
    final nombreCampus = _sede == 'matriz' ? 'Campus Matriz' : 'Tunshi';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (contexto) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(contexto).height * 0.72,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Icon(
                        Icons.layers_outlined,
                        color: TemaPatitas.colorNaranjaPrimario,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sectores de $nombreCampus',
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: TemaPatitas.colorMarronOscuro,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${sectores.length} ${sectores.length == 1 ? 'sector delimitado' : 'sectores delimitados'}',
                            style: const TextStyle(
                              color: TemaPatitas.colorTextoSecundario,
                            ),
                          ),
                          if (!_mostrarSectores)
                            const Text('Sectores ocultos en el mapa.'),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Cerrar sectores',
                      onPressed: () => Navigator.of(contexto).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  itemCount: sectores.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (contexto, indice) {
                    final zona = sectores[indice];
                    final codigo =
                        RegExp(
                          r'^[ST]\d+$',
                          caseSensitive: false,
                        ).hasMatch(zona.codigo)
                        ? '${zona.codigo} · '
                        : '';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            key: ValueKey('color_sector_${zona.id}'),
                            width: 20,
                            height: 20,
                            margin: const EdgeInsets.only(top: 2),
                            decoration: BoxDecoration(
                              color: _colorGeocerca(zona),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(color: Colors.black38),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '$codigo${zona.nombre}',
                              style: const TextStyle(
                                fontSize: 15,
                                color: TemaPatitas.colorTextoPrincipal,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Con texto grande, la acción va debajo del mapa para no tapar sus controles.
  bool get _leyendaFueraDelMapa =>
      MediaQuery.textScalerOf(context).scale(14) > 19 ||
      MediaQuery.sizeOf(context).width < 360;
  bool _historialRutaExpandido = false;
  bool _abriendoFichaRuta = false;
  bool _solicitandoUbicacion = false;
  UbicacionUsuarioCampus? _ubicacionUsuario;
  ResultadoUbicacionUsuario? _errorUbicacion;

  @override
  void initState() {
    super.initState();

    _controladorMapa = MapController();
    _errorCargaTeselas = widget.simularErrorInicialTeselas;
    _cargarGeocercas();

    // Configurar la ruta inicial de OpenRouteService.
    final ruta = widget.rutaInicial;

    if (ruta != null) {
      _ubicacionUsuario = UbicacionUsuarioCampus(
        latitud: ruta.origen.latitude,
        longitud: ruta.origen.longitude,
        fechaCaptura: DateTime.now(),
      );

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _enfocarRuta();
        }
      });
    }
  }
  //openrouter

  void _enfocarRuta() {
    final ruta = widget.rutaInicial;
    if (ruta == null || ruta.puntos.isEmpty) return;

    try {
      _controladorMapa.fitCamera(
        CameraFit.coordinates(
          coordinates: [ruta.origen, ...ruta.puntos, ruta.destino],
          padding: const EdgeInsets.all(35),
          maxZoom: 18,
        ),
      );
    } catch (_) {
      // Si el controlador aún no está acoplado al mapa, se ignora.
    }
  }

  //final openrouter
  @override
  void dispose() {
    _controladorMapa.dispose();
    super.dispose();
  }

  void _moverMapa(LatLng destino, double zoom) {
    final zoomAjustado = zoom.clamp(
      widget.rutaInicial == null ? ServicioUbicacionCampus.zoomMinimoMapa : 3.0,
      ServicioUbicacionCampus.zoomMaximoMapa,
    );

    _zoomActual = zoomAjustado;

    try {
      _controladorMapa.move(destino, zoomAjustado);
    } catch (_) {
      // Si el controlador aún no está acoplado
      // en el primer fotograma, se ignora.
    }
  }

  void _centrarEnCampusMatriz() {
    final zona = _campusSeleccionado;
    if (zona != null) {
      try {
        _controladorMapa.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(
              zona.anillos.first
                  .map((p) => LatLng(p.latitud, p.longitud))
                  .toList(),
            ),
            padding: const EdgeInsets.all(25),
          ),
        );
        return;
      } catch (_) {
        /* El controlador puede no estar acoplado todavía. */
      }
    }
    _moverMapa(_centroSeleccionado, ServicioUbicacionCampus.zoomInicialCampus);
  }

  void _centrarEnUbicacionUsuario() {
    final ubicacion = _ubicacionUsuario;
    if (ubicacion == null) return;
    _moverMapa(
      ubicacion.coordenadas,
      math.max(_zoomActual, ServicioUbicacionCampus.zoomInicialCampus),
    );
  }

  void _cambiarZoom(double delta) {
    LatLng centroActual = ServicioUbicacionCampus.centroCampusMatriz;
    try {
      centroActual = _controladorMapa.camera.center;
    } catch (_) {
      if (_ubicacionUsuario != null) {
        centroActual = _ubicacionUsuario!.coordenadas;
      }
    }
    _moverMapa(centroActual, _zoomActual + delta);
  }

  void _reintentarCargaTeselas() {
    setState(() {
      _errorCargaTeselas = false;
      _versionCapaTeselas++;
    });
  }

  Future<void> _solicitarMiUbicacion() async {
    if (_solicitandoUbicacion) return;

    setState(() {
      _solicitandoUbicacion = true;
      _errorUbicacion = null;
    });

    final resultado = await ServicioUbicacionCampus.solicitarUbicacionActual();
    if (!mounted) return;

    if (resultado.exito && resultado.ubicacion != null) {
      final ubicacion = resultado.ubicacion!;
      setState(() {
        _solicitandoUbicacion = false;
        _ubicacionUsuario = ubicacion;
        _errorUbicacion = null;
      });
      _moverMapa(
        ubicacion.coordenadas,
        math.max(_zoomActual, ServicioUbicacionCampus.zoomInicialCampus),
      );
      return;
    }

    setState(() {
      _solicitandoUbicacion = false;
      _errorUbicacion = resultado;
    });
  }

  Future<void> _abrirAjustesUbicacionDispositivo() async {
    final abierto = await ServicioUbicacionCampus.abrirAjustesUbicacion();
    if (!mounted || abierto) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Abre manualmente la configuración de ubicación de tu teléfono para activarla.',
        ),
      ),
    );
  }

  Future<void> _abrirAjustesPermisosAplicacion() async {
    final abierto = await ServicioUbicacionCampus.abrirAjustesAplicacion();
    if (!mounted || abierto) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Abre manualmente la información de la aplicación en Android para habilitar el permiso de ubicación.',
        ),
      ),
    );
  }

  String _tituloSegunTipoError(TipoErrorUbicacion? tipo) {
    switch (tipo) {
      case TipoErrorUbicacion.servicioDesactivado:
        return 'Ubicación del dispositivo desactivada';
      case TipoErrorUbicacion.permisoDenegado:
        return 'Permiso de ubicación no concedido';
      case TipoErrorUbicacion.permisoDenegadoPermanentemente:
        return 'Permiso denegado permanentemente';
      case TipoErrorUbicacion.tiempoEsperaAgotado:
        return 'Tiempo de espera agotado';
      case TipoErrorUbicacion.falloObtencion:
      case null:
        return 'No se pudo obtener la ubicación';
    }
  }

  @override
  Widget build(BuildContext context) {
    final contenido = SingleChildScrollView(
      key: const Key('lista_vista_mapa_campus'),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_esModoRuta) ...[
                _construirEncabezadoMapa(),
                const SizedBox(height: 12),
                _construirSelectorGeocercas(),
                const SizedBox(height: 12),
              ] else ...[
                _construirEncabezadoRuta(),
                const SizedBox(height: 12),
              ],

              _construirMarcoMapaInteractivo(),

              // Información de la ruta calculada por OpenRouteService
              if (_esModoRuta) ...[
                const SizedBox(height: 12),
                Card(
                  key: const Key('tarjeta_resumen_ruta_mapa'),
                  color: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: const BorderSide(color: TemaPatitas.colorBordeCampo),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Text(
                          widget.nombreAnimalRuta != null &&
                                  widget.nombreAnimalRuta!.trim().isNotEmpty
                              ? 'Ruta al avistamiento de ${widget.nombreAnimalRuta!.trim()}'
                              : 'Ruta al último avistamiento',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (widget.detalleAvistamientoRuta != null &&
                            widget.detalleAvistamientoRuta!
                                .trim()
                                .isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Avistamiento: ${widget.detalleAvistamientoRuta!.trim()}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: TemaPatitas.colorTextoSecundario,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _construirMetricaRuta(
                              Icons.route_rounded,
                              'Distancia: '
                              '${_formatearDistanciaRuta(widget.rutaInicial!.distanciaMetros)}',
                            ),
                            _construirMetricaRuta(
                              Icons.schedule_rounded,
                              'Tiempo estimado: '
                              '${_formatearDuracionRuta(widget.rutaInicial!.duracionSegundos)}',
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'La ruta conduce al último lugar reportado. '
                          'No representa la ubicación actual del animal.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: TemaPatitas.colorTextoSecundario,
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('boton_enfocar_ruta_mapa'),
                          style: estiloBotonSecundarioVerde(),
                          onPressed: _enfocarRuta,
                          icon: const Icon(Icons.route),
                          label: const Text('Enfocar ruta'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              if (_leyendaFueraDelMapa && _sectoresDe(_sede).isNotEmpty) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _construirBotonSectores(),
                ),
              ],

              // Mantener el aviso de errores de OpenStreetMap
              if (_errorCargaTeselas) ...[
                const SizedBox(height: 12),
                _construirBannerErrorTeselas(),
              ],

              const SizedBox(height: 14),
              _construirTarjetaControlUbicacion(),

              if (!_esModoRuta) ...[
                const SizedBox(height: 14),
                _construirTarjetaEstadoAvistamientos(),
              ] else if (widget.avistamientoRuta != null &&
                  widget.avistamientoRuta!.idAnimal.trim().isNotEmpty) ...[
                const SizedBox(height: 14),
                _construirHistorialRuta(),
                const SizedBox(height: 14),
                _construirBotonFichaRuta(),
              ],
            ],
          ), // Column
        ), // ConstrainedBox
      ), // Center
    ); // SingleChildScrollView

    return _esModoRuta ? FondoListadoPatitas(child: contenido) : contenido;
  }

  Future<void> _abrirFichaAnimalRuta() async {
    final idAnimal = widget.avistamientoRuta?.idAnimal.trim();

    if (_abriendoFichaRuta || idAnimal == null || idAnimal.isEmpty) {
      return;
    }

    setState(() => _abriendoFichaRuta = true);

    try {
      final animal = await ServicioAnimales.proveedor.obtener(idAnimal);

      if (!mounted) return;

      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => PantallaFichaAnimal(
            animal: animal,
            perfil: widget.perfil,
            recargarAlIniciar: false,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    } finally {
      if (mounted) {
        setState(() => _abriendoFichaRuta = false);
      }
    }
  }

  Widget _construirHistorialRuta() {
    final reporte = widget.avistamientoRuta;

    if (reporte == null || reporte.idAnimal.trim().isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      key: const Key('historial_individual_ruta'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: TemaPatitas.colorBordeCampo),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const Key('alternar_historial_ruta'),
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              setState(() {
                _historialRutaExpandido = !_historialRutaExpandido;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: TemaPatitas.colorVerdeClaro,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(
                      Icons.history_rounded,
                      color: TemaPatitas.colorVerdeEsmeralda,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Historial de avistamientos',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: TemaPatitas.colorMarronOscuro,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Consulta los reportes de este animal.',
                          style: TextStyle(
                            fontSize: 13,
                            color: TemaPatitas.colorTextoSecundario,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    _historialRutaExpandido
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: TemaPatitas.colorVerdeEsmeralda,
                  ),
                ],
              ),
            ),
          ),
          if (_historialRutaExpandido) ...[
            const Divider(height: 24),
            AvistamientosRecientes(
              key: ValueKey('historial_ruta_${reporte.idAnimal}'),
              perfil: widget.perfil,
              idAnimal: reporte.idAnimal,
              limite: 50,
              maximoVisible: 3,
              estiloInicio: true,
              titulo: 'Reportes recientes',
              mostrarAccionRuta: false,
              idAvistamientoDestino: reporte.id,
              descripcionTarjetas: 'Avistamientos registrados de este animal.',
              avisoTarjetas:
                  'Consultar otro avistamiento no modifica '
                  'el destino de la ruta actual.',
              proveedorTeselasMapa: widget.proveedorTeselas,
            ),
          ],
        ],
      ),
    );
  }

  Widget _construirBotonFichaRuta() {
    return OutlinedButton.icon(
      key: const Key('boton_ver_ficha_animal_ruta'),
      style: estiloBotonSecundarioVerde(),
      onPressed: _abriendoFichaRuta ? null : _abrirFichaAnimalRuta,
      icon: _abriendoFichaRuta
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.pets_rounded, size: 20),
      label: Text(
        _abriendoFichaRuta ? 'Cargando ficha…' : 'Ver ficha del animal',
      ),
    );
  }

  Widget _construirEncabezadoRuta() {
    final reporte = widget.avistamientoRuta;

    final nombre =
        reporte?.nombreAnimal ??
        widget.nombreAnimalRuta ??
        'Animal comunitario';

    final fotografia = reporte?.urlFotografia?.trim();
    final zona = reporte?.zonaDetectada?.trim();

    return Container(
      key: const Key('encabezado_ruta_animal'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: TemaPatitas.colorBordeCampo),
        boxShadow: const [
          BoxShadow(
            color: TemaPatitas.colorSombraCalida,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: Container(
              width: 76,
              height: 76,
              color: TemaPatitas.colorVerdeClaro,
              child: fotografia != null && fotografia.isNotEmpty
                  ? Image.network(
                      fotografia,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.pets_rounded,
                        size: 34,
                        color: TemaPatitas.colorVerdeEsmeralda,
                      ),
                    )
                  : const Icon(
                      Icons.pets_rounded,
                      size: 34,
                      color: TemaPatitas.colorVerdeEsmeralda,
                    ),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nombre,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 3),
                const Text(
                  'Avistamiento de destino',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: TemaPatitas.colorTextoSecundario,
                  ),
                ),
                if (reporte != null) ...[
                  const SizedBox(height: 5),
                  Text(
                    reporte.fechaVisible,
                    style: const TextStyle(
                      fontSize: 13,
                      color: TemaPatitas.colorTextoSecundario,
                    ),
                  ),
                  if (zona != null && zona.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      zona,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: TemaPatitas.colorVerdeEsmeralda,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  _construirIndicadorAntiguedad(reporte.fecha),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatearAntiguedadAvistamiento(DateTime fecha) {
    final antiguedad = DateTime.now().difference(fecha);

    if (antiguedad.isNegative) {
      return 'Fecha por verificar';
    }

    if (antiguedad.inMinutes < 1) {
      return 'Hace unos instantes';
    }

    if (antiguedad.inHours < 1) {
      final minutos = antiguedad.inMinutes;
      return 'Hace $minutos ${minutos == 1 ? 'minuto' : 'minutos'}';
    }

    if (antiguedad.inDays < 1) {
      final horas = antiguedad.inHours;
      return 'Hace $horas ${horas == 1 ? 'hora' : 'horas'}';
    }

    final dias = antiguedad.inDays;

    return 'Hace $dias ${dias == 1 ? 'día' : 'días'}';
  }

  Widget _construirIndicadorAntiguedad(DateTime fecha) {
    final antiguedad = DateTime.now().difference(fecha);

    final Color fondo;
    final Color texto;

    if (antiguedad.isNegative) {
      fondo = const Color(0xFFF1F1F1);
      texto = TemaPatitas.colorTextoSecundario;
    } else if (antiguedad.inHours < 24) {
      fondo = const Color(0xFFE4F7EC);
      texto = TemaPatitas.colorVerdeEsmeralda;
    } else if (antiguedad.inHours < 72) {
      fondo = const Color(0xFFFFF4CC);
      texto = const Color(0xFF795B00);
    } else {
      fondo = const Color(0xFFFFE4CC);
      texto = const Color(0xFF9A4100);
    }

    return _construirInsigniaInformativa(
      icono: Icons.schedule_rounded,
      texto: _formatearAntiguedadAvistamiento(fecha),
      colorFondo: fondo,
      colorTexto: texto,
    );
  }

  Widget _construirMetricaRuta(IconData icono, String texto) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: TemaPatitas.colorVerdeClaro,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icono, size: 20, color: TemaPatitas.colorVerdeEsmeralda),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              texto,
              style: const TextStyle(
                color: TemaPatitas.colorVerdeOscuro,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatearDistanciaRuta(double metros) {
    if (metros == 0) {
      return '0 m';
    }

    if (metros < 1) {
      return 'Menos de 1 m';
    }

    if (metros < 1000) {
      return '${metros.round()} m';
    }

    return '${(metros / 1000).toStringAsFixed(2)} km';
  }

  String _formatearDuracionRuta(double segundos) {
    if (segundos == 0) {
      return '0 min';
    }

    if (segundos < 60) {
      return 'Menos de 1 min';
    }

    final minutosTotales = (segundos / 60).round();
    final horas = minutosTotales ~/ 60;
    final minutos = minutosTotales % 60;

    if (horas == 0) {
      return '$minutos min';
    }

    if (minutos == 0) {
      return '$horas h';
    }

    return '$horas h $minutos min';
  }

  Widget _construirEncabezadoMapa() {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: TemaPatitas.colorBordeCampo.withValues(alpha: 0.85),
        ),
        boxShadow: const [
          BoxShadow(
            color: TemaPatitas.colorSombraCalida,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: const BoxDecoration(
              color: Color(0xFFDFF2FE),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.map_rounded,
              color: Color(0xFF0277BD),
              size: 25,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _sede == 'matriz'
                      ? 'Mapa del Campus Matriz'
                      : 'Mapa de Tunshi',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _sede == 'matriz'
                      ? 'ESPOCH · Riobamba (Panamericana Sur km 1 ½)'
                      : 'ESPOCH · Tunshi · área delimitada',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: TemaPatitas.colorTextoSecundario,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _construirInsigniaInformativa(
                      icono: Icons.school_rounded,
                      texto: _sede == 'matriz'
                          ? 'Referencia: -1.6544, -78.6799'
                          : 'Referencia: área delimitada de Tunshi',
                      colorFondo: const Color(0xFFE4F7EC),
                      colorTexto: TemaPatitas.colorVerdeEsmeralda,
                    ),
                    _construirInsigniaInformativa(
                      icono: Icons.explore_outlined,
                      texto: 'Exploración libre del campus',
                      colorFondo: TemaPatitas.colorDuraznoClaro,
                      colorTexto: TemaPatitas.colorMarronOscuro,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _construirInsigniaInformativa({
    required IconData icono,
    required String texto,
    required Color colorFondo,
    required Color colorTexto,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: colorFondo,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icono, size: 13.5, color: colorTexto),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              texto,
              softWrap: true,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: colorTexto,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _construirMarcoMapaInteractivo() {
    final marcadores = <Marker>[
      if (!_esModoRuta)
        Marker(
          key: const Key('marcador_campus_matriz'),
          point: _centroSeleccionado,
          width: 150,
          height: 86,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: TemaPatitas.colorMarronOscuro,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 4,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: const Text(
                  'Campus ESPOCH',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: TemaPatitas.colorNaranjaPrimario,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.2),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.pets_rounded,
                  color: Colors.white,
                  size: 19,
                ),
              ),
            ],
          ),
        ),
      if (_ubicacionUsuario != null)
        Marker(
          key: const Key('marcador_ubicacion_usuario'),
          point: _ubicacionUsuario!.coordenadas,
          width: 140,
          height: 86,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF0277BD),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 4,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: const Text(
                  'Tu ubicación',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFF0288D1),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.4),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.my_location_rounded,
                  color: Colors.white,
                  size: 19,
                ),
              ),
            ],
          ),
        ),
      if (!_esModoRuta)
        for (final reporte in _ultimosPorAnimal())
          Marker(
            key: ValueKey('marcador_avistamiento_${reporte.id}'),
            point: LatLng(reporte.latitud, reporte.longitud),
            width: 44,
            height: 44,
            child: Tooltip(
              message: '${reporte.nombreAnimal} · ${reporte.fechaVisible}',
              child: Material(
                color: TemaPatitas.colorVerdeEsmeralda,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => PantallaDetalleAvistamiento(
                        avistamiento: reporte,
                        perfil: widget.perfil,
                      ),
                    ),
                  ),
                  child: const Icon(Icons.pets, color: Colors.white),
                ),
              ),
            ),
          ),
      if (widget.rutaInicial != null)
        Marker(
          key: const Key('marcador_destino_ruta'),
          point: widget.rutaInicial!.destino,
          width: 150,
          height: 86,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: TemaPatitas.colorVerdeEsmeralda,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 4,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Text(
                  widget.nombreAnimalRuta != null &&
                          widget.nombreAnimalRuta!.trim().isNotEmpty
                      ? widget.nombreAnimalRuta!.trim()
                      : 'Avistamiento',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: TemaPatitas.colorVerdeEsmeralda,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.4),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 6,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.flag_rounded,
                  color: Colors.white,
                  size: 19,
                ),
              ),
            ],
          ),
        ),
    ];

    return Container(
      height: 360,
      decoration: BoxDecoration(
        color: const Color(0xFFE8F1F5),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: TemaPatitas.colorNaranjaPrimario.withValues(alpha: 0.45),
          width: 1.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: TemaPatitas.colorSombraCalida,
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20.5),
        child: Stack(
          children: [
            FlutterMap(
              key: const Key('mapa_interactivo_campus'),
              mapController: _controladorMapa,
              options: MapOptions(
                initialCenter: ServicioUbicacionCampus.centroCampusMatriz,
                initialZoom: ServicioUbicacionCampus.zoomInicialCampus,
                //openrouter
                minZoom: widget.rutaInicial == null
                    ? ServicioUbicacionCampus.zoomMinimoMapa
                    : 3.0,

                //final openrouter

                //minZoom: ServicioUbicacionCampus.zoomMinimoMapa,
                maxZoom: ServicioUbicacionCampus.zoomMaximoMapa,
                onPositionChanged: (posicion, _) {
                  _zoomActual = posicion.zoom;
                },
              ),
              children: [
                TileLayer(
                  key: ValueKey<int>(_versionCapaTeselas),
                  urlTemplate: ServicioUbicacionCampus.urlPlantillaTeselasOsm,
                  userAgentPackageName:
                      ServicioUbicacionCampus.identificadorAplicacionOsm,
                  maxNativeZoom: 19,
                  tileProvider:
                      widget.proveedorTeselas ??
                      NetworkTileProvider(silenceExceptions: true),
                  errorTileCallback: (tesela, error, traza) {
                    if (!mounted || _errorCargaTeselas) return;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted || _errorCargaTeselas) return;
                      setState(() {
                        _errorCargaTeselas = true;
                      });
                    });
                  },
                ),
                PolygonLayer(
                  polygons: [
                    for (final zona in _geocercas.where(
                      (z) =>
                          z.sede == _sede && (z.esCampus || _mostrarSectores),
                    ))
                      Polygon(
                        points: zona.anillos.first
                            .map((p) => LatLng(p.latitud, p.longitud))
                            .toList(),
                        holePointsList: zona.anillos
                            .skip(1)
                            .map(
                              (a) => a
                                  .map((p) => LatLng(p.latitud, p.longitud))
                                  .toList(),
                            )
                            .toList(),
                        color: zona.esCampus
                            ? Colors.transparent
                            : _colorGeocerca(zona).withValues(alpha: 0.18),
                        borderColor: zona.esCampus
                            ? Colors.deepOrange
                            : _colorGeocerca(zona),
                        borderStrokeWidth: zona.esCampus ? 3 : 1.5,
                      ),
                  ],
                ),

                //openrouter
                if (widget.rutaInicial != null)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: widget.rutaInicial!.puntos,
                        color: TemaPatitas.colorNaranjaPrimario,
                        strokeWidth: 5,
                        borderColor: Colors.white,
                        borderStrokeWidth: 2,
                      ),
                    ],
                  ),
                //fin openrouter
                MarkerLayer(markers: marcadores),
              ],
            ),

            if (!_leyendaFueraDelMapa && _sectoresDe(_sede).isNotEmpty)
              Positioned(
                left: 10,
                right: 74,
                top: 10,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: _construirBotonSectores(),
                ),
              ),

            // Controles flotantes del mapa (centrar campus, mi ubicacion y zoom)
            Positioned(
              right: 10,
              top: 10,
              child: Column(
                children: [
                  if (!_esModoRuta) ...[
                    _BotonControlFlotanteMapa(
                      llave: const Key('boton_centrar_campus_mapa'),
                      icono: Icons.school_rounded,
                      descripcion: 'Centrar en el campus',
                      colorIcono: TemaPatitas.colorMarronOscuro,
                      alPresionar: _centrarEnCampusMatriz,
                    ),
                    const SizedBox(height: 8),
                  ],
                  const SizedBox(height: 8),
                  _BotonControlFlotanteMapa(
                    llave: const Key('boton_mi_ubicacion_mapa'),
                    icono: Icons.my_location_rounded,
                    descripcion: 'Mi ubicación',
                    colorIcono: const Color(0xFF0277BD),
                    cargando: _solicitandoUbicacion,
                    alPresionar: _solicitarMiUbicacion,
                  ),
                  const SizedBox(height: 8),
                  _BotonControlFlotanteMapa(
                    llave: const Key('boton_acercar_mapa'),
                    icono: Icons.add_rounded,
                    descripcion: 'Acercar mapa',
                    colorIcono: TemaPatitas.colorTextoPrincipal,
                    alPresionar: () => _cambiarZoom(1.0),
                  ),
                  const SizedBox(height: 6),
                  _BotonControlFlotanteMapa(
                    llave: const Key('boton_alejar_mapa'),
                    icono: Icons.remove_rounded,
                    descripcion: 'Alejar mapa',
                    colorIcono: TemaPatitas.colorTextoPrincipal,
                    alPresionar: () => _cambiarZoom(-1.0),
                  ),
                ],
              ),
            ),

            // Barra de atribución visible obligatoria de OpenStreetMap (ODbL)
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: Container(
                key: const Key('atribucion_openstreetmap'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: TemaPatitas.colorBordeCampo.withValues(alpha: 0.8),
                  ),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.public_rounded,
                      size: 14,
                      color: TemaPatitas.colorVerdeEsmeralda,
                    ),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Datos cartográficos ${ServicioUbicacionCampus.textoAtribucionOsm}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: TemaPatitas.colorTextoPrincipal,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _construirBannerErrorTeselas() {
    return Container(
      key: const Key('estado_error_carga_mapa'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4E5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF9D5A2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                color: TemaPatitas.colorNaranjaPrimario,
                size: 22,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Carga parcial o sin conexión del mapa',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'No se pudieron descargar algunas teselas de OpenStreetMap. '
                      'Verifica tu conexión a internet y pulsa "Reintentar mapa".',
                      style: TextStyle(
                        fontSize: 12,
                        color: TemaPatitas.colorTextoSecundario,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              key: const Key('boton_reintentar_mapa'),
              style: estiloBotonSecundarioVerde(),
              onPressed: _reintentarCargaTeselas,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Reintentar mapa'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _construirTarjetaControlUbicacion() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: TemaPatitas.colorBordeCampo.withValues(alpha: 0.85),
        ),
        boxShadow: const [
          BoxShadow(
            color: TemaPatitas.colorSombraCalida,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: const BoxDecoration(
                  color: Color(0xFFDFF2FE),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.my_location_rounded,
                  color: Color(0xFF0277BD),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ubicación puntual del teléfono',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Se consulta solo cuando lo solicitas · Sin rastreo en segundo plano',
                      style: TextStyle(
                        fontSize: 12,
                        color: TemaPatitas.colorTextoSecundario,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('boton_solicitar_ubicacion_tarjeta'),
            style: estiloBotonPrimarioNaranja(),
            onPressed: _solicitandoUbicacion ? null : _solicitarMiUbicacion,
            icon: const Icon(Icons.my_location_rounded, size: 19),
            label: Text(
              _ubicacionUsuario == null
                  ? 'Mi ubicación'
                  : 'Actualizar mi ubicación',
            ),
          ),
          if (!_esModoRuta) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const Key('boton_volver_centro_campus'),
              style: estiloBotonSecundarioVerde(),
              onPressed: _centrarEnCampusMatriz,
              icon: const Icon(Icons.school_outlined, size: 19),
              label: Text(
                _sede == 'matriz'
                    ? 'Centrar en Campus Matriz ESPOCH'
                    : 'Centrar en Tunshi',
              ),
            ),
          ],
          if (_solicitandoUbicacion) ...[
            const SizedBox(height: 14),
            Container(
              key: const Key('indicador_carga_ubicacion_mapa'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: TemaPatitas.colorCremaCampo,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Row(
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: TemaPatitas.colorNaranjaPrimario,
                    ),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Obteniendo ubicación actual del teléfono...',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!_solicitandoUbicacion && _ubicacionUsuario != null) ...[
            const SizedBox(height: 14),
            _construirDetalleUbicacionActual(_ubicacionUsuario!),
          ],
          if (!_solicitandoUbicacion && _errorUbicacion != null) ...[
            const SizedBox(height: 14),
            _construirAvisoErrorUbicacion(_errorUbicacion!),
          ],
        ],
      ),
    );
  }

  Widget _construirDetalleUbicacionActual(UbicacionUsuarioCampus ubicacion) {
    return Container(
      key: const Key('tarjeta_ubicacion_actual_mapa'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFE4F7EC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFBFE8D0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: TemaPatitas.colorVerdeEsmeralda,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Ubicación actual obtenida',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
              ),
              TextButton.icon(
                key: const Key('boton_centrar_en_mi_ubicacion'),
                onPressed: _centrarEnUbicacionUsuario,
                style: TextButton.styleFrom(
                  foregroundColor: TemaPatitas.colorVerdeEsmeralda,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.center_focus_strong_rounded, size: 16),
                label: const Text(
                  'Enfocar',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Coordenadas: ${ubicacion.resumenCoordenadas}',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: TemaPatitas.colorTextoPrincipal,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            ubicacion.resumenPrecision,
            style: const TextStyle(
              fontSize: 12,
              color: TemaPatitas.colorTextoSecundario,
            ),
          ),
        ],
      ),
    );
  }

  Widget _construirAvisoErrorUbicacion(ResultadoUbicacionUsuario error) {
    final tipo = error.tipoError;
    final titulo = _tituloSegunTipoError(tipo);
    final mensaje =
        error.mensajeError ??
        'No fue posible obtener la ubicación actual del teléfono.';

    return Container(
      key: const Key('estado_error_ubicacion_mapa'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4E5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF9D5A2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.location_disabled_rounded,
                color: TemaPatitas.colorNaranjaPrimario,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titulo,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      mensaje,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: TemaPatitas.colorTextoSecundario,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              if (tipo == TipoErrorUbicacion.servicioDesactivado)
                OutlinedButton.icon(
                  key: const Key('boton_abrir_ajustes_ubicacion'),
                  style: estiloBotonSecundarioVerde(),
                  onPressed: _abrirAjustesUbicacionDispositivo,
                  icon: const Icon(Icons.settings_outlined, size: 18),
                  label: const Text('Abrir ajustes de ubicación'),
                ),
              if (tipo == TipoErrorUbicacion.permisoDenegadoPermanentemente)
                OutlinedButton.icon(
                  key: const Key('boton_abrir_ajustes_app_ubicacion'),
                  style: estiloBotonSecundarioVerde(),
                  onPressed: _abrirAjustesPermisosAplicacion,
                  icon: const Icon(Icons.app_settings_alt_outlined, size: 18),
                  label: const Text('Abrir ajustes de la aplicación'),
                ),
              FilledButton.icon(
                key: const Key('boton_reintentar_ubicacion_mapa'),
                style: estiloBotonPrimarioNaranja(),
                onPressed: _solicitarMiUbicacion,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Reintentar ubicación'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // La consulta esta ordenada por fecha; el mapa muestra el ultimo reporte
  // por animal dentro de los 50 reportes mas recientes accesibles.
  Iterable<AvistamientoModelo> _ultimosPorAnimal() sync* {
    final animales = <String>{};
    for (final reporte in _avistamientos) {
      if (animales.add(reporte.idAnimal)) yield reporte;
    }
  }

  Widget _construirTarjetaEstadoAvistamientos() => Column(
    key: const Key('estado_vacio_avistamientos_mapa'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AvistamientosRecientes(
        perfil: widget.perfil,
        limite: 50,
        estiloInicio: true,
        maximoVisible: 3,
        descripcionTarjetas: 'Reportes de toda la comunidad, independientemente del campus seleccionado.',
        avisoTarjetas:
            'Los animales NO llevan collares ni dispositivos GPS. Los marcadores verdes muestran '
            'el último avistamiento por animal dentro de los 50 reportes recientes consultados. '
            'Toca un marcador para ver su fecha y abrir la ficha. Los perímetros y sectores se consultan en el servidor; la clasificación corresponde a cada reporte, no a una ubicación en tiempo real.',
        proveedorTeselasMapa: widget.proveedorTeselas,
        alCargar: (lista) {
          if (mounted) setState(() => _avistamientos = lista);
        },
      ),
    ],
  );
}

class _BotonControlFlotanteMapa extends StatelessWidget {
  final Key llave;
  final IconData icono;
  final String descripcion;
  final Color colorIcono;
  final VoidCallback alPresionar;
  final bool cargando;

  const _BotonControlFlotanteMapa({
    required this.llave,
    required this.icono,
    required this.descripcion,
    required this.colorIcono,
    required this.alPresionar,
    this.cargando = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.94),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(
          color: TemaPatitas.colorBordeCampo.withValues(alpha: 0.9),
        ),
      ),
      elevation: 2,
      child: InkWell(
        key: llave,
        borderRadius: BorderRadius.circular(13),
        onTap: cargando ? null : alPresionar,
        child: Tooltip(
          message: descripcion,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: cargando
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Color(0xFF0277BD),
                      ),
                    )
                  : Icon(icono, color: colorIcono, size: 23),
            ),
          ),
        ),
      ),
    );
  }
}
