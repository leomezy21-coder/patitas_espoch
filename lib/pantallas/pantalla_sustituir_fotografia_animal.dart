import '../servicios/guardado_correccion_animal.dart';
import '../servicios/servicio_correccion_animal.dart';

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../modelos/animal_modelo.dart';
import '../servicios/configuracion_entorno.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_fotografias_animales.dart';

class PantallaSustituirFotografiaAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final String idUsuario;
  final String? urlFotografiaActual;

  const PantallaSustituirFotografiaAnimal({
    super.key,
    required this.animal,
    required this.idUsuario,
    required this.urlFotografiaActual,
  });

  @override
  State<PantallaSustituirFotografiaAnimal> createState() =>
      _PantallaSustituirFotografiaAnimalState();
}

class _PantallaSustituirFotografiaAnimalState
    extends State<PantallaSustituirFotografiaAnimal> {
  final _formulario = GlobalKey<FormState>();
  final _motivo = TextEditingController();
  final _selector = ImagePicker();

  Uint8List? _fotografia;
  SolicitudSustitucionFotografia? _solicitud;
  GuardadoCorreccionAnimal? _guardadoCorreccion;

  bool _seleccionando = false;
  bool _guardando = false;

  String? _error;

  bool get _ocupado => _seleccionando || _guardando;

  bool get _permitido => ServicioFotografiasAnimales.permiteSustitucion(
    widget.animal,
    widget.idUsuario,
  );

  bool get _servicioDisponible =>
      ConfiguracionEntorno.habilitarServiciosExternos;

  @override
  void dispose() {
    _motivo.dispose();
    super.dispose();
  }

  Future<void> _seleccionarFotografia() async {
    if (_ocupado || !_permitido || _solicitud != null) {
      return;
    }

    setState(() {
      _seleccionando = true;
      _error = null;
    });

    try {
      final archivo = await _selector.pickImage(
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

      if (!mounted) return;

      setState(() {
        _fotografia = bytes;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _error = error is ErrorFotografiaAnimal
            ? error.mensaje
            : 'No se pudo seleccionar la fotografía.';
      });
    } finally {
      if (mounted) {
        setState(() => _seleccionando = false);
      }
    }
  }

  void _quitarFotografia() {
    if (_ocupado || _solicitud != null) return;

    setState(() {
      _fotografia = null;
      _error = null;
    });
  }

  Future<bool> _confirmar() async {
    return await showDialog<bool>(
          context: context,
          builder: (contexto) {
            return AlertDialog(
              icon: const Icon(Icons.photo_library_outlined),
              title: const Text('Confirmar sustitución'),
              content: const Text(
                'La nueva fotografía será la imagen principal '
                'del animal.\n\n'
                'La fotografía anterior se conservará en el '
                'historial y se incrementará la versión de '
                'la ficha.\n\n'
                'Las verificaciones físicas anteriores '
                'perderán vigencia.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(contexto, false),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(contexto, true),
                  child: const Text('Confirmar cambio'),
                ),
              ],
            );
          },
        ) ??
        false;
  }

  Future<void> _guardar() async {
    if (_ocupado || !_permitido || !_servicioDisponible) {
      return;
    }

    if (!(_formulario.currentState?.validate() ?? false)) {
      return;
    }

    final fotografia = _fotografia;

    if (fotografia == null) {
      setState(() {
        _error = 'Selecciona una nueva fotografía.';
      });

      return;
    }

    setState(() {
      _guardando = true;
      _error = null;
    });

    try {
      if (_solicitud == null) {
        final confirmado = await _confirmar();

        if (!mounted || !confirmado) return;

        _solicitud = SolicitudSustitucionFotografia(
          idAnimal: widget.animal.id,
          idFotografia: ServicioAnimales.nuevoIdentificador(),
          versionEsperada: widget.animal.versionFicha,
          motivo: _motivo.text.trim(),
          fotografia: Uint8List.fromList(fotografia),
        );
      }

      _guardadoCorreccion ??= GuardadoCorreccionAnimal(fotografia: _solicitud!);

      await _guardadoCorreccion!.guardar();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Fotografía actualizada correctamente.'),
          backgroundColor: Color(0xFF2E7D32),
        ),
      );

      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _error = error is ErrorCorreccionAnimal
            ? error.mensaje
            : error is ErrorFotografiaAnimal
            ? error.mensaje
            : 'No se pudo confirmar la sustitución. '
                  'Reintenta con la misma solicitud.';
      });
    } finally {
      if (mounted) {
        setState(() => _guardando = false);
      }
    }
  }

  Widget _imagenNoDisponible(String mensaje) {
    return Container(
      color: const Color(0xFFF1F3F2),
      alignment: Alignment.center,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.image_not_supported_outlined,
            size: 42,
            color: Colors.grey,
          ),
          const SizedBox(height: 12),
          Text(
            mensaje,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.black54),
          ),
        ],
      ),
    );
  }

  Widget _imagenActual() {
    final url = widget.urlFotografiaActual;

    if (!_servicioDisponible) {
      return _imagenNoDisponible(
        'Imagen externa deshabilitada\n'
        'en el entorno local',
      );
    }

    if (url == null || url.trim().isEmpty) {
      return _imagenNoDisponible('Sin fotografía disponible');
    }

    return Image.network(
      url,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) {
        return _imagenNoDisponible('No se pudo cargar la fotografía actual');
      },
    );
  }

  Widget _imagenNueva() {
    final fotografia = _fotografia;

    if (fotografia == null) {
      return _imagenNoDisponible('Selecciona una nueva fotografía');
    }

    return Image.memory(
      fotografia,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) {
        return _imagenNoDisponible('No se pudo visualizar la imagen');
      },
    );
  }

  Widget _tarjetaFotografia({
    required String titulo,
    required String descripcion,
    required Widget imagen,
    required Color color,
    required IconData icono,
  }) {
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            color: color.withValues(alpha: 0.09),
            child: Row(
              children: [
                Icon(icono, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    titulo,
                    style: TextStyle(color: color, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
          AspectRatio(aspectRatio: 4 / 3, child: imagen),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              descripcion,
              style: const TextStyle(color: Colors.black54, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _comparacionFotografias() {
    final actual = _tarjetaFotografia(
      titulo: 'Fotografía actual',
      descripcion: 'Se conservará en el historial de la ficha.',
      imagen: _imagenActual(),
      color: const Color(0xFF546E7A),
      icono: Icons.history,
    );

    final nueva = _tarjetaFotografia(
      titulo: 'Nueva fotografía',
      descripcion: 'Será la imagen principal después de confirmar.',
      imagen: _imagenNueva(),
      color: const Color(0xFF2E7D32),
      icono: Icons.add_photo_alternate_outlined,
    );

    return LayoutBuilder(
      builder: (context, restricciones) {
        if (restricciones.maxWidth >= 650) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: actual),
              const SizedBox(width: 16),
              Expanded(child: nueva),
            ],
          );
        }

        return Column(children: [actual, const SizedBox(height: 16), nueva]);
      },
    );
  }

  Widget _aviso({
    required String mensaje,
    required IconData icono,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icono, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Text(mensaje, style: TextStyle(color: color)),
          ),
        ],
      ),
    );
  }

  Widget _encabezado() {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.animal.nombre,
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              '${widget.animal.especie} · '
              '${widget.animal.etiquetaRevision}',
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Chip(
                  avatar: const Icon(Icons.sync, size: 17),
                  label: Text('Ciclo ${widget.animal.cicloRevision}'),
                ),
                Chip(
                  avatar: const Icon(Icons.layers_outlined, size: 17),
                  label: Text('Versión ${widget.animal.versionFicha}'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _contenido() {
    return Form(
      key: _formulario,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _encabezado(),
          const SizedBox(height: 20),

          if (!_permitido) ...[
            _aviso(
              mensaje:
                  'No tienes asignada esta revisión o el '
                  'estado de la ficha no permite modificar '
                  'la fotografía.',
              icono: Icons.lock_outline,
              color: Colors.red.shade800,
            ),
            const SizedBox(height: 16),
          ],

          if (!_servicioDisponible) ...[
            _aviso(
              mensaje:
                  'Entorno local: puedes seleccionar y '
                  'previsualizar fotografías, pero las '
                  'subidas externas están deshabilitadas.',
              icono: Icons.science_outlined,
              color: Colors.blue.shade800,
            ),
            const SizedBox(height: 16),
          ],

          _comparacionFotografias(),

          const SizedBox(height: 20),

          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              OutlinedButton.icon(
                onPressed: _ocupado || !_permitido || _solicitud != null
                    ? null
                    : _seleccionarFotografia,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(
                  _fotografia == null
                      ? 'Seleccionar fotografía'
                      : 'Elegir otra fotografía',
                ),
              ),

              if (_fotografia != null)
                TextButton.icon(
                  onPressed: _ocupado || _solicitud != null
                      ? null
                      : _quitarFotografia,
                  icon: const Icon(Icons.close),
                  label: const Text('Quitar imagen'),
                ),
            ],
          ),

          if (_seleccionando) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],

          if (_fotografia != null) ...[
            const SizedBox(height: 10),
            Text(
              'Tamaño: '
              '${(_fotografia!.length / 1024).toStringAsFixed(1)} KB',
              style: const TextStyle(color: Colors.black54),
            ),
          ],

          const SizedBox(height: 24),

          Text(
            'Motivo de la sustitución',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),

          const SizedBox(height: 10),

          TextFormField(
            controller: _motivo,
            enabled: !_ocupado && _permitido && _solicitud == null,
            minLines: 3,
            maxLines: 5,
            maxLength: 500,
            decoration: const InputDecoration(
              hintText:
                  'Explica por qué es necesario cambiar '
                  'la fotografía del animal.',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
            validator: (valor) {
              final texto = valor?.trim() ?? '';

              if (texto.isEmpty) {
                return 'Ingresa el motivo de la sustitución.';
              }

              if (texto.runes.length > 500) {
                return 'El motivo no puede superar '
                    'los 500 caracteres.';
              }

              return null;
            },
          ),

          const SizedBox(height: 18),

          _aviso(
            mensaje:
                'La sustitución incrementará la versión '
                'de la ficha y será necesario realizar '
                'una nueva verificación física.',
            icono: Icons.info_outline,
            color: Colors.orange.shade900,
          ),

          if (_solicitud != null && !_guardando) ...[
            const SizedBox(height: 16),
            _aviso(
              mensaje:
                  'La solicitud se conserva con su '
                  'identificador original. No selecciones '
                  'otra imagen hasta comprobar el resultado '
                  'de la operación.',
              icono: Icons.sync_problem,
              color: Colors.blue.shade800,
            ),
          ],

          if (_error != null) ...[
            const SizedBox(height: 16),
            _aviso(
              mensaje: _error!,
              icono: Icons.error_outline,
              color: Colors.red.shade800,
            ),
          ],

          const SizedBox(height: 24),

          FilledButton.icon(
            onPressed:
                _ocupado ||
                    !_permitido ||
                    !_servicioDisponible ||
                    _fotografia == null
                ? null
                : _guardar,
            icon: _guardando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.save_outlined),
            label: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                _guardando
                    ? 'Guardando fotografía...'
                    : _solicitud != null
                    ? 'Reintentar confirmación'
                    : 'Confirmar sustitución',
              ),
            ),
          ),

          const SizedBox(height: 10),

          OutlinedButton(
            onPressed: _ocupado ? null : () => Navigator.of(context).pop(false),
            child: const Text('Volver a la revisión'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_ocupado,
      child: Scaffold(
        backgroundColor: const Color(0xFFF7F8F5),
        appBar: AppBar(title: const Text('Sustituir fotografía')),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 850),
                child: _contenido(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
