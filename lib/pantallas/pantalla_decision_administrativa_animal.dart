import 'package:flutter/material.dart';

import '../componentes/componentes_gestion_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/etapa_trabajo_revision.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/revision_animal_modelo.dart';
import '../modelos/presentacion_revision_animal.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_revision_animales.dart';
import '../tema/tema_patitas.dart';

class PantallaDecisionAdministrativaAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;

  const PantallaDecisionAdministrativaAnimal({
    super.key,
    required this.animal,
    required this.perfil,
  });

  @override
  State<PantallaDecisionAdministrativaAnimal> createState() =>
      _PantallaDecisionAdministrativaAnimalEstado();
}

class _PantallaDecisionAdministrativaAnimalEstado
    extends State<PantallaDecisionAdministrativaAnimal> {
  final _formulario = GlobalKey<FormState>();

  final _motivo = TextEditingController();
  final _instrucciones = TextEditingController();

  Map<String, dynamic>? _recomendacion;
  Map<String, dynamic>? _verificacion;
  Map<String, String> _responsables = {};

  DecisionAdministrativaAnimal? _decision;
  CategoriaRechazoAnimal? _categoriaRechazo;

  bool _cargando = true;
  bool _guardando = false;

  String? _error;

  static const _cafe = Color(0xFF594434);
  static const _borde = Color(0xFFEBD2B0);
  static const _verde = Color(0xFF14563C);
  static const _rojo = Color(0xFF991B1B);
  static const _amarillo = Color(0xFF805000);

  AnimalModelo get _animal => widget.animal;

  bool get _puedeDecidir =>
      widget.perfil.activo &&
      widget.perfil.rolActivo == RolUsuario.administrador &&
      !_animal.esDemostracion &&
      _animal.permiteDecisionAdministrativa;

  Map<String, dynamic> _extraerDatos(
    Map<String, dynamic>? respuesta,
    String clave,
  ) {
    if (respuesta == null) return {};

    final datos = respuesta[clave];

    if (datos is Map) {
      return Map<String, dynamic>.from(datos);
    }

    return respuesta;
  }

  Map<String, dynamic> get _datosRecomendacion =>
      _extraerDatos(_recomendacion, 'recomendacion');

  Map<String, dynamic> get _datosVerificacion =>
      _extraerDatos(_verificacion, 'verificacion');

  String get _idRecomendacion =>
      _datosRecomendacion['id_recomendacion']?.toString() ?? '';

  String get _tipoRecomendacion =>
      _datosRecomendacion['recomendacion']?.toString() ?? '';

  String get _resultadoVerificacion =>
      _datosVerificacion['resultado']?.toString() ?? '';

  bool get _recomendacionVigente =>
      _recomendacion?['vigente'] == true &&
      _idRecomendacion.isNotEmpty &&
      _datosRecomendacion['ciclo_revision'] == _animal.cicloRevision &&
      _datosRecomendacion['version_ficha'] == _animal.versionFicha &&
      _datosRecomendacion['realizado_por'] == _animal.revisionAsignadaA &&
      _animal.revisionAsignadaA != null &&
      (_tipoRecomendacion == 'favorable' ||
          _tipoRecomendacion == 'desfavorable');

  bool get _verificacionVigente => evidenciaDecisionVigente(
    _animal,
    _verificacion ?? {},
    _datosRecomendacion,
  );

  bool get _puedeAprobar =>
      _puedeDecidir &&
      _recomendacionVigente &&
      evidenciaPermiteAprobacion(
        _animal,
        _verificacion ?? {},
        _datosRecomendacion,
      );

  bool get _esDevolucion => _decision == DecisionAdministrativaAnimal.devuelta;

  bool get _esRechazo => _decision == DecisionAdministrativaAnimal.rechazada;

  @override
  void initState() {
    super.initState();

    if (_puedeDecidir) {
      _cargarInformacion();
    } else {
      _cargando = false;
    }
  }

  @override
  void dispose() {
    _motivo.dispose();
    _instrucciones.dispose();
    super.dispose();
  }

  Future<void> _cargarInformacion() async {
    if (!mounted || _guardando) return;

    setState(() {
      _cargando = true;
      _error = null;
      _recomendacion = null;
      _verificacion = null;
      _responsables = {};
      _decision = null;
      _categoriaRechazo = null;
    });

    try {
      final respuestas = await Future.wait([
        ServicioRevisionAnimales.obtenerRecomendacion(_animal.id),
        ServicioRevisionAnimales.obtenerVerificacion(_animal.id),
      ]);

      Map<String, String> responsables = {};
      try {
        responsables =
            await ServicioRevisionAnimales.obtenerResponsablesHistorial(
              _animal.id,
            );
      } catch (_) {
        // La ausencia de nombres no altera la vigencia de la evidencia.
      }
      if (!mounted) return;

      setState(() {
        _responsables = responsables;
        _recomendacion = respuestas[0];
        _verificacion = respuestas[1];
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

  String _etiquetaVerificacion(String valor) {
    return switch (valor) {
      'verificada' => 'Verificada',
      'con_observaciones' => 'Con observaciones',
      'no_localizada' => 'No localizada',
      'no_coincide' => 'No coincide',
      _ => 'Sin confirmar',
    };
  }

  String _etiquetaDecision(DecisionAdministrativaAnimal decision) {
    return switch (decision) {
      DecisionAdministrativaAnimal.aprobada => 'Aprobar ficha',
      DecisionAdministrativaAnimal.devuelta => 'Devolver para correcciones',
      DecisionAdministrativaAnimal.rechazada => 'Rechazar ficha',
    };
  }

  Color _colorDecision(DecisionAdministrativaAnimal decision) {
    return switch (decision) {
      DecisionAdministrativaAnimal.aprobada => _verde,
      DecisionAdministrativaAnimal.devuelta => _amarillo,
      DecisionAdministrativaAnimal.rechazada => _rojo,
    };
  }

  String _consecuencia(DecisionAdministrativaAnimal decision) {
    return switch (decision) {
      DecisionAdministrativaAnimal.aprobada =>
        'La ficha será aprobada y estará disponible '
            'para la comunidad.',
      DecisionAdministrativaAnimal.devuelta =>
        'La ficha regresará al responsable para '
            'realizar las correcciones indicadas.',
      DecisionAdministrativaAnimal.rechazada =>
        'La ficha será rechazada y archivada '
            'automáticamente. Su historial se conservará.',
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

  Widget _dato(String titulo, dynamic valor) {
    final texto = valor?.toString().trim() ?? '';

    if (texto.isEmpty) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            titulo,
            style: const TextStyle(color: _cafe, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 5),
          Text(texto, style: const TextStyle(height: 1.4)),
        ],
      ),
    );
  }

  Widget _resumenRecomendacion() {
    final favorable = _tipoRecomendacion == 'favorable';

    return _seccion(
      titulo: 'Recomendación del responsable',
      icono: Icons.assignment_turned_in_outlined,
      contenido: [
        _aviso(
          mensaje: switch (_tipoRecomendacion) {
            'favorable' => 'Recomendación favorable',
            'desfavorable' => 'Recomendación desfavorable',
            _ => 'Recomendación no disponible',
          },
          color: favorable ? _verde : _rojo,
          fondo: favorable ? const Color(0xFFE6F4EC) : const Color(0xFFFDE8E8),
          icono: favorable
              ? Icons.check_circle_outline
              : Icons.warning_amber_rounded,
        ),
        const SizedBox(height: 16),
        _dato(
          'Emitida por',
          nombreAutorRevision(
            _datosRecomendacion['realizado_por'],
            _responsables,
          ),
        ),
        _dato(
          'Zona habitual',
          _animal.zonaHabitual.trim().isEmpty
              ? 'Sin asignar'
              : _animal.zonaHabitual.trim(),
        ),
        _dato('Motivo de la recomendación', _datosRecomendacion['motivo']),
        if (_datosRecomendacion['observaciones_resueltas_confirmadas'] == true)
          _dato('Confirmación del responsable', 'Observaciones resueltas'),
        _dato(
          'Aspectos pendientes',
          _datosRecomendacion['aspectos_pendientes'],
        ),
        _dato(
          'Fecha de recomendación',
          fechaHoraRevision(_datosRecomendacion['fecha_recomendacion']),
        ),
        Text(
          'Ciclo ${_animal.cicloRevision}'
          ' · Versión ${_animal.versionFicha}',
          style: const TextStyle(color: _cafe, fontSize: 12),
        ),
      ],
    );
  }

  Widget _resumenVerificacion() {
    return _seccion(
      titulo: 'Verificación física',
      icono: Icons.fact_check_outlined,
      contenido: [
        _dato(
          'Resultado original',
          _etiquetaVerificacion(_resultadoVerificacion),
        ),
        if (requiereConfirmacionObservacionesTrabajo(
          _animal,
          _verificacion ?? {},
        ))
          _dato(
            'Continuidad',
            'Correcciones completadas; visita original conservada',
          ),
        _dato(
          'Verificada por',
          nombreAutorRevision(
            _datosVerificacion['realizado_por'],
            _responsables,
          ),
        ),
        _dato(
          'Animal localizado',
          _respuestaBooleana(_datosVerificacion['animal_localizado']),
        ),
        _dato(
          'Coincidencia de características',
          _respuestaBooleana(_datosVerificacion['coincide_caracteristicas']),
        ),
        _dato(
          'Coincidencia de fotografía',
          _respuestaBooleana(_datosVerificacion['coincide_fotografia']),
        ),
        _dato('Observaciones', _datosVerificacion['observaciones']),
        _dato(
          'Fecha de verificación',
          fechaHoraRevision(_datosVerificacion['fecha_verificacion']),
        ),
      ],
    );
  }

  String _respuestaBooleana(dynamic valor) {
    if (valor == true) return 'Sí';
    if (valor == false) return 'No';

    return 'No aplica';
  }

  Widget _opcionDecision({
    required DecisionAdministrativaAnimal decision,
    required IconData icono,
    required bool habilitada,
  }) {
    final seleccionada = _decision == decision;
    final color = _colorDecision(decision);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: seleccionada
            ? color.withValues(alpha: 0.08)
            : const Color(0xFFF9F7F3),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: habilitada && !_guardando
              ? () {
                  setState(() {
                    _decision = decision;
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
                        _etiquetaDecision(decision),
                        style: TextStyle(
                          color: habilitada ? color : Colors.grey,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _consecuencia(decision),
                        style: const TextStyle(fontSize: 13, height: 1.4),
                      ),
                      if (!habilitada) ...[
                        const SizedBox(height: 8),
                        const Text(
                          'Requiere una recomendación '
                          'favorable y una verificación '
                          'física válida.',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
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

  Widget _selectorCategoria() {
    return DropdownButtonFormField<CategoriaRechazoAnimal>(
      initialValue: _categoriaRechazo,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Categoría del rechazo',
        border: OutlineInputBorder(),
      ),
      items: [
        for (final categoria in CategoriaRechazoAnimal.values)
          DropdownMenuItem(
            value: categoria,
            child: Text(categoria.etiqueta, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _guardando
          ? null
          : (valor) {
              setState(() {
                _categoriaRechazo = valor;
              });
            },
      validator: (valor) {
        if (valor == null) {
          return 'Selecciona una categoría.';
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
    if (_guardando ||
        !_puedeDecidir ||
        !_recomendacionVigente ||
        !_verificacionVigente) {
      return;
    }

    final decision = _decision;

    if (decision == null) {
      _mostrarError('Selecciona una decisión.');
      return;
    }

    if (decision == DecisionAdministrativaAnimal.aprobada && !_puedeAprobar) {
      _mostrarError('La ficha no cumple las condiciones de aprobación.');
      return;
    }

    if (_formulario.currentState?.validate() != true) {
      return;
    }

    final solicitud = SolicitudDecisionAdministrativa(
      idAnimal: _animal.id,
      versionEsperada: _animal.versionFicha,
      idRecomendacion: _idRecomendacion,
      decision: decision,
      motivo: _motivo.text.trim(),
      categoriaRechazo: _esRechazo ? _categoriaRechazo : null,
      instruccionesCorreccion: _esDevolucion
          ? _instrucciones.text.trim()
          : null,
    );

    FocusManager.instance.primaryFocus?.unfocus();

    final confirmado = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: Text(_etiquetaDecision(decision)),
        content: Text(
          '${_consecuencia(decision)}\n\n'
          'La decisión y su justificación quedarán '
          'registradas en el historial.\n\n'
          '¿Confirmas esta operación?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(contexto).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _colorDecision(decision),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(contexto).pop(true),
            child: const Text('Confirmar decisión'),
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
      await ServicioRevisionAnimales.decidirRevision(solicitud);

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
    if (!_puedeDecidir) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Solo un administrador puede decidir '
            'sobre una ficha pendiente de decisión.',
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
              const Icon(Icons.error_outline, color: _rojo, size: 48),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _cargarInformacion,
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

          _resumenRecomendacion(),

          const SizedBox(height: 16),

          _resumenVerificacion(),

          const SizedBox(height: 16),

          if (!_recomendacionVigente || !_verificacionVigente) ...[
            _aviso(
              mensaje:
                  'No se pudo confirmar la vigencia '
                  'de la recomendación y su verificación. '
                  'Actualiza el catálogo antes de continuar.',
              color: _amarillo,
              fondo: const Color(0xFFFFEDC2),
              icono: Icons.warning_amber_rounded,
            ),

            const SizedBox(height: 16),

            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Volver al catálogo'),
            ),
          ] else ...[
            _seccion(
              titulo: 'Decisión administrativa',
              icono: Icons.gavel_rounded,
              contenido: [
                _opcionDecision(
                  decision: DecisionAdministrativaAnimal.aprobada,
                  icono: Icons.check_circle_outline,
                  habilitada: _puedeAprobar,
                ),

                _opcionDecision(
                  decision: DecisionAdministrativaAnimal.devuelta,
                  icono: Icons.assignment_return_outlined,
                  habilitada: true,
                ),

                _opcionDecision(
                  decision: DecisionAdministrativaAnimal.rechazada,
                  icono: Icons.cancel_outlined,
                  habilitada: true,
                ),
              ],
            ),

            const SizedBox(height: 16),

            if (_decision != null) ...[
              _seccion(
                titulo: 'Justificación de la decisión',
                icono: Icons.edit_note_rounded,
                contenido: [
                  _campoTexto(
                    controlador: _motivo,
                    etiqueta: 'Motivo obligatorio',
                    ayuda: 'Explica las razones de la decisión.',
                  ),

                  if (_esDevolucion) ...[
                    const SizedBox(height: 12),

                    _campoTexto(
                      controlador: _instrucciones,
                      etiqueta: 'Instrucciones de corrección',
                      ayuda:
                          'Indica qué debe corregir o '
                          'comprobar el responsable.',
                    ),
                  ],

                  if (_esRechazo) ...[
                    const SizedBox(height: 12),

                    _selectorCategoria(),

                    const SizedBox(height: 16),

                    _aviso(
                      mensaje:
                          'El rechazo archivará la ficha '
                          'automáticamente. No se eliminarán '
                          'sus datos ni su historial.',
                      color: _rojo,
                      fondo: const Color(0xFFFDE8E8),
                      icono: Icons.archive_outlined,
                    ),
                  ],
                ],
              ),

              const SizedBox(height: 24),

              FilledButton.icon(
                onPressed: _guardando ? null : _guardar,
                style: FilledButton.styleFrom(
                  backgroundColor: _colorDecision(_decision!),
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 52),
                ),
                icon: _guardando
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.gavel_rounded),
                label: Text(
                  _guardando
                      ? 'Registrando decisión...'
                      : _etiquetaDecision(_decision!),
                ),
              ),
            ],
          ],

          const SizedBox(height: 20),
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
          title: const Text('Decisión administrativa'),
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: _cafe,
        ),
        body: SafeArea(child: _contenido()),
      ),
    );
  }
}
