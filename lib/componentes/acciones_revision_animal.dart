import '../pantallas/pantalla_historial_ficha_animal.dart';

import '../pantallas/pantalla_sustituir_fotografia_animal.dart';
import '../servicios/servicio_fotografias_animales.dart';

import 'package:flutter/material.dart';

import '../modelos/animal_modelo.dart';
import '../modelos/etapa_trabajo_revision.dart';
import '../modelos/perfil_usuario_modelo.dart';
import 'dialogo_asignar_responsable_animal.dart';
import 'componentes_revision_animal.dart';
import '../pantallas/pantalla_decision_administrativa_animal.dart';
import '../pantallas/pantalla_editar_ficha_animal.dart';
import '../pantallas/pantalla_reapertura_animal.dart';
import '../pantallas/pantalla_recomendacion_animal.dart';
import '../pantallas/pantalla_trabajo_revision_animal.dart';
import '../pantallas/pantalla_verificacion_fisica_animal.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_revision_animales.dart';

class AccionesRevisionAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;
  final VoidCallback? alActualizar;
  final bool mostrarAccesoRevision;
  final bool modoTarjeta;
  final String? nombreResponsable;
  final EtapaTrabajoRevision? etapaTrabajo;
  final VoidCallback? alEjecutarEtapa;
  final VoidCallback? alConsultarTarjeta;
  final List<PopupMenuEntry<VoidCallback>> opcionesAdministrativas;

  const AccionesRevisionAnimal({
    super.key,
    required this.animal,
    required this.perfil,
    this.alActualizar,
    this.mostrarAccesoRevision = true,
    this.modoTarjeta = false,
    this.nombreResponsable,
    this.etapaTrabajo,
    this.alEjecutarEtapa,
    this.alConsultarTarjeta,
    this.opcionesAdministrativas = const [],
  });

  @override
  State<AccionesRevisionAnimal> createState() =>
      _AccionesRevisionAnimalEstado();
}

class _AccionesRevisionAnimalEstado extends State<AccionesRevisionAnimal> {
  bool _procesando = false;

  AnimalModelo get _animal => widget.animal;

  bool get _esAdministrador =>
      widget.perfil.activo &&
      widget.perfil.rolActivo == RolUsuario.administrador;

  bool get _esPersonalAutorizado =>
      widget.perfil.activo &&
      widget.perfil.rolActivo == RolUsuario.personalAutorizado;

  bool get _esPersonal => _esAdministrador || _esPersonalAutorizado;

  bool get _esResponsable =>
      _animal.revisionAsignadaAlUsuario(widget.perfil.idUsuario);

  bool get _estadoGestionable =>
      _animal.activo &&
      !_animal.esDemostracion &&
      (_animal.estaPendiente || _animal.estaEnRevision || _animal.estaDevuelta);

  bool get _puedeTomar =>
      _esPersonal && _estadoGestionable && !_animal.tieneRevisionAsignada;

  bool get _puedeLiberar =>
      _esPersonal &&
      _estadoGestionable &&
      _animal.tieneRevisionAsignada &&
      (_esAdministrador || _esResponsable);

  bool get _puedeAsignarse =>
      _esAdministrador &&
      _estadoGestionable &&
      _animal.tieneRevisionAsignada &&
      !_esResponsable;

  bool get _puedeEditar =>
      _esPersonal &&
      !_animal.esDemostracion &&
      _animal.permiteEdicionBasica &&
      (!_animal.tieneRevisionAsignada || _esResponsable || _esAdministrador);

  bool get _puedeVerificar =>
      _esPersonal &&
      !_animal.esDemostracion &&
      _animal.permiteVerificacionFisica &&
      _esResponsable;

  bool get _puedeRecomendar =>
      _esPersonal &&
      !_animal.esDemostracion &&
      _animal.permiteRecomendacion &&
      _esResponsable;

  bool get _puedeDecidir =>
      _esAdministrador &&
      !_animal.esDemostracion &&
      _animal.permiteDecisionAdministrativa;

  bool get _puedeCambiarFotografia =>
      _esPersonal &&
      ServicioFotografiasAnimales.permiteSustitucion(
        _animal,
        widget.perfil.idUsuario,
      );

