import 'package:flutter/material.dart';

import '../componentes/componentes_listados_patitas.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_ficha_animal.dart';
import 'pantalla_evaluar_animal.dart';

enum EstadoReevaluacion {
  pendiente('Pendiente', Color(0xFFFFDEB6), Color(0xFFF47520)),
  enRevision('En revisión', Color(0xFFC5E7FC), Color(0xFF056BBE)),
  resuelto('Resuelto', Color(0xFFBFEFC4), Color(0xFF18732D));

  const EstadoReevaluacion(this.etiqueta, this.fondo, this.texto);
  final String etiqueta;
  final Color fondo;
  final Color texto;
}

/// Datos de presentación. NO confundir con la evaluación inicial del animal.
/// Estos datos deberán proceder de la entidad de reevaluaciones en Supabase.
class ResumenReevaluacion {
  const ResumenReevaluacion({
    required this.id,
    required this.idAnimal,
    required this.nombreAnimal,
    required this.especie,
    required this.zona,
    required this.fecha,
    required this.estado,
    required this.motivo,
    this.urlFotografia,
  });

  final String id;
  final String idAnimal;
  final String nombreAnimal;
  final String especie;
  final String zona;
  final DateTime fecha;
  final EstadoReevaluacion estado;
  final String motivo;
  final String? urlFotografia;
}

/// Consulta de reevaluaciones y gestión del inicio de revisión.
///
/// - En modoDemostracion muestra datos ficticios identificados como tales.
/// - En modo real, cargarReevaluaciones consulta los registros desde Supabase.
/// - El inicio de revisión invoca una RPC con validación del rol en el servidor.
/// - No modifica evaluaciones ni estados de incidencias.
class PantallaReevaluacionesComportamiento extends StatefulWidget {
  const PantallaReevaluacionesComportamiento({
    super.key,
    required this.perfil,
    this.modoDemostracion = false,
    this.cargarReevaluaciones,
  });

  final PerfilUsuarioModelo perfil;
  final bool modoDemostracion;
  final Future<List<ResumenReevaluacion>> Function()? cargarReevaluaciones;

  @override
  State<PantallaReevaluacionesComportamiento> createState() =>
      _PantallaReevaluacionesComportamientoState();
}

