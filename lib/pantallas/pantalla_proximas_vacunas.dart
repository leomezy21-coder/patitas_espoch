import 'package:flutter/material.dart';

import '../componentes/componentes_animales_patitas.dart';
import '../componentes/componentes_listados_patitas.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_ficha_animal.dart';

/// Pantalla de seguimiento de dosis pendientes de vacunación (V02),
/// clasificada por fecha en Hoy, Próximas y Atrasadas según el diseño oficial de Figma (página 20).
/// Reutiliza `ServicioAnimales.proveedor.listar()` y `AnimalModelo.historialVacunaciones`
/// sin crear tablas ni llamadas adicionales.
class PantallaProximasVacunas extends StatefulWidget {
  final PerfilUsuarioModelo perfil;

  /// Proveedor opcional de la fecha actual de calendario para permitir pruebas deterministas.
  final DateTime Function()? obtenerFechaActual;

  const PantallaProximasVacunas({
    super.key,
    required this.perfil,
    this.obtenerFechaActual,
  });

  @override
  State<PantallaProximasVacunas> createState() =>
      _PantallaProximasVacunasState();
}

class _PantallaProximasVacunasState extends State<PantallaProximasVacunas> {
  final TextEditingController _controladorBusqueda = TextEditingController();

  List<AnimalModelo> _animales = const [];
  bool _cargando = true;
  String? _error;
  int _idConsulta = 0;

  String _busqueda = '';
  String _especieSeleccionada = 'Todos';
  EstadoProximaVacuna? _estadoSeleccionado;

  bool get _autorizado =>
      widget.perfil.activo &&
      (widget.perfil.rol == RolUsuario.personalAutorizado ||
          widget.perfil.rol == RolUsuario.administrador);

  DateTime get _fechaReferencia =>
      (widget.obtenerFechaActual ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    ServicioAnimales.cambios.addListener(_alCambiarAnimales);
    if (_autorizado) {
      _cargarAnimales();
    } else {
      _cargando = false;
    }
  }

  @override
  void dispose() {
    ServicioAnimales.cambios.removeListener(_alCambiarAnimales);
    _controladorBusqueda.dispose();
    super.dispose();
  }

  void _alCambiarAnimales() {
    if (mounted && _autorizado) {
      _cargarAnimales();
    }
  }

