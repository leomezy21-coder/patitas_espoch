import '../servicios/servicio_google_sheets.dart';

import 'package:flutter/material.dart';

import '../componentes/componentes_autenticacion_patitas.dart';
import '../componentes/componentes_listados_patitas.dart';
import '../modelos/incidencia_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_incidencias.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_registro_incidencia.dart';
import '../servicios/servicio_perfil_usuario.dart';
import '../componentes/tarjeta_avistamiento_incidencia.dart';

/// Pantalla de consulta, seguimiento y gestión de estados de incidencias (RF-16).
/// - Usuario general: consulta únicamente sus incidencias reportadas y su historial.
/// - Personal autorizado y administrador: consultan todas las incidencias y
///   gestionan la transición oficial `reportada` -> `en_atencion` -> `resuelta`.
class PantallaGestionIncidencias extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final EstadoIncidencia? filtroEstadoInicial;
  final bool soloActivasInicial;
  final bool soloPropias;
  final Future<List<IncidenciaModelo>> Function(String) consultarPropias;

  const PantallaGestionIncidencias({
    super.key,
    required this.perfil,
    this.filtroEstadoInicial,
    this.soloActivasInicial = false,
    this.soloPropias = false,
    this.consultarPropias = ServicioPerfilUsuario.obtenerMisIncidencias,
  });

  @override
  State<PantallaGestionIncidencias> createState() =>
      _PantallaGestionIncidenciasEstado();
}

