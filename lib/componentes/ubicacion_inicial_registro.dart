import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../modelos/geocerca_modelo.dart';
import '../servicios/servicio_geocercas.dart';
import '../servicios/servicio_ubicacion_campus.dart';
import '../servicios/servicio_ubicacion_inicial.dart';
import '../tema/tema_patitas.dart';

class UbicacionInicialRegistro extends StatefulWidget {
  final bool editable;
  final ValueChanged<DatosUbicacionInicial?> alCambiar;
  final Future<DatosUbicacionInicial> Function(DatosUbicacionInicial)
  previsualizar;

  const UbicacionInicialRegistro({
    super.key,
    required this.editable,
    required this.alCambiar,
    this.previsualizar = ServicioUbicacionInicial.previsualizar,
  });

  @override
  State<UbicacionInicialRegistro> createState() => _EstadoReferenciaInicial();
}

class _EstadoReferenciaInicial extends State<UbicacionInicialRegistro> {
  final _referencia = TextEditingController();
  List<GeocercaModelo> _zonas = const [];
  String? _campus;
  String? _sector;
  String? _aviso;
  UbicacionUsuarioCampus? _gps;
  DatosUbicacionInicial? _clasificacion;
  bool _manual = false;
  bool _ocupado = false;
  bool _confirmada = false;

  @override
  void dispose() {
    _referencia.dispose();
    super.dispose();
  }

  bool get _editable => widget.editable && !_ocupado;
  bool get _necesitaTexto => _manual || _clasificacion?['sector'] == null;
  bool get _suficiente =>
      (_manual ? _sector != null && _campus != null : _gps != null) &&
      (!_necesitaTexto || _referencia.text.trim().runes.length >= 5);

  void _invalidar() {
    _confirmada = false;
    widget.alCambiar(null);
  }

  void _confirmar(bool? valor) {
    if (!_editable || !_suficiente) return;
    setState(() => _confirmada = valor == true);
    if (!_confirmada) {
      widget.alCambiar(null);
      return;
    }
    final datos = _manual
        ? <String, dynamic>{
            'origen': 'manual',
            'id_campus': _campus,
            'id_sector': _sector,
            'fecha': DateTime.now().toUtc().toIso8601String(),
          }
        : ServicioUbicacionInicial.gps(_gps!);
    datos['referencia'] = _referencia.text.trim();
    widget.alCambiar(Map<String, dynamic>.unmodifiable(datos));
  }