  bool get _puedeReabrir =>
      _esAdministrador && !_animal.esDemostracion && _animal.permiteReapertura;

  bool get _puedeAsignarResponsable =>
      _esAdministrador && !_animal.esDemostracion && _estadoGestionable;

  bool get _puedeAbrirRevision =>
      _esPersonal &&
      !_animal.esDemostracion &&
      (_estadoGestionable || (_animal.activo && _animal.estaPendienteDecision));

  bool get _ocupado =>
      _procesando || ServicioRevisionAnimales.operacionEnCurso(_animal.id);

  void _mostrarMensaje(String mensaje, {bool error = false}) {
    if (!mounted) return;

    final mensajero = ScaffoldMessenger.of(context);

    mensajero.hideCurrentSnackBar();

    mensajero.showSnackBar(
      SnackBar(
        content: Text(mensaje),
        backgroundColor: error
            ? const Color(0xFF991B1B)
            : const Color(0xFF14563C),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _ejecutar({
    required Future<void> Function() operacion,
    required String mensajeExito,
  }) async {
    if (!mounted || _ocupado) return;

    setState(() {
      _procesando = true;
    });

    try {
      await operacion();

      if (!mounted) return;

      _mostrarMensaje(mensajeExito);

      widget.alActualizar?.call();
    } catch (error) {
      if (!mounted) return;

      _mostrarMensaje(ServicioAnimales.mensajeError(error), error: true);
    } finally {
      if (mounted) {
        setState(() {
          _procesando = false;
        });
      }
    }
  }

  Future<bool> _confirmar({
    required String titulo,
    required String mensaje,
    required String textoConfirmacion,
  }) async {
    final confirmado = await showDialog<bool>(
      context: context,
      builder: (contexto) {
        return AlertDialog(
          title: Text(titulo),
          content: Text(mensaje),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(contexto).pop(false);
              },
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(contexto).pop(true);
              },
              child: Text(textoConfirmacion),
            ),
          ],
        );
      },
    );