class _PantallaReevaluacionesComportamientoState
    extends State<PantallaReevaluacionesComportamiento> {
  final _controlBusqueda = TextEditingController();
  List<ResumenReevaluacion> _registros = const [];
  String _busqueda = '';
  String _especie = 'Todos';
  EstadoReevaluacion? _estado;
  bool _cargando = false;
  String? _iniciandoReevaluacionId;
  String? _resolviendoReevaluacionId;
  String? _evaluandoId;
  String? _error;

  bool get _ocupado =>
      _cargando ||
      _iniciandoReevaluacionId != null ||
      _resolviendoReevaluacionId != null ||
      _evaluandoId != null;
  int _consulta = 0;

  bool get _tieneAcceso =>
      widget.perfil.activo &&
      (widget.perfil.rol == RolUsuario.personalAutorizado ||
          widget.perfil.rol == RolUsuario.administrador);

  bool get _hayFuente =>
      widget.modoDemostracion || widget.cargarReevaluaciones != null;

  // Los administradores pueden consultar; iniciar revisión corresponde al PA.
  bool _puedeIniciar(ResumenReevaluacion item) =>
      _tieneAcceso &&
      widget.perfil.rol == RolUsuario.personalAutorizado &&
      !widget.modoDemostracion &&
      widget.cargarReevaluaciones != null &&
      item.estado == EstadoReevaluacion.pendiente;

  bool _puedeResolverSinEvaluar(ResumenReevaluacion item) =>
      _tieneAcceso &&
      widget.perfil.rol == RolUsuario.personalAutorizado &&
      !widget.modoDemostracion &&
      widget.cargarReevaluaciones != null &&
      item.estado == EstadoReevaluacion.enRevision;

  @override
  void initState() {
    super.initState();
    if (_tieneAcceso && widget.modoDemostracion) {
      _registros = _ejemplosVisuales();
    } else if (_tieneAcceso && widget.cargarReevaluaciones != null) {
      _actualizar();
    }
  }

  @override
  void dispose() {
    _controlBusqueda.dispose();
    super.dispose();
  }

  static List<ResumenReevaluacion> _ejemplosVisuales() => [
    ResumenReevaluacion(
      id: 'ejemplo-pendiente',
      idAnimal: '',
      nombreAnimal: 'Luna',
      especie: 'Perro',
      zona: 'ESPOCH - Zona FIE',
      fecha: DateTime(2026, 11, 5, 8, 30),
      estado: EstadoReevaluacion.pendiente,
      motivo: 'Reporte de un cambio de comportamiento.',
    ),
    ResumenReevaluacion(
      id: 'ejemplo-revision',
      idAnimal: '',
      nombreAnimal: 'Luna',
      especie: 'Perro',
      zona: 'ESPOCH - Zona FIE',
      fecha: DateTime(2026, 11, 5, 8, 30),
      estado: EstadoReevaluacion.enRevision,
      motivo: 'El personal autorizado analiza el reporte.',
    ),
    ResumenReevaluacion(
      id: 'ejemplo-resuelto',
      idAnimal: '',
      nombreAnimal: 'Luna',
      especie: 'Perro',
      zona: 'ESPOCH - Zona FIE',
      fecha: DateTime(2026, 11, 5, 8, 30),
      estado: EstadoReevaluacion.resuelto,
      motivo: 'Revisión concluida y decisión registrada.',
    ),
  ];

  Future<void> _actualizar() async {
    final cargar = widget.cargarReevaluaciones;
    if (!_tieneAcceso || cargar == null || _cargando) return;
    final actual = ++_consulta;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final registros = await cargar();
      if (!mounted || actual != _consulta) return;
      setState(() {
        _registros = registros;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted || actual != _consulta) return;
      setState(() {
        _error =
            'No se pudieron consultar las reevaluaciones. Intenta actualizar.';
        _cargando = false;
      });
    }
  }

  List<ResumenReevaluacion> get _filtrados {
    final texto = _busqueda.trim().toLowerCase();
    return _registros.where((item) {
      if (_estado != null && item.estado != _estado) return false;
      if (_especie != 'Todos' &&
          item.especie.trim().toLowerCase() != _especie.toLowerCase()) {
        return false;
      }
      return texto.isEmpty || item.nombreAnimal.toLowerCase().contains(texto);
    }).toList();
  }

  String _fechaVisible(DateTime fecha) {
    final f = fecha.toLocal();
    String dos(int n) => n.toString().padLeft(2, '0');
    return '${dos(f.day)}/${dos(f.month)}/${f.year} · ${dos(f.hour)}:${dos(f.minute)}';
  }

  Future<void> _confirmarInicioRevision(ResumenReevaluacion item) async {
    if (!_puedeIniciar(item) || _ocupado) {
      return;
    }

    final confirmado = await showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        scrollable: true,
        title: const Text('Iniciar revisión'),
        content: Text(
          '¿Deseas iniciar la revisión de comportamiento de '
          '${item.nombreAnimal}? Quedará registrada a tu nombre.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogo, true),
            child: const Text('Iniciar revisión'),
          ),
        ],
      ),
    );

    if (confirmado != true || !mounted || !_puedeIniciar(item)) return;
    await _iniciarRevision(item);
  }

  Future<void> _iniciarRevision(ResumenReevaluacion item) async {
    if (!_puedeIniciar(item) || _ocupado) {
      return;
    }

    var iniciado = false;
    setState(() => _iniciandoReevaluacionId = item.id);
    try {
      await ServicioAnimales.proveedor.iniciarReevaluacionComportamiento(
        item.id,
      );
      iniciado = true;
      if (!mounted) return;
      await _actualizar();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Revisión iniciada correctamente.')),
      );
    } catch (error) {
      if (!mounted) return;
      // Otro revisor pudo tomarla antes: volver a consultar el estado.
      await _actualizar();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    } finally {
      if (mounted) setState(() => _iniciandoReevaluacionId = null);
    }
    if (!mounted || !iniciado || _error != null) return;
    for (final registro in _registros) {
      if (registro.id == item.id && _puedeResolverSinEvaluar(registro)) {
        await _continuarReevaluacion(registro);
        break;
      }
    }
  }

  Future<void> _continuarReevaluacion(ResumenReevaluacion item) async {
    if (!_puedeResolverSinEvaluar(item) || _ocupado || item.idAnimal.isEmpty) {
      return;
    }
    final opcion = await showDialog<String>(
      context: context,
      builder: (dialogo) => AlertDialog(
        scrollable: true,
        title: Text('Reevaluación de ${item.nombreAnimal}'),
        content: Text(
          'Motivo: ${item.motivo}\\n\\n'
          'Selecciona cómo continuar con la revisión.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogo, 'justificar'),
            child: const Text('Resolver con justificación'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogo, 'evaluar'),
            child: const Text('Evaluar comportamiento'),
          ),
        ],
      ),
    );
    if (!mounted || _ocupado || !_puedeResolverSinEvaluar(item)) return;
    if (opcion == 'justificar') {
      await _resolverSinNuevaEvaluacion(item);
      return;
    }
    if (opcion != 'evaluar') return;
    setState(() => _evaluandoId = item.id);
    try {
      final animal = await ServicioAnimales.proveedor.obtener(item.idAnimal);
      if (!mounted) return;
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => PantallaEvaluarAnimal(
            animal: animal,
            tipo: TipoEvaluacionAnimal.comportamiento,
            idReevaluacion: item.id,
          ),
        ),
      );
      if (mounted) await _actualizar();
    } catch (error) {
      if (!mounted) return;
      await _actualizar();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    } finally {
      if (mounted) setState(() => _evaluandoId = null);
    }
  }

  Future<void> _resolverSinNuevaEvaluacion(ResumenReevaluacion item) async {
    if (!_puedeResolverSinEvaluar(item) || _ocupado) {
      return;
    }

    final justificacion = await showDialog<String>(
      context: context,
      builder: (_) => const _DialogoJustificacionReevaluacion(),
    );
    if (!mounted ||
        justificacion == null ||
        justificacion.isEmpty ||
        _ocupado ||
        !_puedeResolverSinEvaluar(item)) {
      return;
    }

    setState(() => _resolviendoReevaluacionId = item.id);
    try {
      await ServicioAnimales.proveedor.resolverReevaluacionSinNuevaEvaluacion(
        item.id,
        justificacion,
      );
      if (!mounted) return;
      await _actualizar();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Reevaluación resuelta con justificación.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      await _actualizar();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    } finally {
      if (mounted) setState(() => _resolviendoReevaluacionId = null);
    }
  }

  Future<void> _abrirDetalle(ResumenReevaluacion item) async {
    final verFicha = await showDialog<bool>(
      context: context,
      builder: (dialogo) => AlertDialog(
        scrollable: true,
        title: Text('Reevaluación de ${item.nombreAnimal}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Estado: ${item.estado.etiqueta}'),
            const SizedBox(height: 7),
            Text('Sector: ${item.zona}'),
            const SizedBox(height: 7),
            Text('Fecha: ${_fechaVisible(item.fecha)}'),
            const SizedBox(height: 7),
            Text('Motivo: ${item.motivo}'),
            if (widget.modoDemostracion) ...[
              const SizedBox(height: 14),
              const Text(
                'Esta información es un ejemplo visual. No hay una reevaluación registrada.',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogo, false),
            child: const Text('Cerrar'),
          ),
          if (item.idAnimal.isNotEmpty && !widget.modoDemostracion)
            FilledButton(
              onPressed: () => Navigator.pop(dialogo, true),
              child: const Text('Ver ficha'),
            ),
        ],
      ),
    );
    if (verFicha != true || !mounted) return;
    try {
      final animal = await ServicioAnimales.proveedor.obtener(item.idAnimal);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => PantallaFichaAnimal(
            animal: animal,
            perfil: widget.perfil,
            idReevaluacion:
                item.estado == EstadoReevaluacion.enRevision &&
                    widget.perfil.rol == RolUsuario.personalAutorizado
                ? item.id
                : null,
          ),
        ),
      );
      if (mounted && !widget.modoDemostracion) await _actualizar();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo abrir la ficha del animal.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: TemaPatitas.colorMarronOscuro,
        title: const Text(
          'Reevaluación',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        actions: [
          if (_tieneAcceso && widget.cargarReevaluaciones != null)
            IconButton(
              tooltip: 'Actualizar reevaluaciones',
              onPressed: _ocupado ? null : _actualizar,
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: !_tieneAcceso
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Esta sección es exclusiva para personal autorizado y administración con una cuenta activa.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : FondoListadoPatitas(
              child: RefreshIndicator(
                onRefresh: widget.cargarReevaluaciones == null || _ocupado
                    ? () async {}
                    : _actualizar,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (widget.modoDemostracion)
                              _aviso(
                                'VISTA PREVIA · Datos ilustrativos, no registrados en Supabase.',
                              ),
                            if (!_hayFuente)
                              _aviso(
                                'Interfaz lista. Falta conectar el registro de reevaluaciones de Supabase.',
                              ),
                            if (widget.modoDemostracion || !_hayFuente)
                              const SizedBox(height: 12),
                            _resumen(),
                            const SizedBox(height: 14),
                            _buscador(),
                            const SizedBox(height: 12),
                            _filtrosEspecie(),
                            const SizedBox(height: 10),
                            if (_hayFuente && !_cargando && _error == null)
                              _resumenResultados(),
                            const SizedBox(height: 8),
                            if (_cargando)
                              const Padding(
                                padding: EdgeInsets.all(30),
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              )
                            else if (_error != null)
                              _mensaje(_error!, Icons.error_outline_rounded)
                            else if (!_hayFuente)
                              _mensaje(
                                'Todavía no hay una fuente de reevaluaciones conectada.',
                                Icons.storage_outlined,
                              )
                            else if (_filtrados.isEmpty)
                              _mensaje(
                                _registros.isEmpty
                                    ? 'Todavía no se han registrado reevaluaciones.'
                                    : 'No existen coincidencias con los filtros seleccionados.',
                                Icons.pets_outlined,
                              )
                            else
                              ..._filtrados.map(
                                (item) => Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: _tarjeta(item),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _aviso(String texto) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF1DA),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: TemaPatitas.colorNaranjaPrimario),
    ),
    child: Text(
      texto,
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontSize: 12,
        color: TemaPatitas.colorMarronOscuro,
        fontWeight: FontWeight.w800,
      ),
    ),
  );

  (Color, Color, Color, IconData) _estiloEstado(EstadoReevaluacion estado) =>
      switch (estado) {
        EstadoReevaluacion.pendiente => (
          const Color(0xFFFFE6C5),
          const Color(0xFFF0BC85),
          const Color(0xFF8A4305),
          Icons.schedule_rounded,
        ),
        EstadoReevaluacion.enRevision => (
          const Color(0xFFC7E8F9),
          const Color(0xFF8ECAE6),
          const Color(0xFF0A4D8C),
          Icons.fact_check_outlined,
        ),
        EstadoReevaluacion.resuelto => (
          const Color(0xFFD8F3DC),
          const Color(0xFF95D5B2),
          const Color(0xFF0A6847),
          Icons.check_circle_outline_rounded,
        ),
      };

  Widget _resumen() => FilaIndicadoresListadoPatitas(
    indicadores: [
      for (final estado in EstadoReevaluacion.values) _indicador(estado),
    ],
  );

  Widget _indicador(EstadoReevaluacion estado) {
    final (fondo, borde, texto, icono) = _estiloEstado(estado);
    return IndicadorResumenPatitas(
      key: ValueKey('filtro_reevaluacion_${estado.name}'),
      etiqueta: estado == EstadoReevaluacion.enRevision
          ? 'Revisión'
          : estado.etiqueta,
      contador: _hayFuente && !_cargando && _error == null
          ? _registros.where((r) => r.estado == estado).length
          : null,
      icono: icono,
      colorFondo: fondo,
      colorBorde: borde,
      colorTexto: texto,
      seleccionada: _estado == estado,
      alPresionar: () => setState(() {
        _estado = _estado == estado ? null : estado;
      }),
    );
  }

  Widget _buscador() => TextField(
    key: const ValueKey('buscar_reevaluacion'),
    controller: _controlBusqueda,
    onChanged: (valor) => setState(() => _busqueda = valor),
    decoration: EstiloListadoPatitas.buscador(
      accionLimpiar: _busqueda.isEmpty
          ? null
          : IconButton(
              tooltip: 'Limpiar búsqueda',
              onPressed: () => setState(() {
                _controlBusqueda.clear();
                _busqueda = '';
              }),
              icon: const Icon(Icons.close_rounded),
            ),
    ),
  );

  Widget _filtrosEspecie() => Wrap(
    spacing: 7,
    runSpacing: 4,
    children: [
      for (final (opcion, etiqueta) in EstiloListadoPatitas.opcionesEspecie)
        FiltroEspecieListadoPatitas(
          key: ValueKey('filtro_especie_reevaluacion_$opcion'),
          especie: opcion,
          etiqueta: etiqueta,
          seleccionado: _especie == opcion,
          alSeleccionar: (_) => setState(() => _especie = opcion),
        ),
    ],
  );

  Widget _resumenResultados() => Row(
    children: [
      Expanded(
        child: Text(
          '${_estado?.etiqueta ?? 'Todas'} · ${_filtrados.length} ${_filtrados.length == 1 ? 'registro' : 'registros'}',
          key: const ValueKey('resumen_resultados_reevaluacion'),
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            color: TemaPatitas.colorMarronOscuro,
            fontSize: 13,
          ),
        ),
      ),
      const SizedBox(width: 4),
      if (_estado != null)
        TextButton.icon(
          key: const ValueKey('filtro_reevaluacion_todas'),
          onPressed: _estado == null
              ? null
              : () => setState(() => _estado = null),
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

  Widget _tarjeta(ResumenReevaluacion item) {
    final (fondo, borde, texto, icono) = _estiloEstado(item.estado);
    return TarjetaListadoPatitas(
      key: ValueKey('tarjeta_reevaluacion_${item.id}'),
      fotografia: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child:
            item.urlFotografia != null && item.urlFotografia!.trim().isNotEmpty
            ? Image.network(
                item.urlFotografia!,
                fit: BoxFit.cover,
                errorBuilder: (contexto, error, traza) => _imagenSuplente(),
              )
            : _imagenSuplente(),
      ),
      nombre: item.nombreAnimal,
      estado: InsigniaListadoPatitas(
        etiqueta: item.estado.etiqueta,
        fondo: fondo,
        borde: borde,
        texto: texto,
        icono: icono,
      ),
      datos: [
        const DatoListadoPatitas(
          icono: Icons.pets_outlined,
          colorIcono: TemaPatitas.colorMarronOscuro,
          texto: 'Comportamiento',
          destacado: true,
        ),
        DatoListadoPatitas(
          icono: Icons.location_on_outlined,
          colorIcono: EstiloListadoPatitas.naranja,
          texto: item.zona.trim().isEmpty ? 'Sin sector registrado' : item.zona,
        ),
        DatoListadoPatitas(
          icono: Icons.access_time_rounded,
          colorIcono: texto,
          texto: _fechaVisible(item.fecha),
          destacado: true,
        ),
      ],
      accion: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          if (_puedeIniciar(item))
            OutlinedButton.icon(
              key: ValueKey('iniciar_reevaluacion_${item.id}'),
              onPressed: _ocupado ? null : () => _confirmarInicioRevision(item),
              icon: _iniciandoReevaluacionId == item.id
                  ? const SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow_rounded, size: 15),
              label: Text(
                _iniciandoReevaluacionId == item.id
                    ? 'Iniciando...'
                    : 'Iniciar revisión',
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: const Color(0xFFE5F3FF),
                foregroundColor: const Color(0xFF056BBE),
                side: const BorderSide(color: Color(0xFF98CFFA)),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                minimumSize: const Size(0, 48),
                tapTargetSize: MaterialTapTargetSize.padded,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
              ),
            ),
          if (_puedeResolverSinEvaluar(item))
            FilledButton.icon(
              key: ValueKey('continuar_reevaluacion_${item.id}'),
              onPressed: _ocupado ? null : () => _continuarReevaluacion(item),
              icon: const Icon(Icons.play_arrow_rounded, size: 15),
              label: const Text('Continuar reevaluación'),
            ),
          if (_puedeResolverSinEvaluar(item))
            OutlinedButton.icon(
              key: ValueKey('resolver_sin_evaluar_${item.id}'),
              onPressed: _ocupado
                  ? null
                  : () => _resolverSinNuevaEvaluacion(item),
              icon: _resolviendoReevaluacionId == item.id
                  ? const SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.fact_check_outlined, size: 15),
              label: Text(
                _resolviendoReevaluacionId == item.id
                    ? 'Resolviendo...'
                    : 'Resolver sin evaluar',
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: const Color(0xFFE9F8EA),
                foregroundColor: const Color(0xFF18732D),
                side: const BorderSide(color: Color(0xFF91C69B)),
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                minimumSize: const Size(0, 48),
                tapTargetSize: MaterialTapTargetSize.padded,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                ),
              ),
            ),
          BotonDetalleListadoPatitas(
            claveBoton: ValueKey('ver_detalle_reevaluacion_${item.id}'),
            alPresionar: () {
              if (!_ocupado) _abrirDetalle(item);
            },
          ),
        ],
      ),
    );
  }

  Widget _imagenSuplente() => Image.asset(
    'assets/imagenes/ilustracion_perro_gato.png',
    fit: BoxFit.cover,
    errorBuilder: (contexto, error, traza) => Container(
      color: const Color(0xFFFCE5D5),
      child: const Icon(
        Icons.pets_rounded,
        color: TemaPatitas.colorNaranjaPrimario,
        size: 40,
      ),
    ),
  );

  Widget _mensaje(String texto, IconData icono) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 30),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFFFD7B1)),
    ),
    child: Column(
      children: [
        Icon(icono, size: 38, color: TemaPatitas.colorNaranjaPrimario),
        const SizedBox(height: 10),
        Text(
          texto,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: TemaPatitas.colorMarronOscuro,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}

class _DialogoJustificacionReevaluacion extends StatefulWidget {
  const _DialogoJustificacionReevaluacion();

  @override
  State<_DialogoJustificacionReevaluacion> createState() =>
      _DialogoJustificacionReevaluacionEstado();
}

class _DialogoJustificacionReevaluacionEstado
    extends State<_DialogoJustificacionReevaluacion> {
  final _formulario = GlobalKey<FormState>();
  final _controlador = TextEditingController();

  @override
  void dispose() {
    _controlador.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Resolver sin nueva evaluación'),
      content: Form(
        key: _formulario,
        child: TextFormField(
          controller: _controlador,
          maxLines: 3,
          maxLength: 2000,
          decoration: const InputDecoration(
            labelText: 'Justificación del personal autorizado',
            alignLabelWithHint: true,
          ),
          validator: (valor) {
            final texto = valor?.trim() ?? '';
            if (texto.isEmpty) {
              return 'Explica por qué no se necesita otra evaluación';
            }
            if (texto.runes.length > 2000) {
              return 'No puede superar los 2000 caracteres';
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            if (_formulario.currentState?.validate() ?? false) {
              Navigator.pop(context, _controlador.text.trim());
            }
          },
          child: const Text('Resolver'),
        ),
      ],
    );
  }
}
