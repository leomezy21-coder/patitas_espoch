import 'package:flutter/material.dart';

import '../componentes/componentes_gestion_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/revision_animal_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_revision_animales.dart';
import '../tema/tema_patitas.dart';

class PantallaReaperturaAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;

  const PantallaReaperturaAnimal({
    super.key,
    required this.animal,
    required this.perfil,
  });

  @override
  State<PantallaReaperturaAnimal> createState() =>
      _PantallaReaperturaAnimalEstado();
}

class _PantallaReaperturaAnimalEstado extends State<PantallaReaperturaAnimal> {
  final _formulario = GlobalKey<FormState>();

  final _motivo = TextEditingController();
  final _instrucciones = TextEditingController();
  final _aspectosRevision = TextEditingController();

  bool _guardando = false;
  bool _cargando = true;

  String? _error;

  List<Map<String, dynamic>> _decisiones = [];

  static const _cafe = Color(0xFF594434);
  static const _borde = Color(0xFFEBD2B0);
  static const _verde = Color(0xFF14563C);
  static const _rojo = Color(0xFF991B1B);

  AnimalModelo get _animal => widget.animal;

  bool get _puedeReabrir =>
      widget.perfil.activo &&
      widget.perfil.rolActivo == RolUsuario.administrador &&
      !_animal.esDemostracion &&
      _animal.permiteReapertura;

  Map<String, dynamic>? get _ultimoRechazo {
    final rechazos = _decisiones
        .where((decision) => decision['decision'] == 'rechazada')
        .toList();

    rechazos.sort((a, b) {
      final fechaA = DateTime.tryParse(a['fecha_decision']?.toString() ?? '');

      final fechaB = DateTime.tryParse(b['fecha_decision']?.toString() ?? '');

      if (fechaA == null && fechaB == null) return 0;
      if (fechaA == null) return 1;
      if (fechaB == null) return -1;

      return fechaB.compareTo(fechaA);
    });

    return rechazos.isEmpty ? null : rechazos.first;
  }

  @override
  void initState() {
    super.initState();

    if (_puedeReabrir) {
      _cargarHistorial();
    } else {
      _cargando = false;
    }
  }

  @override
  void dispose() {
    _motivo.dispose();
    _instrucciones.dispose();
    _aspectosRevision.dispose();

    super.dispose();
  }