class _PantallaGestionIncidenciasEstado
    extends State<PantallaGestionIncidencias> {
  List<IncidenciaModelo> _incidencias = const <IncidenciaModelo>[];
  EstadoIncidencia? _filtroEstado;
  bool _soloActivas = false;
  bool _cargando = false;
  String? _error;
  String? _idProcesandoCambio;
  int _idConsulta = 0;
  bool _exportandoSheets = false;
  final _busquedaListado = TextEditingController();
  String _especieListado = 'Todos';
  bool get _estiloSeguimiento =>
      widget.soloActivasInicial && _puedeGestionarEstados;
  bool get _estiloPersonal => !_puedeGestionarEstados;

  Future<void> _exportarGoogleSheets() async {
    if (!_puedeGestionarEstados ||
        !widget.perfil.rol.esAdministrador ||
        _exportandoSheets) {
      return;
    }

    setState(() => _exportandoSheets = true);

    try {
      final cantidad = await ServicioGoogleSheets.exportarIncidencias();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$cantidad incidencias exportadas a Google Sheets.'),
          backgroundColor: Colors.green.shade700,
        ),
      );
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo confirmar la exportación. Inténtalo nuevamente.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _exportandoSheets = false);
      }
    }
  }

  bool get _cuentaActiva => widget.perfil.activo;

  bool get _puedeGestionarEstados =>
      _cuentaActiva &&
      !widget.soloPropias &&
      widget.perfil.rol.puedeGestionarEstadoIncidencias;

  @override
  void initState() {
    super.initState();
    _filtroEstado = widget.filtroEstadoInicial;
    _soloActivas =
        widget.soloActivasInicial && widget.filtroEstadoInicial == null;
    ServicioIncidencias.cambios.addListener(_alRecibirNotificacionCambio);
    if (_cuentaActiva) {
      _cargarIncidencias();
    }
  }

  @override
  void dispose() {
    _busquedaListado.dispose();
    ServicioIncidencias.cambios.removeListener(_alRecibirNotificacionCambio);
    super.dispose();
  }

  void _alRecibirNotificacionCambio() {
    if (mounted && _cuentaActiva && !_cargando && _idProcesandoCambio == null) {
      _cargarIncidencias();
    }
  }

  Future<void> _cargarIncidencias() async {
    if (!_cuentaActiva) return;
    final consultaActual = ++_idConsulta;
    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      final lista = widget.soloPropias
          ? await widget.consultarPropias(widget.perfil.idUsuario)
          : await ServicioIncidencias.proveedor.listar();
      if (!mounted || consultaActual != _idConsulta) return;
      setState(() {
        _incidencias = lista;
        _cargando = false;
      });
    } catch (error) {
      if (!mounted || consultaActual != _idConsulta) return;
      setState(() {
        _cargando = false;
        _error = ServicioIncidencias.mensajeError(error);
      });
    }
  }

  List<IncidenciaModelo> get _incidenciasFiltradas {
    final porEstado = _soloActivas
        ? _incidencias.where((i) => i.estaActiva)
        : _filtroEstado != null
        ? _incidencias.where((i) => i.estado == _filtroEstado)
        : _incidencias;
    if (_estiloPersonal) {
      final termino = _busquedaListado.text.trim().toLowerCase();
      return porEstado
          .where(
            (i) =>
                i.nombreAnimal.toLowerCase().contains(termino) ||
                i.tipo.etiquetaVisible.toLowerCase().contains(termino),
          )
          .toList();
    }
    if (!_estiloSeguimiento) return porEstado.toList();
    final termino = _busquedaListado.text.trim().toLowerCase();
    return porEstado.where((i) {
      final especie = i.especieAnimal?.trim().toLowerCase();
      final coincideEspecie =
          _especieListado == 'Todos' ||
          (_especieListado == 'Perro' && especie == 'perro') ||
          (_especieListado == 'Gato' && especie == 'gato');
      return coincideEspecie && i.nombreAnimal.toLowerCase().contains(termino);
    }).toList();
  }

  int _contarPorEstado(EstadoIncidencia estado) =>
      _incidencias.where((i) => i.estado == estado).length;

  Future<void> _abrirNuevoRegistro() async {
    final creada = await Navigator.of(context).push<IncidenciaModelo>(
      MaterialPageRoute(
        builder: (_) => PantallaRegistroIncidencia(perfil: widget.perfil),
      ),
    );
    if (creada != null && mounted) {
      await _cargarIncidencias();
    }
  }

  Future<bool> _solicitarConfirmacionCambioEstado(
    IncidenciaModelo incidencia,
    EstadoIncidencia siguiente,
  ) async {
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (contextoDialogo) => AlertDialog(
        scrollable: true,
        backgroundColor: TemaPatitas.colorSuperficie,
        title: const Text(
          'Confirmar cambio de estado',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: TemaPatitas.colorMarronOscuro,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Animal: ${incidencia.nombreAnimal}'),
            const SizedBox(height: 6),
            Text('Tipo: ${incidencia.tipo.etiquetaVisible}'),
            const SizedBox(height: 6),
            Text(
              'Transición: ${incidencia.estado.etiquetaVisible} → ${siguiente.etiquetaVisible}',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: TemaPatitas.colorVerdeEsmeralda,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Este cambio quedará registrado en el historial de la incidencia junto con tu usuario responsable y la fecha actual.',
              style: TextStyle(
                fontSize: 12.5,
                color: TemaPatitas.colorTextoSecundario,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            style: _estiloSeguimiento
                ? TextButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  )
                : null,
            onPressed: () => Navigator.of(contextoDialogo).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const Key('incidencia_confirmar_cambio_estado'),
            style: _estiloSeguimiento
                ? _estiloBotonAccionIncidencia().copyWith(
                    minimumSize: const WidgetStatePropertyAll<Size>(
                      Size(0, 48),
                    ),
                    tapTargetSize: MaterialTapTargetSize.padded,
                  )
                : _estiloBotonAccionIncidencia(),
            onPressed: () => Navigator.of(contextoDialogo).pop(true),
            child: const Text('Confirmar cambio'),
          ),
        ],
      ),
    );
    return confirmar == true;
  }

  Future<IncidenciaModelo?> _ejecutarCambioEstado(
    IncidenciaModelo incidencia,
  ) async {
    if (!_puedeGestionarEstados || _idProcesandoCambio != null) return null;
    final siguiente = incidencia.estado.siguienteEstado;
    if (siguiente == null) return null;

    final confirmado = await _solicitarConfirmacionCambioEstado(
      incidencia,
      siguiente,
    );
    if (!confirmado || !mounted) return null;

    setState(() {
      _idProcesandoCambio = incidencia.id;
      _error = null;
    });

    try {
      final actualizada = await ServicioIncidencias.proveedor.actualizarEstado(
        idIncidencia: incidencia.id,
        estadoActual: incidencia.estado,
        nuevoEstado: siguiente,
      );
      ServicioIncidencias.notificarCambio();
      if (!mounted) return actualizada;
      setState(() {
        _incidencias = _incidencias
            .map((item) => item.id == actualizada.id ? actualizada : item)
            .toList();
        _idProcesandoCambio = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Estado actualizado a ${actualizada.estado.etiquetaVisible}.',
          ),
        ),
      );
      return actualizada;
    } catch (error) {
      if (!mounted) return null;
      final mensaje = ServicioIncidencias.mensajeError(error);
      setState(() {
        _idProcesandoCambio = null;
        _error = mensaje;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mensaje)));
      return null;
    }
  }

  Future<void> _mostrarDetalleIncidencia(IncidenciaModelo base) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: _estiloSeguimiento || _estiloPersonal,
      showDragHandle: (_estiloSeguimiento || _estiloPersonal) ? true : null,
      backgroundColor: _estiloSeguimiento
          ? TemaPatitas.colorCremaFondo
          : TemaPatitas.colorSuperficie,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (contextoHoja) => _HojaDetalleIncidencia(
        incidenciaInicial: base,
        estiloSeguimiento: _estiloSeguimiento,
        estiloPersonal: _estiloPersonal,
        perfil: widget.perfil,
        puedeGestionarEstados: _puedeGestionarEstados,
        alCambiarEstado: (incidenciaActual) async {
          final actualizada = await _ejecutarCambioEstado(incidenciaActual);
          return actualizada;
        },
        alActualizarDetalle: (detalleFresco) {
          if (!mounted) return;
          setState(() {
            _incidencias = _incidencias
                .map(
                  (item) => item.id == detalleFresco.id ? detalleFresco : item,
                )
                .toList();
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tituloAppBar = _puedeGestionarEstados
        ? (widget.perfil.rol.esAdministrador
              ? 'Supervisión de incidencias'
              : 'Gestión de incidencias')
        : 'Mis incidencias';

    if (!_cuentaActiva) {
      return Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(title: Text(tituloAppBar)),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Tu cuenta institucional debe estar activa para consultar o gestionar incidencias.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final filtradas = _incidenciasFiltradas;

    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: TemaPatitas.colorMarronOscuro,
        title: Text(
          tituloAppBar,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            key: const Key('incidencias_recargar'),
            tooltip: 'Actualizar incidencias',
            onPressed: _cargando ? null : _cargarIncidencias,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            key: const Key('incidencias_abrir_registro'),
            tooltip: 'Reportar incidencia',
            onPressed: _abrirNuevoRegistro,
            icon: const Icon(Icons.add_circle_outline_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: _estiloPersonal
            ? _listadoPersonal(filtradas)
            : _envolverListado(
                ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
                  children: [
                    if (!_estiloSeguimiento) ...[
                      _construirEncabezadoInformativo(),
                      if (_puedeGestionarEstados &&
                          widget.perfil.rol.esAdministrador) ...[
                        const SizedBox(height: 12),
                        _botonExportarGoogleSheets(),
                      ],
                      const SizedBox(height: 12),
                    ],
                    if (_estiloSeguimiento || _incidencias.isNotEmpty) ...[
                      if (_estiloSeguimiento)
                        _resumenSeguimiento()
                      else
                        _construirResumenContadores(),
                      const SizedBox(height: 12),
                    ],
                    if (_estiloSeguimiento) ...[
                      _buscadorSeguimiento(),
                      const SizedBox(height: 8),
                      _filtrosSeguimiento(),
                      const SizedBox(height: 8),
                      _contadorSeguimiento(filtradas.length),
                      if (_puedeGestionarEstados &&
                          widget.perfil.rol.esAdministrador) ...[
                        const SizedBox(height: 6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: _botonExportarGoogleSheets(compacto: true),
                        ),
                      ],
                    ] else
                      _construirBarraFiltros(),
                    const SizedBox(height: 10),
                    if (_error != null) ...[
                      _construirTarjetaError(_error!),
                      const SizedBox(height: 12),
                    ],
                    if (_cargando && _incidencias.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 42),
                        child: Column(
                          children: [
                            CircularProgressIndicator(
                              color: TemaPatitas.colorNaranjaPrimario,
                            ),
                            SizedBox(height: 12),
                            Text(
                              'Consultando incidencias...',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: TemaPatitas.colorMarronOscuro,
                              ),
                            ),
                          ],
                        ),
                      )
                    else if (filtradas.isEmpty)
                      _construirEstadoVacio()
                    else
                      for (var i = 0; i < filtradas.length; i++) ...[
                        if (i > 0) const SizedBox(height: 12),
                        _TarjetaIncidenciaListado(
                          incidencia: filtradas[i],
                          estiloSeguimiento: _estiloSeguimiento,
                          puedeGestionarEstados: _puedeGestionarEstados,
                          procesandoCambio:
                              _idProcesandoCambio == filtradas[i].id,
                          alAbrirDetalle: () =>
                              _mostrarDetalleIncidencia(filtradas[i]),
                          alCambiarEstado: () =>
                              _ejecutarCambioEstado(filtradas[i]),
                        ),
                      ],
                  ],
                ),
              ),
      ),
    );
  }

  Widget _listadoPersonal(List<IncidenciaModelo> filtradas) {
    final hayFiltro = _soloActivas || _filtroEstado != null;
    final hayBusqueda = _busquedaListado.text.trim().isNotEmpty;
    final hayDatos = _incidencias.isNotEmpty;
    return FondoListadoPatitas(
      child: RefreshIndicator(
        onRefresh: _cargarIncidencias,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            _construirEncabezadoInformativo(),
            const SizedBox(height: 12),
            _resumenSeguimiento(),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('mac_incidencias_buscar'),
              controller: _busquedaListado,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => FocusScope.of(context).unfocus(),
              decoration: EstiloListadoPatitas.buscador(
                accionLimpiar: _busquedaListado.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Borrar búsqueda',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(() {
                          _busquedaListado.clear();
                        }),
                      ),
              ).copyWith(hintText: 'Buscar por nombre o tipo de incidencia'),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChip(
                  key: const ValueKey('mac_incidencias_activas'),
                  label: const Text('Activas'),
                  selected: _soloActivas,
                  onSelected: (seleccionada) => setState(() {
                    _soloActivas = seleccionada;
                    _filtroEstado = null;
                  }),
                ),
                TextButton.icon(
                  key: const ValueKey('mac_incidencias_ver_todas'),
                  onPressed: hayFiltro
                      ? () => setState(() {
                          _soloActivas = false;
                          _filtroEstado = null;
                        })
                      : null,
                  icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
                  label: const Text('Ver todas'),
                  style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (hayDatos || (!_cargando && _error == null))
              Semantics(
                liveRegion: true,
                child: Text(
                  '${filtradas.length} ${filtradas.length == 1 ? 'incidencia' : 'incidencias'}'
                  '${hayFiltro ? ' · ${_soloActivas ? 'Activas' : _filtroEstado!.etiquetaVisible}' : ''}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            if (_error != null) ...[
              _mensajePersonal(
                'No se pudieron cargar tus incidencias.',
                _error!,
                Icons.error_outline_rounded,
                accion: OutlinedButton(
                  key: const Key('incidencias_reintentar'),
                  onPressed: _cargando ? null : _cargarIncidencias,
                  child: const Text('Reintentar'),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_cargando && !hayDatos)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (filtradas.isEmpty && _error == null)
              if (!hayDatos)
                _mensajePersonal(
                  'Aún no tienes incidencias reportadas.',
                  'Tus reportes aparecerán en este historial.',
                  Icons.medical_services_outlined,
                  ilustrar: true,
                )
              else
                _mensajePersonal(
                  'No hay incidencias con el filtro seleccionado.',
                  hayBusqueda
                      ? 'Prueba otro nombre o tipo de incidencia.'
                      : 'Puedes revisar los demás estados.',
                  Icons.search_off_rounded,
                  accion: OutlinedButton(
                    onPressed: () => setState(() {
                      _busquedaListado.clear();
                      _soloActivas = false;
                      _filtroEstado = null;
                    }),
                    child: const Text('Restablecer búsqueda y filtros'),
                  ),
                )
            else
              for (final incidencia in filtradas) ...[
                _TarjetaIncidenciaListado(
                  incidencia: incidencia,
                  estiloSeguimiento: true,
                  estiloPersonal: true,
                  puedeGestionarEstados: false,
                  procesandoCambio: false,
                  alAbrirDetalle: () => _mostrarDetalleIncidencia(incidencia),
                  alCambiarEstado: () {},
                ),
                const SizedBox(height: 12),
              ],
          ],
        ),
      ),
    );
  }

  Widget _mensajePersonal(
    String titulo,
    String descripcion,
    IconData icono, {
    bool ilustrar = false,
    Widget? accion,
  }) => TarjetaFormularioPatitas(
    mostrarHojasDecorativas: false,
    hijo: Column(
      children: [
        if (ilustrar)
          Image.asset(
            'assets/imagenes/ilustracion_perro_gato.png',
            height: 112,
            fit: BoxFit.contain,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) =>
                Icon(icono, size: 42, color: EstiloListadoPatitas.naranja),
          )
        else
          Icon(icono, size: 36, color: EstiloListadoPatitas.naranja),
        const SizedBox(height: 10),
        Text(
          titulo,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: TemaPatitas.colorMarronOscuro,
          ),
        ),
        const SizedBox(height: 6),
        Text(descripcion, textAlign: TextAlign.center),
        if (accion != null) ...[const SizedBox(height: 12), accion],
      ],
    ),
  );

  Widget _envolverListado(Widget listado) => _estiloSeguimiento
      ? FondoListadoPatitas(
          child: RefreshIndicator(
            onRefresh: _cargarIncidencias,
            child: listado,
          ),
        )
      : listado;

  Widget _botonExportarGoogleSheets({bool compacto = false}) =>
      FilledButton.icon(
        key: const Key('exportar_google_sheets'),
        onPressed: _exportandoSheets ? null : _exportarGoogleSheets,
        style: FilledButton.styleFrom(
          backgroundColor: Colors.green.shade700,
          minimumSize: compacto ? const Size(0, 48) : const Size.fromHeight(48),
          tapTargetSize: compacto ? MaterialTapTargetSize.padded : null,
          padding: compacto
              ? const EdgeInsets.symmetric(horizontal: 14, vertical: 8)
              : null,
        ),
        icon: _exportandoSheets
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.table_chart_outlined),
        label: Text(
          _exportandoSheets
              ? 'Exportando incidencias...'
              : 'Exportar a Google Sheets',
        ),
      );

  Widget _resumenSeguimiento() => FilaIndicadoresListadoPatitas(
    indicadores: [
      for (final estado in EstadoIncidencia.values)
        IndicadorResumenPatitas(
          key: ValueKey('indicador_incidencia_${estado.codigoBd}'),
          etiqueta: switch (estado) {
            EstadoIncidencia.reportada => 'Reportadas',
            EstadoIncidencia.enAtencion => 'En atención',
            EstadoIncidencia.resuelta => 'Resueltas',
          },
          contador:
              _cargando && _incidencias.isEmpty ||
                  _error != null && _incidencias.isEmpty
              ? null
              : _contarPorEstado(estado),
          icono: _paletaIncidencia(estado).icono,
          colorFondo: _paletaIncidencia(estado).fondo,
          colorBorde: _paletaIncidencia(estado).borde,
          colorTexto: _paletaIncidencia(estado).texto,
          seleccionada: _soloActivas
              ? estado != EstadoIncidencia.resuelta
              : _filtroEstado == estado,
          alPresionar: () => setState(() {
            final repetido = !_soloActivas && _filtroEstado == estado;
            _soloActivas = false;
            _filtroEstado = repetido ? null : estado;
          }),
        ),
    ],
  );

  Widget _buscadorSeguimiento() => TextField(
    key: const ValueKey('busqueda_incidencias_seguimiento'),
    controller: _busquedaListado,
    onChanged: (_) => setState(() {}),
    textInputAction: TextInputAction.search,
    onSubmitted: (_) => FocusScope.of(context).unfocus(),
    decoration: EstiloListadoPatitas.buscador(
      accionLimpiar: _busquedaListado.text.isEmpty
          ? null
          : IconButton(
              tooltip: 'Borrar búsqueda',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => setState(() => _busquedaListado.clear()),
            ),
    ),
  );

  Widget _filtrosSeguimiento() => Wrap(
    spacing: 6,
    runSpacing: 4,
    children: [
      for (final (especie, etiqueta) in EstiloListadoPatitas.opcionesEspecie)
        FiltroEspecieListadoPatitas(
          key: ValueKey('especie_incidencia_$especie'),
          especie: especie,
          etiqueta: etiqueta,
          seleccionado: _especieListado == especie,
          alSeleccionar: (_) => setState(() => _especieListado = especie),
        ),
    ],
  );

  Widget _contadorSeguimiento(int cantidad) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 8,
    children: [
      Semantics(
        liveRegion: true,
        child: Text(
          '${_soloActivas ? 'Activas' : _filtroEstado?.etiquetaVisible ?? 'Todas'} · '
          '$cantidad ${cantidad == 1 ? 'incidencia' : 'incidencias'}',
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: TemaPatitas.colorMarronOscuro,
          ),
        ),
      ),
      if (_soloActivas || _filtroEstado != null)
        TextButton.icon(
          key: const ValueKey('incidencias_ver_todas_seguimiento'),
          onPressed: () => setState(() {
            _soloActivas = false;
            _filtroEstado = null;
          }),
          icon: const Icon(Icons.filter_alt_off_outlined, size: 18),
          label: const Text('Ver todas'),
          style: TextButton.styleFrom(
            foregroundColor: TemaPatitas.colorMarronOscuro,
          ),
        ),
    ],
  );

  Widget _construirEncabezadoInformativo() {
    final titulo = _puedeGestionarEstados
        ? 'Seguimiento y atención en campus'
        : 'Seguimiento de tus reportes';
    final descripcion = _puedeGestionarEstados
        ? (_estiloSeguimiento
              ? 'Reportada → En atención → Resuelta.'
              : 'Consulta las incidencias reportadas y actualiza su estado siguiendo el flujo oficial: Reportada → En atención → Resuelta.')
        : 'Consulta el estado actual y el historial de atención de las incidencias que has reportado para los animales comunitarios.';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF6E6),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFF3D5AE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.medical_services_outlined,
            color: TemaPatitas.colorNaranjaPrimario,
            size: 26,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  titulo,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  descripcion,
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
    );
  }

  Widget _construirResumenContadores() {
    final reportadas = _contarPorEstado(EstadoIncidencia.reportada);
    final enAtencion = _contarPorEstado(EstadoIncidencia.enAtencion);
    final resueltas = _contarPorEstado(EstadoIncidencia.resuelta);

    return Row(
      children: [
        Expanded(
          child: _ChipContadorEstado(
            etiqueta: 'Reportadas',
            cantidad: reportadas,
            colorFondo: const Color(0xFFFEEBD0),
            colorTexto: const Color(0xFFB45309),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ChipContadorEstado(
            etiqueta: 'En atención',
            cantidad: enAtencion,
            colorFondo: const Color(0xFFDFF2FE),
            colorTexto: const Color(0xFF0369A1),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _ChipContadorEstado(
            etiqueta: 'Resueltas',
            cantidad: resueltas,
            colorFondo: const Color(0xFFE4F7EC),
            colorTexto: const Color(0xFF0A6847),
          ),
        ),
      ],
    );
  }

  Widget _construirBarraFiltros() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          key: const Key('filtro_incidencia_todas'),
          label: const Text('Todas'),
          selected: !_soloActivas && _filtroEstado == null,
          onSelected: (_) {
            setState(() {
              _soloActivas = false;
              _filtroEstado = null;
            });
          },
        ),
        ChoiceChip(
          key: const Key('filtro_incidencia_activas'),
          label: const Text('Activas'),
          selected: _soloActivas,
          onSelected: (_) {
            setState(() {
              _soloActivas = true;
              _filtroEstado = null;
            });
          },
        ),
        ChoiceChip(
          key: const Key('filtro_incidencia_reportada'),
          label: const Text('Reportada'),
          selected:
              !_soloActivas && _filtroEstado == EstadoIncidencia.reportada,
          onSelected: (_) {
            setState(() {
              _soloActivas = false;
              _filtroEstado = EstadoIncidencia.reportada;
            });
          },
        ),
        ChoiceChip(
          key: const Key('filtro_incidencia_en_atencion'),
          label: const Text('En atención'),
          selected:
              !_soloActivas && _filtroEstado == EstadoIncidencia.enAtencion,
          onSelected: (_) {
            setState(() {
              _soloActivas = false;
              _filtroEstado = EstadoIncidencia.enAtencion;
            });
          },
        ),
        ChoiceChip(
          key: const Key('filtro_incidencia_resuelta'),
          label: const Text('Resuelta'),
          selected: !_soloActivas && _filtroEstado == EstadoIncidencia.resuelta,
          onSelected: (_) {
            setState(() {
              _soloActivas = false;
              _filtroEstado = EstadoIncidencia.resuelta;
            });
          },
        ),
      ],
    );
  }

  Widget _construirTarjetaError(String mensaje) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFDE8E8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.redAccent),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: Colors.redAccent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              mensaje,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Color(0xFF7F1D1D),
              ),
            ),
          ),
          TextButton(
            key: const Key('incidencias_reintentar'),
            onPressed: _cargando ? null : _cargarIncidencias,
            child: const Text('Reintentar'),
          ),
        ],
      ),
    );
  }

  Widget _construirEstadoVacio() {
    final hayFiltroBusqueda =
        _estiloSeguimiento &&
        (_busquedaListado.text.trim().isNotEmpty || _especieListado != 'Todos');
    final hayFiltroActivo = _soloActivas || _filtroEstado != null;
    if (hayFiltroBusqueda) {
      return TarjetaFormularioPatitas(
        mostrarHojasDecorativas: false,
        hijo: Column(
          children: [
            const Icon(Icons.search_off_rounded, size: 40),
            const Text(
              'No hay incidencias que coincidan con la búsqueda.',
              textAlign: TextAlign.center,
            ),
            TextButton(
              onPressed: () => setState(() {
                _busquedaListado.clear();
                _especieListado = 'Todos';
              }),
              child: const Text('Restablecer búsqueda y especie'),
            ),
          ],
        ),
      );
    }
    return TarjetaFormularioPatitas(
      mostrarHojasDecorativas: false,
      hijo: Column(
        children: [
          const Icon(
            Icons.assignment_turned_in_outlined,
            size: 42,
            color: TemaPatitas.colorVerdeEsmeralda,
          ),
          const SizedBox(height: 10),
          Text(
            hayFiltroActivo
                ? 'No hay incidencias con el filtro seleccionado.'
                : 'No hay incidencias registradas para mostrar.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hayFiltroActivo
                ? 'Puedes cambiar el filtro para revisar otros estados.'
                : (_puedeGestionarEstados
                      ? 'Cuando la comunidad reporte una incidencia aparecerá en este listado.'
                      : 'Si observas un animal comunitario herido, desorientado o fuera de su zona habitual, puedes reportarlo desde aquí.'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: TemaPatitas.colorTextoSecundario,
            ),
          ),
          if (hayFiltroActivo && !_estiloSeguimiento) ...[
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () {
                setState(() {
                  _soloActivas = false;
                  _filtroEstado = null;
                });
              },
              child: const Text('Ver todas las incidencias'),
            ),
          ],
        ],
      ),
    );
  }
}