  Future<void> _cargarAnimales() async {
    final consultaActual = ++_idConsulta;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final lista = await ServicioAnimales.proveedor.listar();
      if (!mounted || consultaActual != _idConsulta) return;
      setState(() {
        _animales = lista;
        _cargando = false;
      });
    } catch (error) {
      if (!mounted || consultaActual != _idConsulta) return;
      setState(() {
        _animales = const [];
        _cargando = false;
        _error = ServicioAnimales.mensajeError(error);
      });
    }
  }

  List<DosisVacunaPendiente> get _todasLasDosis =>
      DosisVacunaPendiente.extraerDeAnimales(
        _animales,
        fechaReferencia: _fechaReferencia,
      );

  List<String> get _especiesDisponibles {
    final especiesExtras = <String>{};
    for (final dosis in _todasLasDosis) {
      final especie = dosis.animal.especie.trim();
      if (especie.isNotEmpty && especie != 'Perro' && especie != 'Gato') {
        especiesExtras.add(especie);
      }
    }
    return ['Todos', 'Perro', 'Gato', ...especiesExtras];
  }

  String _etiquetaEspecie(String especie) {
    return switch (especie) {
      'Todos' => 'Todos',
      'Perro' => 'Perros',
      'Gato' => 'Gatos',
      _ => especie,
    };
  }

  List<DosisVacunaPendiente> get _dosisFiltradas {
    final termino = _busqueda.trim().toLowerCase();
    return _todasLasDosis.where((dosis) {
      if (_estadoSeleccionado != null && dosis.estado != _estadoSeleccionado) {
        return false;
      }
      if (_especieSeleccionada != 'Todos' &&
          dosis.animal.especie.trim().toLowerCase() !=
              _especieSeleccionada.toLowerCase()) {
        return false;
      }
      if (termino.isNotEmpty &&
          !dosis.animal.nombre.toLowerCase().contains(termino)) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<void> _abrirDetalleAnimal(AnimalModelo animal) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            PantallaFichaAnimal(animal: animal, perfil: widget.perfil),
      ),
    );
    if (mounted && _autorizado) {
      await _cargarAnimales();
    }
  }

  void _seleccionarEstado(EstadoProximaVacuna? estado) {
    setState(() {
      if (_estadoSeleccionado == estado) {
        _estadoSeleccionado = null;
      } else {
        _estadoSeleccionado = estado;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: TemaPatitas.colorMarronOscuro,
        title: const Text(
          'Próximas vacunas',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        actions: [
          if (_autorizado)
            IconButton(
              key: const ValueKey('recargar_proximas_vacunas'),
              onPressed: _cargando ? null : _cargarAnimales,
              tooltip: 'Actualizar próximas vacunas',
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: FondoListadoPatitas(
        child: !_autorizado
            ? _construirVistaNoAutorizada()
            : _construirContenidoPrincipal(),
      ),
    );
  }

  Widget _construirVistaNoAutorizada() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          key: const ValueKey('proximas_vacunas_no_autorizado'),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFEADBC8)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.lock_outline_rounded,
                size: 44,
                color: TemaPatitas.colorNaranjaPrimario,
              ),
              const SizedBox(height: 12),
              Text(
                !widget.perfil.activo
                    ? 'Tu cuenta institucional está inactiva.'
                    : 'Solo el personal autorizado y el administrador con cuenta activa pueden consultar el listado de próximas vacunas.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: TemaPatitas.colorMarronOscuro,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _construirContenidoPrincipal() {
    final todas = _todasLasDosis;
    final totalHoy = todas
        .where((d) => d.estado == EstadoProximaVacuna.hoy)
        .length;
    final totalProximas = todas
        .where((d) => d.estado == EstadoProximaVacuna.proxima)
        .length;
    final totalAtrasadas = todas
        .where((d) => d.estado == EstadoProximaVacuna.atrasada)
        .length;
    final filtradas = _dosisFiltradas;

    return RefreshIndicator(
      onRefresh: _cargarAnimales,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Tres indicadores superiores (Hoy, Próximas, Atrasadas) según Figma página 20
                  _construirFilaIndicadores(
                    totalHoy: totalHoy,
                    totalProximas: totalProximas,
                    totalAtrasadas: totalAtrasadas,
                  ),
                  const SizedBox(height: 14),

                  // 2. Barra de búsqueda por nombre del animal
                  _construirBarraBusqueda(),
                  const SizedBox(height: 12),

                  // 3. Filtros por especie (Todos, Perros, Gatos)
                  _construirFiltrosEspecie(),
                  const SizedBox(height: 10),

                  // Los indicadores ya filtran por fecha; no duplicar controles.
                  if (!_cargando && _error == null)
                    _construirResumenResultados(filtradas.length),
                  const SizedBox(height: 8),

                  // 5. Estado de carga, error o listado de tarjetas
                  if (_cargando)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 36),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_error != null)
                    _construirTarjetaError()
                  else if (todas.isEmpty)
                    _construirEstadoVacio(
                      icono: Icons.vaccines_outlined,
                      titulo: 'No hay vacunas programadas por el momento.',
                      subtitulo: 'Las vacunas con próxima dosis o programadas desde la evaluación sanitaria aparecerán aquí.',
                    )
                  else if (filtradas.isEmpty)
                    _construirEstadoVacio(
                      icono: Icons.search_off_rounded,
                      titulo: 'No se encontraron vacunas con los filtros seleccionados.',
                      subtitulo: 'Prueba con otro nombre, especie o categoría de fecha.',
                    )
                  else
                    for (var i = 0; i < filtradas.length; i++) ...[
                      if (i > 0) const SizedBox(height: 12),
                      _TarjetaProximaVacuna(
                        key: ValueKey(
                          'tarjeta_proxima_vacuna_${filtradas[i].animal.id}_${filtradas[i].vacunacion.id}',
                        ),
                        dosis: filtradas[i],
                        alVerDetalle: () =>
                            _abrirDetalleAnimal(filtradas[i].animal),
                      ),
                    ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _construirFilaIndicadores({
    required int totalHoy,
    required int totalProximas,
    required int totalAtrasadas,
  }) {
    return FilaIndicadoresListadoPatitas(
      indicadores: [
        IndicadorResumenPatitas(
          key: const ValueKey('indicador_vacunas_hoy'),
          etiqueta: 'Hoy',
          icono: Icons.calendar_today_rounded,
          contador: _cargando || _error != null ? null : totalHoy,
          colorFondo: const Color(0xFFD8F3DC),
          colorBorde: const Color(0xFF95D5B2),
          colorTexto: const Color(0xFF0A6847),
          seleccionada: _estadoSeleccionado == EstadoProximaVacuna.hoy,
          alPresionar: () => _seleccionarEstado(EstadoProximaVacuna.hoy),
        ),
        IndicadorResumenPatitas(
          key: const ValueKey('indicador_vacunas_proximas'),
          etiqueta: 'Próximas',
          icono: Icons.vaccines_outlined,
          contador: _cargando || _error != null ? null : totalProximas,
          colorFondo: const Color(0xFFC7E8F9),
          colorBorde: const Color(0xFF8ECAE6),
          colorTexto: const Color(0xFF0A4D8C),
          seleccionada: _estadoSeleccionado == EstadoProximaVacuna.proxima,
          alPresionar: () => _seleccionarEstado(EstadoProximaVacuna.proxima),
        ),
        IndicadorResumenPatitas(
          key: const ValueKey('indicador_vacunas_atrasadas'),
          etiqueta: 'Atrasadas',
          icono: Icons.warning_amber_rounded,
          contador: _cargando || _error != null ? null : totalAtrasadas,
          colorFondo: const Color(0xFFFAD2D2),
          colorBorde: const Color(0xFFF29C9C),
          colorTexto: const Color(0xFF9E1515),
          seleccionada: _estadoSeleccionado == EstadoProximaVacuna.atrasada,
          alPresionar: () => _seleccionarEstado(EstadoProximaVacuna.atrasada),
        ),
      ],
    );
  }

  Widget _construirBarraBusqueda() {
    return TextField(
      key: const ValueKey('buscar_proxima_vacuna'),
      controller: _controladorBusqueda,
      onChanged: (valor) {
        setState(() {
          _busqueda = valor;
        });
      },
      decoration: EstiloListadoPatitas.buscador(
        accionLimpiar: _busqueda.isEmpty
            ? null
            : IconButton(
                key: const ValueKey('limpiar_busqueda_proxima_vacuna'),
                tooltip: 'Limpiar búsqueda',
                onPressed: () {
                  _controladorBusqueda.clear();
                  setState(() {
                    _busqueda = '';
                  });
                },
                icon: const Icon(Icons.close_rounded),
              ),
      ),
    );
  }

  Widget _construirFiltrosEspecie() {
    return Wrap(
      spacing: 7,
      runSpacing: 4,
      children: [
        for (final especie in _especiesDisponibles)
          FiltroEspecieListadoPatitas(
            key: ValueKey('filtro_especie_vacuna_$especie'),
            especie: especie,
            etiqueta: _etiquetaEspecie(especie),
            seleccionado: _especieSeleccionada == especie,
            alSeleccionar: (_) {
              setState(() {
                _especieSeleccionada = especie;
              });
            },
          ),
      ],
    );
  }

  Widget _construirResumenResultados(int cantidad) {
    final etiqueta = switch (_estadoSeleccionado) {
      EstadoProximaVacuna.hoy => 'Hoy',
      EstadoProximaVacuna.proxima => 'Próximas',
      EstadoProximaVacuna.atrasada => 'Atrasadas',
      null => 'Todas',
    };
    return Row(
      children: [
        Expanded(
          child: Text(
            '$etiqueta · $cantidad dosis',
            key: const ValueKey('resumen_resultados_vacunas'),
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              color: TemaPatitas.colorMarronOscuro,
              fontSize: 13,
            ),
          ),
        ),
        const SizedBox(width: 4),
        if (_estadoSeleccionado != null)
          TextButton.icon(
            key: const ValueKey('filtro_estado_vacuna_todas'),
            onPressed: _estadoSeleccionado == null
                ? null
                : () => _seleccionarEstado(null),
            style: TextButton.styleFrom(
              foregroundColor: TemaPatitas.colorMarronOscuro,
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            icon: const Icon(Icons.filter_alt_off_outlined, size: 17),
            label: const Text('Ver todas'),
          ),
      ],
    );
  }

  Widget _construirTarjetaError() {
    return Container(
      key: const ValueKey('error_proximas_vacunas'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFF29C9C)),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 36,
            color: Color(0xFF9E1515),
          ),
          const SizedBox(height: 10),
          Text(
            _error ?? 'No se pudieron consultar las próximas vacunas.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const ValueKey('reintentar_proximas_vacunas'),
            onPressed: _cargarAnimales,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Reintentar'),
          ),
        ],
      ),
    );
  }

  Widget _construirEstadoVacio({
    required IconData icono,
    required String titulo,
    required String subtitulo,
  }) {
    return Container(
      key: const ValueKey('estado_vacio_proximas_vacunas'),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEADBC8)),
      ),
      child: Column(
        children: [
          Icon(icono, size: 42, color: TemaPatitas.colorVerdeEsmeralda),
          const SizedBox(height: 10),
          Text(
            titulo,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitulo,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: TemaPatitas.colorTextoSecundario,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

class _TarjetaProximaVacuna extends StatelessWidget {
  final DosisVacunaPendiente dosis;
  final VoidCallback alVerDetalle;

  const _TarjetaProximaVacuna({
    super.key,
    required this.dosis,
    required this.alVerDetalle,
  });

  static const List<String> _mesesAbreviadosEspanol = [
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

  /// Formatea una fecha `AAAA-MM-DD` en español legible (por ejemplo `"20 dic. 2026"`),
  /// conservando intacto el valor almacenado en Supabase.
  static String formatearFechaEspanol(String? valor) {
    final fecha = DosisVacunaPendiente.parsearFechaCalendario(valor);
    if (fecha == null) {
      return valor?.trim() ?? '';
    }
    final mes = _mesesAbreviadosEspanol[fecha.month - 1];
    return '${fecha.day} $mes ${fecha.year}';
  }

  @override
  Widget build(BuildContext context) {
    final animal = dosis.animal;
    final vacuna = dosis.vacunacion;
    final zona = animal.zonaHabitual.trim();
    final fechaProgramadaLegible = formatearFechaEspanol(
      dosis.fechaProgramadaTexto,
    );
    final fechaAplicadaLegible = formatearFechaEspanol(vacuna.fecha);

    final (
      colorFondoEstado,
      colorBordeEstado,
      colorTextoEstado,
    ) = switch (dosis.estado) {
      EstadoProximaVacuna.hoy => (
        const Color(0xFFD8F3DC),
        const Color(0xFF74C69D),
        const Color(0xFF0A6847),
      ),
      EstadoProximaVacuna.proxima => (
        const Color(0xFFC7E8F9),
        const Color(0xFF48A9E6),
        const Color(0xFF0A4D8C),
      ),
      EstadoProximaVacuna.atrasada => (
        const Color(0xFFFAD2D2),
        const Color(0xFFE06C6C),
        const Color(0xFF9E1515),
      ),
    };

    final iconoEstado = switch (dosis.estado) {
      EstadoProximaVacuna.hoy => Icons.calendar_today_rounded,
      EstadoProximaVacuna.proxima => Icons.vaccines_outlined,
      EstadoProximaVacuna.atrasada => Icons.warning_amber_rounded,
    };

    return TarjetaListadoPatitas(
      fotografia: FotografiaAnimalPatitas(animal: animal),
      nombre: textoAnimalVisible(animal.nombre),
      estado: InsigniaListadoPatitas(
        etiqueta: dosis.estado.etiquetaVisible,
        fondo: colorFondoEstado,
        borde: colorBordeEstado,
        texto: colorTextoEstado,
        icono: iconoEstado,
      ),
      datos: [
        DatoListadoPatitas(
          icono: Icons.vaccines_outlined,
          colorIcono: TemaPatitas.colorMarronOscuro,
          texto: 'Vacuna - ${vacuna.nombre}',
          destacado: true,
        ),
        DatoListadoPatitas(
          icono: Icons.location_on_outlined,
          colorIcono: EstiloListadoPatitas.naranja,
          texto: zona.isEmpty ? 'Sin sector registrado' : zona,
        ),
        DatoListadoPatitas(
          icono: Icons.calendar_today_rounded,
          colorIcono: colorTextoEstado,
          texto: fechaProgramadaLegible,
          destacado: true,
        ),
        if (vacuna.esAplicada)
          DatoListadoPatitas(
            icono: Icons.check_circle_outline_rounded,
            colorIcono: TemaPatitas.colorVerdeEsmeralda,
            texto: 'Aplicada: $fechaAplicadaLegible',
          ),
      ],
      accion: BotonDetalleListadoPatitas(
        claveBoton: ValueKey(
          'ver_detalle_proxima_vacuna_${animal.id}_${vacuna.id}',
        ),
        alPresionar: alVerDetalle,
      ),
    );
  }
}
