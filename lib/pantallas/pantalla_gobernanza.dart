import 'package:flutter/material.dart';

import '../modelos/usuario_administracion_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_gobernanza.dart';
import '../tema/tema_patitas.dart';

class PantallaGobernanza extends StatefulWidget {
  final UsuarioAdministracionModelo? objetivo;
  final ServicioGobernanza servicio;
  const PantallaGobernanza({
    super.key,
    this.objetivo,
    this.servicio = const ServicioGobernanza(),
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
    });
    try {
      final datos = await widget.servicio.consultar(pagina: destino);
      if (!mounted) return;
      setState(() {
        _datos = datos;
        _pagina = destino;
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

  Widget _tarjeta(Map<String, dynamic> s) {
    final id = s['id_solicitud'];
    final abierta = s['estado'] == 'pendiente' || s['estado'] == 'aprobada';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _tipo(s['tipo']).toUpperCase(),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              _estado(s['estado']),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text('Solicitante: ${s['solicitante'] ?? 'Sin nombre registrado'}'),
            Text(
              'Persona afectada: ${s['afectado'] ?? 'Sin nombre registrado'}',
            ),
            Text('Motivo: ${s['motivo'] ?? 'No disponible'}'),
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
            if (s['motivo_resolucion'] != null)
              Text('Resultado: ${s['motivo_resolucion']}'),
            if (s['fecha_ejecucion'] != null)
              Text('Ejecutada: ${_fecha(s['fecha_ejecucion'])}'),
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
    final objetivo = widget.objetivo;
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
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_aviso != null)
                    Text(_aviso!, key: const ValueKey('aviso_gobernanza')),
                  if (_ocupado) const LinearProgressIndicator(),
                  if (_error != null) ...[
                    Text(_error!),
                    TextButton(
                      onPressed: _ocupado ? null : () => _cargar(),
                      child: const Text('Reintentar'),
                    ),
                  ],
                  if (datos != null) ...[
                    if (admin) Text('Administradores activos: $total'),
                    if (abierta)
                      const Text(
                        'Existe una solicitud abierta. Espera su resolución.',
                      ),
                    if (objetivo != null && admin)
                      Card(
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
                              if (!colectivo)
                                const Text(
                                  'El procedimiento colectivo requiere dos o más administradores.',
                                ),
                              FilledButton(
                                onPressed: colectivo && !abierta && !_ocupado
                                    ? () => _crear(objetivo)
                                    : null,
                                child: Text(
                                  objetivo.rolesAsignados.contains(
                                        RolUsuario.administrador,
                                      )
                                      ? 'Solicitar destitución'
                                      : 'Solicitar nombramiento',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    const Text(
                      'Solicitudes e historial',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                      ),
                    ),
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
    title: Text(widget.titulo),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.texto),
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
        onPressed: _motivo.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _motivo.text.trim()),
        child: const Text('Confirmar solicitud'),
      ),
    ],
  );
}
