import 'package:flutter/material.dart';

import '../componentes/componentes_gestion_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/etapa_trabajo_revision.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/revision_animal_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_revision_animales.dart';
import '../tema/tema_patitas.dart';

class PantallaRecomendacionAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;

  const PantallaRecomendacionAnimal({
    super.key,
    required this.animal,
    required this.perfil,
  });

  @override
  State<PantallaRecomendacionAnimal> createState() =>
      _PantallaRecomendacionAnimalEstado();
}

class _PantallaRecomendacionAnimalEstado
    extends State<PantallaRecomendacionAnimal> {
  final _formulario = GlobalKey<FormState>();
  final _motivo = TextEditingController();
  final _aspectosPendientes = TextEditingController();

  Map<String, dynamic>? _verificacion;

  TipoRecomendacionRevision? _recomendacion;

  bool _cargando = true;
  bool _guardando = false;

  String? _error;

  static const _cafe = Color(0xFF594434);
  static const _borde = Color(0xFFEBD2B0);
  static const _verde = Color(0xFF14563C);
  static const _rojo = Color(0xFF991B1B);

  AnimalModelo get _animal => widget.animal;

  bool get _puedeRecomendar =>
      widget.perfil.activo &&
      (widget.perfil.rolActivo == RolUsuario.administrador ||
          widget.perfil.rolActivo == RolUsuario.personalAutorizado) &&
      !_animal.esDemostracion &&
      _animal.permiteRecomendacion &&
      _animal.revisionAsignadaAlUsuario(widget.perfil.idUsuario);

  Map<String, dynamic> get _datosVerificacion {
    final respuesta = _verificacion;

    if (respuesta == null) {
      return {};
    }

    final datos = respuesta['verificacion'];

    if (datos is Map) {
      return Map<String, dynamic>.from(datos);
    }

    return respuesta;
  }

  bool get _verificacionVigente =>
      _datosVerificacion['realizado_por'] == widget.perfil.idUsuario &&
      verificacionActualTrabajo(_animal, _verificacion ?? {});

  bool get _requiereConfirmacion =>
      requiereConfirmacionObservacionesTrabajo(_animal, _verificacion ?? {});

  String get _resultadoVerificacion =>
      _datosVerificacion['resultado']?.toString() ?? '';

  bool get _tieneZonaHabitualValida =>
      _animal.idZonaHabitual != null &&
      _animal.idZonaHabitual!.trim().isNotEmpty &&
      _animal.zonaHabitual.trim().isNotEmpty;

  bool get _permiteFavorable =>
      _verificacionVigente &&
      (_resultadoVerificacion == 'verificada' || _requiereConfirmacion) &&
      _tieneZonaHabitualValida;

  bool get _esDesfavorable =>
      _recomendacion == TipoRecomendacionRevision.desfavorable;

  @override
  void initState() {
    super.initState();

    if (_puedeRecomendar) {
      _cargarVerificacion();
    } else {
      _cargando = false;
    }
  }

  @override
  void dispose() {
    _motivo.dispose();
    _aspectosPendientes.dispose();

    super.dispose();
  }

  Future<void> _cargarVerificacion() async {
    if (!mounted || _guardando) return;

    setState(() {
      _cargando = true;
      _error = null;
      _verificacion = null;
      _recomendacion = null;
    });

    try {
      final respuesta = await ServicioRevisionAnimales.obtenerVerificacion(
        _animal.id,
      );

      if (!mounted) return;

      setState(() {
        _verificacion = respuesta;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _error = ServicioAnimales.mensajeError(error);
      });
    } finally {
      if (mounted) {
        setState(() {
          _cargando = false;
        });
      }
    }
  }

  String _etiquetaResultado(String resultado) {
    return switch (resultado) {
      'verificada' => 'Verificada',
      'con_observaciones' => 'Con observaciones',
      'no_localizada' => 'No localizada',
      'no_coincide' => 'No coincide',
      _ => 'Sin confirmar',
    };
  }

  Widget _seccion({
    required String titulo,
    required IconData icono,
    required List<Widget> contenido,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _borde),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icono, color: _cafe),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  titulo,
                  style: const TextStyle(
                    color: _cafe,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...contenido,
        ],
      ),
    );
  }

  Widget _aviso({
    required String mensaje,
    required Color color,
    required Color fondo,
    required IconData icono,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icono, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(mensaje, style: TextStyle(color: color, height: 1.4)),
          ),
        ],
      ),
    );
  }

  Widget _resumenVerificacion() {
    final datos = _datosVerificacion;

    final observaciones = datos['observaciones']?.toString().trim() ?? '';

    return _seccion(
      titulo: 'Verificación física',
      icono: Icons.fact_check_outlined,
      contenido: [
        _aviso(
          mensaje: _verificacionVigente
              ? _requiereConfirmacion
                    ? 'Correcciones registradas. Confirma que las observaciones fueron resueltas antes de recomendar favorablemente.'
                    : 'La verificación corresponde a tu usuario, '
                          'al ciclo y a la versión actual de la ficha.'
              : 'No existe una verificación válida para tu '
                    'usuario y la versión actual de la ficha. '
                    'Debes realizar una nueva verificación.',
          color: _verificacionVigente ? _verde : const Color(0xFF805000),
          fondo: _verificacionVigente
              ? const Color(0xFFE6F4EC)
              : const Color(0xFFFFEDC2),
          icono: _verificacionVigente
              ? Icons.check_circle_outline
              : Icons.warning_amber_rounded,
        ),

        if (_resultadoVerificacion.isNotEmpty) ...[
          const SizedBox(height: 14),

          Text(
            'Resultado: '
            '${_etiquetaResultado(_resultadoVerificacion)}',
            style: const TextStyle(color: _cafe, fontWeight: FontWeight.w800),
          ),
        ],

        if (observaciones.isNotEmpty) ...[
          const SizedBox(height: 10),

          const Text(
            'Observaciones registradas:',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),

          const SizedBox(height: 5),

          Text(observaciones),
        ],

        const SizedBox(height: 12),

        Text(
          'Ciclo ${_animal.cicloRevision}'
          ' · Versión ${_animal.versionFicha}',
          style: const TextStyle(color: _cafe, fontSize: 12),
        ),
      ],
    );
  }

  Widget _opcionRecomendacion({
    required TipoRecomendacionRevision tipo,
    required String titulo,
    required String descripcion,
    required Color color,
    required Color fondo,
    required IconData icono,
    required bool habilitada,
  }) {
    final seleccionada = _recomendacion == tipo;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: seleccionada ? fondo : const Color(0xFFF9F7F3),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: habilitada && !_guardando
              ? () {
                  setState(() {
                    _recomendacion = tipo;
                  });
                }
              : null,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: seleccionada ? color : _borde,
                width: seleccionada ? 2 : 1,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icono, color: habilitada ? color : Colors.grey, size: 28),

                const SizedBox(width: 12),

                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        titulo,
                        style: TextStyle(
                          color: habilitada ? color : Colors.grey,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),

                      const SizedBox(height: 5),

                      Text(
                        descripcion,
                        style: const TextStyle(fontSize: 13, height: 1.4),
                      ),

                      if (!habilitada) ...[
                        const SizedBox(height: 6),

                        Text(
                          (_verificacionVigente &&
                                  (_resultadoVerificacion == 'verificada' ||
                                      _requiereConfirmacion) &&
                                  !_tieneZonaHabitualValida)
                              ? 'Asigna una zona habitual válida antes de emitir una recomendación favorable.'
                              : 'No disponible para el resultado actual de la verificación.',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                Icon(
                  seleccionada
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: seleccionada ? color : Colors.grey,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _campoTexto({
    required TextEditingController controlador,
    required String etiqueta,
    required String ayuda,
  }) {
    return TextFormField(
      controller: controlador,
      enabled: !_guardando,
      minLines: 4,
      maxLines: 6,
      maxLength: 2000,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(
        labelText: etiqueta,
        hintText: ayuda,
        alignLabelWithHint: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
      validator: (valor) {
        if (valor == null || valor.trim().isEmpty) {
          return 'Este campo es obligatorio.';
        }

        return null;
      },
    );
  }

  void _mostrarError(String mensaje) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(mensaje), backgroundColor: _rojo));
  }

  Future<void> _guardar() async {
    if (_guardando || !_puedeRecomendar || !_verificacionVigente) {
      return;
    }

    if (_recomendacion == null) {
      _mostrarError('Selecciona una recomendación.');
      return;
    }

    if (_recomendacion == TipoRecomendacionRevision.favorable &&
        !_permiteFavorable) {
      _mostrarError(
        'La verificación actual no permite una '
        'recomendación favorable.',
      );
      return;
    }

    if (_formulario.currentState?.validate() != true) {
      return;
    }

    final solicitud = SolicitudRecomendacionRevision(
      idAnimal: _animal.id,
      versionEsperada: _animal.versionFicha,
      recomendacion: _recomendacion!,
      motivo: _motivo.text.trim(),
      observacionesConfirmadas: _requiereConfirmacion && !_esDesfavorable,
      aspectosPendientes: _esDesfavorable
          ? _aspectosPendientes.text.trim()
          : null,
    );

    FocusManager.instance.primaryFocus?.unfocus();

    final confirmado = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: const Text('Enviar recomendación'),
        content: Text(
          'Recomendación: '
          '${solicitud.recomendacion.etiqueta}.\n\n'
          '${solicitud.observacionesConfirmadas ? 'Al confirmar, declaras que las observaciones de la visita original fueron resueltas y comprobadas.\n\n' : ''}'
          'La ficha pasará a pendiente de decisión. '
          'No podrás continuar editándola mientras '
          'el administrador evalúa la recomendación.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(contexto).pop(false),
            child: const Text('Cancelar'),
          ),

          FilledButton(
            onPressed: () => Navigator.of(contexto).pop(true),
            child: Text(
              solicitud.observacionesConfirmadas
                  ? 'Confirmar y enviar'
                  : 'Enviar',
            ),
          ),
        ],
      ),
    );

    if (!mounted || confirmado != true || _guardando) {
      return;
    }

    setState(() {
      _guardando = true;
    });

    try {
      await ServicioRevisionAnimales.emitirRecomendacion(solicitud);

      if (!mounted) return;

      Navigator.of(context).pop(true);
    } catch (error) {
      _mostrarError(ServicioAnimales.mensajeError(error));
    } finally {
      if (mounted) {
        setState(() {
          _guardando = false;
        });
      }
    }
  }

  Widget _contenido() {
    if (!_puedeRecomendar) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Solo el responsable asignado puede '
            'emitir una recomendación.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 48, color: _rojo),

              const SizedBox(height: 12),

              Text(_error!, textAlign: TextAlign.center),

              const SizedBox(height: 16),

              OutlinedButton.icon(
                onPressed: _cargarVerificacion,
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }

    return Form(
      key: _formulario,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          IdentidadGestionAnimal(
            animal: _animal,
            detalle: InsigniaRevisionAnimal(animal: _animal),
          ),

          const SizedBox(height: 16),

          _resumenVerificacion(),

          if (_verificacionVigente &&
              (_resultadoVerificacion == 'verificada' ||
                  _requiereConfirmacion) &&
              !_tieneZonaHabitualValida) ...[
            const SizedBox(height: 16),

            _aviso(
              mensaje:
                  'Esta ficha aún no tiene una zona habitual asignada. '
                  'Asigna un sector válido antes de emitir una recomendación favorable.',
              color: const Color(0xFF805000),
              fondo: const Color(0xFFFFEDC2),
              icono: Icons.location_off_outlined,
            ),
          ],

          if (_verificacionVigente) ...[
            const SizedBox(height: 16),

            _seccion(
              titulo: 'Tipo de recomendación',
              icono: Icons.assignment_outlined,
              contenido: [
                _opcionRecomendacion(
                  tipo: TipoRecomendacionRevision.favorable,
                  titulo: 'Favorable',
                  descripcion:
                      'La ficha cumple las condiciones '
                      'para recomendar su aprobación.',
                  color: _verde,
                  fondo: const Color(0xFFE6F4EC),
                  icono: Icons.check_circle_outline,
                  habilitada: _permiteFavorable,
                ),

                _opcionRecomendacion(
                  tipo: TipoRecomendacionRevision.desfavorable,
                  titulo: 'Desfavorable',
                  descripcion:
                      'Existen problemas o aspectos '
                      'pendientes que requieren una '
                      'decisión administrativa.',
                  color: _rojo,
                  fondo: const Color(0xFFFDE8E8),
                  icono: Icons.warning_amber_rounded,
                  habilitada: true,
                ),
              ],
            ),

            const SizedBox(height: 16),

            _seccion(
              titulo: 'Justificación',
              icono: Icons.edit_note_rounded,
              contenido: [
                _campoTexto(
                  controlador: _motivo,
                  etiqueta: 'Motivo de la recomendación',
                  ayuda: 'Explica las razones de tu recomendación.',
                ),

                if (_esDesfavorable) ...[
                  const SizedBox(height: 12),

                  _campoTexto(
                    controlador: _aspectosPendientes,
                    etiqueta: 'Aspectos pendientes',
                    ayuda:
                        'Describe qué debe corregirse '
                        'o comprobarse nuevamente.',
                  ),
                ],
              ],
            ),

            const SizedBox(height: 16),

            _aviso(
              mensaje:
                  'La recomendación no aprueba ni rechaza '
                  'automáticamente al animal. La decisión '
                  'final corresponde al administrador.',
              color: const Color(0xFF1D4ED8),
              fondo: const Color(0xFFE8F0FE),
              icono: Icons.info_outline,
            ),

            const SizedBox(height: 24),

            FilledButton.icon(
              onPressed: _guardando ? null : _guardar,
              style: FilledButton.styleFrom(
                backgroundColor: _cafe,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 52),
              ),
              icon: _guardando
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_outlined),
              label: Text(
                _guardando
                    ? 'Enviando recomendación...'
                    : 'Enviar recomendación',
              ),
            ),
          ] else ...[
            const SizedBox(height: 20),

            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Volver a la revisión'),
            ),
          ],

          const SizedBox(height: 16),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_guardando,
      child: Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          title: const Text('Emitir recomendación'),
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: _cafe,
        ),
        body: SafeArea(child: _contenido()),
      ),
    );
  }
}
