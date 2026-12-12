import 'package:flutter/material.dart';

import '../componentes/componentes_gestion_animal.dart';
import '../modelos/animal_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../tema/tema_patitas.dart';

// Naranja de acción con contraste suficiente para texto blanco.
// Se limita al módulo de evaluación y gestión sanitaria.
const _naranjaAccionGestion = Color(0xFFBF4D0B);

// Fondo institucional compartido por las pantallas de gestión y evaluación.
// La imagen permanece detrás del contenido, sin interceptar los gestos.
class _FondoGestionAnimal extends StatelessWidget {
  final Widget child;

  const _FondoGestionAnimal({required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: Image.asset(
                'assets/imagenes/fondo_autenticacion.png',
                fit: BoxFit.cover,
                errorBuilder: (contexto, error, traza) =>
                    const ColoredBox(color: TemaPatitas.colorCremaFondo),
              ),
            ),
          ),
        ),
        SafeArea(child: child),
      ],
    );
  }
}

enum TipoEvaluacionAnimal { revision, vacunacion, comportamiento }

enum _EntradaVacunacion {
  completa,
  aplicada,
  programada,
  historial,
  evaluacion,
}

/// Panel de acceso: no guarda datos. Cada acción usa la evaluación existente.
class PantallaGestionSanitaria extends StatefulWidget {
  final AnimalModelo animal;
  const PantallaGestionSanitaria({super.key, required this.animal});

  @override
  State<PantallaGestionSanitaria> createState() => _EstadoGestionSanitaria();
}

class _EstadoGestionSanitaria extends State<PantallaGestionSanitaria> {
  bool _abriendo = false;

  Future<void> _abrir(_EntradaVacunacion entrada) async {
    if (_abriendo) return;
    setState(() => _abriendo = true);
    try {
      final guardado = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => PantallaEvaluarAnimal._desdePanel(
            animal: widget.animal,
            entrada: entrada,
          ),
        ),
      );
      if (!mounted) return;
      if (guardado == true) {
        // La ficha recupera la información del servidor, como antes.
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) setState(() => _abriendo = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final animal = widget.animal;
    final aplicadas = animal.historialVacunaciones
        .where((v) => v.esAplicada)
        .length;
    final programadas = animal.historialVacunaciones
        .where((v) => v.esProgramada)
        .length;
    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: TemaPatitas.colorMarronOscuro,
        title: const Text(
          'Gestión sanitaria',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: _FondoGestionAnimal(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  IdentidadGestionAnimal(
                    animal: animal,
                    detalle: EstadoEvaluacionGestion(
                      estado: animal.estadoVacunacion,
                      prefijo: 'Validación',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _resumen(
                          'Aplicadas',
                          aplicadas,
                          Icons.vaccines_outlined,
                          const Color(0xFF0A6847),
                          const Color(0xFFEAF6EE),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _resumen(
                          'Programadas',
                          programadas,
                          Icons.event_available_outlined,
                          const Color(0xFF805000),
                          const Color(0xFFFFF2DB),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Registrar o programar',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: TemaPatitas.colorMarronOscuro,
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const ValueKey('panel_registrar_vacuna'),
                    onPressed: _abriendo
                        ? null
                        : () => _abrir(_EntradaVacunacion.aplicada),
                    style: FilledButton.styleFrom(
                      backgroundColor: _naranjaAccionGestion,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 52),
                    ),
                    icon: const Icon(Icons.vaccines_outlined),
                    label: const Text(
                      'Registrar vacuna aplicada',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const ValueKey('panel_programar_vacuna'),
                    onPressed: _abriendo
                        ? null
                        : () => _abrir(_EntradaVacunacion.programada),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: TemaPatitas.colorMarronOscuro,
                      minimumSize: const Size(0, 52),
                    ),
                    icon: const Icon(Icons.event_available_outlined),
                    label: const Text(
                      'Programar vacuna',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Consultar y evaluar',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: TemaPatitas.colorMarronOscuro,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _opcion(
                    clave: 'panel_historial_vacunas',
                    icono: Icons.history_edu_rounded,
                    titulo: 'Historial de vacunación',
                    subtitulo: 'Consulta y edita las dosis registradas.',
                    entrada: _EntradaVacunacion.historial,
                  ),
                  const SizedBox(height: 10),
                  _opcion(
                    clave: 'panel_evaluar_vacunacion',
                    icono: Icons.verified_outlined,
                    titulo: 'Seguimiento de vacunación',
                    subtitulo: 'Reporta o resuelve motivos de atención y actualiza observaciones.',
                    entrada: _EntradaVacunacion.evaluacion,
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Programar una dosis no significa que ya se haya aplicado.',
                    style: TextStyle(
                      fontSize: 12,
                      color: TemaPatitas.colorTextoSecundario,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _resumen(
    String titulo,
    int cantidad,
    IconData icono,
    Color color,
    Color fondo,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE0D7C8)),
      ),
      child: Column(
        children: [
          Icon(icono, color: color, size: 25),
          const SizedBox(height: 5),
          Text(
            '$cantidad',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          Text(
            titulo,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: TemaPatitas.colorTextoPrincipal,
            ),
          ),
        ],
      ),
    );
  }

  Widget _opcion({
    required String clave,
    required IconData icono,
    required String titulo,
    required String subtitulo,
    required _EntradaVacunacion entrada,
  }) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE0D7C8)),
      ),
      child: ListTile(
        key: ValueKey(clave),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        leading: Icon(icono, color: TemaPatitas.colorVerdeEsmeralda),
        title: Text(
          titulo,
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            color: TemaPatitas.colorMarronOscuro,
          ),
        ),
        subtitle: Text(subtitulo),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: _abriendo ? null : () => _abrir(entrada),
      ),
    );
  }
}

class PantallaEvaluarAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final TipoEvaluacionAnimal tipo;
  // Solo para una reevaluación ya iniciada por personal autorizado.
  final String? idReevaluacion;
  final _EntradaVacunacion _entradaVacunacion;
  const PantallaEvaluarAnimal({
    super.key,
    required this.animal,
    required this.tipo,
    this.idReevaluacion,
  }) : _entradaVacunacion = _EntradaVacunacion.completa;

  const PantallaEvaluarAnimal._desdePanel({
    required this.animal,
    required _EntradaVacunacion entrada,
  }) : tipo = TipoEvaluacionAnimal.vacunacion,
       idReevaluacion = null,
       _entradaVacunacion = entrada;
  @override
  State<PantallaEvaluarAnimal> createState() => _EstadoEvaluarAnimal();
}

