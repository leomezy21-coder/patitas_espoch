import 'package:flutter/material.dart';

import '../modelos/usuario_administracion_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_gobernanza.dart';
import '../servicios/servicio_roles.dart';
import '../tema/tema_patitas.dart';

class PantallaGobernanza extends StatefulWidget {
  final UsuarioAdministracionModelo? objetivo;
  final ServicioGobernanza servicio;
  final String? idAdministrador;
  final Future<void> Function()? alRevisarPerfil;
  const PantallaGobernanza({
    super.key,
    this.objetivo,
    this.servicio = const ServicioGobernanza(),
    this.idAdministrador,
    this.alRevisarPerfil,
  });

  @override
  State<PantallaGobernanza> createState() => _PantallaGobernanzaEstado();
}

class _PantallaGobernanzaEstado extends State<PantallaGobernanza> {
  Map<String, dynamic>? _datos;
  bool _ocupado = false;
  String? _error;
  String? _aviso;
  int _pagina = 0;
  UsuarioAdministracionModelo? _objetivoActual;

  @override
  void initState() {
    super.initState();
    _cargar();
  }

  Future<void> _cargar({int? pagina}) async {
    if (_ocupado) return;
    final destino = pagina ?? _pagina;
    setState(() {
      _ocupado = true;
      _error = null;
      _datos = null;
      _objetivoActual = null;
    });
    try {
      final datos = await widget.servicio.consultar(pagina: destino);
      UsuarioAdministracionModelo? objetivoActual;
      final objetivoInicial = widget.objetivo;
      if (datos['es_administrador'] == true && objetivoInicial != null) {
        // Nunca ofrecer acciones usando una asignacion de roles antigua.
        try {
          final usuarios = await ServicioRoles.proveedor.listar(
            busqueda: objetivoInicial.correo,
          );
          for (final usuario in usuarios) {
            if (usuario.idUsuario == objetivoInicial.idUsuario &&
                usuario.activo &&
                usuario.tieneDatosMultirrol) {
              objetivoActual = usuario;
              break;
            }
          }
        } catch (_) {
          // Conserva la consulta del historial; bloquea acciones sin verificar.
        }
      }
      if (!mounted) return;
      setState(() {
        _datos = datos;
        _pagina = destino;
        _objetivoActual = objetivoActual;
      });
    } catch (e) {
      if (mounted) setState(() => _error = ServicioGobernanza.mensajeError(e));
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Future<void> _operar(Future<String> Function() accion) async {
    if (_ocupado) return;
    setState(() {
      _ocupado = true;
      _aviso = null;
      _error = null;
    });
    String aviso;
    try {
      aviso = await accion();
    } catch (e) {
      aviso = ServicioGobernanza.mensajeError(e);
    }
    if (!mounted) return;
    setState(() {
      _ocupado = false;
      _aviso = aviso;
    });
    await _cargar(pagina: 0);
  }

  Future<bool> _confirmar(String titulo, String texto) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(titulo),
          content: Text(texto),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Confirmar'),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _crear(UsuarioAdministracionModelo objetivo) async {
    final tipo = objetivo.rolesAsignados.contains(RolUsuario.administrador)
        ? 'destitucion'
        : 'nombramiento';
    final motivo = await showDialog<String>(
      context: context,
      builder: (_) => _DialogoMotivo(
        titulo: 'Solicitar ${_tipo(tipo)}',
        texto:
            'Cuenta: ${objetivo.correo}\nLos roles actuales se conservan hasta una decisión ejecutada.',
      ),
    );
    if (!mounted || motivo == null) return;
    await _operar(() async {
      await widget.servicio.crear(
        afectado: objetivo.idUsuario,
        tipo: tipo,
        motivo: motivo,
      );
      return 'Solicitud registrada. Consulta el estado y los plazos.';
    });
  }

  Future<void> _individual({
    required String tipo,
    required String afectado,
    required String nombre,
  }) async {
    if (_ocupado) return;
    final renuncia = tipo == 'renuncia';
    final datos = await showDialog<({String motivo, String contrasena})>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DialogoIdentidad(renuncia: renuncia, nombre: nombre),
    );
    if (!mounted || datos == null || _ocupado) return;
    final referencia = ServicioGobernanza.nuevoIdOperacion();
    if (renuncia) {
      setState(() {
        _ocupado = true;
        _aviso = null;
        _error = null;
      });
      String mensaje;
      try {
        await widget.servicio.ejecutarIndividual(
          idOperacion: referencia,
          afectado: afectado,
          tipo: tipo,
          motivo: datos.motivo,
          contrasena: datos.contrasena,
        );
        mensaje = 'Renuncia ejecutada. Se conservan tus demás roles.';
      } catch (error) {
        mensaje =
            '${ServicioGobernanza.mensajeError(error)} Referencia: $referencia';
      }
      if (!mounted) return;
      setState(() => _ocupado = false);
      // Incluso ante una respuesta incierta, volver a verificar el perfil.
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mensaje)));
      final revisar = widget.alRevisarPerfil;
      if (revisar != null) {
        await revisar();
        return;
      }
      Navigator.of(context).pop(true);
      return;
    }
    await _operar(() async {
      try {
        await widget.servicio.ejecutarIndividual(
          idOperacion: referencia,
          afectado: afectado,
          tipo: tipo,
          motivo: datos.motivo,
          contrasena: datos.contrasena,
        );
        return 'Nombramiento ejecutado. El usuario conserva sus roles anteriores.';
      } catch (error) {
        return '${ServicioGobernanza.mensajeError(error)} Referencia: $referencia';
      }
    });
  }

  Future<void> _votar(String id, String voto) async {
    final etiqueta = voto == 'a_favor' ? 'a favor' : 'en contra';
    if (!await _confirmar(
      'Votar $etiqueta',
      'Tu voto es definitivo y no podrá modificarse.',
    )) {
      return;
    }
    if (!mounted) return;
    await _operar(() async {
      final estado = await widget.servicio.votar(id, voto);
      return estado == 'cerrada'
          ? 'La solicitud ya no está abierta.'
          : 'Voto registrado. Estado: ${_estado(estado)}.';
    });
  }

  Future<void> _oponerse(String id) async {
    if (!await _confirmar(
      'Oponerse a la destitución',
      'Se rechazará esta solicitud y conservarás tus roles.',
    )) {
      return;
    }
    if (!mounted) return;
    await _operar(
      () async => await widget.servicio.oponerse(id)
          ? 'Oposición registrada.'
          : 'La solicitud ya no está disponible.',
    );
  }

  static String _tipo(Object? v) => switch (v) {
    'nombramiento' => 'nombramiento',
    'destitucion' => 'destitución',
    'renuncia' => 'renuncia',
    _ => 'solicitud administrativa',
  };
  static String _estado(Object? v) => switch (v) {
    'pendiente' => 'Pendiente',
    'aprobada' => 'Aprobada, pendiente de ejecución',
    'ejecutada' => 'Ejecutada',
    'rechazada' => 'Rechazada',
    'cancelada' => 'Cancelada',
    'expirada' => 'Expirada',
    _ => 'Consultar estado',
  };
  static String _fecha(Object? valor) {
    if (valor is! String) return 'Por confirmar';
    final fecha = DateTime.tryParse(valor);
    if (fecha == null) return 'Por confirmar';
    final ec = fecha.toUtc().subtract(const Duration(hours: 5));
    String d(int v) => v.toString().padLeft(2, '0');
    return '${d(ec.day)}/${d(ec.month)}/${ec.year} ${d(ec.hour)}:${d(ec.minute)}:${d(ec.second)} (Ecuador)';
  }

  Widget _avisoVisual(
    String mensaje,
    IconData icono,
    Color fondo,
    Color tinta, {
    Key? key,
  }) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: fondo,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icono, color: tinta, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            mensaje,
            key: key,
            style: TextStyle(color: tinta),
          ),
        ),
      ],
    ),
  );

  Widget _tarjeta(Map<String, dynamic> s) {
    final id = s['id_solicitud'];
    final abierta = s['estado'] == 'pendiente' || s['estado'] == 'aprobada';
    final (fondo, tinta, icono) = switch (s['estado']) {
      'ejecutada' => (
        const Color(0xFFDFEDE0),
        const Color(0xFF256449),
        Icons.check_circle_outline,
      ),
      'pendiente' => (
        const Color(0xFFFFE8C8),
        const Color(0xFF85461F),
        Icons.schedule,
      ),
      'aprobada' => (
        const Color(0xFFDDEAF5),
        const Color(0xFF315B80),
        Icons.fact_check_outlined,
      ),
      'rechazada' => (
        const Color(0xFFFBE2D9),
        const Color(0xFF8E302B),
        Icons.cancel_outlined,
      ),
      _ => (
        const Color(0xFFEEEAE4),
        const Color(0xFF615A50),
        Icons.info_outline,
      ),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      elevation: 1,
      shadowColor: const Color(0x185A4028),
      color: const Color(0xFFFFFAF1),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE7D3BB)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: fondo,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icono, color: tinta, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _tipo(s['tipo']).toUpperCase(),
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: TemaPatitas.colorMarronOscuro,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: fondo,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _estado(s['estado']),
                          style: TextStyle(
                            color: tinta,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 22, color: Color(0xFFE7D3BB)),
            Text('Solicitante: ${s['solicitante'] ?? 'Sin nombre registrado'}'),
            const SizedBox(height: 4),
            Text(
              'Persona afectada: ${s['afectado'] ?? 'Sin nombre registrado'}',
            ),
            const SizedBox(height: 10),
            Text('Motivo: ${s['motivo'] ?? 'No disponible'}'),
            const SizedBox(height: 10),
            Text('Creación: ${_fecha(s['fecha_creacion'])}'),
            if (s['mecanismo'] == 'oposicion_12h' ||
                s['mecanismo'] == 'votacion') ...[
              Text('Inicio: ${_fecha(s['fecha_inicio_plazo'])}'),
              Text('Límite: ${_fecha(s['fecha_limite'])}'),
              if (abierta && s['fecha_inicio_plazo'] == null)
                const Text('Esperando avisos obligatorios.'),
            ],
            if (s['mecanismo'] == 'votacion') ...[
              Text(
                'A favor: ${s['votos_a_favor']} / ${s['votos_requeridos']} requeridos',
              ),
              Text(
                'En contra: ${s['votos_en_contra']} · Electores: ${s['total_electores']}',
              ),
              if (s['mi_voto'] != null)
                Text(
                  'Tu voto: ${s['mi_voto'] == 'a_favor' ? 'A favor' : 'En contra'}',
                ),
            ],
            if (s['motivo_resolucion'] != null) ...[
              const SizedBox(height: 8),
              Text('Resultado: ${s['motivo_resolucion']}'),
            ],
            if (s['fecha_ejecucion'] != null) ...[
              const SizedBox(height: 4),
              Text('Ejecutada: ${_fecha(s['fecha_ejecucion'])}'),
            ],
            if (id is String && s['puede_votar'] == true)
              Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    onPressed: _ocupado ? null : () => _votar(id, 'a_favor'),
                    child: const Text('A favor'),
                  ),
                  OutlinedButton(
                    onPressed: _ocupado ? null : () => _votar(id, 'en_contra'),
                    child: const Text('En contra'),
                  ),
                ],
              ),
            if (id is String && s['puede_oponerse'] == true)
              OutlinedButton(
                onPressed: _ocupado ? null : () => _oponerse(id),
                child: const Text('Oponerme'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final datos = _datos;
    final objetivo = _objetivoActual;
    final filas = datos?['solicitudes'] as List? ?? const [];
    final total = datos?['total_administradores'];
    final admin = datos?['es_administrador'] == true;
    final abierta = datos?['solicitud_abierta'] != null;
    final colectivo = total is int && total >= 2;
    return PopScope(
      canPop: !_ocupado,
      child: Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          title: const Text('Solicitudes administrativas'),
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: TemaPatitas.colorMarronOscuro,
          actions: [
            IconButton(
              tooltip: 'Actualizar solicitudes',
              onPressed: _ocupado ? null : () => _cargar(),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.asset(
                'assets/imagenes/fondo_autenticacion.png',
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, error, traza) => const SizedBox.shrink(),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 600),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: const BoxDecoration(
                              color: Color(0xFFFFDFB8),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.fact_check_outlined,
                              color: Color(0xFFB64D0C),
                            ),
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Gobernanza administrativa',
                                  style: TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                    color: TemaPatitas.colorMarronOscuro,
                                  ),
                                ),
                                Text(
                                  'Consulta y gestiona las decisiones del equipo.',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      if (_aviso != null)
                        _avisoVisual(
                          _aviso!,
                          Icons.info_outline,
                          const Color(0xFFE5F0E8),
                          const Color(0xFF195D46),
                          key: const ValueKey('aviso_gobernanza'),
                        ),
                      if (_ocupado) const LinearProgressIndicator(),
                      if (_error != null) ...[
                        Text(_error!),
                        TextButton(
                          onPressed: _ocupado ? null : () => _cargar(),
                          child: const Text('Reintentar'),
                        ),
                      ],
                      if (datos != null) ...[
                        if (admin)
                          _avisoVisual(
                            'Administradores activos: $total',
                            Icons.admin_panel_settings_outlined,
                            const Color(0xFFE1EAF3),
                            const Color(0xFF315B80),
                          ),
                        if (abierta)
                          _avisoVisual(
                            'Existe una solicitud abierta. Espera su resolución.',
                            Icons.schedule,
                            const Color(0xFFFFE8C8),
                            const Color(0xFF85461F),
                          ),
                        if (admin &&
                            widget.objetivo == null &&
                            widget.idAdministrador != null) ...[
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF0DF),
                              border: Border.all(
                                color: const Color(0xFFE9C7A7),
                              ),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text(
                                  'Mi rol administrativo',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF71350E),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                if (!colectivo)
                                  const Text(
                                    'El último administrador activo no puede renunciar.',
                                  )
                                else if (abierta)
                                  const Text(
                                    'Podrás renunciar cuando se resuelva la solicitud abierta.',
                                  )
                                else
                                  const Text(
                                    'Conservarás tus otros roles y volverás a Usuario General.',
                                  ),
                                const SizedBox(height: 12),
                                FilledButton.icon(
                                  key: const ValueKey(
                                    'renunciar_administrador',
                                  ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF963D2A),
                                    foregroundColor: Colors.white,
                                    disabledBackgroundColor: const Color(
                                      0xFFEDE4DA,
                                    ),
                                    disabledForegroundColor: const Color(
                                      0xFF76675B,
                                    ),
                                    minimumSize: const Size(0, 46),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  onPressed: colectivo && !abierta && !_ocupado
                                      ? () => _individual(
                                          tipo: 'renuncia',
                                          afectado: widget.idAdministrador!,
                                          nombre: 'Tu cuenta',
                                        )
                                      : null,
                                  icon: Icon(
                                    colectivo && !abierta
                                        ? Icons.exit_to_app
                                        : Icons.lock_outline,
                                  ),
                                  label: Text(
                                    colectivo && !abierta
                                        ? 'Renunciar al rol de administrador'
                                        : 'Renuncia no disponible',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        if (admin &&
                            widget.objetivo != null &&
                            objetivo == null)
                          _avisoVisual(
                            'No se pudieron verificar los roles de la cuenta. Actualiza antes de continuar.',
                            Icons.warning_amber_rounded,
                            const Color(0xFFFFF0DD),
                            const Color(0xFF85461F),
                          ),
                        if (objetivo != null && admin)
                          Card(
                            color: const Color(0xFFF1F5F9),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: const BorderSide(color: Color(0xFFB7CADC)),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    objetivo.nombreVisible,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Text(objetivo.correo),
                                  if (colectivo)
                                    FilledButton(
                                      onPressed: !abierta && !_ocupado
                                          ? () => _crear(objetivo)
                                          : null,
                                      child: Text(
                                        objetivo.rolesAsignados.contains(
                                              RolUsuario.administrador,
                                            )
                                            ? 'Solicitar destitución'
                                            : 'Solicitar nombramiento',
                                      ),
                                    )
                                  else if (total == 1 &&
                                      !objetivo.rolesAsignados.contains(
                                        RolUsuario.administrador,
                                      )) ...[
                                    const Text(
                                      'Como administrador único puedes nombrar a otro mediante verificación de identidad.',
                                    ),
                                    FilledButton(
                                      key: const ValueKey(
                                        'nombramiento_administrador_unico',
                                      ),
                                      onPressed: !abierta && !_ocupado
                                          ? () => _individual(
                                              tipo: 'nombramiento',
                                              afectado: objetivo.idUsuario,
                                              nombre: objetivo.correo,
                                            )
                                          : null,
                                      child: const Text(
                                        'Nombrar administrador',
                                      ),
                                    ),
                                  ] else
                                    const Text(
                                      'No hay un procedimiento disponible para esta cuenta.',
                                    ),
                                ],
                              ),
                            ),
                          ),
                        const SizedBox(height: 20),
                        const Text(
                          'Solicitudes e historial',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 20,
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (filas.isEmpty)
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: Text('No hay solicitudes en esta página.'),
                          ),
                        for (final fila in filas)
                          if (fila is Map)
                            _tarjeta(Map<String, dynamic>.from(fila)),
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            TextButton(
                              onPressed: _ocupado || _pagina == 0
                                  ? null
                                  : () => _cargar(pagina: _pagina - 1),
                              child: const Text('Anterior'),
                            ),
                            Text('Página ${_pagina + 1}'),
                            TextButton(
                              onPressed: _ocupado || filas.length < 20
                                  ? null
                                  : () => _cargar(pagina: _pagina + 1),
                              child: const Text('Siguiente'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DialogoMotivo extends StatefulWidget {
  final String titulo;
  final String texto;
  const _DialogoMotivo({required this.titulo, required this.texto});
  @override
  State<_DialogoMotivo> createState() => _DialogoMotivoEstado();
}

class _DialogoMotivoEstado extends State<_DialogoMotivo> {
  final _motivo = TextEditingController();
  @override
  void dispose() {
    _motivo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: const Color(0xFFFFFAF1),
    title: Text(widget.titulo),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.texto),
          const SizedBox(height: 12),
          TextField(
            controller: _motivo,
            maxLength: 2000,
            minLines: 2,
            maxLines: 5,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Motivo obligatorio'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: ServicioGobernanza.normalizarMotivo(_motivo.text).isEmpty
            ? null
            : () => Navigator.pop(
                context,
                ServicioGobernanza.normalizarMotivo(_motivo.text),
              ),
        child: const Text('Confirmar solicitud'),
      ),
    ],
  );
}

class _DialogoIdentidad extends StatefulWidget {
  final bool renuncia;
  final String nombre;
  const _DialogoIdentidad({required this.renuncia, required this.nombre});
  @override
  State<_DialogoIdentidad> createState() => _DialogoIdentidadEstado();
}

class _DialogoIdentidadEstado extends State<_DialogoIdentidad> {
  final _motivo = TextEditingController();
  final _contrasena = TextEditingController();
  bool _confirmado = false;
  @override
  void dispose() {
    _contrasena.clear();
    _contrasena.dispose();
    _motivo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: const Color(0xFFFFFAF1),
    title: Text(
      widget.renuncia
          ? 'Renunciar al rol de administrador'
          : 'Nombrar administrador',
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.renuncia
                ? 'Perderás los permisos administrativos y pasarás a Usuario General. Conservarás tus otros roles.'
                : 'Se concederá el rol administrativo a ${widget.nombre}, conservando sus demás roles.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _motivo,
            maxLength: 2000,
            minLines: 2,
            maxLines: 4,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Motivo obligatorio'),
          ),
          TextField(
            controller: _contrasena,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            maxLength: 1024,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Tu contraseña actual',
              counterText: '',
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _confirmado,
            onChanged: (valor) => setState(() => _confirmado = valor ?? false),
            title: const Text('Confirmo esta operación administrativa'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed:
            !_confirmado ||
                ServicioGobernanza.normalizarMotivo(_motivo.text).isEmpty ||
                _contrasena.text.isEmpty
            ? null
            : () => Navigator.pop(context, (
                motivo: ServicioGobernanza.normalizarMotivo(_motivo.text),
                contrasena: _contrasena.text,
              )),
        child: const Text('Verificar y ejecutar'),
      ),
    ],
  );
}