    return confirmado == true;
  }

  Future<String?> _solicitarMotivo({
    required String titulo,
    required String descripcion,
    required String textoConfirmacion,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => _DialogoMotivoRevision(
        titulo: titulo,
        descripcion: descripcion,
        textoConfirmacion: textoConfirmacion,
      ),
    );
  }

  // ==================================================
  // TOMAR REVISION
  // ==================================================

  Future<void> _abrirRevision() async {
    if (!_puedeAbrirRevision || _ocupado) return;

    final animalInicial = _animal;
    final perfilActual = widget.perfil;
    final navegador = Navigator.of(context);
    final mensajero = ScaffoldMessenger.of(context);

    setState(() {
      _procesando = true;
    });

    try {
      if (_puedeTomar) {
        await ServicioRevisionAnimales.tomarRevision(animalInicial);
      }

      if (!navegador.mounted) return;

      await navegador.push<void>(
        MaterialPageRoute(
          builder: (_) => PantallaTrabajoRevisionAnimal(
            animal: animalInicial,
            perfil: perfilActual,
          ),
        ),
      );

      if (mounted) {
        widget.alActualizar?.call();
      }
    } catch (error) {
      if (mensajero.mounted) {
        mensajero.showSnackBar(
          SnackBar(
            content: Text(ServicioAnimales.mensajeError(error)),
            backgroundColor: const Color(0xFF991B1B),
          ),
        );
      }

      if (mounted) {
        widget.alActualizar?.call();
      }
    } finally {
      if (mounted) {
        setState(() {
          _procesando = false;
        });
      }
    }
  }

  Future<void> _asignarResponsable() async {
    if (!_puedeAsignarResponsable || _ocupado) return;

    final resultado = await showDialog<ResultadoAsignacionResponsable>(
      context: context,
      builder: (_) => DialogoAsignarResponsableAnimal(
        animal: _animal,
        perfil: widget.perfil,
      ),
    );

    if (!mounted ||
        resultado == null ||
        !_puedeAsignarResponsable ||
        _ocupado) {
      return;
    }

    final confirmado = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: Text(
          _animal.tieneRevisionAsignada
              ? 'Confirmar reasignación'
              : 'Confirmar asignación',
        ),
        content: Text(
          'Animal: ${_animal.nombre}\n\n'
          'Nuevo responsable: ${resultado.nombreResponsable}\n\n'
          'Motivo: ${resultado.motivo}\n\n'
          'La operación quedará registrada en el historial.',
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

    if (!mounted ||
        confirmado != true ||
        !_puedeAsignarResponsable ||
        _ocupado) {
      return;
    }

    setState(() {
      _procesando = true;
    });

    try {
      await ServicioRevisionAnimales.asignarRevision(
        animal: _animal,
        idResponsable: resultado.idResponsable,
        motivo: resultado.motivo,
      );

      if (!mounted) return;

      _mostrarMensaje('Responsable asignado: ${resultado.nombreResponsable}.');

      widget.alActualizar?.call();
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
          _procesando = false;
        });
      }
    }
  }

  bool get _puedeConsultarHistorial => _esPersonal && !_animal.esDemostracion;

  Future<void> _abrirHistorialFicha() async {
    if (_ocupado || !_esPersonal || _animal.esDemostracion) {
      return;
    }

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaHistorialFichaAnimal(animal: _animal),
      ),
    );
  }

  Future<void> _cambiarFotografia() async {
    if (_ocupado || !_puedeCambiarFotografia) return;

    final actualizado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PantallaSustituirFotografiaAnimal(
          animal: _animal,
          idUsuario: widget.perfil.idUsuario,
          urlFotografiaActual: _animal.urlFotografia,
        ),
      ),
    );

    if (!mounted) return;

    if (actualizado == true) {
      widget.alActualizar?.call();
    }
  }

  Future<void> _reabrirFicha() async {
    if (!_puedeReabrir || _ocupado) return;

    final resultado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            PantallaReaperturaAnimal(animal: _animal, perfil: widget.perfil),
      ),
    );

    if (!mounted || resultado != true) return;

    _mostrarMensaje(
      'Ficha reabierta. Se ha iniciado un nuevo ciclo de revision.',
    );

    widget.alActualizar?.call();
  }

  Future<void> _tomarDecision() async {
    if (!_puedeDecidir || _ocupado) return;

    final resultado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PantallaDecisionAdministrativaAnimal(
          animal: _animal,
          perfil: widget.perfil,
        ),
      ),
    );

    if (!mounted || resultado != true) return;

    _mostrarMensaje('La decisión administrativa fue registrada correctamente.');

    widget.alActualizar?.call();
  }

  Future<void> _emitirRecomendacion() async {
    if (!_puedeRecomendar || _ocupado) return;

    // El personal autorizado debe continuar desde el espacio de trabajo.
    if (_esPersonalAutorizado) {
      await _abrirRevision();
      return;
    }

    final resultado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            PantallaRecomendacionAnimal(animal: _animal, perfil: widget.perfil),
      ),
    );

    if (!mounted || resultado != true) return;

    _mostrarMensaje(
      'Recomendación enviada. La ficha está pendiente de decisión.',
    );

    widget.alActualizar?.call();
  }

  Future<void> _verificarFisicamente() async {
    if (!_puedeVerificar || _ocupado) return;

    // El personal autorizado debe continuar desde el espacio de trabajo.
    if (_esPersonalAutorizado) {
      await _abrirRevision();
      return;
    }

    final resultado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PantallaVerificacionFisicaAnimal(
          animal: _animal,
          perfil: widget.perfil,
        ),
      ),
    );

    if (!mounted || resultado != true) return;

    _mostrarMensaje('La verificación física fue registrada correctamente.');

    widget.alActualizar?.call();
  }

  Future<void> _editarFicha() async {
    if (!_puedeEditar || _ocupado) return;

    final resultado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            PantallaEditarFichaAnimal(animal: _animal, perfil: widget.perfil),
      ),
    );

    if (!mounted || resultado != true) return;

    _mostrarMensaje('La ficha fue actualizada correctamente.');

    widget.alActualizar?.call();
  }

  Future<void> _tomarRevision() async {
    if (!_puedeTomar || _ocupado) return;

    final animal = _animal;

    final confirmado = await _confirmar(
      titulo: 'Tomar revisión',
      mensaje:
          'Serás responsable de revisar la ficha de '
          '${animal.nombre}, comprobar sus datos y '
          'realizar la verificación física correspondiente.',
      textoConfirmacion: 'Tomar revisión',
    );

    if (!mounted || !confirmado) return;

    await _ejecutar(
      operacion: () async {
        await ServicioRevisionAnimales.tomarRevision(animal);
      },
      mensajeExito: 'La ficha fue asignada correctamente a tu usuario.',
    );
  }

  // ==================================================
  // LIBERAR REVISION
  // ==================================================

  Future<void> _liberarRevision() async {
    if (!_puedeLiberar || _ocupado) return;

    final animal = _animal;

    final motivo = await _solicitarMotivo(
      titulo: 'Liberar revisión',
      descripcion:
          'La ficha de ${animal.nombre} quedará sin '
          'responsable. Los registros anteriores '
          'se conservarán en su historial.',
      textoConfirmacion: 'Liberar revisión',
    );

    if (!mounted || motivo == null) return;

    await _ejecutar(
      operacion: () async {
        await ServicioRevisionAnimales.liberarRevision(
          animal: animal,
          motivo: motivo,
        );
      },
      mensajeExito: 'La revisión fue liberada correctamente.',
    );
  }

  // ==================================================
  // REASIGNACION AL ADMINISTRADOR ACTUAL
  // ==================================================

  Future<void> _asignarmeRevision() async {
    if (!_puedeAsignarse || _ocupado) return;

    final animal = _animal;
    final idResponsable = widget.perfil.idUsuario;

    final motivo = await _solicitarMotivo(
      titulo: 'Asignarme esta revisión',
      descripcion:
          'La ficha de ${animal.nombre} dejará de estar '
          'asignada al responsable actual y pasará '
          'a estar bajo tu responsabilidad.',
      textoConfirmacion: 'Confirmar reasignación',
    );

    if (!mounted || motivo == null) return;

    await _ejecutar(
      operacion: () async {
        await ServicioRevisionAnimales.asignarRevision(
          animal: animal,
          idResponsable: idResponsable,
          motivo: motivo,
        );
      },
      mensajeExito: 'La revisión fue reasignada correctamente.',
    );
  }

  // ==================================================
  // COMPONENTES VISUALES
  // ==================================================

  String get _etiquetaAccesoRevision {
    if (_puedeDecidir) return 'Tomar decisión';
    if (_animal.estaPendienteDecision) return 'Consultar revisión';
    if (_puedeTomar) return 'Iniciar revisión';
    if (!_esResponsable) return 'Consultar revisión';
    if (_animal.estaDevuelta) return 'Continuar corrección';
    return 'Continuar revisión';
  }

  PopupMenuItem<VoidCallback> _opcionTarjeta({
    required String clave,
    required String etiqueta,
    required IconData icono,
    required VoidCallback accion,
  }) {
    return PopupMenuItem<VoidCallback>(
      key: ValueKey('${clave}_${_animal.id}'),
      value: accion,
      child: Row(
        children: [
          Icon(icono, size: 20),
          const SizedBox(width: 12),
          Flexible(child: Text(etiqueta)),
        ],
      ),
    );
  }

  /// La bandeja solo abre el espacio de trabajo. Las operaciones de revisión
  /// permanecen en dicho espacio; las excepciones administrativas van al menú.
  Widget _construirTarjeta() {
    if (!_mostrarAcciones || _ocupado) {
      return TarjetaRevisionAnimal(
        animal: _animal,
        idUsuarioActual: widget.perfil.idUsuario,
        nombreResponsable: widget.nombreResponsable,
        alConsultar: widget.alConsultarTarjeta,
        acciones: [if (_mostrarAcciones && _ocupado) _indicadorProcesando()],
      );
    }

    final opciones = <PopupMenuEntry<VoidCallback>>[
      if (_puedeAsignarResponsable)
        _opcionTarjeta(
          clave: 'asignar_responsable',
          etiqueta: _animal.tieneRevisionAsignada
              ? 'Reasignar responsable'
              : 'Asignar responsable',
          icono: Icons.manage_accounts_outlined,
          accion: _asignarResponsable,
        ),
      if (_puedeAsignarse)
        _opcionTarjeta(
          clave: 'asignarme_revision',
          etiqueta: 'Asignarme',
          icono: Icons.swap_horiz_rounded,
          accion: _asignarmeRevision,
        ),
      if (_puedeLiberar)
        _opcionTarjeta(
          clave: 'liberar_revision',
          etiqueta: 'Liberar revisión',
          icono: Icons.person_remove_outlined,
          accion: _liberarRevision,
        ),
      if (_puedeReabrir)
        _opcionTarjeta(
          clave: 'reabrir_ficha',
          etiqueta: 'Reabrir ficha',
          icono: Icons.restart_alt_rounded,
          accion: _reabrirFicha,
        ),
      // Conserva la edición ordinaria de aprobadas hasta revisar su flujo
      // específico. No se presenta como actividad de revisión.
      if (!_puedeAbrirRevision && _puedeEditar)
        _opcionTarjeta(
          clave: 'editar_ficha',
          etiqueta: 'Editar ficha aprobada',
          icono: Icons.edit_outlined,
          accion: _editarFicha,
        ),
      if (!_puedeAbrirRevision && _puedeConsultarHistorial)
        _opcionTarjeta(
          clave: 'historial_ficha',
          etiqueta: 'Historial de la ficha',
          icono: Icons.history,
          accion: _abrirHistorialFicha,
        ),
      ...widget.opcionesAdministrativas,
    ];

    return TarjetaRevisionAnimal(
      animal: _animal,
      idUsuarioActual: widget.perfil.idUsuario,
      nombreResponsable: widget.nombreResponsable,
      alConsultar: widget.alConsultarTarjeta,
      menuContextual: opciones.isEmpty
          ? null
          : PopupMenuButton<VoidCallback>(
              key: ValueKey('opciones_revision_${_animal.id}'),
              tooltip: 'Más opciones de la ficha',
              padding: EdgeInsets.zero,
              child: Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: Color(0xFFF7E8D4),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.more_vert, color: Color(0xFF5A240E)),
              ),
              onSelected: (accion) {
                if (mounted && !_ocupado) accion();
              },
              itemBuilder: (_) => opciones,
            ),
      acciones: [
        if (_puedeAbrirRevision)
          FilledButton.icon(
            key: ValueKey('ver_revision_${_animal.id}'),
            onPressed: _abrirRevision,
            icon: const Icon(Icons.assignment_outlined, size: 18),
            label: Text(_etiquetaAccesoRevision, textAlign: TextAlign.center),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF14563C),
              foregroundColor: Colors.white,
            ),
          ),
      ],
    );
  }

  bool get _mostrarAcciones =>
      _esPersonal &&
      (_estadoGestionable ||
          _puedeEditar ||
          _puedeDecidir ||
          _puedeReabrir ||
          _puedeConsultarHistorial);

  Widget _indicadorProcesando() => const Padding(
    padding: EdgeInsets.symmetric(vertical: 8),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 19,
          height: 19,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        SizedBox(width: 10),
        Text('Procesando...'),
      ],
    ),
  );

  Widget _construirTrabajo(EtapaTrabajoRevision etapa) {
    if (_ocupado) return _indicadorProcesando();

    final acciones = <Widget>[
      if (etapa == EtapaTrabajoRevision.asignacion && _puedeTomar)
        FilledButton.icon(
          key: ValueKey('tomar_revision_${_animal.id}'),
          onPressed: _tomarRevision,
          icon: const Icon(Icons.assignment_ind_outlined),
          label: const Text('Iniciar revisión'),
        ),
      if ((etapa == EtapaTrabajoRevision.verificar ||
              etapa == EtapaTrabajoRevision.volverAVerificar) &&
          _puedeVerificar)
        FilledButton.icon(
          key: ValueKey('verificar_fisicamente_${_animal.id}'),
          onPressed: widget.alEjecutarEtapa ?? _verificarFisicamente,
          icon: const Icon(Icons.fact_check_outlined),
          label: Text(
            etapa == EtapaTrabajoRevision.volverAVerificar
                ? 'Volver a verificar'
                : 'Realizar verificación',
          ),
        ),
      if (etapa == EtapaTrabajoRevision.corregir && _esResponsable) ...[
        if (_puedeEditar)
          FilledButton.icon(
            key: ValueKey('editar_ficha_${_animal.id}'),
            onPressed: widget.alEjecutarEtapa ?? _editarFicha,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Corregir ficha'),
          ),
        if (_puedeCambiarFotografia && widget.alEjecutarEtapa == null)
          OutlinedButton.icon(
            key: ValueKey('cambiar_fotografia_${_animal.id}'),
            onPressed: _cambiarFotografia,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Cambiar fotografía'),
          ),
      ],
      if ((etapa == EtapaTrabajoRevision.recomendar ||
              etapa == EtapaTrabajoRevision.identidadNoConfirmada) &&
          _puedeRecomendar)
        FilledButton.icon(
          key: ValueKey('emitir_recomendacion_${_animal.id}'),
          onPressed: widget.alEjecutarEtapa ?? _emitirRecomendacion,
          icon: const Icon(Icons.assignment_turned_in_outlined),
          label: const Text('Emitir recomendación'),
        ),
      if (etapa == EtapaTrabajoRevision.decision && _puedeDecidir)
        FilledButton.icon(
          key: ValueKey('decision_administrativa_${_animal.id}'),
          onPressed: widget.alEjecutarEtapa ?? _tomarDecision,
          icon: const Icon(Icons.gavel_rounded),
          label: const Text('Tomar decisión'),
        ),
    ];
    if (acciones.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < acciones.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          acciones[i],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final etapa = widget.etapaTrabajo;
    if (etapa != null) return _construirTrabajo(etapa);
    if (widget.modoTarjeta) return _construirTarjeta();
    if (!_mostrarAcciones) return const SizedBox.shrink();

    if (_ocupado) return _indicadorProcesando();

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (widget.mostrarAccesoRevision && _puedeAbrirRevision)
          FilledButton.icon(
            key: ValueKey('ver_revision_${_animal.id}'),
            onPressed: _abrirRevision,
            icon: const Icon(Icons.assignment_outlined, size: 18),
            label: Text(
              !_animal.tieneRevisionAsignada
                  ? 'Ver revisión'
                  : _animal.revisionAsignadaAlUsuario(widget.perfil.idUsuario)
                  ? 'Continuar revisión'
                  : 'Ver revisión asignada',
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF14563C),
              foregroundColor: Colors.white,
            ),
          ),

        if (_puedeAsignarResponsable)
          OutlinedButton.icon(
            key: ValueKey('asignar_responsable_${_animal.id}'),
            onPressed: _asignarResponsable,
            icon: const Icon(Icons.manage_accounts_outlined, size: 18),
            label: Text(
              _animal.tieneRevisionAsignada
                  ? 'Reasignar responsable'
                  : 'Asignar responsable',
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF594434),
            ),
          ),

        if (_puedeConsultarHistorial)
          OutlinedButton.icon(
            key: ValueKey('historial_ficha_${_animal.id}'),
            onPressed: _ocupado ? null : _abrirHistorialFicha,
            icon: const Icon(Icons.history),
            label: const Text('Historial de la ficha'),
          ),

        if (_puedeCambiarFotografia && !widget.mostrarAccesoRevision)
          OutlinedButton.icon(
            key: ValueKey('cambiar_fotografia_${_animal.id}'),
            onPressed: _ocupado ? null : _cambiarFotografia,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Cambiar fotografía'),
          ),

        if (_puedeReabrir)
          FilledButton.icon(
            key: ValueKey('reabrir_ficha_${_animal.id}'),
            onPressed: _reabrirFicha,
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('Reabrir ficha'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF14563C),
              foregroundColor: Colors.white,
            ),
          ),

        if (_puedeDecidir)
          FilledButton.icon(
            key: ValueKey('decision_administrativa_${_animal.id}'),
            onPressed: _tomarDecision,
            icon: const Icon(Icons.gavel_rounded, size: 18),
            label: const Text('Tomar decisión'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF594434),
              foregroundColor: Colors.white,
            ),
          ),

        if (_puedeRecomendar &&
            (!_esPersonalAutorizado || !widget.mostrarAccesoRevision))
          FilledButton.icon(
            key: ValueKey('emitir_recomendacion_${_animal.id}'),
            onPressed: _emitirRecomendacion,
            icon: const Icon(Icons.assignment_turned_in_outlined, size: 18),
            label: Text(
              _esPersonalAutorizado
                  ? 'Continuar revisión'
                  : 'Emitir recomendación',
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF6B21A8),
              foregroundColor: Colors.white,
            ),
          ),

        if (_puedeVerificar &&
            (!_esPersonalAutorizado ||
                (!widget.mostrarAccesoRevision && !_puedeRecomendar)))
          FilledButton.icon(
            key: ValueKey('verificar_fisicamente_${_animal.id}'),
            onPressed: _verificarFisicamente,
            icon: const Icon(Icons.fact_check_outlined, size: 18),
            label: Text(
              _esPersonalAutorizado
                  ? 'Verificar desde revisión'
                  : 'Verificar físicamente',
            ),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF14563C),
              foregroundColor: Colors.white,
            ),
          ),

        if (_puedeEditar)
          OutlinedButton.icon(
            key: ValueKey('editar_ficha_${_animal.id}'),
            onPressed: _editarFicha,
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Editar ficha'),
          ),

        if (_puedeTomar)
          FilledButton.icon(
            key: ValueKey('tomar_revision_${_animal.id}'),
            onPressed: _tomarRevision,
            icon: const Icon(Icons.assignment_ind_outlined, size: 18),
            label: const Text('Tomar revisión'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF795548),
              foregroundColor: Colors.white,
            ),
          ),

        if (_puedeAsignarse)
          OutlinedButton.icon(
            key: ValueKey('asignarme_revision_${_animal.id}'),
            onPressed: _asignarmeRevision,
            icon: const Icon(Icons.swap_horiz_rounded, size: 18),
            label: const Text('Asignarme'),
          ),

        if (_puedeLiberar)
          OutlinedButton.icon(
            key: ValueKey('liberar_revision_${_animal.id}'),
            onPressed: _liberarRevision,
            icon: const Icon(Icons.person_remove_outlined, size: 18),
            label: const Text('Liberar'),
          ),
      ],
    );
  }
}

