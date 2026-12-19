import 'package:flutter/material.dart';

import '../componentes/acciones_revision_animal.dart';
import '../componentes/componentes_gestion_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../componentes/ubicacion_inicial_revision.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/etapa_trabajo_revision.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/presentacion_revision_animal.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_revision_animales.dart';
import 'pantalla_historial_ficha_animal.dart';
import 'pantalla_editar_ficha_animal.dart';
import 'pantalla_recomendacion_animal.dart';
import 'pantalla_decision_administrativa_animal.dart';
import 'pantalla_verificacion_fisica_animal.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_evaluar_animal.dart';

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
  Map<String, dynamic> _verificacion = {};
  String? _errorVerificacion;
  String? _instrucciones;
  Map<String, String> _responsables = {};
  Map<String, dynamic>? _devolucion;
  bool _errorInstrucciones = false;

  bool _cargando = true;
  String? _error;

  int _consulta = 0;
  bool _flujoEnCurso = false;
  bool _vacunacionCompletada = false;
  bool _comportamientoCompletado = false;

  static const _cafe = Color(0xFF594434);
  static const _verde = Color(0xFF14563C);
  static const _borde = Color(0xFFEBD2B0);

  bool get _tienePermisos =>
      widget.perfil.activo &&
      (widget.perfil.rolActivo == RolUsuario.administrador ||
          widget.perfil.rolActivo == RolUsuario.personalAutorizado);
  EtapaTrabajoRevision _etapaActual(AnimalModelo animal) {
    return etapaTrabajoRevision(
      animal,
      _verificacion,
      integrarEvaluaciones:
          widget.perfil.rolActivo == RolUsuario.personalAutorizado,
      vacunacionCompletada: _vacunacionCompletada,
      comportamientoCompletado: _comportamientoCompletado,
    );
  }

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
    if (_flujoEnCurso) return;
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

      Map<String, dynamic> verificacion = {};
      String? errorVerificacion;
      String? instrucciones;
      Map<String, dynamic>? devolucion;
      Map<String, String> responsables = {};
      var errorInstrucciones = false;
      if (encontrado != null && encontrado.permiteVerificacionFisica) {
        try {
          verificacion = await ServicioRevisionAnimales.obtenerVerificacion(
            encontrado.id,
          );
          final versionActual = verificacion['version_actual'];
          if (versionActual != null &&
              versionActual != encontrado.versionFicha) {
            throw const ErrorAnimales(
              'La ficha cambió. Actualiza la revisión.',
            );
          }
          if (verificacion['vigente'] != true &&
              verificacion['vigente'] != false) {
            throw const ErrorAnimales('Respuesta de verificación no válida.');
          }
        } catch (error) {
          errorVerificacion = ServicioAnimales.mensajeError(error);
        }
      }
      if (!mounted || consulta != _consulta) return;
      if (encontrado != null && encontrado.estaDevuelta) {
        try {
          final decisiones = await ServicioRevisionAnimales.historialDecisiones(
            encontrado.id,
          );
          for (final decision in decisiones) {
            if (decision['decision'] == 'devuelta' &&
                decision['ciclo_revision'] == encontrado.cicloRevision) {
              devolucion = decision;
              instrucciones = decision['instrucciones_correccion']?.toString();
              break;
            }
          }
        } catch (_) {
          errorInstrucciones = true;
        }
      }
      if (!mounted || consulta != _consulta) return;

      if (encontrado != null &&
          !encontrado.esDemostracion &&
          (encontrado.tieneRevisionAsignada || devolucion != null)) {
        try {
          responsables =
              await ServicioRevisionAnimales.obtenerResponsablesHistorial(
                encontrado.id,
              );
        } catch (_) {
          // Se conserva el flujo aunque los nombres no estén disponibles.
        }
      }
      if (!mounted || consulta != _consulta) return;

      setState(() {
        final anterior = _animal;
        if (anterior == null ||
            encontrado == null ||
            anterior.id != encontrado.id ||
            anterior.versionFicha != encontrado.versionFicha ||
            anterior.cicloRevision != encontrado.cicloRevision ||
            anterior.revisionAsignadaA != encontrado.revisionAsignadaA ||
            anterior.revisionAdministrativa !=
                encontrado.revisionAdministrativa ||
            datosVerificacionTrabajo(_verificacion)['id_verificacion'] !=
                datosVerificacionTrabajo(verificacion)['id_verificacion']) {
          _vacunacionCompletada = false;
          _comportamientoCompletado = false;
        }
        _animal = encontrado;
        _responsables = responsables;
        _devolucion = devolucion;
        _verificacion = verificacion;
        _errorVerificacion = errorVerificacion;
        _instrucciones = instrucciones;
        _errorInstrucciones = errorInstrucciones;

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
    Color fondo = Colors.white,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: fondo,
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

    final etapa = _etapaActual(animal);
    final esResponsable = animal.revisionAsignadaAlUsuario(
      widget.perfil.idUsuario,
    );
    final puedeActuar = etapa == EtapaTrabajoRevision.decision
        ? widget.perfil.rolActivo == RolUsuario.administrador
        : esResponsable || etapa == EtapaTrabajoRevision.asignacion;
    final datosVerificacion = datosVerificacionTrabajo(_verificacion);
    final verificacionActual = verificacionActualTrabajo(animal, _verificacion);
    final observaciones =
        datosVerificacion['observaciones']?.toString().trim() ?? '';
    final (titulo, descripcion, icono) = switch (etapa) {
      EtapaTrabajoRevision.asignacion => (
        'Sin responsable',
        'Inicia la revisión para asumir la responsabilidad.',
        Icons.assignment_ind_outlined,
      ),
      EtapaTrabajoRevision.verificar => (
        'Verificación presencial',
        'Comprueba la identidad, los datos y la fotografía del animal.',
        Icons.fact_check_outlined,
      ),
      EtapaTrabajoRevision.corregir => (
        'Correcciones necesarias',
        'Corrige los datos o la fotografía. Después deberás verificar la ficha actualizada.',
        Icons.edit_note,
      ),
      EtapaTrabajoRevision.volverAVerificar => (
        'Animal no localizado',
        'La revisión queda pendiente hasta que puedas localizar al animal.',
        Icons.location_searching,
      ),
      EtapaTrabajoRevision.evaluarVacunacion => (
        'Evaluación de vacunación',
        'Registra y evalúa el estado de vacunación del animal.',
        Icons.medical_services_outlined,
      ),
      EtapaTrabajoRevision.evaluarComportamiento => (
        'Evaluación de comportamiento',
        'Evalúa la conducta y registra recomendaciones de convivencia.',
        Icons.pets,
      ),
      EtapaTrabajoRevision.recomendar => (
        'Recomendación',
        'La identidad y los datos fueron verificados. Emite tu recomendación.',
        Icons.assignment_turned_in_outlined,
      ),
      EtapaTrabajoRevision.identidadNoConfirmada => (
        'Identidad no confirmada',
        'Registra una recomendación desfavorable sin modificar la ficha.',
        Icons.warning_amber_rounded,
      ),
      EtapaTrabajoRevision.decision => (
        'Decisión administrativa',
        'Consulta la recomendación y la evidencia de revisión antes de decidir.',
        Icons.gavel_rounded,
      ),
      EtapaTrabajoRevision.finalizada => (
        'Revisión cerrada',
        'Consulta la información y el historial de la ficha.',
        Icons.info_outline,
      ),
      EtapaTrabajoRevision.consulta => (
        'Consulta de revisión',
        'No hay una actividad de revisión disponible en este estado.',
        Icons.info_outline,
      ),
    };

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
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF6E6),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _borde),
            ),
            child: InformacionRevisionAnimal(
              animal: animal,
              idUsuarioActual: widget.perfil.idUsuario,
              nombreResponsable: _responsables[animal.revisionAsignadaA],
            ),
          ),
          if (esResponsable &&
              animal.permiteVerificacionFisica &&
              widget.perfil.activo &&
              widget.perfil.rolActivo == RolUsuario.personalAutorizado) ...[
            const SizedBox(height: 12),
            _seccion(
              titulo: 'Ubicación del registro inicial',
              icono: Icons.place_outlined,
              contenido: [
                UbicacionInicialRevision(
                  key: ValueKey(
                    '${animal.id}:${animal.cicloRevision}:${widget.perfil.idUsuario}',
                  ),
                  idAnimal: animal.id,
                ),
              ],
            ),
          ],
          if (etapa != EtapaTrabajoRevision.finalizada &&
              etapa != EtapaTrabajoRevision.consulta &&
              etapa != EtapaTrabajoRevision.asignacion &&
              _errorVerificacion == null) ...[
            const SizedBox(height: 16),
            _progreso(etapa),
          ],
          if (animal.estaDevuelta) ...[
            const SizedBox(height: 12),
            _seccion(
              titulo: 'Instrucciones de corrección',
              icono: Icons.info_outline,
              contenido: [
                if (_devolucion != null) ...[
                  const SizedBox(height: 8),
                  _dato(
                    'Devuelta por',
                    nombreAutorRevision(
                      _devolucion!['realizado_por'],
                      _responsables,
                    ),
                  ),
                  _dato(
                    'Fecha de devolución',
                    fechaHoraRevision(_devolucion!['fecha_decision']),
                  ),
                ],
                if (_errorInstrucciones)
                  const Text(
                    'No se pudieron consultar las instrucciones. Actualiza o consulta el historial.',
                  )
                else
                  Text(
                    _instrucciones?.trim().isNotEmpty == true
                        ? _instrucciones!
                        : 'Consulta el historial para conocer las instrucciones de devolución.',
                  ),
                if (animal.observacionRevision.trim().isNotEmpty)
                  _dato('Motivo de devolución', animal.observacionRevision),
              ],
            ),
          ],
          const SizedBox(height: 16),
          if (_errorVerificacion != null)
            _seccion(
              titulo: 'No se pudo consultar la verificación',
              icono: Icons.error_outline,
              contenido: [
                Text(_errorVerificacion!),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _actualizar,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Reintentar'),
                ),
              ],
            )
          else ...[
            if (verificacionActual &&
                etapa != EtapaTrabajoRevision.finalizada) ...[
              _plegable(
                titulo: 'Consultar verificación',
                icono: Icons.fact_check_outlined,
                contenido: [
                  _dato('Resultado', switch (datosVerificacion['resultado']) {
                    'verificada' => 'Identidad y datos verificados',
                    'con_observaciones' => 'Requiere correcciones',
                    'no_localizada' => 'Animal no localizado',
                    'no_coincide' => 'Identidad no confirmada',
                    _ => 'Sin confirmar',
                  }),
                  if (observaciones.isNotEmpty)
                    _dato('Observaciones', observaciones),
                ],
              ),
              const SizedBox(height: 12),
            ],
            _seccion(
              titulo: titulo,
              icono: icono,
              fondo:
                  etapa == EtapaTrabajoRevision.corregir ||
                      etapa == EtapaTrabajoRevision.identidadNoConfirmada ||
                      etapa == EtapaTrabajoRevision.volverAVerificar
                  ? const Color(0xFFFFF6E6)
                  : const Color(0xFFE6F4EC),
              contenido: [
                Text(descripcion),
                if (!puedeActuar &&
                    etapa != EtapaTrabajoRevision.finalizada &&
                    etapa != EtapaTrabajoRevision.consulta) ...[
                  const SizedBox(height: 10),
                  Text(
                    etapa == EtapaTrabajoRevision.decision
                        ? 'Pendiente de decisión administrativa.'
                        : 'Solo el responsable puede realizar esta actividad.',
                  ),
                ],
                if (etapa == EtapaTrabajoRevision.corregir &&
                    observaciones.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _dato('Correcciones observadas', observaciones),
                ],
                const SizedBox(height: 12),
                if (etapa == EtapaTrabajoRevision.evaluarVacunacion ||
                    etapa == EtapaTrabajoRevision.evaluarComportamiento)
                  FilledButton.icon(
                    onPressed:
                        !_flujoEnCurso && _puedeEjecutarEtapa(animal, etapa)
                        ? () => _ejecutarFlujo(etapa)
                        : null,
                    icon: Icon(icono),
                    label: Text(titulo),
                  )
                else
                  AccionesRevisionAnimal(
                    key: ValueKey(
                      'trabajo_revision_${animal.id}_${animal.versionFicha}_${animal.revisionAsignadaA}_${animal.revisionAdministrativa}_${etapa.name}',
                    ),
                    animal: animal,
                    perfil: widget.perfil,
                    alActualizar: _actualizar,
                    mostrarAccesoRevision: false,
                    etapaTrabajo: etapa,
                    alEjecutarEtapa: () => _ejecutarFlujo(etapa),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          _plegable(
            titulo: 'Información del animal',
            icono: Icons.pets,
            contenido: [
              _dato('Nombre', animal.nombre),
              _dato('Especie', animal.especie),
              _dato('Raza', animal.raza),
              _dato('Sexo', animal.sexo),
              _dato('Características físicas', animal.caracteristicasFisicas),
              _dato('Observaciones', animal.observaciones),
            ],
          ),
          const SizedBox(height: 12),
          if (!animal.esDemostracion)
            OutlinedButton.icon(
              key: ValueKey('historial_ficha_${animal.id}'),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => PantallaHistorialFichaAnimal(animal: animal),
                ),
              ),
              icon: const Icon(Icons.history),
              label: const Text('Historial de la ficha'),
            ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _plegable({
    required String titulo,
    required IconData icono,
    required List<Widget> contenido,
  }) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _borde),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        leading: Icon(icono, color: _cafe),
        title: Text(
          titulo,
          style: const TextStyle(color: _cafe, fontWeight: FontWeight.w700),
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        children: contenido,
      ),
    );
  }

  Widget _progreso(EtapaTrabajoRevision etapa) {
    final integral =
        widget.perfil.rolActivo == RolUsuario.personalAutorizado &&
        etapa != EtapaTrabajoRevision.identidadNoConfirmada &&
        etapa != EtapaTrabajoRevision.decision;
    final paso = integral
        ? switch (etapa) {
            EtapaTrabajoRevision.evaluarVacunacion => 1,
            EtapaTrabajoRevision.evaluarComportamiento => 2,
            EtapaTrabajoRevision.recomendar => 3,
            _ => 0,
          }
        : switch (etapa) {
            EtapaTrabajoRevision.decision => 2,
            EtapaTrabajoRevision.recomendar ||
            EtapaTrabajoRevision.identidadNoConfirmada => 1,
            _ => 0,
          };
    final etiquetas = integral
        ? const [
            'Verificación',
            'Vacunas',
            'Conducta',
            'Recomendación',
            'Decisión',
          ]
        : const ['Verificación', 'Recomendación', 'Decisión'];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < etiquetas.length; i++)
          Expanded(
            child: Column(
              children: [
                CircleAvatar(
                  radius: 15,
                  backgroundColor: i <= paso ? _verde : const Color(0xFFE7E6E2),
                  foregroundColor: i <= paso ? Colors.white : _cafe,
                  child: i < paso
                      ? const Icon(Icons.check, size: 17)
                      : Text('${i + 1}'),
                ),
                const SizedBox(height: 6),
                Text(
                  etiquetas[i],
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _cafe,
                    fontSize: 12,
                    fontWeight: i == paso ? FontWeight.w800 : FontWeight.normal,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  bool get _puedeRepetirVerificacion {
    final animal = _animal;
    return !_cargando &&
        _error == null &&
        _errorVerificacion == null &&
        animal != null &&
        _tienePermisos &&
        animal.permiteVerificacionFisica &&
        animal.revisionAsignadaAlUsuario(widget.perfil.idUsuario) &&
        verificacionActualTrabajo(animal, _verificacion) &&
        !ServicioRevisionAnimales.operacionEnCurso(animal.id) &&
        _etapaActual(animal) != EtapaTrabajoRevision.volverAVerificar;
  }

  bool _puedeEjecutarEtapa(AnimalModelo animal, EtapaTrabajoRevision etapa) {
    if (!_tienePermisos ||
        animal.esDemostracion ||
        !animal.activo ||
        ServicioRevisionAnimales.operacionEnCurso(animal.id)) {
      return false;
    }
    if (etapa == EtapaTrabajoRevision.decision) {
      return widget.perfil.rolActivo == RolUsuario.administrador &&
          animal.permiteDecisionAdministrativa;
    }
    if (!animal.revisionAsignadaAlUsuario(widget.perfil.idUsuario)) {
      return false;
    }
    return switch (etapa) {
      EtapaTrabajoRevision.verificar ||
      EtapaTrabajoRevision.volverAVerificar => animal.permiteVerificacionFisica,
      EtapaTrabajoRevision.corregir => animal.permiteEdicionDuranteRevision,
      EtapaTrabajoRevision.evaluarVacunacion ||
      EtapaTrabajoRevision.evaluarComportamiento =>
        widget.perfil.rolActivo == RolUsuario.personalAutorizado &&
            animal.permiteRecomendacion &&
            verificacionActualTrabajo(animal, _verificacion),
      EtapaTrabajoRevision.recomendar ||
      EtapaTrabajoRevision.identidadNoConfirmada => animal.permiteRecomendacion,
      _ => false,
    };
  }

  Future<void> _ejecutarFlujo(
    EtapaTrabajoRevision inicial, {
    bool repetir = false,
  }) async {
    if (_flujoEnCurso ||
        _cargando ||
        _error != null ||
        _errorVerificacion != null) {
      return;
    }
    if (repetir && !_puedeRepetirVerificacion) return;
    setState(() => _flujoEnCurso = true);
    try {
      var etapa = inicial;
      var repetirAhora = repetir;
      while (true) {
        if (!mounted) return;
        final animal = _animal;
        if (animal == null ||
            !_puedeEjecutarEtapa(animal, etapa) ||
            ModalRoute.of(context)?.isCurrent != true) {
          break;
        }
        if (!repetirAhora && _etapaActual(animal) != etapa) {
          break;
        }
        final observaciones =
            datosVerificacionTrabajo(
              _verificacion,
            )['observaciones']?.toString().trim() ??
            '';
        final instrucciones = [
          if (animal.estaDevuelta && _instrucciones?.trim().isNotEmpty == true)
            _instrucciones!.trim(),
          if (observaciones.isNotEmpty) observaciones,
        ].join('\n\n');
        final pantalla = switch (etapa) {
          EtapaTrabajoRevision.verificar ||
          EtapaTrabajoRevision.volverAVerificar =>
            PantallaVerificacionFisicaAnimal(
              animal: animal,
              perfil: widget.perfil,
              requiereJustificacion: repetirAhora,
            ),
          EtapaTrabajoRevision.corregir => PantallaEditarFichaAnimal(
            animal: animal,
            perfil: widget.perfil,
            correccionUnificada: true,
            datosPendientes: correccionPendienteTrabajo(
              animal,
              _verificacion,
              fotografia: false,
            ),
            fotografiaPendiente: correccionPendienteTrabajo(
              animal,
              _verificacion,
              fotografia: true,
            ),
            instrucciones: instrucciones,
          ),
          EtapaTrabajoRevision.evaluarVacunacion => PantallaEvaluarAnimal(
            animal: animal,
            tipo: TipoEvaluacionAnimal.vacunacion,
          ),
          EtapaTrabajoRevision.evaluarComportamiento => PantallaEvaluarAnimal(
            animal: animal,
            tipo: TipoEvaluacionAnimal.comportamiento,
          ),
          EtapaTrabajoRevision.recomendar ||
          EtapaTrabajoRevision.identidadNoConfirmada =>
            PantallaRecomendacionAnimal(animal: animal, perfil: widget.perfil),
          EtapaTrabajoRevision.decision => PantallaDecisionAdministrativaAnimal(
            animal: animal,
            perfil: widget.perfil,
          ),
          _ => null,
        };
        if (pantalla == null) break;
        final idVerificacion = _idVerificacionVigente;
        final guardado = await Navigator.of(context)
            .push<bool>(MaterialPageRoute(builder: (_) => pantalla));
        if (!mounted) return;
        // Incluso al cancelar, una corrección parcial puede haber cambiado la versión.
        await _actualizar();
        if (!mounted ||
            guardado != true ||
            _cargando ||
            _error != null ||
            _errorVerificacion != null ||
            _animal == null) {
          break;
        }
        final actualizado = _animal!;
        final mismoContexto =
            actualizado.id == animal.id &&
            actualizado.versionFicha == animal.versionFicha &&
            actualizado.cicloRevision == animal.cicloRevision &&
            actualizado.revisionAsignadaA == animal.revisionAsignadaA &&
            actualizado.revisionAdministrativa ==
                animal.revisionAdministrativa &&
            _idVerificacionVigente == idVerificacion;
        if (mismoContexto && _puedeEjecutarEtapa(actualizado, etapa)) {
          if (etapa == EtapaTrabajoRevision.evaluarVacunacion) {
            setState(() => _vacunacionCompletada = true);
          } else if (etapa == EtapaTrabajoRevision.evaluarComportamiento) {
            setState(() => _comportamientoCompletado = true);
          }
        }
        final siguiente = siguienteEtapaAutomatica(
          etapa,
          _etapaActual(_animal!),
        );
        if (siguiente == null) break;
        // Una revisión puede cambiar de responsable mientras hay un formulario abierto.
        if (!_puedeEjecutarEtapa(_animal!, siguiente)) break;
        etapa = siguiente;
        repetirAhora = false;
      }
    } finally {
      if (mounted) setState(() => _flujoEnCurso = false);
    }
  }

  String? get _idVerificacionVigente {
    final id = datosVerificacionTrabajo(_verificacion)['id_verificacion'];
    return id is String && id.trim().isNotEmpty ? id.trim() : null;
  }

  Future<String?> _solicitarMotivoReapertura() {
    var motivo = '';
    return showDialog<String>(
      context: context,
      builder: (contextoDialogo) => StatefulBuilder(
        builder: (contexto, actualizarDialogo) => AlertDialog(
          title: const Text('Reabrir verificación'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'La verificación anterior dejará de estar vigente. '
                  'Deberás comprobar nuevamente el animal, aunque cierres '
                  'la aplicación. El historial se conservará.',
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('motivo_reapertura_verificacion'),
                  decoration: const InputDecoration(
                    labelText: 'Motivo de reapertura *',
                    border: OutlineInputBorder(),
                  ),
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 2000,
                  onChanged: (texto) {
                    actualizarDialogo(() => motivo = texto.trim());
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(contextoDialogo).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: motivo.isEmpty
                  ? null
                  : () => Navigator.of(contextoDialogo).pop(motivo),
              child: const Text('Reabrir'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _repetirVerificacion() async {
    final animal = _animal;
    final idVerificacion = _idVerificacionVigente;
    if (_flujoEnCurso ||
        !_puedeRepetirVerificacion ||
        animal == null ||
        idVerificacion == null) {
      return;
    }
    setState(() => _flujoEnCurso = true);
    var continuar = false;
    try {
      final motivo = await _solicitarMotivoReapertura();
      if (!mounted) return;
      if (motivo == null) {
        await _actualizar();
        return;
      }
      // La operación valida estado, responsable, versión e ID en el servidor.
      await ServicioRevisionAnimales.reabrirVerificacion(
        idAnimal: animal.id,
        versionEsperada: animal.versionFicha,
        idVerificacion: idVerificacion,
        motivo: motivo,
      );
      if (!mounted) return;
      await _actualizar();
      if (!mounted) return;
      final actual = _animal;
      if (_error == null && _errorVerificacion == null && actual != null) {
        if (actual.versionFicha < animal.versionFicha + 1 ||
            verificacionActualTrabajo(actual, _verificacion)) {
          setState(() {
            _errorVerificacion =
                'No se pudo confirmar la actualización de la verificación. '
                'Actualiza la revisión antes de continuar.';
          });
        } else {
          continuar =
              actual.versionFicha == animal.versionFicha + 1 &&
              _etapaActual(actual) == EtapaTrabajoRevision.verificar;
        }
      }
    } catch (error) {
      if (!mounted) return;
      // Una respuesta perdida no garantiza que el servidor no haya guardado.
      await _actualizar();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    } finally {
      if (mounted) {
        setState(() => _flujoEnCurso = false);
      }
    }
    if (mounted && continuar) {
      // Ya existe una nueva versión: no usar la repetición local anterior.
      await _ejecutarFlujo(EtapaTrabajoRevision.verificar, repetir: false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        title: const Text('Gestión de ficha'),
        backgroundColor: _verde,
        foregroundColor: Colors.white,
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
        actions: [
          if (_puedeRepetirVerificacion &&
              !_flujoEnCurso &&
              _idVerificacionVigente != null)
            PopupMenuButton<String>(
              tooltip: 'Opciones de verificación',
              icon: const Icon(Icons.more_vert, color: Colors.white),
              onSelected: (_) => _repetirVerificacion(),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'repetir',
                  child: Text('Reabrir verificación'),
                ),
              ],
            ),
          IconButton(
            tooltip: 'Actualizar revisión',
            onPressed: _cargando || _flujoEnCurso ? null : _actualizar,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(child: _contenido()),
    );
  }
}