  Future<void> _obtener({required bool manual}) async {
    if (!_editable) return;
    setState(() {
      _invalidar();
      _ocupado = true;
      _aviso = null;
      _manual = manual;
      _gps = null;
      _clasificacion = null;
      _zonas = const [];
      _campus = null;
      _sector = null;
    });
    try {
      if (manual) {
        final zonas = await ServicioGeocercas.proveedor.listar();
        if (!mounted) return;
        if (!zonas.any((z) => z.esCampus) ||
            !zonas.any((z) => z.nivel == 'sector')) {
          throw const FormatException();
        }
        setState(() => _zonas = zonas);
        return;
      }
      final resultado =
          await ServicioUbicacionCampus.solicitarUbicacionActual();
      if (!mounted) return;
      final punto = resultado.ubicacion;
      if (!resultado.exito || punto == null) {
        setState(
          () => _aviso = switch (resultado.tipoError) {
            TipoErrorUbicacion.servicioDesactivado =>
              'Activa el GPS o indica el sector manualmente.',
            TipoErrorUbicacion.permisoDenegadoPermanentemente =>
              'Habilita la ubicación en Ajustes o indica el sector manualmente.',
            TipoErrorUbicacion.permisoDenegado =>
              'Permiso de ubicación denegado. Puedes indicar el sector manualmente.',
            _ =>
              'No se obtuvo tu posición. Reintenta o usa una referencia manual.',
          },
        );
        return;
      }
      final info = await widget.previsualizar(
        ServicioUbicacionInicial.gps(punto),
      );
      if (!mounted) return;
      if (info['sede'] is! String) throw const FormatException();
      setState(() {
        _gps = punto;
        _clasificacion = info;
      });
    } on PostgrestException catch (e) {
      if (!mounted) return;
      setState(
        () => _aviso = e.code == '22023'
            ? 'El punto no es válido para el campus. Revisa dónde observaste al animal.'
            : 'No se pudo comprobar la sede. Revisa tu conexión e inténtalo de nuevo.',
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _aviso =
              'No se pudo validar la ubicación. Comprueba la conexión y reintenta.',
        );
      }
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  Widget _selector(
    String etiqueta,
    String? valor,
    Iterable<GeocercaModelo> opciones,
    ValueChanged<String?> actualizar,
  ) {
    return DropdownButtonFormField<String>(
      key: ValueKey(
        'inicial_${etiqueta}_${etiqueta == "Sector" ? _campus : ""}',
      ),
      isExpanded: true,
      initialValue: valor,
      decoration: InputDecoration(labelText: etiqueta),
      items: [
        for (final z in opciones)
          DropdownMenuItem<String>(
            value: z.id,
            child: Text(z.nombre, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: !_editable || opciones.isEmpty
          ? null
          : (id) {
              setState(() {
                _invalidar();
                actualizar(id);
              });
            },
    );
  }

  @override
  Widget build(BuildContext context) {
    final gps = _gps;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '¿Dónde encontraste al animal?',
            style: TextStyle(
              color: TemaPatitas.colorMarronOscuro,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Indica dónde lo viste para orientar la verificación. Usa el GPS solo si sigues en ese lugar.',
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            key: const Key('inicial_gps'),
            onPressed: _editable ? () => _obtener(manual: false) : null,
            child: const Text('Obtener ubicación', textAlign: TextAlign.center),
          ),
          TextButton(
            key: const Key('inicial_manual'),
            onPressed: _editable ? () => _obtener(manual: true) : null,
            child: const Text(
              'Indicar sede y sector manualmente',
              textAlign: TextAlign.center,
            ),
          ),
          if (_ocupado) const LinearProgressIndicator(),
          if (_aviso != null)
            Semantics(
              liveRegion: true,
              child: Text(
                _aviso!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (gps != null) ...[
            Text(
              '${_clasificacion!["sede"]} · ${_clasificacion!["sector"] ?? "Sector sin identificar"}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(
              '${gps.resumenCoordenadas}\n${gps.resumenPrecision}\n${ServicioUbicacionInicial.fechaVisible(_clasificacion!["fecha"])}',
            ),
          ],
          if (_manual && _zonas.isNotEmpty) ...[
            const Text('Referencia manual sin coordenadas precisas.'),
            const SizedBox(height: 12),
            _selector('Sede', _campus, _zonas.where((z) => z.esCampus), (id) {
              _campus = id;
              _sector = null;
            }),
            const SizedBox(height: 12),
            if (_campus != null)
              _selector(
                'Sector',
                _sector,
                _zonas.where(
                  (z) => z.nivel == 'sector' && z.idPadre == _campus,
                ),
                (id) => _sector = id,
              ),
          ],
          if (gps != null || (_manual && _zonas.isNotEmpty)) ...[
            const SizedBox(height: 14),
            TextField(
              key: const Key('inicial_referencia'),
              controller: _referencia,
              enabled: _editable,
              maxLength: 300,
              maxLines: 2,
              inputFormatters: [
                FilteringTextInputFormatter.singleLineFormatter,
              ],
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: _necesitaTexto
                    ? 'Referencia'
                    : 'Referencia opcional',
                helperText: _necesitaTexto
                    ? 'Escribe al menos 5 caracteres.'
                    : null,
                helperMaxLines: 3,
                hintText: 'Ej. Junto al comedor',
              ),
              onChanged: (_) => setState(_invalidar),
            ),
            Material(
              color: Colors.white,
              child: CheckboxListTile(
                key: const Key('inicial_confirmar'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _confirmada,
                onChanged: _editable && _suficiente ? _confirmar : null,
                title: const Text('Confirmo el lugar donde lo observé'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
