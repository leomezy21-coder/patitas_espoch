import 'package:flutter/material.dart';

import '../tema/tema_patitas.dart';

/// Presenta RF-10 con el resultado del servidor. No calcula ni inventa ubicacion.
class TarjetaValidacionCampus extends StatelessWidget {
  final bool? dentroCampus;
  final bool? fueraZonaHabitual;
  final String? sedeDetectada;
  final String? zonaDetectada;
  final String? zonaHabitualReferencia;
  final bool presentacionDetalle;

  const TarjetaValidacionCampus({
    super.key,
    required this.dentroCampus,
    this.fueraZonaHabitual,
    this.sedeDetectada,
    this.zonaDetectada,
    this.zonaHabitualReferencia,
    this.presentacionDetalle = false,
  });

  static String explicacionTecnica(bool? dentroCampus) => dentroCampus == null
      ? 'Este reporte todavía no tiene un resultado espacial disponible.'
      : 'Resultado calculado en el servidor sobre la coordenada registrada y el perímetro cartográfico del campus. La precisión del teléfono puede afectar reportes cercanos al borde.';

  Widget _estado(String etiqueta, IconData icono, Color fondo, Color texto) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: fondo,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icono, size: 19, color: texto),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                etiqueta,
                style: TextStyle(
                  color: texto,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _dato(IconData icono, String etiqueta) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icono, size: 19, color: TemaPatitas.colorMarronMedio),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          etiqueta,
          style: const TextStyle(color: TemaPatitas.colorTextoPrincipal),
        ),
      ),
    ],
  );

  Widget _detalle(String titulo, IconData icono, String identificador) {
    final estadoHabitual = fueraZonaHabitual == null
        ? 'Comparación con zona habitual pendiente'
        : fueraZonaHabitual!
        ? 'Fuera de su zona habitual'
        : 'Dentro de su zona habitual';
    const verde = Color(0xFF086448);
    const fondoVerde = Color(0xFFDDF4E7);
    const gris = Color(0xFF4B5563);
    const fondoGris = Color(0xFFF0F1F2);
    return Column(
      key: ValueKey('geocerca_campus_$identificador'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _estado(
              titulo,
              icono,
              dentroCampus == true
                  ? fondoVerde
                  : dentroCampus == false
                  ? const Color(0xFFFADDDD)
                  : fondoGris,
              dentroCampus == true
                  ? verde
                  : dentroCampus == false
                  ? const Color(0xFF991B1B)
                  : gris,
            ),
            _estado(
              estadoHabitual,
              fueraZonaHabitual == true
                  ? Icons.warning_amber_rounded
                  : fueraZonaHabitual == false
                  ? Icons.check_circle_outline
                  : Icons.info_outline,
              fueraZonaHabitual == true
                  ? const Color(0xFFFFE8C8)
                  : fueraZonaHabitual == false
                  ? fondoVerde
                  : fondoGris,
              fueraZonaHabitual == true
                  ? const Color(0xFF914200)
                  : fueraZonaHabitual == false
                  ? verde
                  : gris,
            ),
          ],
        ),
        if (dentroCampus == true) ...[
          const SizedBox(height: 10),
          _dato(
            Icons.location_city_outlined,
            'Sector: ${zonaDetectada ?? 'sin sector delimitado en este punto'}',
          ),
        ],
        if (zonaHabitualReferencia != null) ...[
          const SizedBox(height: 8),
          _dato(
            Icons.my_location_outlined,
            'Zona de referencia del reporte: $zonaHabitualReferencia',
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colores = Theme.of(context).colorScheme;
    final String titulo;
    final IconData icono;
    final String identificador;
    if (dentroCampus == true) {
      titulo = sedeDetectada == null
          ? 'Dentro del campus matriz'
          : 'Dentro de $sedeDetectada';
      icono = Icons.check_circle_outline;
      identificador = 'dentro';
    } else if (dentroCampus == false) {
      titulo = 'Fuera de las áreas delimitadas';
      icono = Icons.location_off_outlined;
      identificador = 'fuera';
    } else {
      titulo = 'Validación del campus pendiente';
      icono = Icons.info_outline;
      identificador = 'pendiente';
    }

    if (presentacionDetalle) return _detalle(titulo, icono, identificador);

    return Card(
      key: ValueKey('geocerca_campus_$identificador'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icono, color: colores.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    titulo,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (dentroCampus == true)
              Text(
                'Sector: ${zonaDetectada ?? 'sin sector delimitado en este punto'}',
              ),
            Text(
              fueraZonaHabitual == null
                  ? 'Comparación con zona habitual pendiente'
                  : fueraZonaHabitual!
                  ? 'Fuera de su zona habitual'
                  : 'Dentro de su zona habitual',
            ),
            if (zonaHabitualReferencia != null)
              Text('Zona de referencia del reporte: $zonaHabitualReferencia'),
            Text(
              explicacionTecnica(dentroCampus),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
