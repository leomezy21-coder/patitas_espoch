import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../componentes/componentes_formularios_comunidad.dart';
import '../componentes/componentes_listados_patitas.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/avistamiento_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_avistamientos.dart';
import '../servicios/servicio_ubicacion_campus.dart';
import '../tema/tema_patitas.dart';

class PantallaRegistroAvistamiento extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final AvistamientoModelo? avistamientoPendiente;
  final String? idAnimalInicial;
  final Future<Uint8List?> Function(ImageSource origen)? seleccionarFotografia;
  const PantallaRegistroAvistamiento({
    super.key,
    required this.perfil,
    this.seleccionarFotografia,
    this.avistamientoPendiente,
    this.idAnimalInicial,
  }) : assert(avistamientoPendiente == null || idAnimalInicial == null);
  @override
  State<PantallaRegistroAvistamiento> createState() =>
      _EstadoRegistroAvistamiento();
}

class _EstadoRegistroAvistamiento extends State<PantallaRegistroAvistamiento> {
  final _observaciones = TextEditingController();
  final _selector = ImagePicker();
  List<AnimalModelo> _animales = [];
  String? _idAnimal;
  Uint8List? _foto;
  DateTime _fecha = DateTime.now();
  UbicacionUsuarioCampus? _ubicacion;
  String? _error;
  bool _cargando = true;
  bool _ocupado = false;
  SolicitudAvistamiento? _solicitud;
  bool get _bloqueado => _ocupado || _solicitud != null;
  bool get _datosFijos => _bloqueado || widget.avistamientoPendiente != null;

  bool get _animalFijo => _datosFijos || widget.idAnimalInicial != null;

  @override
  void initState() {
    super.initState();
    final pendiente = widget.avistamientoPendiente;
    if (pendiente != null) {
      _idAnimal = pendiente.idAnimal;
      _fecha = pendiente.fecha.toLocal();
      _observaciones.text = pendiente.observaciones;
      _ubicacion = UbicacionUsuarioCampus(
        latitud: pendiente.latitud,
        longitud: pendiente.longitud,
        precisionMetros: pendiente.precisionMetros,
        fechaCaptura: pendiente.fecha,
      );
    }
    _cargarAnimales();
  }

  @override
  void dispose() {
    _observaciones.dispose();
    super.dispose();
  }

  Future<void> _cargarAnimales() async {
    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      final lista = await ServicioAnimales.proveedor.listar();

      if (mounted) {
        setState(() {
          _animales = lista.where((animal) => !animal.esDemostracion).toList();

          final idInicial = widget.idAnimalInicial;

          if (idInicial != null) {
            final existe = _animales.any((animal) => animal.id == idInicial);

            _idAnimal = existe ? idInicial : null;
          }
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = ServicioAnimales.mensajeError(error));
      }
    } finally {
      if (mounted) {
        setState(() => _cargando = false);
      }
    }
  }

