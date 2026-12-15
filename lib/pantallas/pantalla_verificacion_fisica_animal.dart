import 'package:flutter/material.dart';

import '../componentes/componentes_gestion_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/revision_animal_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_revision_animales.dart';
import '../tema/tema_patitas.dart';

class PantallaVerificacionFisicaAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;

  const PantallaVerificacionFisicaAnimal({
    super.key,
    required this.animal,
    required this.perfil,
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

  static const _cafe = Color(0xFF594434);
  static const _borde = Color(0xFFEBD2B0);

  AnimalModelo get _animal => widget.animal;

  bool get _puedeVerificar =>
      widget.perfil.activo &&
      (widget.perfil.rolActivo == RolUsuario.administrador ||
          widget.perfil.rolActivo == RolUsuario.personalAutorizado) &&
      !_animal.esDemostracion &&
      _animal.permiteVerificacionFisica &&
      _animal.revisionAsignadaAlUsuario(widget.perfil.idUsuario);

  @override
  void dispose() {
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
      _resultado = ResultadoVerificacionFisica.noCoincide;
    }
  }

  void _cambiarLocalizacion(bool valor) {
    setState(() {
      _localizado = valor;
      _coincideCaracteristicas = null;
      _coincideFotografia = null;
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
      return [
        ResultadoVerificacionFisica.verificada,
        ResultadoVerificacionFisica.conObservaciones,
      ];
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
            label: Text(resultado.etiqueta),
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
      await ServicioRevisionAnimales.registrarVerificacion(solicitud);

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

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_guardando,
      child: Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          title: const Text('Verificación física'),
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
                            decoration: const InputDecoration(
                              labelText: 'Observaciones',
                              hintText:
                                  'Describe lo observado durante '
                                  'la verificación física.',
                              alignLabelWithHint: true,
                              border: OutlineInputBorder(),
                            ),
                            validator: (valor) {
                              if (_resultado !=
                                      ResultadoVerificacionFisica.verificada &&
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
