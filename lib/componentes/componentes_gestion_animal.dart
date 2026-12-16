import 'package:flutter/material.dart';

import '../modelos/animal_modelo.dart';
import 'componentes_animales_patitas.dart';

/// Estado informado por la ficha, no inferido de las vacunas o del texto.
class EstadoEvaluacionGestion extends StatelessWidget {
  final String estado;
  final String prefijo;

  const EstadoEvaluacionGestion({
    super.key,
    required this.estado,
    required this.prefijo,
  });

  @override
  Widget build(BuildContext context) {
    final (texto, fondo, color, icono) = switch (estado) {
      'favorable' => (
        'Favorable',
        const Color(0xFFE6F4EC),
        const Color(0xFF14563C),
        Icons.check_circle_outline_rounded,
      ),
      'desfavorable' => (
        'Requiere atención',
        const Color(0xFFFDE8E8),
        const Color(0xFF991B1B),
        Icons.error_outline_rounded,
      ),
      'pendiente' => (
        'Pendiente',
        const Color(0xFFFFEDC2),
        const Color(0xFF805000),
        Icons.schedule_rounded,
      ),
      _ => (
        'Sin confirmar',
        const Color(0xFFF0F0ED),
        const Color(0xFF505851),
        Icons.help_outline_rounded,
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icono, color: color, size: 16),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                '$prefijo: $texto',
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Miniatura e identidad del animal; reutiliza el fallback de la ficha.
class IdentidadGestionAnimal extends StatelessWidget {
  final AnimalModelo animal;
  final Widget? detalle;
  final Widget? accionSuperior;

  const IdentidadGestionAnimal({
    super.key,
    required this.animal,
    this.detalle,
    this.accionSuperior,
  });

  @override
  Widget build(BuildContext context) {
    final datos = [animal.especie, animal.sexo]
        .map((valor) => valor.trim())
        .where((valor) => valor.isNotEmpty)
        .join(' · ');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF6E6),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEBD2B0)),
      ),
      child: Row(
        crossAxisAlignment: accionSuperior == null
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 54,
            height: 54,
            child: FotografiaAnimalPatitas(animal: animal),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  animal.nombre.trim().isEmpty
                      ? 'Animal comunitario'
                      : animal.nombre.trim(),
                  style: const TextStyle(
                    color: ColoresAnimalesPatitas.cafe,
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                  ),
                ),
                if (datos.isNotEmpty)
                  Text(
                    datos,
                    style: const TextStyle(
                      color: ColoresAnimalesPatitas.texto,
                      fontSize: 12,
                    ),
                  ),
                if (detalle != null) ...[const SizedBox(height: 5), detalle!],
              ],
            ),
          ),
          if (accionSuperior != null) ...[
            const SizedBox(width: 8),
            accionSuperior!,
          ],
        ],
      ),
    );
  }
}