class _EstadoEvaluarAnimal extends State<PantallaEvaluarAnimal> {
  final _formulario = GlobalKey<FormState>();
  final _descripcion = TextEditingController();
  final _recomendaciones = TextEditingController();
  final _vacuna = TextEditingController();
  final _fecha = TextEditingController();
  final _proximaDosis = TextEditingController();
  late String _estado;
  ModalidadVacunacion _modalidadVacuna = ModalidadVacunacion.aplicada;
  String? _idVacunacion;
  bool _guardando = false;
  bool _soloHistorial = false;
  bool _confirmando = false;
  bool get _tieneAplicadas =>
      widget.animal.historialVacunaciones.any((v) => v.esAplicada);
  // Filtro exclusivamente visual: no cambia la colección ni sus estados.
  int _filtroHistorial = 0;
  bool get _soloEvaluacion =>
      _esVacunacion &&
      widget._entradaVacunacion == _EntradaVacunacion.evaluacion;
  bool get _desdePanel =>
      widget._entradaVacunacion != _EntradaVacunacion.completa;
  // El acceso directo ya selecciona la modalidad; editar conserva el selector.
  bool get _registroAplicadoDirecto =>
      widget._entradaVacunacion == _EntradaVacunacion.aplicada &&
      _idVacunacion == null &&
      !_esModalidadProgramada;
  bool get _programacionDirecta =>
      widget._entradaVacunacion == _EntradaVacunacion.programada &&
      _idVacunacion == null &&
      _esModalidadProgramada;
  bool get _registroDirecto => _registroAplicadoDirecto || _programacionDirecta;
  String? _error;
  bool get _esRevision => widget.tipo == TipoEvaluacionAnimal.revision;
  bool get _esVacunacion => widget.tipo == TipoEvaluacionAnimal.vacunacion;
  bool get _esReevaluacion =>
      widget.tipo == TipoEvaluacionAnimal.comportamiento &&
      widget.idReevaluacion != null;
  bool get _esModalidadProgramada =>
      _modalidadVacuna == ModalidadVacunacion.programada;

  String get _textoBotonGuardar {
    if (_esReevaluacion) return 'Guardar y resolver reevaluación';
    if (!_esVacunacion || _soloEvaluacion) return 'Guardar evaluación';
    if (_desdePanel) {
      if (_idVacunacion != null) return 'Guardar cambios';
      if (_esModalidadProgramada) return 'Guardar programación';
      return 'Continuar al guardado';
    }
    if (_idVacunacion != null) return 'Guardar cambios y evaluación';
    if (_esModalidadProgramada) return 'Guardar programación y evaluación';
    return 'Guardar vacuna y evaluación';
  }

  // El panel solo añade confirmaciones y utiliza la RPC ya existente.
  static String _nombreEstado(String estado) => switch (estado) {
    'favorable' => 'Favorable',
    'desfavorable' => 'Requiere atención',
    _ => 'Pendiente',
  };

  static bool _mismaEvaluacion(AnimalModelo actual, AnimalModelo inicial) {
    if (actual.estadoVacunacion != inicial.estadoVacunacion ||
        actual.observacionVacunacion != inicial.observacionVacunacion ||
        actual.historialVacunaciones.length !=
            inicial.historialVacunaciones.length) {
      return false;
    }
    return inicial.historialVacunaciones.every(
      (v) => actual.historialVacunaciones.any(
        (a) =>
            a.id == v.id &&
            a.nombre == v.nombre &&
            a.fecha == v.fecha &&
            a.proximaDosis == v.proximaDosis &&
            a.observaciones == v.observaciones,
      ),
    );
  }

  Future<void> _continuarGuardado() async {
    if (!_desdePanel) {
      await _guardar();
      return;
    }
    if (_guardando ||
        _confirmando ||
        !(_formulario.currentState?.validate() ?? false)) {
      return;
    }
    FocusScope.of(context).unfocus();
    final anterior = widget.animal.estadoVacunacion;
    final observacion = widget.animal.observacionVacunacion;
    if (_idVacunacion == null && !_esModalidadProgramada) {
      await _confirmarResultado(
        titulo: 'Confirmar vacunación',
        estadoInicial: anterior == 'desfavorable'
            ? 'desfavorable'
            : 'favorable',
        elegirResultado: true,
        resumen: '${_vacuna.text.trim()} · ${_fecha.text.trim()}',
      );
      return;
    }
    // Programar no cambia el resultado. Editar tampoco, salvo cuando
    // cambia la existencia de dosis aplicadas y el resultado debe ajustarse.
    var resultado = anterior;
    final editando = _idVacunacion != null;
    final quedaranAplicadas =
        !_esModalidadProgramada ||
        widget.animal.historialVacunaciones.any(
          (v) => v.id != _idVacunacion && v.esAplicada,
        );
    if (editando && anterior != 'desfavorable') {
      if (!_esModalidadProgramada && anterior == 'pendiente') {
        resultado = 'favorable';
      }
      if (!quedaranAplicadas && anterior == 'favorable') {
        resultado = 'pendiente';
      }
    }
    if ((resultado == 'favorable' && !quedaranAplicadas) ||
        (resultado == 'desfavorable' && observacion.trim().isEmpty)) {
      setState(
        () => _error = 'Revisa primero el resultado y el motivo en Seguimiento de vacunación.',
      );
      return;
    }
    setState(() {
      _confirmando = true;
      _error = null;
    });
    bool? confirmar;
    try {
      confirmar = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            editando ? 'Confirmar cambios' : 'Confirmar programación',
          ),
          content: SingleChildScrollView(
            child: Text(
              '${_vacuna.text.trim()} · ${_esModalidadProgramada ? _proximaDosis.text.trim() : _fecha.text.trim()}\n\n'
              'Resultado: ${_nombreEstado(anterior)} → ${_nombreEstado(resultado)}.\n\n'
              '${_esModalidadProgramada ? 'Una programación no cuenta como vacuna aplicada.' : 'Se actualizará la dosis registrada.'}\n'
              '${editando ? 'Se conserva la observación general. Si necesitas reportar atención o resolverla, cancela y usa Seguimiento de vacunación.' : 'Se conserva el resultado y la observación general, aunque se actualizará la validación.'}',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              key: const ValueKey('confirmar_guardado_sanitario'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                editando ? 'Confirmar cambios' : 'Confirmar programación',
              ),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _confirmando = false);
    }
    if (!mounted || confirmar != true) return;
    await _guardar(
      estadoConfirmado: resultado,
      observacionConfirmada: editando ? _descripcion.text : observacion,
    );
  }

  Future<void> _confirmarResultado({
    required String titulo,
    required String estadoInicial,
    bool elegirResultado = false,
    String? resumen,
  }) async {
    if (_guardando || _confirmando) return;
    setState(() {
      _confirmando = true;
      _error = null;
    });
    ({String estado, String observacion})? resultado;
    try {
      resultado = await showDialog<({String estado, String observacion})>(
        context: context,
        builder: (_) => _DialogoResultadoVacunacion(
          titulo: titulo,
          animal: widget.animal,
          estadoInicial: estadoInicial,
          elegirResultado: elegirResultado,
          resumen: resumen,
        ),
      );
    } finally {
      if (mounted) setState(() => _confirmando = false);
    }
    if (!mounted || resultado == null) return;
    await _guardar(
      estadoConfirmado: resultado.estado,
      observacionConfirmada: resultado.observacion,
    );
  }

  Widget _construirObservacionesDosis() => TextFormField(
    key: const ValueKey('evaluacion_observaciones'),
    controller: _descripcion,
    enabled: !_guardando && !_confirmando,
    maxLength: 2000,
    maxLines: 3,
    decoration: const InputDecoration(
      labelText: 'Observaciones de la dosis',
      helperText:
          'La observación general se gestiona en Seguimiento de vacunación.',
      helperMaxLines: 3,
    ),
  );

