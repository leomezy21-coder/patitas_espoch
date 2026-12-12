import 'package:flutter/material.dart';

import '../tema/tema_patitas.dart';

/// Tarjetas de presentación para formularios comunitarios.
class SeccionFormularioComunidad extends StatelessWidget {
  final String titulo;
  final IconData icono;
  final Widget child;
  final Color acento;
  final Color fondoIcono;

  const SeccionFormularioComunidad({
    super.key,
    required this.titulo,
    required this.icono,
    required this.child,
    this.acento = TemaPatitas.colorVerdeEsmeralda,
    this.fondoIcono = TemaPatitas.colorVerdeClaro,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xFFF0CDA8)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: fondoIcono,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icono, color: acento),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                titulo,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: TemaPatitas.colorMarronOscuro,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Material(type: MaterialType.transparency, child: child),
      ],
    ),
  );
}

class AvisoFormularioComunidad extends StatelessWidget {
  final String texto;
  const AvisoFormularioComunidad({super.key, required this.texto});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFE1F0FC),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFA8D5F5)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, color: Color(0xFF164B80)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            texto,
            style: const TextStyle(fontSize: 14, color: Color(0xFF164B80)),
          ),
        ),
      ],
    ),
  );
}

/// Presenta un dato de revisión sin truncarlo ni modificar su valor.
class DatoRevisionComunidad extends StatelessWidget {
  final String etiqueta;
  final String valor;
  final IconData icono;
  final Color acento;

  const DatoRevisionComunidad({
    super.key,
    required this.etiqueta,
    required this.valor,
    required this.icono,
    this.acento = TemaPatitas.colorVerdeEsmeralda,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icono, color: acento, size: 22),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                etiqueta,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: TemaPatitas.colorMarronOscuro,
                ),
              ),
              const SizedBox(height: 3),
              Text(valor),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Fecha local ya seleccionada; no modifica su valor ni su zona horaria.
String fechaFormularioComunidad(DateTime fecha) {
  const dias = [
    'Lunes',
    'Martes',
    'Miércoles',
    'Jueves',
    'Viernes',
    'Sábado',
    'Domingo',
  ];
  const meses = [
    'enero',
    'febrero',
    'marzo',
    'abril',
    'mayo',
    'junio',
    'julio',
    'agosto',
    'septiembre',
    'octubre',
    'noviembre',
    'diciembre',
  ];
  final hora = fecha.hour.toString().padLeft(2, '0');
  final minuto = fecha.minute.toString().padLeft(2, '0');
  return '${dias[fecha.weekday - 1]}, ${fecha.day} de ${meses[fecha.month - 1]} de ${fecha.year} · $hora:$minuto';
}