({Color fondo, Color borde, Color texto, IconData icono}) _paletaIncidencia(
  EstadoIncidencia estado,
) => switch (estado) {
  EstadoIncidencia.reportada => (
    fondo: const Color(0xFFFFE6C5),
    borde: const Color(0xFFF0BC85),
    texto: const Color(0xFF8A4305),
    icono: Icons.schedule_rounded,
  ),
  EstadoIncidencia.enAtencion => (
    fondo: const Color(0xFFC7E8F9),
    borde: const Color(0xFF80BFE0),
    texto: const Color(0xFF0A4D8C),
    icono: Icons.medical_services_outlined,
  ),
  EstadoIncidencia.resuelta => (
    fondo: const Color(0xFFD8F3DC),
    borde: const Color(0xFF95D5B2),
    texto: const Color(0xFF0A6847),
    icono: Icons.check_circle_outline_rounded,
  ),
};

ButtonStyle _estiloBotonAccionIncidencia() =>
    estiloBotonPrimarioNaranja().copyWith(
      minimumSize: const WidgetStatePropertyAll<Size>(Size(0, 42)),
      padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
        EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      ),
      textStyle: const WidgetStatePropertyAll<TextStyle>(
        TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
      ),
    );

class _ChipContadorEstado extends StatelessWidget {
  final String etiqueta;
  final int cantidad;
  final Color colorFondo;
  final Color colorTexto;