  Future<void> _seleccionarFoto(ImageSource origen) async {
    if (_bloqueado) return;
    setState(() => _ocupado = true);
    try {
      Uint8List? foto;
      if (widget.seleccionarFotografia != null) {
        foto = await widget.seleccionarFotografia!(origen);
      } else {
        final archivo = await _selector.pickImage(
          source: origen,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 80,
          requestFullMetadata: false,
        );
        if (archivo != null) {
          if (await archivo.length() > 5 * 1024 * 1024) {
            throw const ErrorAvistamientos(
              'Selecciona una foto de hasta 5 MB.',
            );
          }
          foto = await archivo.readAsBytes();
        }
      }
      if (foto != null) {
        if (foto.isEmpty || foto.length > 5 * 1024 * 1024) {
          throw const ErrorAvistamientos('Selecciona una foto de hasta 5 MB.');
        }
        final esJpg =
            foto.length >= 3 &&
            foto[0] == 255 &&
            foto[1] == 216 &&
            foto[2] == 255;
        final esPng =
            foto.length >= 8 &&
            listEquals(foto.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
        final esWebp =
            foto.length >= 12 &&
            String.fromCharCodes(foto.sublist(0, 4)) == 'RIFF' &&
            String.fromCharCodes(foto.sublist(8, 12)) == 'WEBP';
        if (!esJpg && !esPng && !esWebp) {
          throw const ErrorAvistamientos(
            'Usa una foto JPG, PNG o WebP de hasta 5 MB.',
          );
        }
        if (mounted) {
          setState(() {
            _foto = foto;
            _error = null;
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'No se pudo abrir la foto. Revisa los permisos y selecciona un JPG, PNG o WebP de hasta 5 MB.',
        );
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _obtenerUbicacion() async {
    if (_bloqueado) return;
    setState(() {
      _ocupado = true;
      _error = null;
    });
    final resultado = await ServicioUbicacionCampus.solicitarUbicacionActual();
    if (!mounted) return;
    setState(() {
      _ocupado = false;
      if (resultado.exito) {
        _ubicacion = resultado.ubicacion;
      } else {
        _error = resultado.mensajeError;
      }
    });
  }

  Future<void> _cambiarFecha() async {
    if (_bloqueado) return;
    final ahora = DateTime.now();
    final dia = await showDatePicker(
      context: context,
      initialDate: _fecha,
      firstDate: DateTime(2000),
      lastDate: ahora,
    );
    if (dia == null || !mounted) return;
    final hora = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_fecha),
    );
    if (hora == null || !mounted) return;
    final fecha = DateTime(
      dia.year,
      dia.month,
      dia.day,
      hora.hour,
      hora.minute,
    );
    setState(() {
      if (fecha.isAfter(DateTime.now())) {
        _error = 'La fecha y hora no pueden estar en el futuro.';
      } else {
        _fecha = fecha;
        _error = null;
      }
    });
  }

  Future<void> _guardar() async {
    if (_ocupado || _cargando) return;
    final pendiente = widget.avistamientoPendiente;
    if (pendiente != null && pendiente.idUsuario != widget.perfil.idUsuario) {
      setState(() => _error = 'Solo puedes completar tus propios reportes.');
      return;
    }
    if (!widget.perfil.activo ||
        _idAnimal == null ||
        _foto == null ||
        _ubicacion == null) {
      setState(
        () => _error =
            'Selecciona el animal, una foto y la ubicación del avistamiento.',
      );
      return;
    }
    if (_observaciones.text.runes.length > 2000 ||
        _fecha.isAfter(DateTime.now())) {
      setState(
        () => _error = 'Revisa las observaciones y la fecha del avistamiento.',
      );
      return;
    }
    if (!_ubicacion!.coordenadasValidas) {
      setState(() => _error = 'La ubicación del avistamiento no es válida.');
      return;
    }
    final precision = _ubicacion!.precisionMetros;
    if (precision != null &&
        (!precision.isFinite || precision < 0 || precision > 100000)) {
      setState(
        () => _error = 'La precisión GPS debe estar entre 0 y 100 000 metros.',
      );
      return;
    }
    setState(() {
      _ocupado = true;
      _error = null;
    });
    if (_solicitud == null) {
      final coincidencias = _animales.where((animal) => animal.id == _idAnimal);
      if (pendiente == null && coincidencias.isEmpty) {
        setState(() {
          _ocupado = false;
          _error = 'El animal seleccionado ya no está disponible.';
        });
        return;
      }
      final nombreAnimal =
          pendiente?.nombreAnimal ?? coincidencias.first.nombre;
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
          icon: const Icon(
            Icons.fact_check_outlined,
            color: TemaPatitas.colorVerdeEsmeralda,
          ),
          title: const Text(
            'Confirmar avistamiento',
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
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  _foto!,
                  height: 120,
                  fit: BoxFit.contain,
                  errorBuilder: (_, error, traza) =>
                      const Text('No se pudo mostrar la fotografía.'),
                ),
              ),
              const SizedBox(height: 14),
              DatoRevisionComunidad(
                etiqueta: 'Animal avistado',
                valor: nombreAnimal,
                icono: Icons.pets_rounded,
              ),
              DatoRevisionComunidad(
                etiqueta: 'Fecha y hora',
                valor: fechaFormularioComunidad(_fecha),
                icono: Icons.event_outlined,
              ),
              DatoRevisionComunidad(
                etiqueta: 'Ubicación del reporte',
                valor: _ubicacion!.resumenCoordenadas,
                icono: Icons.location_on_outlined,
              ),
              if (precision != null)
                DatoRevisionComunidad(
                  etiqueta: 'Precisión GPS',
                  valor: _ubicacion!.resumenPrecision,
                  icono: Icons.my_location_rounded,
                ),
              if (_observaciones.text.trim().isNotEmpty)
                DatoRevisionComunidad(
                  etiqueta: 'Observaciones',
                  valor: _observaciones.text,
                  icono: Icons.chat_bubble_outline,
                ),
              AvisoFormularioComunidad(
                texto: pendiente == null
                    ? 'Confirma que viste a este animal en ese lugar y momento. La ubicación corresponde a tu teléfono al capturarla.'
                    : 'Se conservan el lugar y la fecha del reporte guardado; solo se adjuntará esta fotografía.',
              ),
            ],
          ),
          actionsOverflowDirection: VerticalDirection.down,
          actionsOverflowButtonSpacing: 8,
          actions: [
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: TemaPatitas.colorVerdeEsmeralda,
                minimumSize: const Size(0, 48),
              ),
              onPressed: () => Navigator.pop(contexto, false),
              child: const Text('Corregir'),
            ),
            FilledButton(
              key: const Key('avistamiento_confirmar_guardar'),
              style: FilledButton.styleFrom(
                backgroundColor: TemaPatitas.colorVerdeEsmeralda,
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
      _solicitud = SolicitudAvistamiento(
        id: pendiente?.id ?? ServicioAnimales.nuevoIdentificador(),
        idAnimal: _idAnimal!,
        latitud: _ubicacion!.latitud,
        longitud: _ubicacion!.longitud,
        precisionMetros: precision,
        fecha: _fecha,
        observaciones: _observaciones.text,
        fotografia: _foto!,
      );
    }
    try {
      await ServicioAvistamientos.proveedor.registrar(_solicitud!);
      ServicioAvistamientos.notificarCambio();
      ServicioAnimales.notificarCambio();
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(() => _error = ServicioAvistamientos.mensajeError(error));
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_ocupado,
    child: Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: TemaPatitas.colorMarronOscuro,
        title: const Text('Reportar avistamiento'),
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
                  titulo: 'Ayúdanos a localizar a nuestros amigos del campus.',
                  icono: Icons.pets_rounded,
                  child: Text(
                    'Registra dónde y cuándo viste al animal.',
                    style: TextStyle(
                      fontSize: 15,
                      color: TemaPatitas.colorTextoSecundario,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SeccionFormularioComunidad(
                  titulo: 'Animal avistado',
                  icono: Icons.pets_rounded,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_cargando)
                        const Center(child: CircularProgressIndicator())
                      else if (_animales.isEmpty) ...[
                        const Text(
                          'No hay animales disponibles para reportar. Puedes revisar el catálogo o reintentar la consulta.',
                        ),
                        TextButton(
                          onPressed: _cargarAnimales,
                          child: const Text('Reintentar catálogo'),
                        ),
                      ] else if (widget.avistamientoPendiente != null)
                        Text(
                          'Completar foto de ${widget.avistamientoPendiente!.nombreAnimal}. Los datos del reporte guardado se conservan.',
                        )
                      else if (widget.idAnimalInicial != null &&
                          _idAnimal == null) ...[
                        const Text(
                          'El animal seleccionado ya no está disponible para reportar.',
                        ),
                        TextButton(
                          onPressed: _cargarAnimales,
                          child: const Text('Reintentar catálogo'),
                        ),
                      ] else
                        DropdownButtonFormField<String>(
                          key: const Key('avistamiento_animal'),
                          initialValue: _idAnimal,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Animal que viste',
                          ),
                          items: _animales
                              .map(
                                (animal) => DropdownMenuItem(
                                  value: animal.id,
                                  child: Text(
                                    '${animal.nombre} · ${animal.identificador}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: _animalFijo
                              ? null
                              : (valor) => setState(() => _idAnimal = valor),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SeccionFormularioComunidad(
                  titulo: 'Evidencia fotográfica',
                  icono: Icons.camera_alt_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_foto == null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            vertical: 16,
                            horizontal: 12,
                          ),
                          decoration: BoxDecoration(
                            color: TemaPatitas.colorVerdeClaro,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFB9DDCB)),
                          ),
                          child: const Column(
                            children: [
                              Icon(
                                Icons.add_photo_alternate_outlined,
                                color: TemaPatitas.colorVerdeEsmeralda,
                                size: 32,
                              ),
                              SizedBox(height: 6),
                              Text(
                                'Añadir fotografía',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: TemaPatitas.colorVerdeEsmeralda,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_foto != null)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.memory(
                            _foto!,
                            height: 180,
                            fit: BoxFit.contain,
                            errorBuilder: (_, error, traza) => const Text(
                              'No se pudo mostrar la foto. Selecciona otra imagen válida.',
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      LayoutBuilder(
                        builder: (context, limites) {
                          final botones = <Widget>[
                            OutlinedButton.icon(
                              key: const Key('avistamiento_galeria'),
                              onPressed: _bloqueado
                                  ? null
                                  : () => _seleccionarFoto(ImageSource.gallery),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 48),
                              ),
                              icon: const Icon(Icons.photo_library_outlined),
                              label: const Text('Galería'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _bloqueado
                                  ? null
                                  : () => _seleccionarFoto(ImageSource.camera),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 48),
                              ),
                              icon: const Icon(Icons.camera_alt_outlined),
                              label: const Text('Tomar foto'),
                            ),
                          ];
                          final horizontal =
                              limites.maxWidth >= 300 &&
                              MediaQuery.textScalerOf(context).scale(14) <= 19;
                          return horizontal
                              ? Row(
                                  children: [
                                    Expanded(child: botones[0]),
                                    const SizedBox(width: 8),
                                    Expanded(child: botones[1]),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    botones[0],
                                    const SizedBox(height: 8),
                                    botones[1],
                                  ],
                                );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SeccionFormularioComunidad(
                  titulo: 'Fecha y hora del avistamiento',
                  icono: Icons.event_outlined,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    key: const Key('avistamiento_fecha'),
                    title: Text(fechaFormularioComunidad(_fecha)),
                    onTap: _datosFijos ? null : _cambiarFecha,
                    trailing: _datosFijos
                        ? null
                        : const Icon(Icons.edit_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                SeccionFormularioComunidad(
                  titulo: 'Ubicación del avistamiento',
                  icono: Icons.location_on_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _ubicacion == null
                            ? 'Ubicación aún no capturada.'
                            : 'Ubicación capturada.',
                        style: const TextStyle(
                          fontSize: 15,
                          color: TemaPatitas.colorTextoSecundario,
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('avistamiento_ubicacion'),
                        onPressed: _datosFijos ? null : _obtenerUbicacion,
                        icon: const Icon(Icons.my_location),
                        label: Text(
                          _ubicacion == null
                              ? 'Capturar ubicación del teléfono'
                              : 'Actualizar ubicación del teléfono',
                        ),
                      ),
                      if (_ubicacion != null)
                        Text(
                          '${_ubicacion!.resumenCoordenadas}\n${_ubicacion!.resumenPrecision}',
                        ),
                      TextButton(
                        onPressed: _bloqueado
                            ? null
                            : ServicioUbicacionCampus.abrirAjustesAplicacion,
                        child: const Text('Ajustes de permisos'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SeccionFormularioComunidad(
                  titulo: 'Observaciones (opcional)',
                  icono: Icons.chat_bubble_outline,
                  child: TextField(
                    key: const Key('avistamiento_observaciones'),
                    controller: _observaciones,
                    enabled: !_datosFijos,
                    maxLines: 3,
                    maxLength: 2000,
                    decoration: const InputDecoration(
                      labelText: 'Observaciones (opcional)',
                      hintText: 'Describe lo que observaste…',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const AvisoFormularioComunidad(
                  texto: 'La ubicación se compara con las geocercas de Campus Matriz y Tunshi. Los reportes corresponden a observaciones de la comunidad, no a posiciones en tiempo real; los animales no llevan GPS.',
                ),
                const SizedBox(height: 12),
                if (_solicitud != null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'El envío conserva los datos originales para reintentar sin duplicados. No cierres este formulario hasta confirmar el resultado.',
                    ),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _error!,
                      key: const Key('avistamiento_error'),
                      style: const TextStyle(color: Color(0xFF9B2C20)),
                    ),
                  ),
                FilledButton(
                  key: const Key('avistamiento_guardar'),
                  style: FilledButton.styleFrom(
                    backgroundColor: TemaPatitas.colorVerdeEsmeralda,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 48),
                  ),
                  onPressed:
                      _ocupado ||
                          _cargando ||
                          (widget.idAnimalInicial != null && _idAnimal == null)
                      ? null
                      : _guardar,
                  child: Text(
                    _ocupado
                        ? 'Procesando…'
                        : _solicitud == null
                        ? 'Revisar avistamiento'
                        : 'Reintentar guardado',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