  Widget _construirSeguimiento() {
    final animal = widget.animal;
    final estado = animal.estadoVacunacion;
    final atencion = estado == 'desfavorable';
    final observacion = animal.observacionVacunacion.trim();
    final aplicadas = animal.historialVacunaciones
        .where((v) => v.esAplicada)
        .length;
    final programadas = animal.historialVacunaciones
        .where((v) => v.esProgramada)
        .length;
    Widget accion(
      String clave,
      IconData icono,
      String titulo,
      String destino,
    ) => OutlinedButton.icon(
      key: ValueKey(clave),
      onPressed: _guardando || _confirmando
          ? null
          : () => _confirmarResultado(titulo: titulo, estadoInicial: destino),
      icon: Icon(icono),
      label: Text(titulo, textAlign: TextAlign.center),
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE0D7C8)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Evaluación actual',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
              const SizedBox(height: 10),
              EstadoEvaluacionGestion(estado: estado, prefijo: 'Resultado'),
              const SizedBox(height: 12),
              Text(
                observacion.isNotEmpty
                    ? observacion
                    : estado == 'pendiente' && !_tieneAplicadas
                    ? 'Sin vacunación aplicada registrada.'
                    : 'Sin observaciones registradas.',
              ),
              const SizedBox(height: 12),
              Text('Vacunas aplicadas: $aplicadas · Programadas: $programadas'),
            ],
          ),
        ),
        const SizedBox(height: 18),
        const Text(
          'Acciones de seguimiento',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        if (!atencion)
          accion(
            'seguimiento_reportar',
            Icons.warning_amber_rounded,
            'Reportar necesidad de atención',
            'desfavorable',
          ),
        if (atencion) ...[
          accion(
            'seguimiento_resolver',
            Icons.check_circle_outline,
            'Resolver motivo de atención',
            _tieneAplicadas ? 'favorable' : 'pendiente',
          ),
          const SizedBox(height: 10),
        ],
        if (estado == 'pendiente' && _tieneAplicadas)
          accion(
            'seguimiento_validar',
            Icons.verified_outlined,
            'Validar favorablemente',
            'favorable',
          ),
        if (!(estado == 'pendiente' && _tieneAplicadas) &&
            !(estado == 'favorable' && !_tieneAplicadas)) ...[
          const SizedBox(height: 10),
          accion(
            'seguimiento_observaciones',
            Icons.edit_note_rounded,
            atencion ? 'Actualizar motivo' : 'Actualizar observaciones',
            estado,
          ),
        ],
        if (estado == 'favorable' && !_tieneAplicadas)
          accion(
            'seguimiento_corregir',
            Icons.info_outline,
            'Corregir a pendiente',
            'pendiente',
          ),
        const SizedBox(height: 12),
        const Text(
          'Estas acciones actualizan la evaluación sin registrar una dosis nueva.',
          textAlign: TextAlign.center,
        ),
        if (_guardando) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(),
        ],
      ],
    );
  }

  static DateTime? _parsearFechaIso(String texto) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(texto)) return null;
    final fecha = DateTime.tryParse(texto);
    if (fecha == null || fecha.toIso8601String().substring(0, 10) != texto) {
      return null;
    }
    return DateTime(fecha.year, fecha.month, fecha.day);
  }

  static String _formatearFechaIso(DateTime fecha) {
    final m = fecha.month.toString().padLeft(2, '0');
    final d = fecha.day.toString().padLeft(2, '0');
    return '${fecha.year}-$m-$d';
  }

  @override
  void initState() {
    super.initState();
    final a = widget.animal;
    _estado = _esRevision
        ? (a.revisionAdministrativa == 'rechazada' ? 'rechazada' : 'aprobada')
        : _esVacunacion
        ? a.estadoVacunacion
        : a.estadoComportamiento;
    if (![
      'pendiente',
      'favorable',
      'desfavorable',
      'aprobada',
      'rechazada',
    ].contains(_estado)) {
      _estado = 'pendiente';
    }
    _descripcion.text = _esRevision
        ? a.observacionRevision
        : _esVacunacion
        ? a.observacionVacunacion
        : a.comportamiento;
    _recomendaciones.text = a.recomendaciones;
    // No decidir automáticamente 'favorable' al entrar a la reevaluación.
    if (_esReevaluacion) _estado = 'pendiente';
    _soloHistorial = widget._entradaVacunacion == _EntradaVacunacion.historial;
    if (widget._entradaVacunacion == _EntradaVacunacion.programada) {
      _cambiarModalidadVacuna(ModalidadVacunacion.programada);
    }
  }

  @override
  void dispose() {
    _descripcion.dispose();
    _recomendaciones.dispose();
    _vacuna.dispose();
    _fecha.dispose();
    _proximaDosis.dispose();
    super.dispose();
  }

  void _cambiarModalidadVacuna(ModalidadVacunacion nuevaModalidad) {
    if (_guardando || _modalidadVacuna == nuevaModalidad) return;
    setState(() {
      _modalidadVacuna = nuevaModalidad;
      _error = null;
      if (nuevaModalidad == ModalidadVacunacion.programada) {
        // Una programación no se registra como aplicación realizada.
        _fecha.clear();
        final tieneAplicadasPrevias = widget.animal.historialVacunaciones.any(
          (v) => v.esAplicada && v.id != _idVacunacion,
        );
        if (!_desdePanel && _estado == 'favorable' && !tieneAplicadasPrevias) {
          _estado = 'pendiente';
        }
      }
    });
  }

  void _editarVacuna(VacunacionAnimal vacuna) {
    if (_guardando) return;
    setState(() {
      _soloHistorial = false;
      _idVacunacion = vacuna.id;
      _modalidadVacuna = vacuna.modalidad;
      _vacuna.text = vacuna.nombre;
      _fecha.text = vacuna.fecha;
      _proximaDosis.text = vacuna.proximaDosis ?? '';
      _descripcion.text = vacuna.observaciones;
      _error = null;
    });
  }

  void _cancelarEdicionVacuna() {
    if (_guardando) return;
    setState(() {
      _idVacunacion = null;
      _modalidadVacuna = ModalidadVacunacion.aplicada;
      _vacuna.clear();
      _fecha.clear();
      _proximaDosis.clear();
      _descripcion.text = widget.animal.observacionVacunacion;
      if (_desdePanel) {
        _estado = widget.animal.estadoVacunacion;
        _soloHistorial = true;
      }
      _error = null;
    });
  }

  Future<void> _seleccionarFechaAplicacion() async {
    if (_guardando) return;
    final ahora = DateTime.now();
    final hoy = DateTime(ahora.year, ahora.month, ahora.day);
    final actual = _parsearFechaIso(_fecha.text.trim());
    final inicial = (actual != null && !actual.isAfter(hoy)) ? actual : hoy;
    final elegida = await showDatePicker(
      context: context,
      initialDate: inicial,
      firstDate: DateTime(2015, 1, 1),
      lastDate: hoy,
      helpText: 'Seleccionar fecha de aplicación',
    );
    if (elegida != null && mounted) {
      setState(() {
        _fecha.text = _formatearFechaIso(elegida);
      });
    }
  }

  Future<void> _seleccionarProximaDosis() async {
    if (_guardando) return;
    final ahora = DateTime.now();
    final hoy = DateTime(ahora.year, ahora.month, ahora.day);
    final aplicada = _esModalidadProgramada
        ? null
        : _parsearFechaIso(_fecha.text.trim());
    final minima = _esModalidadProgramada
        ? hoy.add(const Duration(days: 1))
        : (aplicada != null
              ? aplicada.add(const Duration(days: 1))
              : DateTime(2015, 1, 2));
    final actual = _parsearFechaIso(_proximaDosis.text.trim());
    final baseInicial = actual ?? hoy.add(const Duration(days: 30));
    final inicial = baseInicial.isBefore(minima) ? minima : baseInicial;
    final elegida = await showDatePicker(
      context: context,
      initialDate: inicial,
      firstDate: minima,
      lastDate: DateTime(hoy.year + 10, 12, 31),
      helpText: _esModalidadProgramada
          ? 'Seleccionar fecha programada'
          : 'Seleccionar fecha de próxima dosis',
    );
    if (elegida != null && mounted) {
      setState(() {
        _proximaDosis.text = _formatearFechaIso(elegida);
      });
    }
  }

  Future<void> _guardar({
    String? estadoConfirmado,
    String? observacionConfirmada,
  }) async {
    if (_guardando || !(_formulario.currentState?.validate() ?? false)) return;
    setState(() {
      _guardando = true;
      _error = null;
    });
    try {
      final servicio = ServicioAnimales.proveedor;
      if (_esVacunacion && _desdePanel) {
        final actual = await servicio.obtener(widget.animal.id);
        if (!_mismaEvaluacion(actual, widget.animal)) {
          throw const ErrorAnimales(
            'La ficha cambió. Regresa y vuelve a abrir la gestión sanitaria antes de guardar.',
          );
        }
      }
      switch (widget.tipo) {
        case TipoEvaluacionAnimal.revision:
          await servicio.revisar(widget.animal.id, _estado, _descripcion.text);
          break;
        case TipoEvaluacionAnimal.comportamiento:
          if (_esReevaluacion) {
            await servicio.registrarReevaluacionComportamiento(
              idReevaluacion: widget.idReevaluacion!,
              idAnimal: widget.animal.id,
              estado: _estado,
              descripcion: _descripcion.text,
              recomendaciones: _recomendaciones.text,
            );
          } else {
            await servicio.validarComportamiento(
              widget.animal.id,
              _estado,
              _descripcion.text,
              _recomendaciones.text,
            );
          }
          break;
        case TipoEvaluacionAnimal.vacunacion:
          final nombreVacuna = _vacuna.text.trim().isEmpty
              ? null
              : _vacuna.text.trim();
          final fechaAplicacion = _esModalidadProgramada
              ? null
              : (_fecha.text.trim().isEmpty ? null : _fecha.text.trim());
          final fechaProxima = _proximaDosis.text.trim().isEmpty
              ? null
              : _proximaDosis.text.trim();
          await servicio.validarVacunacion(
            widget.animal.id,
            estadoConfirmado ?? _estado,
            observacionConfirmada ?? _descripcion.text,
            idVacunacion: _idVacunacion,
            nombreVacuna: nombreVacuna,
            fecha: fechaAplicacion,
            proximaDosis: fechaProxima,
          );
          break;
      }
      if (mounted) {
        setState(() => _guardando = false);
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _guardando = false;
          _error = ServicioAnimales.mensajeError(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nombreAnimal = widget.animal.nombre.trim().isEmpty
        ? 'Animal comunitario'
        : widget.animal.nombre.trim();
    final titulo = _esRevision
        ? 'Revisar registro básico'
        : _esVacunacion
        ? (_soloHistorial
              ? 'Historial de vacunación'
              : _soloEvaluacion
              ? 'Seguimiento de vacunación'
              : _registroAplicadoDirecto
              ? 'Registrar vacuna aplicada'
              : _programacionDirecta
              ? 'Programar vacuna'
              : 'Vacunas de $nombreAnimal')
        : _esReevaluacion
        ? 'Reevaluar comportamiento'
        : 'Evaluar comportamiento';
    final opciones = _esRevision
        ? {'aprobada': 'Aprobar registro', 'rechazada': 'Rechazar registro'}
        : {
            'pendiente': 'Pendiente',
            'favorable': 'Evaluación favorable',
            'desfavorable': 'Requiere atención',
          };

    return PopScope(
      canPop: !_guardando && !_confirmando,
      child: Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: TemaPatitas.colorMarronOscuro,
          toolbarHeight: MediaQuery.textScalerOf(context)
              .scale(60)
              .clamp(60.0, 132.0)
              .toDouble(),
          title: Text(
            titulo,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        body: _FondoGestionAnimal(
          child: SingleChildScrollView(
            key: ValueKey(_soloHistorial),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: Form(
                  key: _formulario,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _construirBannerOrientacion(nombreAnimal),
                      const SizedBox(height: 16),
                      if (_esVacunacion && _soloHistorial) ...[
                        _construirSeccionHistorialVacunas(),
                      ] else if (_esVacunacion) ...[
                        if (!_soloEvaluacion) ...[
                          _construirTarjetaFormularioVacuna(),
                          const SizedBox(height: 16),
                        ],
                        if (!_desdePanel) ...[
                          _construirSeccionHistorialVacunas(),
                          const SizedBox(height: 18),
                        ],
                        if (!_desdePanel) ...[
                          Row(
                            children: [
                              const Expanded(
                                child: Divider(
                                  color: Color(0xFFD9C3A8),
                                  thickness: 1.2,
                                ),
                              ),
                              Flexible(
                                flex: 4,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  child: Text(
                                    'Evaluación sanitaria general',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: TemaPatitas.colorMarronOscuro
                                          .withValues(alpha: 0.8),
                                    ),
                                  ),
                                ),
                              ),
                              const Expanded(
                                child: Divider(
                                  color: Color(0xFFD9C3A8),
                                  thickness: 1.2,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                        ],
                        if (_soloEvaluacion)
                          _construirSeguimiento()
                        else if (!_desdePanel)
                          _construirTarjetaEvaluacionSanitaria(opciones)
                        else if (_idVacunacion != null)
                          _construirObservacionesDosis(),
                      ] else ...[
                        _construirTarjetaEvaluacionGeneral(opciones),
                      ],
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFDE8E8),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.redAccent),
                            ),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                _error!,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (_esVacunacion &&
                          !_soloHistorial &&
                          !_soloEvaluacion &&
                          !_desdePanel) ...[
                        const SizedBox(height: 14),
                        Text(
                          _desdePanel
                              ? (_idVacunacion != null
                                    ? 'Se guardan los cambios de la dosis y la evaluación.'
                                    : 'Se guardan la dosis y la evaluación juntas. Sin datos de dosis, solo se actualiza la evaluación.')
                              : 'Al guardar se registrará la vacuna o programación ingresada y también se conservará el resultado de la validación sanitaria.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: TemaPatitas.colorTextoSecundario,
                            height: 1.35,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (!_soloHistorial && !_soloEvaluacion)
                        FilledButton.icon(
                          key: const ValueKey('guardar_evaluacion_animal'),
                          onPressed: _guardando || _confirmando
                              ? null
                              : _continuarGuardado,
                          style: FilledButton.styleFrom(
                            backgroundColor: _naranjaAccionGestion,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 52),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 14,
                            ),
                            textStyle: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          icon: _guardando
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  _esVacunacion
                                      ? (_esModalidadProgramada
                                            ? Icons.event_available_rounded
                                            : Icons.save_outlined)
                                      : Icons.check_circle_outline_rounded,
                                  size: 20,
                                ),
                          label: Text(
                            _textoBotonGuardar,
                            textAlign: TextAlign.center,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _construirBannerOrientacion(String nombreAnimal) {
    if (_esVacunacion && _desdePanel) {
      return IdentidadGestionAnimal(
        animal: widget.animal,
        detalle: EstadoEvaluacionGestion(
          estado: widget.animal.estadoVacunacion,
          prefijo: 'Estado guardado',
        ),
      );
    }
    if (!_esRevision && !_esVacunacion) {
      return IdentidadGestionAnimal(
        animal: widget.animal,
        detalle: EstadoEvaluacionGestion(
          estado: widget.animal.estadoComportamiento,
          prefijo: 'Estado guardado',
        ),
      );
    }
    final subtitulo = _esRevision
        ? 'La aprobación revisa los datos básicos y la fotografía. Las evaluaciones sanitarias y de comportamiento son independientes.'
        : _esVacunacion
        ? 'Selecciona si vas a registrar una vacuna ya aplicada o programar una dosis futura. También puedes editar el historial y actualizar la validación sanitaria de la ficha.'
        : 'Registra únicamente información conductual que hayas verificado.';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF6E6),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEBD2B0), width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: _esVacunacion
                  ? const Color(0xFFD8F3DC)
                  : const Color(0xFFFDE2B8),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              _esVacunacion
                  ? Icons.vaccines_rounded
                  : _esRevision
                  ? Icons.fact_check_outlined
                  : Icons.pets_rounded,
              color: _esVacunacion
                  ? const Color(0xFF1B4332)
                  : TemaPatitas.colorMarronOscuro,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nombreAnimal,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitulo,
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

  Widget _tituloCampoConductual(String numero, String titulo) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFFFDE2B8),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Text(
              numero,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: TemaPatitas.colorMarronOscuro,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              titulo,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: TemaPatitas.colorMarronOscuro,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Tarjeta para revision administrativa o evaluacion de comportamiento.
  Widget _construirTarjetaEvaluacionGeneral(Map<String, String> opciones) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEBD9C3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_esRevision) ...[
            const Text(
              'Registra únicamente información que hayas verificado.',
              style: TextStyle(
                fontSize: 12.5,
                color: TemaPatitas.colorTextoSecundario,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 14),
            _tituloCampoConductual('01', 'Resultado de la evaluación'),
          ],
          DropdownButtonFormField<String>(
            key: const ValueKey('evaluacion_resultado'),
            initialValue: _estado,
            isExpanded: true,
            itemHeight: null,
            decoration: const InputDecoration(
              labelText: 'Resultado',
              errorMaxLines: 4,
            ),
            items: opciones.entries
                .map(
                  (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                )
                .toList(),
            onChanged: _guardando ? null : (v) => setState(() => _estado = v!),
            validator: (_) => _esReevaluacion && _estado == 'pendiente'
                ? 'Elige favorable o requiere atención para resolver'
                : null,
          ),
          const SizedBox(height: 16),
          if (!_esRevision)
            _tituloCampoConductual('02', 'Comportamiento observado'),
          TextFormField(
            key: const ValueKey('evaluacion_observaciones'),
            controller: _descripcion,
            enabled: !_guardando,
            maxLines: 4,
            maxLength: 2000,
            decoration: InputDecoration(
              labelText: _esRevision
                  ? 'Observación de revisión'
                  : 'Evaluación de comportamiento',
              errorMaxLines: 4,
              hintMaxLines: 3,
              hintText: _esRevision
                  ? null
                  : 'Describe lo observado ante personas u otros animales.',
              alignLabelWithHint: true,
            ),
            validator: (v) {
              final texto = v?.trim() ?? '';
              final obligatorio =
                  (_esRevision && _estado == 'rechazada') ||
                  (!_esRevision && _estado != 'pendiente');
              if (obligatorio && texto.isEmpty) {
                return 'Describe el resultado de tu revisión';
              }
              if (texto.runes.length > 2000) {
                return 'No puede superar los 2000 caracteres';
              }
              return null;
            },
          ),
          if (!_esRevision) ...[
            const SizedBox(height: 12),
            _tituloCampoConductual('03', 'Cómo interactuar'),
            TextFormField(
              key: const ValueKey('evaluacion_recomendaciones'),
              controller: _recomendaciones,
              enabled: !_guardando,
              maxLines: 3,
              maxLength: 2000,
              decoration: const InputDecoration(
                labelText: 'Recomendaciones de interacción',
                errorMaxLines: 4,
                hintMaxLines: 3,
                hintText: 'Indica precauciones o formas de acercarse.',
                alignLabelWithHint: true,
              ),
              validator: (v) => (v?.trim().runes.length ?? 0) > 2000
                  ? 'No puede superar los 2000 caracteres'
                  : null,
            ),
          ],
        ],
      ),
    );
  }

  /// Tarjeta dedicada al formulario de registro o programacion de vacunas (Figma laminas 22 y 26).
  Widget _construirTarjetaFormularioVacuna() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFEBD9C3), width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _construirEncabezadoRegistrarVacunas(),
          if (_idVacunacion != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFE4F7EC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF95D5B2)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.edit_note_rounded,
                        color: Color(0xFF0A6847),
                        size: 20,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Modo edición activo',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0A6847),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _guardando ? null : _cancelarEdicionVacuna,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        foregroundColor: const Color(0xFF0A6847),
                      ),
                      child: Text(
                        _desdePanel
                            ? 'Volver al historial'
                            : 'Agregar otra vacuna',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!_registroDirecto) ...[
            const SizedBox(height: 12),
            _construirSelectorTipoRegistroVacuna(),
          ],
          const SizedBox(height: 14),
          TextFormField(
            key: const ValueKey('vacuna_nombre'),
            controller: _vacuna,
            enabled: !_guardando,
            maxLength: 120,
            textInputAction: _registroDirecto ? TextInputAction.next : null,
            textCapitalization: _registroDirecto
                ? TextCapitalization.sentences
                : TextCapitalization.none,
            decoration: const InputDecoration(
              labelText: 'Nombre de la vacuna',
              errorMaxLines: 4,
              hintMaxLines: 3,
              hintText: 'Ej. Antirrábica',
              prefixIcon: Icon(Icons.vaccines_outlined),
            ),
            validator: (v) {
              final texto = v?.trim() ?? '';
              if ((_desdePanel ||
                      _fecha.text.trim().isNotEmpty ||
                      _proximaDosis.text.trim().isNotEmpty ||
                      _idVacunacion != null) &&
                  texto.isEmpty) {
                return 'Indica el nombre de la vacuna';
              }
              if (texto.runes.length > 120) {
                return 'No puede superar los 120 caracteres';
              }
              return null;
            },
          ),
          if (!_esModalidadProgramada) ...[
            const SizedBox(height: 10),
            TextFormField(
              key: const ValueKey('vacuna_fecha_aplicacion'),
              controller: _fecha,
              enabled: !_guardando,
              decoration: InputDecoration(
                labelText: 'Fecha de aplicación',
                errorMaxLines: 4,
                hintMaxLines: 3,
                hintText: 'AAAA-MM-DD',
                helperText: _registroAplicadoDirecto
                    ? 'Hoy o una fecha anterior.'
                    : null,
                helperMaxLines: 2,
                prefixIcon: const Icon(Icons.event_available_outlined),
                suffixIcon: IconButton(
                  tooltip: 'Seleccionar fecha de aplicación',
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: _guardando ? null : _seleccionarFechaAplicacion,
                  icon: const Icon(Icons.calendar_today_outlined),
                ),
              ),
              keyboardType: TextInputType.datetime,
              validator: (v) {
                if (_esModalidadProgramada) return null;
                final texto = v?.trim() ?? '';
                if (!_desdePanel &&
                    texto.isEmpty &&
                    _vacuna.text.trim().isEmpty &&
                    _proximaDosis.text.trim().isEmpty &&
                    _idVacunacion == null) {
                  return null;
                }
                final fecha = _parsearFechaIso(texto);
                final ahora = DateTime.now();
                final hoy = DateTime(ahora.year, ahora.month, ahora.day);
                if (fecha == null || fecha.isAfter(hoy)) {
                  return 'Indica una fecha válida, sin usar fechas futuras';
                }
                return null;
              },
            ),
          ],
          const SizedBox(height: 10),
          TextFormField(
            key: const ValueKey('vacuna_proxima_dosis'),
            controller: _proximaDosis,
            enabled: !_guardando,
            decoration: InputDecoration(
              labelText: _esModalidadProgramada
                  ? 'Fecha programada'
                  : 'Próxima dosis (opcional)',
              errorMaxLines: 4,
              hintMaxLines: 3,
              hintText: _programacionDirecta
                  ? 'AAAA-MM-DD'
                  : _esModalidadProgramada
                  ? 'AAAA-MM-DD · Fecha futura programada'
                  : 'AAAA-MM-DD · Sin programar si se deja vacío',
              helperText: _programacionDirecta
                  ? 'Selecciona una fecha posterior a hoy.'
                  : _registroAplicadoDirecto
                  ? 'Déjala vacía si no hay una próxima dosis.'
                  : null,
              helperMaxLines: 3,
              prefixIcon: const Icon(Icons.schedule_rounded),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_proximaDosis.text.trim().isNotEmpty)
                    IconButton(
                      tooltip: 'Limpiar próxima dosis',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: _guardando
                          ? null
                          : () => setState(() => _proximaDosis.clear()),
                      icon: const Icon(Icons.clear_rounded),
                    ),
                  IconButton(
                    tooltip: _esModalidadProgramada
                        ? 'Seleccionar fecha programada'
                        : 'Seleccionar próxima dosis',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: _guardando ? null : _seleccionarProximaDosis,
                    icon: const Icon(Icons.event_outlined),
                  ),
                ],
              ),
            ),
            keyboardType: TextInputType.datetime,
            onChanged: (_) => setState(() {}),
            validator: (v) {
              final texto = v?.trim() ?? '';
              if (_esModalidadProgramada) {
                if (!_desdePanel &&
                    texto.isEmpty &&
                    _vacuna.text.trim().isEmpty &&
                    _idVacunacion == null) {
                  return null;
                }
                final programada = _parsearFechaIso(texto);
                if (programada == null) {
                  return 'Indica una fecha válida en formato AAAA-MM-DD';
                }
                final ahora = DateTime.now();
                final hoy = DateTime(ahora.year, ahora.month, ahora.day);
                if (!programada.isAfter(hoy)) {
                  return 'La fecha para programar una vacuna debe ser futura';
                }
                return null;
              }
              if (texto.isEmpty) return null;
              final proxima = _parsearFechaIso(texto);
              if (proxima == null) {
                return 'Indica una fecha válida en formato AAAA-MM-DD';
              }
              final aplicada = _parsearFechaIso(_fecha.text.trim());
              if (aplicada == null || !proxima.isAfter(aplicada)) {
                return 'La próxima dosis debe ser posterior a la fecha de aplicación';
              }
              return null;
            },
          ),
        ],
      ),
    );
  }

  /// Tarjeta diferenciada para el estado de validacion sanitaria y observaciones.
  Widget _construirTarjetaEvaluacionSanitaria(Map<String, String> opciones) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBF5),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFE7D3BC), width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(
                Icons.verified_outlined,
                color: TemaPatitas.colorVerdeEsmeralda,
                size: 22,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Evaluación del estado de vacunación',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _soloEvaluacion
                ? 'Actualiza la evaluación sin registrar una dosis nueva.'
                : 'Selecciona el resultado de la revisión de vacunación.',
            style: const TextStyle(
              fontSize: 12,
              color: TemaPatitas.colorTextoSecundario,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String>(
            key: const ValueKey('evaluacion_resultado'),
            initialValue: _estado,
            isExpanded: true,
            itemHeight: null,
            decoration: const InputDecoration(
              labelText: 'Resultado',
              errorMaxLines: 4,
            ),
            items: opciones.entries
                .map(
                  (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                )
                .toList(),
            onChanged: _guardando ? null : (v) => setState(() => _estado = v!),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.info_outline_rounded,
                size: 17,
                color: TemaPatitas.colorVerdeEsmeralda,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _estado == 'favorable'
                      ? 'Requiere al menos una dosis aplicada.'
                      : _estado == 'desfavorable'
                      ? 'Explica el motivo en las observaciones.'
                      : 'La evaluación queda pendiente de verificación.',
                  key: const ValueKey('orientacion_resultado_vacunacion'),
                  style: const TextStyle(
                    fontSize: 12,
                    color: TemaPatitas.colorTextoSecundario,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextFormField(
            key: const ValueKey('evaluacion_observaciones'),
            controller: _descripcion,
            enabled: !_guardando,
            maxLines: 3,
            maxLength: 2000,
            decoration: InputDecoration(
              labelText: _desdePanel && _idVacunacion != null
                  ? 'Observaciones de la dosis'
                  : 'Observaciones sanitarias',
              errorMaxLines: 4,
              hintMaxLines: 3,
              hintText: _estado == 'desfavorable'
                  ? 'Describe qué requiere atención.'
                  : 'Añade información relevante, si corresponde.',
              helperText: _soloEvaluacion
                  ? (_estado == 'desfavorable'
                        ? 'Obligatorias.'
                        : 'Opcionales.')
                  : _desdePanel
                  ? (_idVacunacion != null
                        ? 'La observación general se conserva.'
                        : 'Se guarda también en la nueva dosis, si se registra.')
                  : null,
              helperMaxLines: 3,
              alignLabelWithHint: true,
            ),
            validator: (v) {
              final obligatorio = _esVacunacion && _estado == 'desfavorable';
              return obligatorio && (v?.trim().isEmpty ?? true)
                  ? 'Describe el resultado de tu revisión'
                  : null;
            },
          ),
        ],
      ),
    );
  }

  /// Construye la seccion "Historial de vacunación" con elementos separados para
  /// nombre, fecha, estado y boton "Editar" (laminas 18 y 24 de Figma).
  Widget _construirSeccionHistorialVacunas() {
    final historial = widget.animal.historialVacunaciones;
    final visibles = !_soloHistorial || _filtroHistorial == 0
        ? historial
        : historial
              .where(
                (v) => _filtroHistorial == 1 ? v.esAplicada : v.esProgramada,
              )
              .toList();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFEBD9C3), width: 1.3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.history_edu_rounded,
                size: 21,
                color: TemaPatitas.colorVerdeEsmeralda,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Historial de vacunación',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
              ),
              if (historial.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE4F7EC),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${historial.length}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0A6847),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_soloHistorial && historial.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _chipFiltroHistorial(0, 'Todas', historial.length),
                _chipFiltroHistorial(
                  1,
                  'Aplicadas',
                  historial.where((v) => v.esAplicada).length,
                ),
                _chipFiltroHistorial(
                  2,
                  'Programadas',
                  historial.where((v) => v.esProgramada).length,
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (visibles.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBF5),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFEEE2D3)),
              ),
              child: Text(
                historial.isEmpty
                    ? 'Aún no se han registrado ni programado vacunas en esta ficha.'
                    : _filtroHistorial == 1
                    ? 'No hay vacunas aplicadas.'
                    : 'No hay vacunas programadas.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: TemaPatitas.colorTextoSecundario,
                ),
              ),
            )
          else
            for (var i = 0; i < visibles.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _construirTarjetaItemHistorial(visibles[i]),
            ],
        ],
      ),
    );
  }

  Widget _chipFiltroHistorial(int indice, String titulo, int cantidad) {
    final seleccionado = _filtroHistorial == indice;
    return ChoiceChip(
      key: ValueKey('filtro_historial_$indice'),
      label: Text('$titulo ($cantidad)'),
      selected: seleccionado,
      showCheckmark: false,
      selectedColor: TemaPatitas.colorVerdeEsmeralda,
      backgroundColor: Colors.white,
      labelStyle: TextStyle(
        color: seleccionado ? Colors.white : TemaPatitas.colorTextoPrincipal,
        fontWeight: FontWeight.w700,
      ),
      side: BorderSide(
        color: seleccionado
            ? TemaPatitas.colorVerdeEsmeralda
            : const Color(0xFFE0D7C8),
      ),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      onSelected: (_) => setState(() => _filtroHistorial = indice),
    );
  }

  // Clasificación temporal de presentación. Una dosis vencida sigue programada.
  bool _programacionVencida(VacunacionAnimal vacuna) {
    if (!vacuna.esProgramada) return false;
    final fecha = DosisVacunaPendiente.parsearFechaCalendario(
      vacuna.proximaDosis,
    );
    if (fecha == null) return false;
    final ahoraEcuador = DateTime.now().toUtc().subtract(
      const Duration(hours: 5),
    );
    return DosisVacunaPendiente.clasificarFecha(
          fechaProgramada: fecha,
          fechaActual: ahoraEcuador,
        ) ==
        EstadoProximaVacuna.atrasada;
  }

  Widget _construirTarjetaItemHistorial(VacunacionAnimal v) {
    final seleccionadoParaEdicion = _idVacunacion == v.id;
    final vencida = _soloHistorial && _programacionVencida(v);
    final acento = vencida
        ? const Color(0xFF9A490A)
        : v.esProgramada
        ? const Color(0xFF245A91)
        : const Color(0xFF0A6847);
    final fondo = vencida
        ? const Color(0xFFFFF2E2)
        : v.esProgramada
        ? const Color(0xFFEFF6FF)
        : const Color(0xFFF1FBF5);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: seleccionadoParaEdicion
            ? const Color(0xFFF1FBF5)
            : _soloHistorial
            ? fondo
            : const Color(0xFFFFFBF5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: seleccionadoParaEdicion
              ? const Color(0xFF0A6847)
              : _soloHistorial
              ? acento.withValues(alpha: 0.35)
              : const Color(0xFFEBD9C3),
          width: seleccionadoParaEdicion ? 1.8 : 1.1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Nombre, estado y fechas; el estado se adapta al ancho disponible.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_soloHistorial) ...[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    vencida
                        ? Icons.event_busy_outlined
                        : v.esProgramada
                        ? Icons.event_available_outlined
                        : Icons.vaccines_outlined,
                    color: acento,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      v.nombre,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                    if (_soloHistorial) ...[
                      const SizedBox(height: 5),
                      _insigniaEstadoVacuna(v),
                      const SizedBox(height: 5),
                    ] else
                      const SizedBox(height: 2),
                    // Conserva referencia textual compacta para accesibilidad
                    Text(
                      v.esProgramada
                          ? 'Fecha programada: ${v.proximaDosis!.trim()}'
                          : 'Fecha aplicada: ${v.fecha}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: TemaPatitas.colorTextoPrincipal,
                      ),
                    ),
                  ],
                ),
              ),
              if (!_soloHistorial) ...[
                const SizedBox(width: 8),
                _insigniaEstadoVacuna(v),
              ],
            ],
          ),
          const SizedBox(height: 6),
          // 2. Próxima dosis o estado de programación claramente separado
          Row(
            children: [
              Icon(
                v.esProgramada
                    ? Icons.schedule_rounded
                    : Icons.event_repeat_outlined,
                size: 15,
                color: TemaPatitas.colorTextoSecundario,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  v.esProgramada
                      ? (vencida
                            ? 'Fecha vencida · Pendiente de aplicación'
                            : 'Pendiente de aplicación')
                      : (v.tieneProximaDosis
                            ? 'Próxima dosis: ${v.proximaDosis!.trim()}'
                            : 'Próxima dosis: Sin programar'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: TemaPatitas.colorTextoSecundario,
                  ),
                ),
              ),
            ],
          ),
          if (v.observaciones.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              v.observaciones.trim(),
              style: const TextStyle(
                fontSize: 12,
                color: TemaPatitas.colorTextoSecundario,
              ),
            ),
          ],
          const SizedBox(height: 8),
          // 3. Acción de edición con icono y texto "Editar" (área táctil >= 48x48)
          Align(
            alignment: Alignment.centerRight,
            child: Tooltip(
              message: 'Editar vacunación',
              child: OutlinedButton.icon(
                key: ValueKey('editar_vacuna_${v.id}'),
                onPressed: _guardando ? null : () => _editarVacuna(v),
                style: OutlinedButton.styleFrom(
                  foregroundColor: TemaPatitas.colorVerdeEsmeralda,
                  backgroundColor: Colors.white,
                  minimumSize: const Size(104, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  side: const BorderSide(
                    color: TemaPatitas.colorVerdeEsmeralda,
                    width: 1.3,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text(
                  'Editar',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _insigniaEstadoVacuna(VacunacionAnimal vacuna) {
    if (_soloHistorial) {
      final vencida = _programacionVencida(vacuna);
      final color = vencida
          ? const Color(0xFF884109)
          : vacuna.esProgramada
          ? const Color(0xFF245A91)
          : const Color(0xFF1B4332);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: vencida
              ? const Color(0xFFFFDDB9)
              : vacuna.esProgramada
              ? const Color(0xFFDCEBFF)
              : const Color(0xFFD8F3DC),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          vencida ? 'Vencida' : vacuna.etiquetaEstado,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
      );
    }
    if (vacuna.esProgramada) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFFDECC8),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFD98A15)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.event_available_outlined,
              size: 14,
              color: Color(0xFF7A4806),
            ),
            SizedBox(width: 4),
            Text(
              'Programada',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: Color(0xFF7A4806),
              ),
            ),
          ],
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFD8F3DC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF2D6A4F)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.check_circle_outline_rounded,
            size: 14,
            color: Color(0xFF1B4332),
          ),
          SizedBox(width: 4),
          Text(
            'Aplicada',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF1B4332),
            ),
          ),
        ],
      ),
    );
  }

  /// Construye el encabezado de la tarjeta de registro de vacunas.
  Widget _construirEncabezadoRegistrarVacunas() {
    if (_programacionDirecta) {
      return const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.event_available_outlined,
            color: Color(0xFF805000),
            size: 24,
          ),
          SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Datos de la programación',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Planifica una dosis futura. No se registrará como aplicada.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: TemaPatitas.colorTextoSecundario,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    if (_registroAplicadoDirecto) {
      return const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.vaccines_outlined,
            color: TemaPatitas.colorVerdeEsmeralda,
            size: 24,
          ),
          SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Datos de la vacuna',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Registra una dosis ya administrada. Indica el nombre y la fecha de aplicación.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: TemaPatitas.colorTextoSecundario,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        const Icon(
          Icons.vaccines_rounded,
          color: TemaPatitas.colorVerdeEsmeralda,
          size: 24,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _idVacunacion == null
                    ? 'Registrar o programar vacuna'
                    : 'Editar vacunación seleccionada',
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w900,
                  color: TemaPatitas.colorMarronOscuro,
                ),
              ),
              const Text(
                'Elige el tipo de registro e ingresa los datos verificados.',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: TemaPatitas.colorTextoSecundario,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Construye las dos tarjetas selectoras de modalidad ("Registrar vacuna aplicada"
  /// y "Programar vacuna") con indicación activa clara y área táctil amplia.
  Widget _construirSelectorTipoRegistroVacuna() {
    final tarjetaAplicada = _TarjetaModalidadVacuna(
      key: const ValueKey('modalidad_vacuna_aplicada'),
      titulo: 'Registrar vacuna aplicada',
      subtitulo: 'Vacuna aplicada · Ya fue administrada al animalito.',
      icono: Icons.vaccines_rounded,
      seleccionada: !_esModalidadProgramada,
      colorFondo: const Color(0xFFE4F7EC),
      colorBordeActivo: const Color(0xFF0A6847),
      colorIcono: const Color(0xFF0A6847),
      alSeleccionar: () =>
          _cambiarModalidadVacuna(ModalidadVacunacion.aplicada),
    );
    final tarjetaProgramar = _TarjetaModalidadVacuna(
      key: const ValueKey('modalidad_programar_vacuna'),
      titulo: 'Programar vacuna',
      subtitulo: 'Se aplicará en una fecha futura.',
      icono: Icons.event_available_rounded,
      seleccionada: _esModalidadProgramada,
      colorFondo: const Color(0xFFFFF6E6),
      colorBordeActivo: const Color(0xFFE5A93B),
      colorIcono: const Color(0xFFD96B15),
      alSeleccionar: () =>
          _cambiarModalidadVacuna(ModalidadVacunacion.programada),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Tipo de registro *',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: TemaPatitas.colorMarronOscuro,
          ),
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (contexto, limites) {
            if (limites.maxWidth < 360) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  tarjetaAplicada,
                  const SizedBox(height: 10),
                  tarjetaProgramar,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: tarjetaAplicada),
                const SizedBox(width: 10),
                Expanded(child: tarjetaProgramar),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _DialogoResultadoVacunacion extends StatefulWidget {
  final String titulo;
  final AnimalModelo animal;
  final String estadoInicial;
  final bool elegirResultado;
  final String? resumen;
  const _DialogoResultadoVacunacion({
    required this.titulo,
    required this.animal,
    required this.estadoInicial,
    required this.elegirResultado,
    this.resumen,
  });

  @override
  State<_DialogoResultadoVacunacion> createState() =>
      _EstadoDialogoResultadoVacunacion();
}

class _EstadoDialogoResultadoVacunacion
    extends State<_DialogoResultadoVacunacion> {
  final _form = GlobalKey<FormState>();
  late String _resultado;
  late final TextEditingController _texto;
  final _borradores = <String, String>{};

  String _inicial(String estado) {
    final animal = widget.animal;
    if (estado == animal.estadoVacunacion &&
        animal.observacionVacunacion.trim().isNotEmpty) {
      return animal.observacionVacunacion;
    }
    if (estado == 'desfavorable') return '';
    if (estado == 'pendiente') return 'Sin vacunación aplicada registrada.';
    return widget.elegirResultado
        ? 'Vacunación registrada con éxito.'
        : 'Evaluación de vacunación favorable.';
  }

  @override
  void initState() {
    super.initState();
    _resultado = widget.estadoInicial;
    _texto = TextEditingController(text: _inicial(_resultado));
  }

  @override
  void dispose() {
    _texto.dispose();
    super.dispose();
  }

  void _seleccionar(String valor) {
    if (_resultado == valor) return;
    setState(() {
      _borradores[_resultado] = _texto.text;
      _resultado = valor;
      _texto.text = _borradores[valor] ?? _inicial(valor);
    });
  }

  @override
  Widget build(BuildContext context) {
    final atencion = _resultado == 'desfavorable';
    final resolviendo =
        widget.animal.estadoVacunacion == 'desfavorable' && !atencion;
    return AlertDialog(
      title: Text(widget.titulo),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.animal.nombre.trim().isEmpty
                    ? 'Animal comunitario'
                    : widget.animal.nombre,
              ),
              if (widget.resumen != null) Text(widget.resumen!),
              const SizedBox(height: 12),
              if (widget.elegirResultado)
                DropdownButtonFormField<String>(
                  key: const ValueKey('confirmacion_resultado_vacuna'),
                  initialValue: _resultado,
                  isExpanded: true,
                  itemHeight: null,
                  decoration: const InputDecoration(
                    labelText: 'Resultado de la vacunación',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'favorable',
                      child: Text('Favorable'),
                    ),
                    DropdownMenuItem(
                      value: 'desfavorable',
                      child: Text('Requiere atención'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) _seleccionar(v);
                  },
                )
              else
                EstadoEvaluacionGestion(
                  estado: _resultado,
                  prefijo: 'Resultado a guardar',
                ),
              const SizedBox(height: 10),
              Text(
                atencion
                    ? 'Indica qué atención necesita el animal.'
                    : resolviendo
                    ? 'Confirma que se resolvió el motivo de atención registrado.'
                    : _resultado == 'favorable'
                    ? 'Un resultado favorable no certifica un esquema completo.'
                    : 'No hay dosis aplicadas registradas.',
              ),
              if (_resultado != widget.animal.estadoVacunacion &&
                  widget.animal.observacionVacunacion.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '${resolviendo ? 'Motivo anterior' : 'Observación anterior'}: ${widget.animal.observacionVacunacion}',
                ),
              ],
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('confirmacion_observacion_vacuna'),
                controller: _texto,
                maxLength: 2000,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: atencion
                      ? 'Motivo de atención *'
                      : 'Observaciones',
                  errorMaxLines: 3,
                ),
                onChanged: (_) => setState(() {}),
                validator: (v) => atencion && (v?.trim().isEmpty ?? true)
                    ? 'Describe el motivo de atención'
                    : null,
              ),
              if (widget.elegirResultado)
                const Text(
                  'La observación se guardará en la dosis y en la evaluación general.',
                  style: TextStyle(fontSize: 12),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('confirmar_guardado_sanitario'),
          onPressed: atencion && _texto.text.trim().isEmpty
              ? null
              : () {
                  if (!(_form.currentState?.validate() ?? false)) return;
                  Navigator.pop(context, (
                    estado: _resultado,
                    observacion: _texto.text.trim(),
                  ));
                },
          style: FilledButton.styleFrom(
            backgroundColor: _naranjaAccionGestion,
            foregroundColor: Colors.white,
          ),
          child: Text(
            widget.elegirResultado
                ? (atencion
                      ? 'Guardar y registrar atención'
                      : 'Guardar y validar')
                : 'Confirmar evaluación',
          ),
        ),
      ],
    );
  }
}

class _TarjetaModalidadVacuna extends StatelessWidget {
  final String titulo;
  final String subtitulo;
  final IconData icono;
  final bool seleccionada;
  final Color colorFondo;
  final Color colorBordeActivo;
  final Color colorIcono;
  final VoidCallback alSeleccionar;

  const _TarjetaModalidadVacuna({
    super.key,
    required this.titulo,
    required this.subtitulo,
    required this.icono,
    required this.seleccionada,
    required this.colorFondo,
    required this.colorBordeActivo,
    required this.colorIcono,
    required this.alSeleccionar,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: seleccionada ? colorFondo : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: seleccionada ? colorBordeActivo : const Color(0xFFD9CEBF),
          width: seleccionada ? 2.2 : 1.2,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: alSeleccionar,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 96),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icono, size: 26, color: colorIcono),
                    if (seleccionada) ...[
                      const SizedBox(width: 6),
                      Icon(
                        Icons.check_circle_rounded,
                        size: 18,
                        color: colorBordeActivo,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  titulo,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitulo,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: TemaPatitas.colorTextoSecundario,
                    height: 1.25,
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
