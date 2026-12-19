import 'package:flutter/material.dart';

import '../componentes/componentes_formularios_comunidad.dart';
import '../componentes/componentes_listados_patitas.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/incidencia_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_incidencias.dart';
import '../servicios/servicio_ubicacion_campus.dart';
import '../componentes/selector_animal_incidencia.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_escanear_qr.dart';

class PantallaRegistroIncidencia extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final AnimalModelo? animalInicial;

  const PantallaRegistroIncidencia({
    super.key,
    required this.perfil,
    this.animalInicial,
  });

  @override
  State<PantallaRegistroIncidencia> createState() =>
      _EstadoRegistroIncidencia();
}

class _EstadoRegistroIncidencia extends State<PantallaRegistroIncidencia> {
  final TextEditingController _descripcion = TextEditingController();
  List<AnimalModelo> _animales = <AnimalModelo>[];
  String? _idAnimal;
  TipoIncidencia? _tipo;
  UbicacionUsuarioCampus? _ubicacion;
  String? _error;
  bool _cargando = true;
  bool _ocupado = false;
  SolicitudRegistroIncidencia? _solicitud;

  static const Color _acento = Color(0xFFB84705);

  bool get _bloqueado => _ocupado || _solicitud != null;

  @override
  void initState() {
    super.initState();
    final inicial = widget.animalInicial;
    if (inicial != null && inicial.disponibleParaComunidad) {
      _idAnimal = inicial.id;
    }
    if (!widget.perfil.activo) {
      _cargando = false;
      return;
    }
    _cargarAnimales();
  }

  @override
  void dispose() {
    _descripcion.dispose();
    super.dispose();
  }

  Future<void> _cargarAnimales() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final lista = await ServicioAnimales.proveedor.listar();
      if (!mounted) return;
      final reales = lista
          .where((animal) => animal.disponibleParaComunidad)
          .toList();
      setState(() {
        _animales = reales;
        if (_idAnimal != null &&
            !_animales.any((animal) => animal.id == _idAnimal)) {
          _idAnimal = null;
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = ServicioAnimales.mensajeError(error));
      }
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _elegirAnimal({required bool porQr}) async {
    if (_bloqueado || _cargando || !widget.perfil.activo) return;
    FocusScope.of(context).unfocus();
    final elegido = await Navigator.of(context).push<AnimalModelo>(
      MaterialPageRoute<AnimalModelo>(
        builder: (_) => porQr
            ? PantallaEscanearQr(
                perfil: widget.perfil,
                seleccionarParaIncidencia: true,
              )
            : SelectorAnimalIncidencia(animales: _animales),
      ),
    );
    if (!mounted || elegido == null || _bloqueado || !widget.perfil.activo) {
      return;
    }
    if (!elegido.disponibleParaComunidad) {
      setState(() => _error = 'La ficha ya no está disponible.');
      return;
    }
    setState(() {
      // El QR ya consultó la ficha en el servidor, incluso si el listado estaba vacío.
      _animales = [elegido, ..._animales.where((a) => a.id != elegido.id)];
      if (_idAnimal != null && _idAnimal != elegido.id) _ubicacion = null;
      _idAnimal = elegido.id;
      _error = null;
    });
  }

  Widget _identificar() {
    final seleccionado = _animales.where((a) => a.id == _idAnimal).firstOrNull;
    return SeccionFormularioComunidad(
      titulo: 'Animal comunitario',
      icono: Icons.pets_rounded,
      acento: _acento,
      fondoIcono: TemaPatitas.colorDuraznoClaro,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (seleccionado != null) ...[
            AnimalDeIncidencia(animal: seleccionado),
            const SizedBox(height: 12),
          ],
          OutlinedButton(
            key: const Key('incidencia_qr'),
            onPressed: _bloqueado ? null : () => _elegirAnimal(porQr: true),
            child: const Text(
              'Escanear código QR',
              textAlign: TextAlign.center,
            ),
          ),
          OutlinedButton(
            key: const Key('incidencia_animal'),
            onPressed: _bloqueado || _animales.isEmpty
                ? null
                : () => _elegirAnimal(porQr: false),
            child: Text(
              seleccionado == null ? 'Seleccionar animal' : 'Cambiar animal',
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'El QR identifica al animal. Adjunta la ubicación del reporte por separado.',
          ),
        ],
      ),
    );
  }

  Future<void> _obtenerUbicacionOpcional() async {
    if (_bloqueado) return;
    setState(() {
      _ocupado = true;
      _error = null;
    });
    final resultado = await ServicioUbicacionCampus.solicitarUbicacionActual();
    if (!mounted) return;
    setState(() {
      _ocupado = false;
      if (resultado.exito && resultado.ubicacion != null) {
        final ubicacion = resultado.ubicacion!;
        if (!ubicacion.coordenadasValidas ||
            (ubicacion.latitud == 0.0 && ubicacion.longitud == 0.0)) {
          _ubicacion = null;
          _error = 'La ubicación obtenida no es válida.';
        } else {
          _ubicacion = ubicacion;
        }
      } else {
        _ubicacion = null;
        _error = resultado.mensajeError;
      }
    });
  }

