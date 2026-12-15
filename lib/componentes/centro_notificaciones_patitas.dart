import 'package:flutter/material.dart';

import '../servicios/servicio_notificaciones.dart';
import '../tema/tema_patitas.dart';
import 'componentes_autenticacion_patitas.dart';

enum _FiltroAvisos { todas, noLeidas, leidas }

/// Centro personal de avisos. Las operaciones de escritura se delegan a las RPC.
class CentroNotificacionesPatitas extends StatefulWidget {
  const CentroNotificacionesPatitas({super.key});

  @override
  State<CentroNotificacionesPatitas> createState() =>
      _CentroNotificacionesPatitasEstado();
}

class _CentroNotificacionesPatitasEstado
    extends State<CentroNotificacionesPatitas> {
  static const _verde = TemaPatitas.colorVerdeEsmeralda;
  static const _marron = TemaPatitas.colorMarronOscuro;
  static const _rojo = Color(0xFFB42318);
  static const _naranja = Color(0xFFB84A05);
  static const _azul = Color(0xFF145B93);
  late Stream<List<Map<String, dynamic>>> _flujo;
  _FiltroAvisos _filtro = _FiltroAvisos.todas;
  bool _ocupado = false;
  bool _errorOperacion = false;
  String? _mensaje;

  @override
  void initState() {
    super.initState();
    _flujo = ServicioNotificaciones.escucharNotificacionesPropias();
  }

  void _recargar() {
    setState(() {
      _mensaje = null;
      _errorOperacion = false;
      _flujo = ServicioNotificaciones.escucharNotificacionesPropias();
    });
  }

  Future<void> _ejecutar(Future<String> Function() operacion) async {
    if (_ocupado) return;
    setState(() {
      _ocupado = true;
      _mensaje = null;
      _errorOperacion = false;
    });
    try {
      final mensaje = await operacion();
      if (!mounted) return;
      setState(() {
        _mensaje = mensaje;
        // Consultar nuevamente tras la respuesta del servidor, sin depender
        // exclusivamente del momento de llegada del evento Realtime.
        _flujo = ServicioNotificaciones.escucharNotificacionesPropias();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorOperacion = true;
        _mensaje = 'No se pudo completar la operación. Actualiza la lista e inténtalo nuevamente.';
      });
    } finally {
      if (mounted) {
        setState(() => _ocupado = false);
      }
    }
  }

  Future<void> _marcar(String id) => _ejecutar(() async {
    final resultado = await ServicioNotificaciones.marcarComoLeida(id);
    return resultado
        ? 'Notificación marcada como leída.'
        : 'No se actualizó la notificación. Se consultó nuevamente la lista.';
  });

  Future<void> _marcarTodas() => _ejecutar(() async {
    final cantidad = await ServicioNotificaciones.marcarTodasComoLeidas();
    return 'Notificaciones marcadas como leídas: $cantidad.';
  });

  Future<void> _confirmarEliminacion({String? id}) async {
    if (_ocupado) return;
    setState(() => _ocupado = true);
    final masiva = id == null;
    final aceptar = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        icon: const Icon(Icons.delete_outline, color: _rojo, size: 36),
        title: Text(
          masiva
              ? '¿Eliminar notificaciones leídas?'
              : '¿Eliminar esta notificación?',
          textAlign: TextAlign.center,
          style: const TextStyle(color: _marron, fontWeight: FontWeight.w800),
        ),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              masiva
                  ? 'Se retirarán todas las notificaciones leídas disponibles de tu centro de notificaciones.'
                  : 'Se retirará esta notificación leída de tu centro de notificaciones.',
            ),
            const SizedBox(height: 12),
            _aviso(
              'Las notificaciones no leídas permanecerán disponibles.',
              _azul,
              const Color(0xFFE4F2FC),
            ),
            const SizedBox(height: 8),
            _aviso(
              'Esta acción no afecta a los registros asociados.',
              _marron,
              TemaPatitas.colorDuraznoClaro,
            ),
          ],
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(contexto).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: _rojo,
              foregroundColor: Colors.white,
              minimumSize: const Size(64, 48),
            ),
            onPressed: () => Navigator.of(contexto).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _ocupado = false);
    if (aceptar != true) return;
    await _ejecutar(() async {
      if (id == null) {
        final cantidad =
            await ServicioNotificaciones.eliminarNotificacionesLeidas();
        return 'Notificaciones retiradas: $cantidad.';
      }
      final retirada = await ServicioNotificaciones.eliminarNotificacionLeida(
        id,
      );
      return retirada
          ? 'Notificación retirada.'
          : 'No se retiró la notificación. Se consultó nuevamente la lista.';
    });
  }

  static Widget _aviso(String texto, Color color, Color fondo) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: fondo,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, color: color, size: 22),
        const SizedBox(width: 8),
        Expanded(
          child: Text(texto, style: TextStyle(color: color)),
        ),
      ],
    ),
  );

  String _fecha(Object? valor) {
    final fecha = DateTime.tryParse(valor?.toString() ?? '')?.toLocal();
    if (fecha == null) return 'Fecha no disponible';
    const meses = [
      'ene.',
      'feb.',
      'mar.',
      'abr.',
      'may.',
      'jun.',
      'jul.',
      'ago.',
      'sep.',
      'oct.',
      'nov.',
      'dic.',
    ];
    final hora = fecha.hour.toString().padLeft(2, '0');
    final minuto = fecha.minute.toString().padLeft(2, '0');
    return '${fecha.day} ${meses[fecha.month - 1]} ${fecha.year} · $hora:$minuto';
  }

  (IconData, Color, Color) _categoria(Map<String, dynamic> fila) {
    final titulo = (fila['titulo']?.toString() ?? '').toLowerCase();
    bool referencia(String campo) =>
        (fila[campo]?.toString().trim() ?? '').isNotEmpty;
    if (referencia('id_incidencia') || titulo.contains('incidencia')) {
      return (
        Icons.medical_services_outlined,
        _naranja,
        TemaPatitas.colorDuraznoClaro,
      );
    }
    if (referencia('id_avistamiento') || titulo.contains('avistamiento')) {
      return (Icons.pets, _verde, TemaPatitas.colorVerdeClaro);
    }
    if (titulo.contains('vacun') || titulo.contains('sanitari')) {
      return (Icons.health_and_safety_outlined, _azul, const Color(0xFFE4F2FC));
    }
    if (referencia('id_animal')) {
      return (
        Icons.assignment_outlined,
        const Color(0xFF6B348E),
        const Color(0xFFF2E7FA),
      );
    }

    if (titulo.contains('nombramiento') ||
        titulo.contains('administrativ') ||
        titulo.contains('gobernanza')) {
      return (
        Icons.assignment_outlined,
        const Color(0xFF6B348E),
        const Color(0xFFF2E7FA),
      );
    }
    return (
      Icons.notifications_none,
      TemaPatitas.colorTextoSecundario,
      const Color(0xFFF0F1F2),
    );
  }

  Widget _encabezado(int? total, int? noLeidas) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.notifications_outlined, color: _naranja, size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Notificaciones',
                  style: TextStyle(
                    color: _marron,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (noLeidas != null)
                  Text(
                    noLeidas == 0
                        ? 'No tienes notificaciones sin leer'
                        : noLeidas == 1
                        ? 'Tienes 1 notificación sin leer'
                        : 'Tienes $noLeidas notificaciones sin leer',
                    style: const TextStyle(
                      color: TemaPatitas.colorTextoSecundario,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cerrar notificaciones',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      if (total != null && total > 0 && noLeidas != null) ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _chip(_FiltroAvisos.todas, 'Todas ($total)'),
            _chip(_FiltroAvisos.noLeidas, 'No leídas ($noLeidas)'),
            _chip(_FiltroAvisos.leidas, 'Leídas (${total - noLeidas})'),
          ],
        ),
      ],
      const SizedBox(height: 8),
    ],
  );

  Widget _chip(_FiltroAvisos filtro, String texto) => ChoiceChip(
    label: Text(
      texto,
      style: TextStyle(
        color: _filtro == filtro ? Colors.white : _verde,
        fontWeight: FontWeight.w600,
      ),
    ),
    selected: _filtro == filtro,
    selectedColor: _verde,
    checkmarkColor: Colors.white,
    onSelected: _ocupado ? null : (_) => setState(() => _filtro = filtro),
  );

  Widget _tarjeta(Map<String, dynamic> fila) {
    final leida = fila['leida'] == true;
    final id = fila['id_notificacion']?.toString().trim() ?? '';
    final (icono, color, fondo) = _categoria(fila);
    final titulo = fila['titulo']?.toString() ?? 'Notificación';
    final mensaje = fila['mensaje']?.toString() ?? '';
    final estadoColor = leida ? _verde : _azul;
    final puedeActuar = !_ocupado && id.isNotEmpty;
    return Padding(
      key: ValueKey('not_tarjeta_$id'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: leida ? Colors.white : const Color(0xFFF0F8FF),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: leida
                ? TemaPatitas.colorBordeCampo
                : const Color(0xFF96C9ED),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: !leida && puedeActuar ? () => _marcar(id) : null,
                borderRadius: BorderRadius.circular(8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: fondo,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icono, color: color, size: 24),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            titulo,
                            style: const TextStyle(
                              color: _marron,
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: leida
                                  ? TemaPatitas.colorVerdeClaro
                                  : const Color(0xFFD7EDFC),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              leida ? '✓ Leída' : '● No leída',
                              style: TextStyle(
                                color: estadoColor,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (mensaje.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              mensaje,
                              style: const TextStyle(
                                color: TemaPatitas.colorTextoPrincipal,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.calendar_today_outlined,
                                color: _naranja,
                                size: 17,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _fecha(fila['fecha_envio']),
                                  style: const TextStyle(
                                    color: TemaPatitas.colorTextoSecundario,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              if (leida)
                                IconButton(
                                  key: ValueKey('not_eliminar_$id'),
                                  tooltip: 'Eliminar notificación',
                                  constraints: const BoxConstraints(
                                    minWidth: 48,
                                    minHeight: 48,
                                  ),
                                  onPressed: puedeActuar
                                      ? () => _confirmarEliminacion(id: id)
                                      : null,
                                  color: _rojo,
                                  icon: const Icon(Icons.delete_outline),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (!leida) ...[
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: ValueKey('not_marcar_$id'),
                    style: TextButton.styleFrom(
                      foregroundColor: _verde,
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: puedeActuar ? () => _marcar(id) : null,
                    icon: const Icon(Icons.check),
                    label: const Text(
                      'Marcar como leída',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _vacio(bool sinAvisos) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 8),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sinAvisos)
          Image.asset(
            'assets/imagenes/ilustracion_perro_gato.png',
            height: 128,
            fit: BoxFit.contain,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) =>
                const Icon(Icons.pets, size: 64, color: _verde),
          )
        else
          const Icon(Icons.notifications_none, color: _verde, size: 54),
        const SizedBox(height: 12),
        Text(
          sinAvisos
              ? '¡Estás al día!'
              : _filtro == _FiltroAvisos.noLeidas
              ? 'No tienes notificaciones sin leer'
              : 'No tienes notificaciones leídas',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 20,
            color: _marron,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          sinAvisos
              ? 'No tienes notificaciones por el momento.'
              : 'Puedes consultar los demás avisos cambiando el filtro.',
          textAlign: TextAlign.center,
        ),
        if (sinAvisos) ...[
          const SizedBox(height: 12),
          _aviso(
            'Te avisaremos cuando haya novedades importantes.',
            _verde,
            TemaPatitas.colorVerdeClaro,
          ),
        ],
      ],
    ),
  );

  Widget _acciones(int? noLeidas, int? leidas) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (_ocupado)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 5),
          child: Text('Acción en curso…', textAlign: TextAlign.center),
        ),
      if (_mensaje != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _aviso(
            _mensaje!,
            _errorOperacion ? _rojo : _verde,
            _errorOperacion
                ? const Color(0xFFFDECEA)
                : TemaPatitas.colorVerdeClaro,
          ),
        ),
      if (_errorOperacion)
        TextButton(
          onPressed: _ocupado ? null : _recargar,
          child: const Text('Actualizar lista'),
        ),
      if (noLeidas != null && leidas != null && noLeidas + leidas > 0) ...[
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: _verde,
            minimumSize: const Size(48, 48),
            side: const BorderSide(color: _verde),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: !_ocupado && noLeidas > 0 ? _marcarTodas : null,
          child: const Text(
            'Marcar todas como leídas',
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 6),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: _rojo,
            minimumSize: const Size(48, 48),
            side: BorderSide(
              color: leidas > 0 && !_ocupado ? _rojo : TemaPatitas.colorBorde,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: !_ocupado && leidas > 0
              ? () => _confirmarEliminacion()
              : null,
          child: const Text(
            'Eliminar notificaciones leídas',
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 8),
      ],
      FilledButton(
        style: estiloBotonPrimarioNaranja(),
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cerrar'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.white,
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(26),
      side: const BorderSide(color: TemaPatitas.colorBordeCampo),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 540),
      child: LayoutBuilder(
        builder: (context, limites) {
          final alto = limites.maxHeight.clamp(0.0, 780.0).toDouble();
          final compacto =
              alto < 680 || MediaQuery.textScalerOf(context).scale(14) > 18;
          return SizedBox(
            width: double.maxFinite,
            height: alto,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: StreamBuilder<List<Map<String, dynamic>>>(
                stream: _flujo,
                builder: (context, snapshot) {
                  final disponible =
                      !snapshot.hasError &&
                      snapshot.connectionState != ConnectionState.waiting &&
                      snapshot.hasData;
                  final todas = disponible
                      ? snapshot.data!
                      : <Map<String, dynamic>>[];
                  final noLeidas = todas
                      .where((fila) => fila['leida'] != true)
                      .length;
                  final leidas = todas.length - noLeidas;
                  final visibles = todas
                      .where(
                        (fila) => switch (_filtro) {
                          _FiltroAvisos.todas => true,
                          _FiltroAvisos.noLeidas => fila['leida'] != true,
                          _FiltroAvisos.leidas => fila['leida'] == true,
                        },
                      )
                      .toList();
                  final encabezado = _encabezado(
                    disponible ? todas.length : null,
                    disponible ? noLeidas : null,
                  );
                  final acciones = _acciones(
                    disponible ? noLeidas : null,
                    disponible ? leidas : null,
                  );
                  Widget? estado;
                  if (snapshot.hasError) {
                    estado = Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text(
                            'No se pudieron cargar las notificaciones.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                        OutlinedButton(
                          onPressed: _ocupado ? null : _recargar,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    );
                  } else if (!disponible) {
                    estado = const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  } else if (visibles.isEmpty) {
                    estado = _vacio(todas.isEmpty);
                  }
                  if (compacto) {
                    // En altura reducida o texto ampliado, todo se puede desplazar.
                    // Los controles globales se mantienen al principio para no
                    // obligar a recorrer una lista extensa antes de limpiar avisos.
                    return ListView.builder(
                      key: const ValueKey('not_lista_compacta'),
                      itemCount: 3 + (estado == null ? visibles.length : 1),
                      itemBuilder: (context, i) {
                        if (i == 0) return encabezado;
                        if (i == 1) return acciones;
                        if (i == 2) return const SizedBox(height: 12);
                        return estado ?? _tarjeta(visibles[i - 3]);
                      },
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      encabezado,
                      Expanded(
                        child: estado != null
                            ? SingleChildScrollView(child: estado)
                            : ListView.builder(
                                key: const ValueKey('not_lista_tarjetas'),
                                itemCount: visibles.length,
                                itemBuilder: (context, i) =>
                                    _tarjeta(visibles[i]),
                              ),
                      ),
                      const SizedBox(height: 8),
                      acciones,
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    ),
  );
}