// ====================================================
// DIALOGO REUTILIZABLE PARA SOLICITAR JUSTIFICACIONES
// ====================================================

class _DialogoMotivoRevision extends StatefulWidget {
  final String titulo;
  final String descripcion;
  final String textoConfirmacion;

  const _DialogoMotivoRevision({
    required this.titulo,
    required this.descripcion,
    required this.textoConfirmacion,
  });

  @override
  State<_DialogoMotivoRevision> createState() => _DialogoMotivoRevisionEstado();
}

class _DialogoMotivoRevisionEstado extends State<_DialogoMotivoRevision> {
  final _formulario = GlobalKey<FormState>();

  final _controlador = TextEditingController();

  @override
  void dispose() {
    _controlador.dispose();
    super.dispose();
  }

  void _confirmar() {
    if (_formulario.currentState?.validate() != true) {
      return;
    }

    Navigator.of(context).pop(_controlador.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.titulo),
      content: SingleChildScrollView(
        child: Form(
          key: _formulario,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.descripcion),

              const SizedBox(height: 18),

              TextFormField(
                controller: _controlador,
                minLines: 3,
                maxLines: 5,
                maxLength: 500,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Motivo obligatorio',
                  hintText: 'Describe el motivo de esta operación',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(),
                ),
                validator: (valor) {
                  if (valor == null || valor.trim().isEmpty) {
                    return 'Debes ingresar un motivo.';
                  }

                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop();
          },
          child: const Text('Cancelar'),
        ),

        FilledButton(
          onPressed: _confirmar,
          child: Text(widget.textoConfirmacion),
        ),
      ],
    );
  }
}