  const _ChipContadorEstado({
    required this.etiqueta,
    required this.cantidad,
    required this.colorFondo,
    required this.colorTexto,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: colorFondo,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Text(
            '$cantidad',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: colorTexto,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            etiqueta,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: colorTexto,
            ),
          ),
        ],
      ),
    );
  }
}

class _InsigniaEstadoIncidencia extends StatelessWidget {
  final EstadoIncidencia estado;

  const _InsigniaEstadoIncidencia({required this.estado});

  @override
  Widget build(BuildContext context) {
    final (Color fondo, Color texto) = switch (estado) {
      EstadoIncidencia.reportada => (
        const Color(0xFFFEEBD0),
        const Color(0xFFB45309),
      ),
      EstadoIncidencia.enAtencion => (
        const Color(0xFFDFF2FE),
        const Color(0xFF0369A1),
      ),
      EstadoIncidencia.resuelta => (
        const Color(0xFFE4F7EC),
        const Color(0xFF0A6847),
      ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        estado.etiquetaVisible,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          color: texto,
        ),
      ),
    );
  }
}

String _fechaPersonalIncidencia(DateTime fecha) {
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

class _TarjetaIncidenciaListado extends StatelessWidget {
  final IncidenciaModelo incidencia;
  final bool estiloSeguimiento;
  final bool estiloPersonal;
  final bool puedeGestionarEstados;
  final bool procesandoCambio;
  final VoidCallback alAbrirDetalle;
  final VoidCallback alCambiarEstado;

  const _TarjetaIncidenciaListado({
    required this.incidencia,
    required this.estiloSeguimiento,
    this.estiloPersonal = false,
    required this.puedeGestionarEstados,
    required this.procesandoCambio,
    required this.alAbrirDetalle,
    required this.alCambiarEstado,
  });

  @override
  Widget build(BuildContext context) {
    final accionSiguiente = incidencia.estado.etiquetaAccionSiguiente;
    if (estiloSeguimiento) return _tarjetaSeguimiento(accionSiguiente);

    return Material(
      key: ValueKey('tarjeta_incidencia_${incidencia.id}'),
      color: TemaPatitas.colorSuperficie,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: TemaPatitas.colorBordeCampo.withValues(alpha: 0.85),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: alAbrirDetalle,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          incidencia.nombreAnimal,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: TemaPatitas.colorMarronOscuro,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          incidencia.tipo.etiquetaVisible,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: TemaPatitas.colorNaranjaPrimario,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _InsigniaEstadoIncidencia(estado: incidencia.estado),
                ],
              ),

              const SizedBox(height: 8),

              _InsigniaOrigenIncidencia(incidencia: incidencia),

              const SizedBox(height: 8),

              Text(
                incidencia.descripcion,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  color: TemaPatitas.colorTextoPrincipal,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.schedule_rounded,
                        size: 14,
                        color: TemaPatitas.colorTextoSecundario,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        incidencia.fechaRegistroVisible,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: TemaPatitas.colorTextoSecundario,
                        ),
                      ),
                    ],
                  ),
                  if (incidencia.zona != null &&
                      incidencia.zona!.trim().isNotEmpty)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.place_outlined,
                          size: 14,
                          color: TemaPatitas.colorVerdeEsmeralda,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          incidencia.zona!,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: TemaPatitas.colorVerdeEsmeralda,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    key: Key('incidencia_ver_detalle_${incidencia.id}'),
                    onPressed: alAbrirDetalle,
                    icon: const Icon(Icons.history_rounded, size: 18),
                    label: const Text('Ver detalle e historial'),
                  ),
                  if (puedeGestionarEstados && accionSiguiente != null)
                    FilledButton.icon(
                      key: Key('incidencia_cambiar_estado_${incidencia.id}'),
                      style: _estiloBotonAccionIncidencia(),
                      onPressed: procesandoCambio ? null : alCambiarEstado,
                      icon: const Icon(Icons.sync_alt_rounded, size: 18),
                      label: Text(
                        procesandoCambio ? 'Actualizando...' : accionSiguiente,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tarjetaSeguimiento(String? accionSiguiente) {
    final paleta = _paletaIncidencia(incidencia.estado);
    return Material(
      key: ValueKey('tarjeta_incidencia_${incidencia.id}'),
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: EstiloListadoPatitas.borde, width: 1.2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: alAbrirDetalle,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Text(
                      incidencia.nombreAnimal,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                    InsigniaListadoPatitas(
                      etiqueta: incidencia.estado.etiquetaVisible,
                      fondo: paleta.fondo,
                      borde: paleta.borde,
                      texto: paleta.texto,
                      icono: paleta.icono,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              DatoListadoPatitas(
                icono: Icons.medical_services_outlined,
                colorIcono: EstiloListadoPatitas.naranja,
                texto: incidencia.tipo.etiquetaVisible,
                destacado: true,
              ),
              const SizedBox(height: 4),
              _InsigniaOrigenIncidencia(incidencia: incidencia),
              const SizedBox(height: 4),
              Text(
                incidencia.descripcion,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: TemaPatitas.colorTextoPrincipal,
                ),
              ),
              const SizedBox(height: 4),
              DatoListadoPatitas(
                icono: Icons.schedule_rounded,
                colorIcono: paleta.texto,
                texto: estiloPersonal
                    ? _fechaPersonalIncidencia(incidencia.fechaRegistro)
                    : incidencia.fechaRegistroVisible,
              ),
              if (incidencia.zona != null &&
                  incidencia.zona!.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                DatoListadoPatitas(
                  icono: Icons.location_on_outlined,
                  colorIcono: EstiloListadoPatitas.naranja,
                  texto: incidencia.zona!,
                ),
              ],
              const SizedBox(height: 8),
              if (estiloPersonal)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: Key('incidencia_ver_detalle_${incidencia.id}'),
                    onPressed: alAbrirDetalle,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      foregroundColor: EstiloListadoPatitas.naranja,
                      backgroundColor: EstiloListadoPatitas.crema,
                      side: const BorderSide(
                        color: EstiloListadoPatitas.naranja,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.history_rounded, size: 18),
                    label: const Text(
                      'Ver detalle e historial',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      key: Key('incidencia_ver_detalle_${incidencia.id}'),
                      onPressed: alAbrirDetalle,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        backgroundColor: EstiloListadoPatitas.crema,
                        foregroundColor: TemaPatitas.colorMarronOscuro,
                        side: const BorderSide(
                          color: EstiloListadoPatitas.borde,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                      ),
                      icon: const Icon(Icons.history_rounded, size: 17),
                      label: const Text('Ver detalle e historial'),
                    ),
                    if (puedeGestionarEstados && accionSiguiente != null)
                      FilledButton.icon(
                        key: Key('incidencia_cambiar_estado_${incidencia.id}'),
                        style: _estiloBotonAccionIncidencia().copyWith(
                          minimumSize: const WidgetStatePropertyAll<Size>(
                            Size(0, 48),
                          ),
                        ),
                        onPressed: procesandoCambio ? null : alCambiarEstado,
                        icon: const Icon(Icons.sync_alt_rounded, size: 18),
                        label: Text(
                          procesandoCambio
                              ? 'Actualizando...'
                              : accionSiguiente,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HojaDetalleIncidencia extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final IncidenciaModelo incidenciaInicial;
  final bool estiloSeguimiento;
  final bool estiloPersonal;
  final bool puedeGestionarEstados;
  final Future<IncidenciaModelo?> Function(IncidenciaModelo) alCambiarEstado;
  final ValueChanged<IncidenciaModelo> alActualizarDetalle;

  const _HojaDetalleIncidencia({
    required this.perfil,
    required this.incidenciaInicial,
    required this.estiloSeguimiento,
    required this.estiloPersonal,
    required this.puedeGestionarEstados,
    required this.alCambiarEstado,
    required this.alActualizarDetalle,
  });

  @override
  State<_HojaDetalleIncidencia> createState() => _HojaDetalleIncidenciaEstado();
}

class _HojaDetalleIncidenciaEstado extends State<_HojaDetalleIncidencia> {
  late IncidenciaModelo _incidencia;
  bool _cargandoDetalle = false;
  bool _cambiandoEstado = false;
  String? _errorDetalle;

  @override
  void initState() {
    super.initState();
    _incidencia = widget.incidenciaInicial;
    _refrescarDetalle();
  }

  Future<void> _refrescarDetalle() async {
    setState(() {
      _cargandoDetalle = true;
      _errorDetalle = null;
    });
    try {
      final detalle = await ServicioIncidencias.proveedor.obtenerDetalle(
        _incidencia.id,
      );
      if (!mounted) return;
      setState(() {
        _incidencia = detalle;
        _cargandoDetalle = false;
      });
      widget.alActualizarDetalle(detalle);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _cargandoDetalle = false;
        _errorDetalle = ServicioIncidencias.mensajeError(error);
      });
    }
  }

  Future<void> _avanzarEstadoDesdeDetalle() async {
    if (_cambiandoEstado) return;
    setState(() {
      _cambiandoEstado = true;
    });
    final actualizada = await widget.alCambiarEstado(_incidencia);
    if (!mounted) return;
    setState(() {
      if (actualizada != null) {
        _incidencia = actualizada;
      }
      _cambiandoEstado = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.estiloPersonal) return _detallePersonal();
    final accionSiguiente = _incidencia.estado.etiquetaAccionSiguiente;

    final historial = _incidencia.historial;
    final paleta = _paletaIncidencia(_incidencia.estado);

    return SafeArea(
      child: SingleChildScrollView(
        key: const ValueKey('detalle_incidencia_desplazamiento'),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Detalle de la incidencia',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: TemaPatitas.colorMarronOscuro,
                    ),
                  ),
                  if (widget.estiloSeguimiento)
                    InsigniaListadoPatitas(
                      etiqueta: _incidencia.estado.etiquetaVisible,
                      icono: paleta.icono,
                      fondo: paleta.fondo,
                      borde: paleta.borde,
                      texto: paleta.texto,
                    )
                  else
                    _InsigniaEstadoIncidencia(estado: _incidencia.estado),
                ],
              ),
            ),
            const Divider(height: 22),

            _InsigniaOrigenIncidencia(incidencia: _incidencia),

            const SizedBox(height: 12),

            _filaDetalle('Animal:', _incidencia.nombreAnimal),
            if (_incidencia.identificadorAnimal != null &&
                _incidencia.identificadorAnimal!.trim().isNotEmpty)
              _filaDetalle('Identificador:', _incidencia.identificadorAnimal!),
            _filaDetalle(
              'Tipo de incidencia:',
              _incidencia.tipo.etiquetaVisible,
            ),
            _filaDetalle('Descripción:', _incidencia.descripcion),
            _filaDetalle('Fecha de reporte:', _incidencia.fechaRegistroVisible),
            if (_incidencia.fechaActualizacionVisible != null)
              _filaDetalle(
                'Última actualización:',
                _incidencia.fechaActualizacionVisible!,
              ),
            if (_incidencia.fechaResolucionVisible != null)
              _filaDetalle(
                'Fecha de resolución:',
                _incidencia.fechaResolucionVisible!,
              ),
            if (_incidencia.responsableVisible != null)
              _filaDetalle(
                'Responsable de atención:',
                _incidencia.responsableVisible!,
              ),
            if (_incidencia.zona != null && _incidencia.zona!.trim().isNotEmpty)
              _filaDetalle('Zona:', _incidencia.zona!),
            if (_incidencia.coordenadasVisibles != null)
              _filaDetalle(
                'Coordenadas GPS:',
                _incidencia.coordenadasVisibles!,
              ),
            if (!_cargandoDetalle && _errorDetalle == null) ...[
              const SizedBox(height: 14),

              TarjetaAvistamientoIncidencia(
                key: ValueKey('avistamiento_incidencia_${_incidencia.id}'),
                incidencia: _incidencia,
                perfil: widget.perfil,
              ),

              const SizedBox(height: 14),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                const Icon(
                  Icons.history_rounded,
                  size: 20,
                  color: TemaPatitas.colorVerdeEsmeralda,
                ),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Historial de estados',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: TemaPatitas.colorMarronOscuro,
                    ),
                  ),
                ),
                if (_cargandoDetalle)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (_errorDetalle != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _errorDetalle!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Colors.redAccent,
                  ),
                ),
              ),
            if (historial.isEmpty)
              const Text(
                'Estado inicial: Reportada.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: TemaPatitas.colorTextoSecundario,
                ),
              )
            else
              for (final cambio in historial)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBF5),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFEBD9C3)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          cambio.resumenTransicion,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: TemaPatitas.colorMarronOscuro,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${cambio.autorVisible} · ${cambio.fechaCambioVisible}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: TemaPatitas.colorTextoSecundario,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 6,
                children: [
                  TextButton(
                    key: const ValueKey('detalle_incidencia_cerrar'),
                    style: widget.estiloSeguimiento
                        ? TextButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            tapTargetSize: MaterialTapTargetSize.padded,
                            foregroundColor: TemaPatitas.colorMarronOscuro,
                          )
                        : null,
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cerrar'),
                  ),
                  if (widget.puedeGestionarEstados &&
                      accionSiguiente != null) ...[
                    FilledButton.icon(
                      key: Key('detalle_cambiar_estado_${_incidencia.id}'),
                      style: widget.estiloSeguimiento
                          ? _estiloBotonAccionIncidencia().copyWith(
                              minimumSize: const WidgetStatePropertyAll<Size>(
                                Size(0, 48),
                              ),
                              tapTargetSize: MaterialTapTargetSize.padded,
                            )
                          : _estiloBotonAccionIncidencia(),
                      onPressed: _cambiandoEstado
                          ? null
                          : _avanzarEstadoDesdeDetalle,
                      icon: const Icon(Icons.sync_alt_rounded, size: 18),
                      label: Text(accionSiguiente),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detallePersonal() {
    final i = _incidencia;
    final paleta = _paletaIncidencia(i.estado);
    final historial = [...i.historial]
      ..sort((a, b) => a.fechaCambio.compareTo(b.fechaCambio));
    final tieneIdentificador =
        i.identificadorAnimal?.trim().isNotEmpty ?? false;
    return SafeArea(
      child: FondoListadoPatitas(
        child: SingleChildScrollView(
          key: const ValueKey('detalle_incidencia_desplazamiento'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Detalle de la incidencia',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: TemaPatitas.colorMarronOscuro,
                    ),
                  ),
                  InsigniaListadoPatitas(
                    etiqueta: i.estado.etiquetaVisible,
                    icono: paleta.icono,
                    fondo: paleta.fondo,
                    borde: paleta.borde,
                    texto: paleta.texto,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _seccionPersonal('Información del animal', Icons.pets_rounded, [
                Text(
                  i.nombreAnimal,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                if (i.especieAnimal?.trim().isNotEmpty ?? false)
                  Text(i.especieAnimal!),
                const SizedBox(height: 8),
                _datoPersonal(
                  Icons.medical_services_outlined,
                  'Tipo de incidencia',
                  i.tipo.etiquetaVisible,
                ),
                const SizedBox(height: 8),
                _InsigniaOrigenIncidencia(incidencia: i),
              ]),
              _seccionPersonal(
                'Descripción',
                Icons.chat_bubble_outline_rounded,
                [Text(i.descripcion)],
              ),
              _seccionPersonal(
                'Información del reporte',
                Icons.calendar_today_outlined,
                [
                  _datoPersonal(
                    Icons.event_outlined,
                    'Fecha de reporte',
                    _fechaPersonalIncidencia(i.fechaRegistro),
                  ),
                  if (i.fechaActualizacion != null)
                    _datoPersonal(
                      Icons.update_rounded,
                      'Última actualización',
                      _fechaPersonalIncidencia(i.fechaActualizacion!),
                    ),
                  if (i.fechaResolucion != null)
                    _datoPersonal(
                      Icons.check_circle_outline,
                      'Fecha de resolución',
                      _fechaPersonalIncidencia(i.fechaResolucion!),
                    ),
                  if (i.responsableVisible != null)
                    _datoPersonal(
                      Icons.person_outline,
                      'Responsable de atención',
                      i.responsableVisible!,
                    ),
                  _datoPersonal(
                    Icons.location_on_outlined,
                    'Zona',
                    i.zona?.trim().isNotEmpty == true
                        ? i.zona!
                        : 'Sin sector registrado',
                  ),
                ],
              ),
              if (tieneIdentificador || i.coordenadasVisibles != null)
                Card(
                  color: Colors.white,
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ExpansionTile(
                    key: const ValueKey('detalle_incidencia_tecnica'),
                    leading: const Icon(
                      Icons.info_outline,
                      color: TemaPatitas.colorVerdeEsmeralda,
                    ),
                    title: const Text(
                      'Información técnica',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    children: [
                      if (tieneIdentificador)
                        _datoPersonal(
                          Icons.badge_outlined,
                          'Identificador PAT',
                          i.identificadorAnimal!,
                        ),
                      if (i.coordenadasVisibles != null)
                        _datoPersonal(
                          Icons.my_location,
                          'Coordenadas GPS',
                          i.coordenadasVisibles!,
                        ),
                    ],
                  ),
                ),
              if (!_cargandoDetalle && _errorDetalle == null) ...[
                TarjetaAvistamientoIncidencia(
                  key: ValueKey('avistamiento_incidencia_${i.id}'),
                  incidencia: i,
                  perfil: widget.perfil,
                  estiloPersonal: true,
                ),
                const SizedBox(height: 12),
              ],
              _seccionPersonal('Historial de estados', Icons.history_rounded, [
                if (_cargandoDetalle)
                  const Center(child: CircularProgressIndicator())
                else if (_errorDetalle != null) ...[
                  Text(
                    _errorDetalle!,
                    style: TextStyle(color: Colors.red.shade700),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('detalle_incidencia_reintentar'),
                    onPressed: _refrescarDetalle,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Reintentar'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                  ),
                ] else if (historial.isEmpty)
                  const Text('No hay cambios de estado registrados.')
                else
                  for (var n = 0; n < historial.length; n++)
                    _eventoPersonal(historial[n], n == historial.length - 1),
              ]),
              if (_errorDetalle != null || _cargandoDetalle)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Los datos del listado pueden no estar actualizados.',
                  ),
                ),
              OutlinedButton.icon(
                key: const ValueKey('detalle_incidencia_cerrar'),
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
                label: const Text('Cerrar'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  backgroundColor: Colors.white,
                  foregroundColor: TemaPatitas.colorVerdeEsmeralda,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _seccionPersonal(
    String titulo,
    IconData icono,
    List<Widget> contenido,
  ) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFFFD0A2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icono, color: const Color(0xFFB64800), size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  titulo,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...contenido,
        ],
      ),
    );
  }

  Widget _datoPersonal(IconData icono, String etiqueta, String valor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icono, color: const Color(0xFFB64800), size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  etiqueta,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 2),
                Text(valor),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _eventoPersonal(CambioEstadoIncidenciaModelo cambio, bool ultimo) {
    final paleta = _paletaIncidencia(cambio.estadoNuevo);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: paleta.fondo,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(paleta.icono, size: 17, color: paleta.texto),
                ),
                if (!ultimo)
                  Expanded(
                    child: Container(width: 2, color: const Color(0xFFD4DCD5)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: ultimo ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    cambio.resumenTransicion,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: paleta.texto,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(_fechaPersonalIncidencia(cambio.fechaCambio)),
                  Text(
                    cambio.autorVisible,
                    style: const TextStyle(
                      color: TemaPatitas.colorTextoSecundario,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filaDetalle(String etiqueta, String valor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: RichText(
        textScaler: widget.estiloSeguimiento
            ? MediaQuery.textScalerOf(context)
            : TextScaler.noScaling,
        text: TextSpan(
          style: const TextStyle(
            fontSize: 13,
            color: TemaPatitas.colorTextoPrincipal,
            height: 1.35,
          ),
          children: [
            TextSpan(
              text: '$etiqueta ',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: TemaPatitas.colorMarronOscuro,
              ),
            ),
            TextSpan(text: valor),
          ],
        ),
      ),
    );
  }
}

/// Identifica si una incidencia fue reportada
/// manualmente o generada por el sistema de geocercas.
class _InsigniaOrigenIncidencia extends StatelessWidget {
  final IncidenciaModelo incidencia;

  const _InsigniaOrigenIncidencia({required this.incidencia});

  @override
  Widget build(BuildContext context) {
    final automatica = incidencia.generadaAutomaticamente;

    final colorFondo = automatica
        ? const Color(0xFFE6F4EC)
        : const Color(0xFFF5F0E7);

    final colorTexto = automatica
        ? TemaPatitas.colorVerdeEsmeralda
        : TemaPatitas.colorTextoSecundario;

    return Container(
      key: ValueKey('origen_incidencia_${incidencia.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: colorFondo,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            automatica
                ? Icons.location_on_outlined
                : Icons.person_outline_rounded,
            size: 16,
            color: colorTexto,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              incidencia.origenVisible,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: colorTexto,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Identifica si una incidencia fue reportada
/// manualmente o generada por el sistema de geocercas.
