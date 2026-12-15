import 'package:flutter/material.dart';

import '../componentes/acciones_revision_animal.dart';
import '../componentes/componentes_gestion_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../tema/tema_patitas.dart';

class PantallaTrabajoRevisionAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;

  const PantallaTrabajoRevisionAnimal({
    super.key,
    required this.animal,
    required this.perfil,
  });

  @override
  State<PantallaTrabajoRevisionAnimal> createState() =>
      _PantallaTrabajoRevisionAnimalEstado();
}

class _PantallaTrabajoRevisionAnimalEstado
    extends State<PantallaTrabajoRevisionAnimal> {
  AnimalModelo? _animal;

  bool _cargando = true;
  String? _error;

  int _consulta = 0;

  static const _cafe = Color(0xFF594434);
  static const _verde = Color(0xFF14563C);
  static const _borde = Color(0xFFEBD2B0);

  bool get _tienePermisos =>
      widget.perfil.activo &&
      (widget.perfil.rolActivo == RolUsuario.administrador ||
          widget.perfil.rolActivo == RolUsuario.personalAutorizado);

  @override
  void initState() {
    super.initState();

    ServicioAnimales.cambios.addListener(_alCambiar);

    _actualizar();
  }

  @override
  void dispose() {
    _consulta++;

    ServicioAnimales.cambios.removeListener(_alCambiar);

    super.dispose();
  }

  void _alCambiar() {
    _actualizar();
  }

  Future<void> _actualizar() async {
    if (!mounted) return;

    final consulta = ++_consulta;

    if (!_tienePermisos) {
      setState(() {
        _cargando = false;
        _animal = null;
        _error = 'No tienes permisos para acceder a esta revisión.';
      });

      return;
    }

    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      final animales = await ServicioAnimales.proveedor.listar();

      if (!mounted || consulta != _consulta) return;

      AnimalModelo? encontrado;

      for (final animal in animales) {
        if (animal.id == widget.animal.id) {
          encontrado = animal;
          break;
        }
      }

      setState(() {
        _animal = encontrado;

        if (encontrado == null) {
          _error = 'La ficha ya no se encuentra disponible.';
        }
      });
    } catch (error) {
      if (!mounted || consulta != _consulta) return;

      setState(() {
        _error = ServicioAnimales.mensajeError(error);
      });
    } finally {
      if (mounted && consulta == _consulta) {
        setState(() {
          _cargando = false;
        });
      }
    }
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
              const SizedBox(width: 10),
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

  Widget _avisoResponsabilidad(AnimalModelo animal) {
    final responsable = animal.revisionAsignadaAlUsuario(
      widget.perfil.idUsuario,
    );

    final String mensaje;

    if (responsable) {
      mensaje =
          'Eres el responsable de esta revisión. '
          'Puedes realizar las acciones habilitadas '
          'según el estado actual de la ficha.';
    } else if (animal.tieneRevisionAsignada) {
      mensaje =
          'Esta revisión está asignada a otra persona. '
          'Puedes consultar su información. '
          'Las acciones administrativas se habilitarán '
          'según tus permisos.';
    } else {
      mensaje =
          'La ficha no tiene un responsable asignado. '
          'Consulta las acciones disponibles.';
    }

    final color = responsable ? _verde : const Color(0xFF805000);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: responsable ? const Color(0xFFE6F4EC) : const Color(0xFFFFEDC2),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            responsable ? Icons.assignment_ind_outlined : Icons.info_outline,
            color: color,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(mensaje, style: TextStyle(color: color, height: 1.4)),
          ),
        ],
      ),
    );
  }

  Widget _dato(String etiqueta, String valor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            etiqueta,
            style: const TextStyle(color: _cafe, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(valor.trim().isEmpty ? 'No registrado' : valor),
        ],
      ),
    );
  }

  Widget _contenido() {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    final animal = _animal;

    if (_error != null || animal == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline,
                size: 48,
                color: Color(0xFF991B1B),
              ),
              const SizedBox(height: 12),
              Text(
                _error ?? 'Ficha no disponible.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _actualizar,
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _actualizar,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        children: [
          IdentidadGestionAnimal(
            animal: animal,
            detalle: InsigniaRevisionAnimal(animal: animal),
          ),

          const SizedBox(height: 16),

          _avisoResponsabilidad(animal),

          const SizedBox(height: 16),

          _seccion(
            titulo: 'Información de revisión',
            icono: Icons.assignment_outlined,
            contenido: [
              InformacionRevisionAnimal(
                animal: animal,
                idUsuarioActual: widget.perfil.idUsuario,
              ),
            ],
          ),

          const SizedBox(height: 16),

          _seccion(
            titulo: 'Datos del animal',
            icono: Icons.pets,
            contenido: [
              _dato('Nombre', animal.nombre),
              _dato('Especie', animal.especie),
              _dato('Raza', animal.raza),
              _dato('Sexo', animal.sexo),
              _dato('Características físicas', animal.caracteristicasFisicas),
            ],
          ),

          const SizedBox(height: 16),

          _seccion(
            titulo: 'Acciones disponibles',
            icono: Icons.fact_check_outlined,
            contenido: [
              AccionesRevisionAnimal(
                key: ValueKey(
                  'trabajo_revision_${animal.id}_'
                  '${animal.versionFicha}_'
                  '${animal.revisionAsignadaA}_'
                  '${animal.revisionAdministrativa}',
                ),
                animal: animal,
                perfil: widget.perfil,
                alActualizar: _actualizar,
                mostrarAccesoRevision: false,
              ),
            ],
          ),

          const SizedBox(height: 24),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        title: const Text('Revisión de ficha'),
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: _cafe,
        actions: [
          IconButton(
            tooltip: 'Actualizar revisión',
            onPressed: _cargando ? null : _actualizar,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(child: _contenido()),
    );
  }
}
