import '../servicios/servicio_correccion_animal.dart';

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../componentes/componentes_gestion_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/revision_animal_modelo.dart';
import '../servicios/configuracion_entorno.dart';
import '../servicios/guardado_correccion_animal.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_fotografias_animales.dart';
import '../tema/tema_patitas.dart';

class PantallaEditarFichaAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;
  final bool correccionUnificada;
  final bool datosPendientes;
  final bool fotografiaPendiente;
  final String instrucciones;

  const PantallaEditarFichaAnimal({
    super.key,
    required this.animal,
    required this.perfil,
    this.correccionUnificada = false,
    this.datosPendientes = true,
    this.fotografiaPendiente = true,
    this.instrucciones = '',
  });

  @override
  State<PantallaEditarFichaAnimal> createState() =>
      _PantallaEditarFichaAnimalEstado();
}

class _PantallaEditarFichaAnimalEstado
    extends State<PantallaEditarFichaAnimal> {
  final _formulario = GlobalKey<FormState>();

  late final TextEditingController _nombre;
  late final TextEditingController _raza;
  late final TextEditingController _caracteristicas;
  late final TextEditingController _observaciones;

  final _motivo = TextEditingController();

  late String _especie;
  late String _sexo;

  bool _guardando = false;
  bool _seleccionando = false;
  Uint8List? _fotoNueva;
  GuardadoCorreccionAnimal? _guardadoCorreccion;
  String? _errorCorreccion;

  bool get _bloqueado => _guardando || _guardadoCorreccion != null;
  bool get _puedeCambiarDatos =>
      !widget.correccionUnificada || widget.datosPendientes;
  bool get _puedeCambiarFoto =>
      widget.correccionUnificada &&
      widget.fotografiaPendiente &&
      ServicioFotografiasAnimales.permiteSustitucion(
        _animal,
        widget.perfil.idUsuario,
      );

  static const _cafe = Color(0xFF594434);
  static const _borde = Color(0xFFEBD2B0);

  AnimalModelo get _animal => widget.animal;

  bool get _esAdministrador =>
      widget.perfil.activo &&
      widget.perfil.rolActivo == RolUsuario.administrador;

  bool get _esPersonal =>
      widget.perfil.activo &&
      widget.perfil.rolActivo == RolUsuario.personalAutorizado;

  bool get _edicionLimitada => _animal.estaAprobada;

  bool get _puedeEditar =>
      (_esAdministrador || _esPersonal) &&
      !_animal.esDemostracion &&
      _animal.permiteEdicionBasica &&
      (!widget.correccionUnificada ||
          _animal.revisionAsignadaAlUsuario(widget.perfil.idUsuario)) &&
      (!_animal.tieneRevisionAsignada ||
          _animal.revisionAsignadaAlUsuario(widget.perfil.idUsuario) ||
          _esAdministrador);

  @override
  void initState() {
    super.initState();

    _nombre = TextEditingController(text: _animal.nombre);

    _raza = TextEditingController(text: _animal.raza);

    _caracteristicas = TextEditingController(
      text: _animal.caracteristicasFisicas,
    );

    _observaciones = TextEditingController(text: _animal.observaciones);

    _especie = _animal.especie;
    _sexo = _animal.sexo;
  }

  @override
  void dispose() {
    _nombre.dispose();
    _raza.dispose();
    _caracteristicas.dispose();
    _observaciones.dispose();
    _motivo.dispose();

    super.dispose();
  }

  InputDecoration _decoracion(
    String etiqueta,
    IconData icono, {
    String? ayuda,
  }) {
    return InputDecoration(
      labelText: etiqueta,
      helperText: ayuda,
      prefixIcon: Icon(icono),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _borde),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _borde),
      ),
    );
  }

  Widget _campo({
    required TextEditingController controlador,
    required String etiqueta,
    required IconData icono,
    bool habilitado = true,
    bool obligatorio = false,
    int maximo = 100,
    int lineas = 1,
  }) {
    return TextFormField(
      controller: controlador,
      enabled:
          habilitado &&
          !_bloqueado &&
          (controlador == _motivo || _puedeCambiarDatos),
      maxLength: maximo,
      minLines: lineas,
      maxLines: lineas == 1 ? 1 : lineas + 2,
      textCapitalization: TextCapitalization.sentences,
      decoration: _decoracion(etiqueta, icono),
      validator: (valor) {
        if (obligatorio &&
            (controlador == _motivo || _puedeCambiarDatos) &&
            (valor == null || valor.trim().isEmpty)) {
          return 'Este campo es obligatorio.';
        }

        return null;
      },
    );
  }

  Widget _selector({
    required String etiqueta,
    required String valor,
    required List<String> opciones,
    required IconData icono,
    required ValueChanged<String?> alCambiar,
  }) {
    final disponibles = <String>{...opciones, valor}.toList();

    return DropdownButtonFormField<String>(
      initialValue: valor,
      isExpanded: true,
      decoration: _decoracion(etiqueta, icono),
      items: [
        for (final opcion in disponibles)
          DropdownMenuItem(
            value: opcion,
            child: Text(opcion.isEmpty ? 'Sin especificar' : opcion),
          ),
      ],
      onChanged: _bloqueado || _edicionLimitada || !_puedeCambiarDatos
          ? null
          : alCambiar,
    );
  }

  Widget _seccion({
    required String titulo,
    required IconData icono,
    required List<Widget> campos,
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
          const SizedBox(height: 18),
          ...campos,
        ],
      ),
    );
  }

  Widget _aviso() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFEDC2),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded, color: Color(0xFF805000)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _edicionLimitada
                  ? 'Esta ficha está aprobada. Solo puedes '
                        'modificar los datos permitidos sin '
                        'alterar la identidad del animal.'
                  : widget.correccionUnificada
                  ? 'Las correcciones quedarán registradas. El servidor comprobará la continuidad de la visita.'
                  : 'Las modificaciones quedarán registradas '
                        'en el historial. Una edición puede '
                        'invalidar la verificación física anterior.',
              style: const TextStyle(color: Color(0xFF805000), height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _seleccionarFoto() async {
    if (_bloqueado || _seleccionando || !_puedeCambiarFoto) return;
    setState(() => _seleccionando = true);
    try {
      final archivo = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 80,
        requestFullMetadata: false,
      );
      if (archivo == null) return;
      if (await archivo.length() >
          ServicioFotografiasAnimales.limiteFotografia) {
        throw const ErrorFotografiaAnimal(
          'Selecciona una fotografía de hasta 5 MB.',
        );
      }
      final bytes = await archivo.readAsBytes();
      ServicioFotografiasAnimales.detectarFormato(bytes);
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 1600);
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      if (!mounted) return;
      setState(() {
        _fotoNueva = bytes;
        _errorCorreccion = null;
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _errorCorreccion = error is ErrorFotografiaAnimal
              ? error.mensaje
              : 'No se pudo seleccionar la fotografía.',
        );
      }
    } finally {
      if (mounted) setState(() => _seleccionando = false);
    }
  }

  Widget _seccionFotografia() {
    final nueva = _fotoNueva;
    final url = _animal.urlFotografia?.trim() ?? '';
    return _seccion(
      titulo: 'Fotografía del animal',
      icono: Icons.photo_camera_outlined,
      campos: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 180,
            width: double.infinity,
            child: nueva != null
                ? Image.memory(
                    nueva,
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, stack) => const Center(
                      child: Text('No se pudo mostrar la imagen seleccionada.'),
                    ),
                  )
                : url.isEmpty
                ? const Center(child: Text('No hay fotografía registrada.'))
                : Image.network(
                    url,
                    fit: BoxFit.contain,
                    loadingBuilder: (_, child, progreso) => progreso == null
                        ? child
                        : const Center(child: CircularProgressIndicator()),
                    errorBuilder: (_, error, stack) => const Center(
                      child: Text(
                        'No se pudo cargar la fotografía registrada.',
                      ),
                    ),
                  ),
          ),
        ),
        if (nueva != null) const Text('Nueva fotografía seleccionada.'),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _bloqueado || _seleccionando || !_puedeCambiarFoto
              ? null
              : _seleccionarFoto,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: Text(
            _seleccionando ? 'Seleccionando...' : 'Cambiar fotografía',
          ),
        ),
        if (nueva != null && !_bloqueado)
          TextButton(
            onPressed: _seleccionando
                ? null
                : () => setState(() => _fotoNueva = null),
            child: const Text('Descartar fotografía seleccionada'),
          ),
        if (!ConfiguracionEntorno.habilitarServiciosExternos)
          const Text('El entorno actual no permite subir fotografías.'),
      ],
    );
  }

  bool get _datosCambiaron =>
      _nombre.text.trim() != _animal.nombre.trim() ||
      _especie != _animal.especie ||
      _raza.text.trim() != _animal.raza.trim() ||
      _sexo != _animal.sexo ||
      _caracteristicas.text.trim() != _animal.caracteristicasFisicas.trim() ||
      _observaciones.text.trim() != _animal.observaciones.trim();

  Future<void> _guardarUnificado() async {
    if (_guardando || _seleccionando || !_puedeEditar) return;
    if (_formulario.currentState?.validate() != true) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _guardando = true;
      _errorCorreccion = null;
    });
    try {
      if (_guardadoCorreccion == null) {
        final foto = _fotoNueva;
        final cambiarDatos = _datosCambiaron;
        if (cambiarDatos && !_puedeCambiarDatos) {
          throw const ErrorAnimales(
            'No hay observaciones de datos pendientes.',
          );
        }
        if (!cambiarDatos && foto == null) {
          throw const ErrorAnimales('No hay cambios para guardar.');
        }
        if (foto != null) {
          if (!_puedeCambiarFoto ||
              !ConfiguracionEntorno.habilitarServiciosExternos) {
            throw const ErrorAnimales(
              'La subida de fotografías no está disponible. No se guardaron cambios.',
            );
          }
          ServicioFotografiasAnimales.detectarFormato(foto);
        }
        if (cambiarDatos &&
            (!(const ['Perro', 'Gato']).contains(_especie) ||
                !(const [
                  'Macho',
                  'Hembra',
                  'No identificado',
                ]).contains(_sexo))) {
          throw const ErrorAnimales(
            'Completa la especie y el sexo antes de guardar.',
          );
        }
        final confirmado = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Guardar correcciones'),
            content: const Text(
              'Los cambios se registrarán en el historial. '
              'Después se consultará la continuidad de la verificación.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Guardar'),
              ),
            ],
          ),
        );
        if (!mounted || confirmado != true) return;
        final motivo = _motivo.text.trim();
        _guardadoCorreccion = GuardadoCorreccionAnimal(
          fotografia: foto == null
              ? null
              : SolicitudSustitucionFotografia(
                  idAnimal: _animal.id,
                  idFotografia: ServicioAnimales.nuevoIdentificador(),
                  versionEsperada: _animal.versionFicha,
                  motivo: motivo,
                  fotografia: Uint8List.fromList(foto),
                ),
          datos: cambiarDatos
              ? SolicitudEdicionFichaAnimal(
                  idAnimal: _animal.id,
                  versionEsperada: _animal.versionFicha,
                  nombre: _nombre.text.trim(),
                  especie: _especie,
                  raza: _raza.text.trim(),
                  sexo: _sexo,
                  caracteristicasFisicas: _caracteristicas.text.trim(),
                  observaciones: _observaciones.text.trim(),
                  motivo: motivo,
                )
              : null,
        );
      }
      await _guardadoCorreccion!.guardar();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      final detalle = error is ErrorCorreccionAnimal
          ? error.mensaje
          : error is ErrorFotografiaAnimal
          ? error.mensaje
          : ServicioAnimales.mensajeError(error);
      setState(() {
        _errorCorreccion = _guardadoCorreccion != null
            ? 'No se confirmó la corrección completa. '
                  'Reintenta con la solicitud original. $detalle'
            : detalle;
      });
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  Future<void> _guardar() async {
    if (widget.correccionUnificada) {
      await _guardarUnificado();
      return;
    }
    if (_guardando || !_puedeEditar) return;

    if (_formulario.currentState?.validate() != true) {
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();

    final solicitud = SolicitudEdicionFichaAnimal(
      idAnimal: _animal.id,
      versionEsperada: _animal.versionFicha,
      nombre: _nombre.text.trim(),
      especie: _especie,
      raza: _raza.text.trim(),
      sexo: _sexo,
      caracteristicasFisicas: _caracteristicas.text.trim(),
      observaciones: _observaciones.text.trim(),
      motivo: _motivo.text.trim(),
    );

    final confirmado = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: const Text('Guardar modificaciones'),
        content: const Text(
          'Los cambios se registrarán en el historial '
          'de la ficha junto con el motivo indicado. '
          '¿Deseas continuar?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(contexto).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(contexto).pop(true),
            child: const Text('Guardar'),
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
      _guardadoCorreccion ??= GuardadoCorreccionAnimal(datos: solicitud);

      await _guardadoCorreccion!.guardar();

      if (!mounted) return;

      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is ErrorCorreccionAnimal
                ? error.mensaje
                : ServicioAnimales.mensajeError(error),
          ),
          backgroundColor: const Color(0xFF991B1B),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _guardando = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_guardando && !_seleccionando,
      child: Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          title: Text(
            widget.correccionUnificada ? 'Corregir ficha' : 'Editar ficha',
          ),
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: _cafe,
        ),
        body: !_puedeEditar
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No tienes autorización para editar '
                    'esta ficha en su estado actual.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : SafeArea(
                child: Form(
                  key: _formulario,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      IdentidadGestionAnimal(
                        animal: _animal,
                        detalle: InsigniaRevisionAnimal(animal: _animal),
                      ),

                      const SizedBox(height: 16),

                      _aviso(),
                      if (widget.correccionUnificada) ...[
                        const SizedBox(height: 16),
                        if (widget.instrucciones.trim().isNotEmpty) ...[
                          _seccion(
                            titulo: 'Correcciones necesarias',
                            icono: Icons.info_outline,
                            campos: [Text(widget.instrucciones)],
                          ),
                          const SizedBox(height: 16),
                        ],
                        _seccionFotografia(),
                      ],

                      const SizedBox(height: 16),

                      _seccion(
                        titulo: 'Datos del animal',
                        icono: Icons.pets_rounded,
                        campos: [
                          _campo(
                            controlador: _nombre,
                            etiqueta: 'Nombre',
                            icono: Icons.badge_outlined,
                            obligatorio: true,
                          ),

                          _selector(
                            etiqueta: 'Especie',
                            valor: _especie,
                            opciones: const ['Perro', 'Gato'],
                            icono: Icons.pets_outlined,
                            alCambiar: (valor) {
                              if (valor == null) return;

                              setState(() {
                                _especie = valor;
                              });
                            },
                          ),

                          const SizedBox(height: 16),

                          _campo(
                            controlador: _raza,
                            etiqueta: 'Raza',
                            icono: Icons.category_outlined,
                            habilitado: !_edicionLimitada,
                          ),

                          _selector(
                            etiqueta: 'Sexo',
                            valor: _sexo,
                            opciones: const [
                              'Macho',
                              'Hembra',
                              'No identificado',
                            ],
                            icono: Icons.wc_rounded,
                            alCambiar: (valor) {
                              if (valor == null) return;

                              setState(() {
                                _sexo = valor;
                              });
                            },
                          ),
                        ],
                      ),

                      const SizedBox(height: 16),

                      _seccion(
                        titulo: 'Características físicas',
                        icono: Icons.description_outlined,
                        campos: [
                          _campo(
                            controlador: _caracteristicas,
                            etiqueta: 'Descripción física',
                            icono: Icons.notes_rounded,
                            habilitado: !_edicionLimitada,
                            maximo: 2000,
                            lineas: 4,
                          ),
                        ],
                      ),

                      const SizedBox(height: 16),

                      _seccion(
                        titulo: 'Registro de modificación',
                        icono: Icons.history_rounded,
                        campos: [
                          _campo(
                            controlador: _observaciones,
                            etiqueta: 'Observaciones',
                            icono: Icons.comment_outlined,
                            maximo: 2000,
                            lineas: 3,
                          ),

                          _campo(
                            controlador: _motivo,
                            etiqueta: 'Motivo de modificación',
                            icono: Icons.edit_note_rounded,
                            obligatorio: true,
                            maximo: 500,
                            lineas: 3,
                          ),

                          Text(
                            'Ciclo ${_animal.cicloRevision}'
                            ' · Versión ${_animal.versionFicha}',
                            style: const TextStyle(color: _cafe, fontSize: 12),
                          ),
                        ],
                      ),

                      const SizedBox(height: 24),
                      if (_errorCorreccion != null) ...[
                        Text(
                          _errorCorreccion!,
                          style: const TextStyle(color: Color(0xFF991B1B)),
                        ),
                        const SizedBox(height: 12),
                      ],
                      SizedBox(
                        height: 52,
                        child: FilledButton.icon(
                          onPressed: _guardando || _seleccionando
                              ? null
                              : _guardar,
                          style: FilledButton.styleFrom(
                            backgroundColor: _cafe,
                            foregroundColor: Colors.white,
                          ),
                          icon: _guardando
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.save_outlined),
                          label: Text(
                            _guardando
                                ? 'Guardando cambios...'
                                : _guardadoCorreccion != null
                                ? 'Reintentar guardado'
                                : widget.correccionUnificada
                                ? 'Guardar correcciones'
                                : 'Guardar modificaciones',
                          ),
                        ),
                      ),

                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