  void _quitarUbicacion() {
    if (_bloqueado) return;
    setState(() {
      _ubicacion = null;
      _error = null;
    });
  }

  Future<void> _guardar() async {
    if (_ocupado || _cargando) return;
    if (!widget.perfil.activo) {
      setState(() {
        _error = 'Tu cuenta institucional debe estar activa para reportar una incidencia.';
      });
      return;
    }

    final textoDescripcion = _descripcion.text.trim();
    final longitudDescripcion = textoDescripcion.runes.length;

    if (_idAnimal == null || _tipo == null || textoDescripcion.isEmpty) {
      setState(() {
        _error = 'Selecciona el animal, el tipo de incidencia y escribe una descripción.';
      });
      return;
    }

    if (longitudDescripcion < 5 || longitudDescripcion > 2000) {
      setState(() {
        _error = 'Describe la incidencia usando entre 5 y 2000 caracteres.';
      });
      return;
    }

    if (_ubicacion != null &&
        (!_ubicacion!.coordenadasValidas ||
            (_ubicacion!.latitud == 0.0 && _ubicacion!.longitud == 0.0))) {
      setState(() {
        _error = 'La ubicación adjunta no es válida.';
      });
      return;
    }

    setState(() {
      _ocupado = true;
      _error = null;
    });

    if (_solicitud == null) {
      final coincidencias = _animales.where((animal) => animal.id == _idAnimal);
      if (coincidencias.isEmpty) {
        setState(() {
          _ocupado = false;
          _error = 'El animal seleccionado ya no está disponible.';
        });
        return;
      }
      final animalSeleccionado = coincidencias.first;
      final resumenUbicacion = _ubicacion != null
          ? 'Ubicación adjunta: ${_ubicacion!.resumenCoordenadas}'
          : 'Ubicación: Sin ubicación adjunta (opcional)';

      final confirmado = await showDialog<bool>(
        context: context,
        builder: (contexto) => AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFFF0CDA8)),
          ),
          icon: const Icon(Icons.fact_check_outlined, color: _acento),
          title: const Text(
            'Confirmar incidencia',
            style: TextStyle(
              color: TemaPatitas.colorMarronOscuro,
              fontWeight: FontWeight.w700,
            ),
          ),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Revisa los datos antes de enviar el reporte.'),
              const SizedBox(height: 14),
              DatoRevisionComunidad(
                etiqueta: 'Animal comunitario',
                valor:
                    '${animalSeleccionado.nombre} (${animalSeleccionado.identificador})',
                icono: Icons.pets_rounded,
                acento: _acento,
              ),
              DatoRevisionComunidad(
                etiqueta: 'Tipo de incidencia',
                valor: _tipo!.etiquetaVisible,
                icono: Icons.medical_services_outlined,
                acento: _acento,
              ),
              DatoRevisionComunidad(
                etiqueta: 'Ubicación (opcional)',
                valor: resumenUbicacion,
                icono: Icons.location_on_outlined,
                acento: _acento,
              ),
              DatoRevisionComunidad(
                etiqueta: 'Descripción',
                valor: textoDescripcion,
                icono: Icons.chat_bubble_outline,
                acento: _acento,
              ),
              AvisoFormularioComunidad(
                texto:
                    'Estado inicial: ${EstadoIncidencia.reportada.etiquetaVisible}',
              ),
            ],
          ),
          actionsOverflowDirection: VerticalDirection.down,
          actionsOverflowButtonSpacing: 8,
          actions: [
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: _acento,
                minimumSize: const Size(0, 48),
              ),
              onPressed: () => Navigator.pop(contexto, false),
              child: const Text('Corregir'),
            ),
            FilledButton(
              key: const Key('incidencia_confirmar_guardar'),
              style: FilledButton.styleFrom(
                backgroundColor: _acento,
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 48),
              ),
              onPressed: () => Navigator.pop(contexto, true),
              child: const Text('Confirmar y guardar'),
            ),
          ],
        ),
      );

      if (!mounted) return;
      if (confirmado != true) {
        setState(() => _ocupado = false);
        return;
      }

      _solicitud = SolicitudRegistroIncidencia(
        idIncidencia: ServicioAnimales.nuevoIdentificador(),
        idAnimal: _idAnimal!,
        tipo: _tipo!,
        descripcion: textoDescripcion,
        latitud: _ubicacion?.latitud,
        longitud: _ubicacion?.longitud,
      );
    }

    try {
      final registrada = await ServicioIncidencias.proveedor.registrar(
        _solicitud!,
      );
      ServicioIncidencias.notificarCambio();
      if (!mounted) return;
      Navigator.pop(context, registrada);
    } catch (error) {
      if (mounted) {
        setState(() => _error = ServicioIncidencias.mensajeError(error));
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.perfil.activo) {
      return Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(title: const Text('Reportar incidencia')),
        body: const SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Tu cuenta institucional debe estar activa para reportar una incidencia.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !_ocupado,
      child: Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: TemaPatitas.colorMarronOscuro,
          title: const Text('Reportar incidencia'),
        ),
        body: FondoListadoPatitas(
          child: SafeArea(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SeccionFormularioComunidad(
                    titulo:
                        'Ayúdanos a cuidar a nuestros amigos de cuatro patas.',
                    icono: Icons.medical_services_outlined,
                    acento: _acento,
                    fondoIcono: TemaPatitas.colorDuraznoClaro,
                    child: Text(
                      'Selecciona el animal, el tipo de situación y descríbela con claridad.',
                      style: TextStyle(
                        fontSize: 15,
                        color: TemaPatitas.colorTextoSecundario,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_cargando)
                    const Center(child: CircularProgressIndicator())
                  else ...[
                    _identificar(),
                    const SizedBox(height: 12),
                  ],
                  if (!_cargando && _animales.isEmpty) ...[
                    const Text(
                      'No hay animales registrados disponibles para vincular una incidencia.',
                    ),
                    TextButton(
                      onPressed: _cargarAnimales,
                      child: const Text('Reintentar catálogo'),
                    ),
                  ] else if (!_cargando) ...[
                    SeccionFormularioComunidad(
                      titulo: 'Tipo de incidencia',
                      icono: Icons.medical_services_outlined,
                      acento: _acento,
                      fondoIcono: TemaPatitas.colorDuraznoClaro,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          DropdownButtonFormField<TipoIncidencia>(
                            key: const Key('incidencia_tipo'),
                            initialValue: _tipo,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: 'Tipo de incidencia',
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                  color: _acento,
                                  width: 1.8,
                                ),
                              ),
                            ),
                            items: TipoIncidencia.values
                                .map(
                                  (tipo) => DropdownMenuItem<TipoIncidencia>(
                                    value: tipo,
                                    child: Text(
                                      tipo.etiquetaVisible,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: _bloqueado
                                ? null
                                : (valor) => setState(() => _tipo = valor),
                          ),
                          if (_tipo != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              _tipo!.descripcionBreve,
                              style: const TextStyle(
                                fontSize: 14,
                                color: TemaPatitas.colorTextoSecundario,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    SeccionFormularioComunidad(
                      titulo: 'Descripción',
                      icono: Icons.chat_bubble_outline,
                      acento: _acento,
                      fondoIcono: TemaPatitas.colorDuraznoClaro,
                      child: TextField(
                        key: const Key('incidencia_descripcion'),
                        controller: _descripcion,
                        enabled: !_bloqueado,
                        maxLines: 4,
                        maxLength: 2000,
                        decoration: InputDecoration(
                          labelText: 'Descripción de la incidencia',
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: _acento,
                              width: 1.8,
                            ),
                          ),
                          hintText: 'Indica qué observaste, el estado del animal y referencias del lugar.',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SeccionFormularioComunidad(
                      titulo: 'Ubicación (opcional)',
                      icono: Icons.location_on_outlined,
                      acento: _acento,
                      fondoIcono: TemaPatitas.colorDuraznoClaro,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _ubicacion == null
                                ? 'Ubicación no adjuntada.'
                                : 'Ubicación adjuntada.',
                            style: const TextStyle(
                              fontSize: 15,
                              color: TemaPatitas.colorTextoSecundario,
                            ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            key: const Key('incidencia_ubicacion'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _acento,
                              side: BorderSide(
                                color: _bloqueado
                                    ? TemaPatitas.colorBorde
                                    : _acento,
                                width: 1.2,
                              ),
                              minimumSize: const Size(0, 48),
                            ),
                            onPressed: _bloqueado
                                ? null
                                : _obtenerUbicacionOpcional,
                            icon: const Icon(Icons.my_location_rounded),
                            label: Text(
                              _ubicacion == null
                                  ? 'Adjuntar ubicación del teléfono'
                                  : 'Actualizar ubicación del teléfono',
                            ),
                          ),
                          if (_ubicacion != null) ...[
                            const SizedBox(height: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${_ubicacion!.resumenCoordenadas}\n${_ubicacion!.resumenPrecision}',
                                ),
                                TextButton.icon(
                                  key: const Key('incidencia_quitar_ubicacion'),
                                  style: TextButton.styleFrom(
                                    foregroundColor: _acento,
                                    minimumSize: const Size(0, 48),
                                  ),
                                  onPressed: _bloqueado
                                      ? null
                                      : _quitarUbicacion,
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Quitar'),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    const AvisoFormularioComunidad(
                      texto: 'Tu incidencia se registrará inicialmente como Reportada. Los animales no llevan dispositivos GPS.',
                    ),
                    if (_solicitud != null)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Se conservan los datos y el identificador original para reintentar sin duplicar la incidencia.',
                        ),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          _error!,
                          key: const Key('incidencia_error'),
                          style: const TextStyle(color: Color(0xFF9B2C20)),
                        ),
                      ),
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const Key('incidencia_guardar'),
                      style: FilledButton.styleFrom(
                        backgroundColor: _acento,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: _ocupado || _cargando ? null : _guardar,
                      child: Text(
                        _ocupado
                            ? 'Procesando…'
                            : _solicitud == null
                            ? 'Revisar incidencia'
                            : 'Reintentar guardado',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
