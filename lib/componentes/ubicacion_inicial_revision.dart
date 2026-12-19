import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../servicios/servicio_rutas.dart';
import '../servicios/servicio_ubicacion_campus.dart';
import '../servicios/servicio_ubicacion_inicial.dart';
import '../tema/tema_patitas.dart';

class UbicacionInicialRevision extends StatefulWidget {
  final String idAnimal;

  final Future<DatosUbicacionInicial?> Function(String) consultar;
  const UbicacionInicialRevision({
    super.key,
    required this.idAnimal,
    this.consultar = ServicioUbicacionInicial.consultar,
  });

  @override
  State<UbicacionInicialRevision> createState() => _EstadoUbicacionRevision();
}

class _EstadoUbicacionRevision extends State<UbicacionInicialRevision> {
  late Future<DatosUbicacionInicial?> _consulta = widget.consultar(
    widget.idAnimal,
  );
  bool _calculando = false;

  LatLng? _destino(DatosUbicacionInicial datos) {
    final lat = datos['latitud'];
    final lon = datos['longitud'];
    if (datos['origen'] != 'gps' ||
        lat is! num ||
        lon is! num ||
        (lat == 0 && lon == 0)) {
      return null;
    }
    final coord = LatLng(lat.toDouble(), lon.toDouble());
    return ServicioRutas.coordenadasValidas(coord) ? coord : null;
  }

  Future<void> _trazar() async {
    if (_calculando) return;
    setState(() => _calculando = true);
    try {
      // Volver a autorizar el acceso antes de transmitir un destino privado.
      final datos = await widget.consultar(widget.idAnimal);
      if (!mounted) return;
      final destino = datos == null ? null : _destino(datos);
      if (destino == null) throw const FormatException();
      final actual = await ServicioUbicacionCampus.solicitarUbicacionActual();
      if (!mounted) return;
      final punto = actual.ubicacion;
      if (!actual.exito ||
          punto == null ||
          !punto.coordenadasValidas ||
          (punto.latitud == 0 && punto.longitud == 0)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Revisa el GPS y el permiso de ubicación para calcular la ruta.',
            ),
          ),
        );
        return;
      }
      final ruta = await ServicioRutas.calcular(
        origen: punto.coordenadas,
        destino: destino,
      );
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: TemaPatitas.colorCremaFondo,
            appBar: AppBar(
              title: const Text('Lugar del registro'),
              backgroundColor: TemaPatitas.colorCremaFondo,
            ),
            body: _RutaAlRegistro(ruta: ruta),
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo trazar la ruta. Actualiza la revisión y comprueba tu conexión.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _calculando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DatosUbicacionInicial?>(
      future: _consulta,
      builder: (context, estado) {
        if (estado.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator();
        }
        if (estado.hasError) {
          return TextButton(
            onPressed: () =>
                setState(() => _consulta = widget.consultar(widget.idAnimal)),
            child: const Text('No se pudo consultar el lugar. Reintentar'),
          );
        }
        final datos = estado.data;
        if (datos == null) {
          return const Text(
            'No se dispone de una ubicación inicial para este registro.',
          );
        }
        final destino = _destino(datos);
        final referencia = datos['referencia']?.toString().trim() ?? '';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${datos["sede"]} · ${datos["sector"] ?? "Sector sin identificar"}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (referencia.isNotEmpty) Text(referencia),
            Text(ServicioUbicacionInicial.fechaVisible(datos['fecha'])),
            if (destino != null) ...[
              SelectableText(
                'GPS · ${destino.latitude.toStringAsFixed(5)}, ${destino.longitude.toStringAsFixed(5)}',
              ),
              if (datos['precision_m'] is num)
                Text(
                  'Precisión aproximada de ${(datos["precision_m"] as num).toStringAsFixed(1)} m',
                ),
              OutlinedButton(
                onPressed: _calculando ? null : _trazar,
                child: Text(
                  _calculando
                      ? 'Calculando…'
                      : 'Cómo llegar al lugar del registro',
                  textAlign: TextAlign.center,
                ),
              ),
            ] else
              const Text('Referencia sin coordenadas precisas.'),
            const SizedBox(height: 8),
            const Text(
              'Esta ubicación corresponde al momento en que se registró la ficha. El animal podría haberse desplazado posteriormente.',
            ),
          ],
        );
      },
    );
  }
}

/// Vista de solo lectura. Conserva intactos el mapa general y el historial.
class _RutaAlRegistro extends StatelessWidget {
  final RutaCalculada ruta;
  const _RutaAlRegistro({required this.ruta});

  @override
  Widget build(BuildContext context) {
    final puntos = [ruta.origen, ...ruta.puntos, ruta.destino];
    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'El destino es el lugar del registro. El animal podría haberse desplazado.',
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.52,
            child: FlutterMap(
              options: MapOptions(
                initialCameraFit: CameraFit.coordinates(
                  coordinates: puntos,
                  padding: const EdgeInsets.all(38),
                  maxZoom: 18,
                ),
                maxZoom: ServicioUbicacionCampus.zoomMaximoMapa,
              ),
              children: [
                TileLayer(
                  urlTemplate: ServicioUbicacionCampus.urlPlantillaTeselasOsm,
                  userAgentPackageName:
                      ServicioUbicacionCampus.identificadorAplicacionOsm,
                  maxNativeZoom: 19,
                ),
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: ruta.puntos,
                      color: TemaPatitas.colorNaranjaPrimario,
                      strokeWidth: 5,
                      borderColor: Colors.white,
                      borderStrokeWidth: 2,
                    ),
                  ],
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: ruta.origen,
                      child: const Icon(
                        Icons.my_location,
                        semanticLabel: 'Tu posición',
                        color: Colors.blue,
                      ),
                    ),
                    Marker(
                      point: ruta.destino,
                      width: 46,
                      height: 46,
                      alignment: Alignment.topCenter,
                      child: const Icon(
                        Icons.location_pin,
                        size: 46,
                        semanticLabel: 'Lugar del registro',
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                  ],
                ),
                const Align(
                  alignment: Alignment.bottomRight,
                  child: ColoredBox(
                    color: Colors.white,
                    child: Text(
                      ServicioUbicacionCampus.textoAtribucionOsm,
                      style: TextStyle(fontSize: 11, color: Colors.black),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Ruta a pie · ${ruta.distanciaMetros.round()} m · ${(ruta.duracionSegundos / 60).ceil()} min',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const Text(
            'El círculo azul indica tu posición y el marcador café señala el destino.',
          ),
          SelectableText(
            '${ruta.destino.latitude.toStringAsFixed(5)}, ${ruta.destino.longitude.toStringAsFixed(5)}',
          ),
        ],
      ),
    );
  }
}
