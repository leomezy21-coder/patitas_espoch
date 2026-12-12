import 'package:flutter/material.dart';

import '../modelos/avistamiento_modelo.dart';
import '../modelos/identificacion_fotografica_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_avistamientos.dart';
import '../servicios/servicio_identificacion_fotografica.dart';

class TarjetaIdentificacionFotografica extends StatefulWidget {
  final String idAvistamiento;
  final ValueChanged<AvistamientoModelo> alConfirmar;
  const TarjetaIdentificacionFotografica({
    super.key,
    required this.idAvistamiento,
    required this.alConfirmar,
  });
  @override
  State<TarjetaIdentificacionFotografica> createState() =>
      _EstadoTarjetaIdentificacion();
}

class _EstadoTarjetaIdentificacion
    extends State<TarjetaIdentificacionFotografica> {
  IdentificacionFotografica? _resultado;
  bool _ocupado = false;
  bool _dialogo = false;
  String? _error;
  @override
  void initState() {
    super.initState();
    _consultar();
  }

  Future<void> _ejecutar(Future<void> Function() accion) async {
    if (_ocupado) return;
    setState(() {
      _ocupado = true;
      _error = null;
    });
    try {
      await accion();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = ServicioIdentificacionFotografica.mensajeError(error),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _ocupado = false;
          _dialogo = false;
        });
      }
    }
  }

  Future<void> _consultar() => _ejecutar(() async {
    final resultado = await ServicioIdentificacionFotografica.proveedor
        .consultar(widget.idAvistamiento);
    if (mounted) setState(() => _resultado = resultado);
  });
  Future<void> _analizar() => _ejecutar(() async {
    setState(() => _dialogo = true);
    final enviar = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: const Text('Enviar fotografías a Gemini'),
        scrollable: true,
        content: const Text(
          'Se enviarán a Google la foto de este reporte y las fotos de las fichas activas para compararlas. En el nivel gratuito, Google puede usarlas para mejorar sus productos. Usa fotografías sin personas identificables ni información confidencial.\n\nGemini puede equivocarse. Tú debes confirmar la identificación; el análisis por sí solo no cambia el animal del reporte.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(contexto, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const Key('gemini_consentir'),
            onPressed: () => Navigator.pop(contexto, true),
            child: const Text('Aceptar y analizar'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _dialogo = false);
    if (enviar != true) return;
    final resultado = await ServicioIdentificacionFotografica.proveedor
        .analizar(widget.idAvistamiento);
    if (mounted) setState(() => _resultado = resultado);
  });
  Future<void> _confirmar(
    CandidatoFotografico candidato,
  ) => _ejecutar(() async {
    setState(() => _dialogo = true);
    final aceptar = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: const Text('Confirmar identificación'),
        scrollable: true,
        content: Text(
          '¿Confirmas que el animal de la fotografía es ${candidato.nombre}? El reporte quedará asociado a esta ficha. Se conservarán su foto, fecha y coordenadas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(contexto, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(contexto, true),
            child: const Text('Confirmar este animal'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _dialogo = false);
    if (aceptar != true) return;
    final reporte = await ServicioIdentificacionFotografica.proveedor.confirmar(
      widget.idAvistamiento,
      candidato.idCoincidencia,
    );
    ServicioAnimales.notificarCambio();
    ServicioAvistamientos.notificarCambio();
    if (!mounted) return;
    setState(
      () => _resultado = IdentificacionFotografica(
        estado: 'confirmada',
        candidatos: [candidato],
      ),
    );
    widget.alConfirmar(reporte);
  });
  Future<void> _descartar() => _ejecutar(() async {
    await ServicioIdentificacionFotografica.proveedor.descartar(
      widget.idAvistamiento,
    );
    if (mounted) {
      setState(
        () =>
            _resultado = const IdentificacionFotografica(estado: 'descartada'),
      );
    }
  });
  static const _violeta = Color(0xFF64249B);
  static const _bordeVioleta = Color(0xFFC7A9DF);
  static const _fondoVioleta = Color(0xFFF9F4FC);
  static const _marron = Color(0xFF5A240E);
  static const _texto = Color(0xFF374151);

  ButtonStyle _estiloAccion() => OutlinedButton.styleFrom(
    foregroundColor: _violeta,
    backgroundColor: const Color(0xFFF0E5FA),
    side: const BorderSide(color: _violeta),
    minimumSize: const Size(0, 48),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  );

  Widget _fotoCandidato(CandidatoFotografico candidato) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: ColoredBox(
      color: _fondoVioleta,
      child: Image.network(
        candidato.urlFotografia!,
        fit: BoxFit.contain,
        semanticLabel: 'Fotografía de la ficha de ${candidato.nombre}',
        errorBuilder: (_, error, traza) => const Center(
          child: Icon(
            Icons.broken_image_outlined,
            color: _violeta,
            size: 36,
            semanticLabel: 'No se pudo cargar la foto de la ficha. No confirmes sin revisarla.',
          ),
        ),
      ),
    ),
  );

  Widget _tarjetaCandidato(CandidatoFotografico candidato) {
    final tieneFoto = candidato.urlFotografia?.isNotEmpty ?? false;
    final texto = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Posible coincidencia',
          style: TextStyle(color: _violeta, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        Text(
          candidato.nombre,
          style: const TextStyle(
            color: _marron,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        if (!tieneFoto)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Sin foto disponible. No confirmes sin reconocer al animal.',
              style: TextStyle(color: _texto),
            ),
          ),
      ],
    );
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _bordeVioleta),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tieneFoto)
            LayoutBuilder(
              builder: (context, limites) {
                final apilar =
                    limites.maxWidth < 250 ||
                    MediaQuery.textScalerOf(context).scale(14) > 21;
                final foto = SizedBox(
                  width: apilar ? double.infinity : 96,
                  height: apilar ? 140 : 104,
                  child: _fotoCandidato(candidato),
                );
                return apilar
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [foto, const SizedBox(height: 8), texto],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          foto,
                          const SizedBox(width: 12),
                          Expanded(child: texto),
                        ],
                      );
              },
            )
          else
            texto,
          ExpansionTile(
            key: ValueKey('gemini_motivo_${candidato.idCoincidencia}'),
            title: const Text(
              'Motivo de la sugerencia',
              style: TextStyle(color: _violeta, fontWeight: FontWeight.w600),
            ),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 10),
            shape: const Border(),
            collapsedShape: const Border(),
            iconColor: _violeta,
            collapsedIconColor: _violeta,
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                candidato.explicacion,
                style: const TextStyle(color: _texto),
              ),
            ],
          ),
          FilledButton(
            key: ValueKey('gemini_confirmar_${candidato.idCoincidencia}'),
            onPressed: _ocupado ? null : () => _confirmar(candidato),
            style: FilledButton.styleFrom(
              backgroundColor: _violeta,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: const Text(
              'Revisar este candidato',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final estado = _resultado?.estado;
    final puedeAnalizar = [
      'sin_analisis',
      'error',
      'sin_coincidencias',
      'descartada',
    ].contains(estado);
    final mensaje = switch (estado) {
      'sin_analisis' =>
        'Compara la foto con las fichas registradas. La búsqueda es opcional.',
      'en_curso' =>
        'Hay un análisis en curso. Consulta el resultado antes de reintentar.',
      'error' => 'El análisis no se completó. El reporte guardado se conserva.',
      'pendiente' =>
        'Posibles coincidencias. Confirma solo si reconoces al animal.',
      'sin_coincidencias' => 'No se encontraron coincidencias visuales suficientes. Esto no demuestra que sea un animal nuevo.',
      'confirmada' => 'Identificación confirmada por ti.',
      'descartada' => 'Coincidencias descartadas. Se conserva el animal elegido al registrar el reporte.',
      _ => 'Consulta el estado de la identificación asistida.',
    };
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _fondoVioleta,
        border: Border.all(color: _bordeVioleta, width: 1.2),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Icon(Icons.auto_awesome, color: _violeta),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Identificación asistida',
                  style: TextStyle(
                    color: _marron,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                key: const Key('gemini_consultar'),
                tooltip: 'Consultar resultado del análisis',
                onPressed: _ocupado ? null : _consultar,
                color: _violeta,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(mensaje, style: const TextStyle(color: _texto)),
          if (estado == 'sin_analisis' || estado == 'pendiente') ...[
            const SizedBox(height: 6),
            const Text(
              'La IA ofrece sugerencias, no una identificación definitiva.',
              style: TextStyle(color: _violeta, fontSize: 13),
            ),
          ],
          if (_ocupado && !_dialogo)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(
                color: _violeta,
                semanticsLabel: 'Procesando identificación',
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                key: const Key('gemini_error'),
                style: const TextStyle(color: Color(0xFF9B2C20)),
              ),
            ),
          if (puedeAnalizar) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const Key('gemini_analizar'),
              onPressed: _ocupado ? null : _analizar,
              style: _estiloAccion(),
              icon: const Icon(Icons.image_search),
              label: const Text(
                'Buscar coincidencias con IA',
                textAlign: TextAlign.center,
              ),
            ),
          ],
          if (estado == 'pendiente') ...[
            for (final candidato in _resultado!.candidatos.where(
              (c) => c.estado == 'sugerida',
            ))
              _tarjetaCandidato(candidato),
            const SizedBox(height: 8),
            TextButton(
              key: const Key('gemini_descartar'),
              onPressed: _ocupado ? null : _descartar,
              style: TextButton.styleFrom(
                foregroundColor: _violeta,
                minimumSize: const Size(0, 48),
              ),
              child: const Text(
                'Ninguno coincide · conservar mi elección',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
