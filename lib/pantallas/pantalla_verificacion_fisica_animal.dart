import 'package:flutter/material.dart';

import '../componentes/componentes_gestion_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/geocerca_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/revision_animal_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_geocercas.dart';
import '../servicios/servicio_revision_animales.dart';
import '../tema/tema_patitas.dart';

class PantallaVerificacionFisicaAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;
  final bool requiereJustificacion;

  const PantallaVerificacionFisicaAnimal({
    super.key,
    required this.animal,
    required this.perfil,
    this.requiereJustificacion = false,
  });

  @override
  State<PantallaVerificacionFisicaAnimal> createState() =>
      _PantallaVerificacionFisicaAnimalEstado();
}

class _PantallaVerificacionFisicaAnimalEstado
    extends State<PantallaVerificacionFisicaAnimal> {
  final _formulario = GlobalKey<FormState>();
  final _observaciones = TextEditingController();

  bool? _localizado;
  bool? _coincideCaracteristicas;
  bool? _coincideFotografia;

  ResultadoVerificacionFisica? _resultado;

  bool _guardando = false;
  NetworkImage? _imagenRegistrada;
  ImageStream? _flujoImagen;
  ImageStreamListener? _escuchaImagen;
  bool _fotoVisible = false;
  bool _errorFoto = false;
  bool _reintentandoFoto = false;

  List<GeocercaModelo> _sectores = const [];
  bool _cargandoZonas = false;
  String? _errorZonas;
  String? _idZonaSeleccionada;
  String? _zonaHabitualActual;

  static const _cafe = Color(0xFF594434);
  static const _borde = Color(0xFFEBD2B0);

  AnimalModelo get _animal => widget.animal;

  bool get _sinFotografia => _animal.urlFotografia?.trim().isNotEmpty != true;

  bool get _puedeVerificar =>
      widget.perfil.activo &&
      (widget.perfil.rolActivo == RolUsuario.administrador ||
          widget.perfil.rolActivo == RolUsuario.personalAutorizado) &&
      !_animal.esDemostracion &&
      _animal.permiteVerificacionFisica &&
      _animal.revisionAsignadaAlUsuario(widget.perfil.idUsuario);

  @override
  void initState() {
    super.initState();
    _zonaHabitualActual = _animal.idZonaHabitual;
    _idZonaSeleccionada = _animal.idZonaHabitual;
    if (_puedeVerificar) {
      _cargarSectores();
    }
  }

  Future<void> _cargarSectores() async {
    if (!mounted) return;
    setState(() {
      _cargandoZonas = true;
      _errorZonas = null;
    });
    try {
      final zonas = await ServicioGeocercas.proveedor.listar();
      if (!mounted) return;
      final sectores = zonas
          .where((z) => !z.esCampus && z.nivel == 'sector')
          .toList();
      setState(() {
        _sectores = sectores;
        if (_idZonaSeleccionada != null &&
            !sectores.any((s) => s.id == _idZonaSeleccionada)) {
          _idZonaSeleccionada = null;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorZonas = ServicioGeocercas.mensajeError(error));
    } finally {
      if (mounted) setState(() => _cargandoZonas = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_sinFotografia && _imagenRegistrada == null) {
      _imagenRegistrada = NetworkImage(_animal.urlFotografia!.trim());
      _escucharFoto();
    }
  }

  void _desconectarFoto() {
    final flujo = _flujoImagen;
    final escucha = _escuchaImagen;
    if (flujo != null && escucha != null) flujo.removeListener(escucha);
    _flujoImagen = null;
    _escuchaImagen = null;
  }

  void _escucharFoto() {
    final imagen = _imagenRegistrada;
    if (imagen == null) return;
    _desconectarFoto();
    final flujo = imagen.resolve(createLocalImageConfiguration(context));
    final escucha = ImageStreamListener(
      (info, sincrona) {
        info.dispose();
        if (!mounted) return;
        void actualizar() {
          _fotoVisible = true;
          _errorFoto = false;
        }

        if (sincrona) {
          actualizar();
        } else {
          setState(actualizar);
        }
      },
      onError: (error, stack) {
        if (!mounted) return;
        setState(() {
          _fotoVisible = false;
          _errorFoto = true;
          _coincideFotografia = null;
          _actualizarResultado();
        });
      },
    );
    _flujoImagen = flujo;
    _escuchaImagen = escucha;
    flujo.addListener(escucha);
  }

  Future<void> _reintentarFoto() async {
    if (_guardando || _reintentandoFoto || _imagenRegistrada == null) {
      return;
    }
    setState(() {
      _reintentandoFoto = true;
      _fotoVisible = false;
      _errorFoto = false;
      _coincideFotografia = null;
      _actualizarResultado();
    });
    _desconectarFoto();
    try {
      await _imagenRegistrada!.evict();
      if (mounted) _escucharFoto();
    } catch (_) {
      if (mounted) setState(() => _errorFoto = true);
    } finally {
      if (mounted) setState(() => _reintentandoFoto = false);
    }
  }

  @override
  void dispose() {
    _desconectarFoto();
    _observaciones.dispose();
    super.dispose();
  }

  void _actualizarResultado() {
    if (_localizado == false) {
      _resultado = ResultadoVerificacionFisica.noLocalizada;
      return;
    }

    if (_localizado != true ||
        _coincideCaracteristicas == null ||
        _coincideFotografia == null) {
      _resultado = null;
      return;
    }

    if (_coincideCaracteristicas == true && _coincideFotografia == true) {
      _resultado = ResultadoVerificacionFisica.verificada;
    } else {
      // No asumir si los datos son corregibles o si la identidad es dudosa.
      _resultado = null;
    }
  }

  void _cambiarLocalizacion(bool valor) {
    setState(() {
      _localizado = valor;
      _coincideCaracteristicas = null;
      _coincideFotografia = valor && _sinFotografia ? false : null;
      _actualizarResultado();
    });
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
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: _cafe,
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

  Widget _pregunta({
    required String titulo,
    required String descripcion,
    required bool? valor,
    required ValueChanged<bool> alCambiar,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          titulo,
          style: const TextStyle(
            color: _cafe,
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          descripcion,
          style: const TextStyle(color: Color(0xFF6B6259), fontSize: 13),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Sí'),
              avatar: const Icon(
                Icons.check_circle_outline,
                size: 18,
                color: Color(0xFF14563C),
              ),
              selected: valor == true,
              selectedColor: const Color(0xFFE6F4EC),
              onSelected: _guardando ? null : (_) => alCambiar(true),
            ),
            ChoiceChip(
              label: const Text('No'),
              avatar: const Icon(
                Icons.cancel_outlined,
                size: 18,
                color: Color(0xFF991B1B),
              ),
              selected: valor == false,
              selectedColor: const Color(0xFFFDE8E8),
              onSelected: _guardando ? null : (_) => alCambiar(false),
            ),
          ],
        ),
      ],
    );
  }

  List<ResultadoVerificacionFisica> get _resultadosDisponibles {
    if (_localizado == false) {
      return [ResultadoVerificacionFisica.noLocalizada];
    }

    if (_localizado != true ||
        _coincideCaracteristicas == null ||
        _coincideFotografia == null) {
      return [];
    }

    if (_coincideCaracteristicas == true && _coincideFotografia == true) {
      return [ResultadoVerificacionFisica.verificada];
    }

    return [
      ResultadoVerificacionFisica.noCoincide,
      ResultadoVerificacionFisica.conObservaciones,
    ];
  }

  Widget _selectorResultado() {
    final disponibles = _resultadosDisponibles;

    if (disponibles.isEmpty) {
      return const Text(
        'Completa las comprobaciones anteriores '
        'para determinar el resultado.',
        style: TextStyle(color: Color(0xFF6B6259)),
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final resultado in disponibles)
          ChoiceChip(
            label: Text(switch (resultado) {
              ResultadoVerificacionFisica.conObservaciones =>
                'Mismo animal, requiere correcciones',
              ResultadoVerificacionFisica.noCoincide =>
                'Identidad no confirmada',
              _ => resultado.etiqueta,
            }),
            selected: _resultado == resultado,
            selectedColor: const Color(0xFFFFEDC2),
            onSelected: _guardando
                ? null
                : (_) {
                    setState(() {
                      _resultado = resultado;
                    });
                  },
          ),
      ],
    );
  }

  void _mostrarError(String mensaje) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(mensaje),
        backgroundColor: const Color(0xFF991B1B),
      ),
    );
  }

  Future<void> _guardar() async {
    if (_guardando || !_puedeVerificar) return;

    if (_localizado == true &&
        !_sinFotografia &&
        !_fotoVisible &&
        _coincideFotografia != false) {
      _mostrarError(
        'Visualiza la fotografía o indica que no se pudo comprobar.',
      );
      return;
    }
    if (_coincideFotografia == true && !_fotoVisible) {
      _mostrarError(
        'No puedes confirmar una fotografía que no has visualizado.',
      );
      return;
    }
    if (_localizado == null || _resultado == null) {
      _mostrarError('Completa todas las comprobaciones físicas.');
      return;
    }

    if (_formulario.currentState?.validate() != true) {
      return;
    }

    final solicitud = SolicitudVerificacionFisica(
      idAnimal: _animal.id,
      versionEsperada: _animal.versionFicha,
      resultado: _resultado!,
      animalLocalizado: _localizado!,
      coincideCaracteristicas: _localizado == true
          ? _coincideCaracteristicas
          : null,
      coincideFotografia: _localizado == true ? _coincideFotografia : null,
      observaciones: _observaciones.text.trim(),
    );

    FocusManager.instance.primaryFocus?.unfocus();

    final confirmado = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: const Text('Registrar verificación'),
        content: Text(
          'Resultado: ${solicitud.resultado.etiqueta}.\n\n'
          'Confirmas que las comprobaciones registradas '
          'corresponden a la verificación física realizada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(contexto).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(contexto).pop(true),
            child: const Text('Confirmar'),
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
      if (_localizado == true &&
          _idZonaSeleccionada != null &&
          _idZonaSeleccionada!.isNotEmpty &&
          _idZonaSeleccionada != _zonaHabitualActual) {
        final actualizado = await ServicioGeocercas.proveedor.asignar(
          idAnimal: _animal.id,
          idZona: _idZonaSeleccionada,
          zonaEsperada: _zonaHabitualActual,
        );
        _zonaHabitualActual = actualizado.idZonaHabitual;
        ServicioAnimales.notificarCambio();
      }

      await ServicioRevisionAnimales.registrarVerificacion(solicitud);

      if (!mounted) return;

      Navigator.of(context).pop(true);
    } catch (error) {
      _mostrarError(
        error is ErrorGeocercas
            ? error.mensaje
            : ServicioAnimales.mensajeError(error),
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
      canPop: !_guardando,
      child: Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          title: const Text('Verificación presencial'),
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: _cafe,
        ),
        body: !_puedeVerificar
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'Solo el responsable asignado puede '
                    'realizar la verificación física '
                    'de esta ficha.',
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

                      _seccion(
                        titulo: 'Localización del animal',
                        icono: Icons.location_searching,
                        contenido: [
                          _pregunta(
                            titulo: '¿Encontraste al animal?',
                            descripcion:
                                'Confirma si pudiste localizarlo '
                                'y observarlo físicamente.',
                            valor: _localizado,
                            alCambiar: _cambiarLocalizacion,
                          ),
                        ],
                      ),

                      if (_localizado == true) ...[
                        const SizedBox(height: 16),

                        _seccion(
                          titulo: 'Zona habitual observada',
                          icono: Icons.location_on_outlined,
                          contenido: [
                            if (_animal.zonaHabitual.trim().isNotEmpty) ...[
                              Text(
                                'Zona habitual actual: ${_animal.zonaHabitual.trim()}',
                                style: const TextStyle(
                                  color: _cafe,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 10),
                            ] else ...[
                              const Text(
                                'Esta ficha aún no tiene una zona habitual asignada. Puedes confirmar o seleccionar el sector observado.',
                                style: TextStyle(color: Color(0xFF6B6259)),
                              ),
                              const SizedBox(height: 10),
                            ],
                            if (_cargandoZonas)
                              const LinearProgressIndicator()
                            else if (_errorZonas != null) ...[
                              Text(
                                _errorZonas!,
                                style: const TextStyle(
                                  color: Color(0xFF991B1B),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _guardando ? null : _cargarSectores,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Reintentar sectores'),
                              ),
                            ] else if (_sectores.isNotEmpty)
                              DropdownButtonFormField<String>(
                                key: ValueKey(
                                  'verificacion_zona_${_sectores.length}_$_idZonaSeleccionada',
                                ),
                                initialValue:
                                    _sectores.any(
                                      (z) => z.id == _idZonaSeleccionada,
                                    )
                                    ? _idZonaSeleccionada
                                    : null,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Sector habitual en el campus',
                                  border: OutlineInputBorder(),
                                ),
                                hint: const Text('Selecciona un sector'),
                                items: _sectores
                                    .map(
                                      (z) => DropdownMenuItem<String>(
                                        value: z.id,
                                        child: Text(z.etiqueta, maxLines: 2),
                                      ),
                                    )
                                    .toList(),
                                onChanged: _guardando
                                    ? null
                                    : (valor) => setState(
                                        () => _idZonaSeleccionada = valor,
                                      ),
                              ),
                          ],
                        ),

                        const SizedBox(height: 16),

                        _seccion(
                          titulo: 'Comprobación de identidad',
                          icono: Icons.fact_check_outlined,
                          contenido: [
                            Text('Especie: ${_animal.especie}'),
                            Text('Raza: ${_animal.raza}'),
                            Text('Sexo: ${_animal.sexo}'),

                            const SizedBox(height: 10),

                            Text(_animal.caracteristicasFisicas),

                            const Divider(height: 28),

                            _pregunta(
                              titulo: '¿Coinciden las características?',
                              descripcion:
                                  'Compara los datos registrados '
                                  'con el animal observado.',
                              valor: _coincideCaracteristicas,
                              alCambiar: (valor) {
                                setState(() {
                                  _coincideCaracteristicas = valor;
                                  _actualizarResultado();
                                });
                              },
                            ),

                            const Divider(height: 28),

                            if (_sinFotografia)
                              const Text(
                                'La ficha no tiene una fotografía disponible. '
                                'No se puede confirmar su coincidencia.',
                              )
                            else if (!_fotoVisible) ...[
                              Text(
                                _errorFoto
                                    ? 'Existe una fotografía registrada, pero no se pudo cargar. No confirmes su coincidencia.'
                                    : 'Cargando la fotografía registrada...',
                              ),
                              if (_errorFoto) ...[
                                OutlinedButton.icon(
                                  onPressed: _reintentandoFoto || _guardando
                                      ? null
                                      : _reintentarFoto,
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('Reintentar fotografía'),
                                ),
                                ChoiceChip(
                                  label: const Text('Fotografía no comprobada'),
                                  selected: _coincideFotografia == false,
                                  onSelected: _guardando
                                      ? null
                                      : (_) {
                                          setState(() {
                                            _coincideFotografia = false;
                                            _actualizarResultado();
                                          });
                                        },
                                ),
                                const Text(
                                  'Si no puedes comprobar la foto, explica el problema en las observaciones. No podrás registrar una verificación satisfactoria.',
                                ),
                              ] else
                                const LinearProgressIndicator(),
                            ] else ...[
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(
                                  width: double.infinity,
                                  height: 200,
                                  child: Image(
                                    image: _imagenRegistrada!,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              _pregunta(
                                titulo: '¿Coincide la fotografía?',
                                descripcion:
                                    'Comprueba que la fotografía '
                                    'corresponde al mismo animal.',
                                valor: _coincideFotografia,
                                alCambiar: (valor) {
                                  setState(() {
                                    _coincideFotografia = valor;
                                    _actualizarResultado();
                                  });
                                },
                              ),
                            ],
                          ],
                        ),
                      ],

                      const SizedBox(height: 16),

                      _seccion(
                        titulo: 'Resultado de la verificación',
                        icono: Icons.assignment_turned_in_outlined,
                        contenido: [
                          _selectorResultado(),

                          const SizedBox(height: 18),

                          TextFormField(
                            controller: _observaciones,
                            enabled: !_guardando,
                            minLines: 4,
                            maxLines: 6,
                            maxLength: 2000,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(
                              labelText: widget.requiereJustificacion
                                  ? 'Motivo de repetición y observaciones'
                                  : 'Observaciones',
                              hintText: widget.requiereJustificacion
                                  ? 'Explica por qué es necesario verificar otra vez.'
                                  : 'Describe lo observado durante la verificación presencial.',
                              alignLabelWithHint: true,
                              border: const OutlineInputBorder(),
                            ),
                            validator: (valor) {
                              if ((widget.requiereJustificacion ||
                                      _resultado !=
                                          ResultadoVerificacionFisica
                                              .verificada) &&
                                  (valor == null || valor.trim().isEmpty)) {
                                return 'Describe el motivo del resultado.';
                              }

                              return null;
                            },
                          ),

                          Text(
                            'Ciclo ${_animal.cicloRevision}'
                            ' · Versión ${_animal.versionFicha}',
                            style: const TextStyle(color: _cafe, fontSize: 12),
                          ),
                        ],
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
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.fact_check_outlined),
                        label: Text(
                          _guardando
                              ? 'Registrando...'
                              : 'Registrar verificación',
                        ),
                      ),

                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
