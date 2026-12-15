import 'package:flutter/material.dart';

import '../componentes/componentes_gestion_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/revision_animal_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_revision_animales.dart';
import '../tema/tema_patitas.dart';

class PantallaEditarFichaAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;

  const PantallaEditarFichaAnimal({
    super.key,
    required this.animal,
    required this.perfil,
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
      enabled: habilitado && !_guardando,
      maxLength: maximo,
      minLines: lineas,
      maxLines: lineas == 1 ? 1 : lineas + 2,
      textCapitalization: TextCapitalization.sentences,
      decoration: _decoracion(etiqueta, icono),
      validator: (valor) {
        if (obligatorio && (valor == null || valor.trim().isEmpty)) {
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
      onChanged: _guardando || _edicionLimitada ? null : alCambiar,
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

  Future<void> _guardar() async {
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
      await ServicioRevisionAnimales.editarDatos(solicitud);

      if (!mounted) return;

      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ServicioAnimales.mensajeError(error)),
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
      canPop: !_guardando,
      child: Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          title: const Text('Editar ficha'),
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

                      SizedBox(
                        height: 52,
                        child: FilledButton.icon(
                          onPressed: _guardando ? null : _guardar,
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