  Future<void> _cargarHistorial() async {
    if (!mounted || _guardando) return;

    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      final decisiones = await ServicioRevisionAnimales.historialDecisiones(
        _animal.id,
      );

      if (!mounted) return;

      setState(() {
        _decisiones = decisiones;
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

  String _etiquetaCategoria(dynamic valor) {
    for (final categoria in CategoriaRechazoAnimal.values) {
      if (categoria.valor == valor) {
        return categoria.etiqueta;
      }
    }

    return valor?.toString() ?? 'No especificada';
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

  Widget _resumenRechazo() {
    final rechazo = _ultimoRechazo;

    return _seccion(
      titulo: 'Antecedentes del rechazo',
      icono: Icons.history_rounded,
      contenido: [
        if (rechazo == null)
          _aviso(
            mensaje:
                'No existe una decisión de rechazo en el '
                'nuevo historial. La ficha puede corresponder '
                'a un registro anterior al rediseño.',
            color: const Color(0xFF805000),
            fondo: const Color(0xFFFFEDC2),
            icono: Icons.info_outline,
          )
        else ...[
          _dato(
            'Categoría del rechazo',
            _etiquetaCategoria(rechazo['categoria_rechazo']),
          ),
          _dato('Motivo del rechazo', rechazo['motivo']),
          _dato('Fecha de rechazo', rechazo['fecha_decision']),
          _dato('Ciclo del rechazo', rechazo['ciclo_revision']),
        ],
      ],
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
      minLines: 3,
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

  Widget _resumenNuevoCiclo() {
    return _seccion(
      titulo: 'Nuevo ciclo de revisión',
      icono: Icons.restart_alt_rounded,
      contenido: [
        _dato('Estado posterior', 'Pendiente de revisión'),
        _dato(
          'Ciclo de revisión',
          '${_animal.cicloRevision} → '
              '${_animal.cicloRevision + 1}',
        ),
        _dato(
          'Versión de ficha',
          '${_animal.versionFicha} → '
              '${_animal.versionFicha + 1}',
        ),
        _dato('Responsable', 'Sin asignar'),
        _dato(
          'Visibilidad para la comunidad',
          'Oculta hasta una nueva aprobación',
        ),
        _aviso(
          mensaje:
              'La reapertura no elimina el rechazo anterior. '
              'Se conservarán las verificaciones, '
              'recomendaciones y decisiones históricas.',
          color: _verde,
          fondo: const Color(0xFFE6F4EC),
          icono: Icons.verified_user_outlined,
        ),
      ],
    );
  }

  void _mostrarError(String mensaje) {
    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(mensaje), backgroundColor: _rojo));
  }

  Future<void> _guardar() async {
    if (_guardando || _cargando || !_puedeReabrir) {
      return;
    }

    if (_error != null) return;

    if (_formulario.currentState?.validate() != true) {
      return;
    }

    final solicitud = SolicitudReaperturaFicha(
      idAnimal: _animal.id,
      versionEsperada: _animal.versionFicha,
      motivo: _motivo.text.trim(),
      instrucciones: _instrucciones.text.trim(),
      aspectosRevision: _aspectosRevision.text.trim(),
    );

    FocusManager.instance.primaryFocus?.unfocus();

    final confirmado = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: const Text('Reabrir ficha rechazada'),
        content: Text(
          'Se iniciará el ciclo de revisión '
          '${_animal.cicloRevision + 1}.\n\n'
          'La ficha volverá a estar activa, pero '
          'permanecerá pendiente de revisión y oculta '
          'para la comunidad hasta su aprobación.\n\n'
          '¿Confirmas la reapertura?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(contexto).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _verde,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(contexto).pop(true),
            child: const Text('Confirmar reapertura'),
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
      await ServicioRevisionAnimales.reabrirFicha(solicitud);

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
    if (!_puedeReabrir) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Solo un administrador puede reabrir '
            'una ficha rechazada e inactiva.',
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
                onPressed: _cargarHistorial,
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

          _resumenRechazo(),

          const SizedBox(height: 16),

          _seccion(
            titulo: 'Justificación de reapertura',
            icono: Icons.edit_note_rounded,
            contenido: [
              _campoTexto(
                controlador: _motivo,
                etiqueta: 'Motivo de reapertura',
                ayuda:
                    'Explica por qué debe reconsiderarse '
                    'la ficha rechazada.',
              ),

              const SizedBox(height: 12),

              _campoTexto(
                controlador: _instrucciones,
                etiqueta: 'Instrucciones de corrección',
                ayuda:
                    'Indica qué debe hacer el nuevo '
                    'responsable de la revisión.',
              ),

              const SizedBox(height: 12),

              _campoTexto(
                controlador: _aspectosRevision,
                etiqueta: 'Aspectos que deben revisarse',
                ayuda:
                    'Especifica los datos, fotografías '
                    'o comprobaciones que deben revisarse.',
              ),
            ],
          ),

          const SizedBox(height: 16),

          _resumenNuevoCiclo(),

          const SizedBox(height: 24),

          FilledButton.icon(
            onPressed: _guardando ? null : _guardar,
            style: FilledButton.styleFrom(
              backgroundColor: _verde,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 52),
            ),
            icon: _guardando
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.restart_alt_rounded),
            label: Text(_guardando ? 'Reabriendo ficha...' : 'Reabrir ficha'),
          ),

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
          title: const Text('Reabrir ficha rechazada'),
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: _cafe,
        ),
        body: SafeArea(child: _contenido()),
      ),
    );
  }
}
