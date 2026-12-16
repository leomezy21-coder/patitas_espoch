import 'package:flutter/material.dart';

import '../modelos/animal_modelo.dart';
import 'componentes_gestion_animal.dart';

/// Fichas asignadas al usuario que requieren su intervencion.
bool esRevisionAsignadaPendiente(AnimalModelo animal, String idUsuario) {
  return idUsuario.trim().isNotEmpty &&
      !animal.esDemostracion &&
      animal.activo &&
      animal.revisionAsignadaAlUsuario(idUsuario) &&
      (animal.estaPendiente || animal.estaEnRevision || animal.estaDevuelta);
}

/// Secciones de la gestion administrativa de fichas.
enum SeccionRevisionAnimal {
  pendientes(
    'Pendientes',
    Icons.pending_actions_rounded,
    Color(0xFF805000),
    Color(0xFFFFEDC2),
  ),
  enRevision(
    'En revisión',
    Icons.manage_search_rounded,
    Color(0xFF1D4ED8),
    Color(0xFFE8F0FE),
  ),
  pendientesDecision(
    'Pendientes de decisión',
    Icons.fact_check_outlined,
    Color(0xFF6B21A8),
    Color(0xFFF3E8FF),
  ),
  devueltas(
    'Devueltas',
    Icons.assignment_return_outlined,
    Color(0xFF9A3412),
    Color(0xFFFFEDD5),
  ),
  aprobadas(
    'Aprobadas',
    Icons.verified_outlined,
    Color(0xFF14563C),
    Color(0xFFE6F4EC),
  ),
  rechazadas(
    'Rechazadas',
    Icons.cancel_outlined,
    Color(0xFF991B1B),
    Color(0xFFFDE8E8),
  ),
  archivadas(
    'Archivadas',
    Icons.inventory_2_outlined,
    Color(0xFF505851),
    Color(0xFFF0F0ED),
  );

  final String etiqueta;
  final IconData icono;
  final Color color;
  final Color fondo;

  const SeccionRevisionAnimal(
    this.etiqueta,
    this.icono,
    this.color,
    this.fondo,
  );

  bool contiene(AnimalModelo animal) {
    if (animal.esDemostracion) return false;

    return switch (this) {
      pendientes => animal.activo && animal.estaPendiente,
      enRevision => animal.activo && animal.estaEnRevision,
      pendientesDecision => animal.activo && animal.estaPendienteDecision,
      devueltas => animal.activo && animal.estaDevuelta,
      aprobadas => animal.activo && animal.estaAprobada,
      rechazadas => animal.estaRechazada,
      archivadas => animal.estaArchivada && !animal.estaRechazada,
    };
  }

  static SeccionRevisionAnimal? desdeAnimal(AnimalModelo animal) {
    for (final seccion in values) {
      if (seccion.contiene(animal)) {
        return seccion;
      }
    }

    return null;
  }
}

/// Indicador visual del estado administrativo.
class InsigniaRevisionAnimal extends StatelessWidget {
  final AnimalModelo animal;

  const InsigniaRevisionAnimal({super.key, required this.animal});

  @override
  Widget build(BuildContext context) {
    final seccion = SeccionRevisionAnimal.desdeAnimal(animal);

    final etiqueta = seccion?.etiqueta ?? 'Sin confirmar';
    final color = seccion?.color ?? const Color(0xFF505851);
    final fondo = seccion?.fondo ?? const Color(0xFFF0F0ED);
    final icono = seccion?.icono ?? Icons.help_outline;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icono, size: 17, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              etiqueta,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Selector de secciones con cantidades reales de fichas.
class SelectorSeccionesRevision extends StatelessWidget {
  final List<AnimalModelo> animales;
  final SeccionRevisionAnimal seleccionada;
  final ValueChanged<SeccionRevisionAnimal> alSeleccionar;

  final List<SeccionRevisionAnimal> secciones;

  const SelectorSeccionesRevision({
    super.key,
    required this.animales,
    required this.seleccionada,
    required this.alSeleccionar,
    this.secciones = SeccionRevisionAnimal.values,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          for (final seccion in secciones)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _crearOpcion(seccion),
            ),
        ],
      ),
    );
  }

  Widget _crearOpcion(SeccionRevisionAnimal seccion) {
    final cantidad = animales.where(seccion.contiene).length;
    final seleccion = seleccionada == seccion;

    return ChoiceChip(
      key: ValueKey('revision_seccion_${seccion.name}'),
      selected: seleccion,
      showCheckmark: false,
      avatar: Icon(seccion.icono, color: seccion.color, size: 18),
      label: Text('${seccion.etiqueta} ($cantidad)'),
      selectedColor: seccion.fondo,
      backgroundColor: Colors.white,
      side: BorderSide(
        color: seleccion ? seccion.color : const Color(0xFFE5D7C5),
      ),
      labelStyle: TextStyle(
        color: seleccion ? seccion.color : const Color(0xFF594434),
        fontWeight: seleccion ? FontWeight.w800 : FontWeight.w500,
      ),
      onSelected: (_) => alSeleccionar(seccion),
    );
  }
}

/// Informacion del responsable y version de una ficha.
class InformacionRevisionAnimal extends StatelessWidget {
  final AnimalModelo animal;
  final String? idUsuarioActual;
  final String? nombreResponsable;

  const InformacionRevisionAnimal({
    super.key,
    required this.animal,
    this.idUsuarioActual,
    this.nombreResponsable,
  });

  @override
  Widget build(BuildContext context) {
    final esResponsable =
        idUsuarioActual != null &&
        animal.revisionAsignadaAlUsuario(idUsuarioActual!);

    final responsable = esResponsable
        ? 'Asignada a ti'
        : animal.tieneRevisionAsignada
        ? nombreResponsable ?? 'Responsable asignado'
        : 'Sin responsable asignado';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              esResponsable
                  ? Icons.person_pin_rounded
                  : Icons.person_outline_rounded,
              size: 17,
              color: const Color(0xFF795548),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                responsable,
                style: const TextStyle(
                  color: Color(0xFF594434),
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          'Ciclo ${animal.cicloRevision}'
          ' · Versión ${animal.versionFicha}',
          style: const TextStyle(fontSize: 11, color: Color(0xFF6B6259)),
        ),
      ],
    );
  }
}

/// Tarjeta reutilizable para la bandeja de revision.
class TarjetaRevisionAnimal extends StatelessWidget {
  final AnimalModelo animal;
  final String? idUsuarioActual;
  final String? nombreResponsable;
  final VoidCallback? alConsultar;
  final List<Widget> acciones;
  final Widget? menuContextual;
  final bool procesando;

  const TarjetaRevisionAnimal({
    super.key,
    required this.animal,
    this.idUsuarioActual,
    this.nombreResponsable,
    this.alConsultar,
    this.acciones = const [],
    this.menuContextual,
    this.procesando = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey('tarjeta_revision_${animal.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEBD2B0)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D594434),
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IdentidadGestionAnimal(
            animal: animal,
            detalle: InsigniaRevisionAnimal(animal: animal),
            accionSuperior: procesando ? null : menuContextual,
          ),
          const SizedBox(height: 12),

          InformacionRevisionAnimal(
            animal: animal,
            idUsuarioActual: idUsuarioActual,
            nombreResponsable: nombreResponsable,
          ),

          if (animal.estaAprobada) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                EstadoEvaluacionGestion(
                  estado: animal.estadoVacunacion,
                  prefijo: 'Vacunación',
                ),
                EstadoEvaluacionGestion(
                  estado: animal.estadoComportamiento,
                  prefijo: 'Comportamiento',
                ),
              ],
            ),
          ],

          const SizedBox(height: 12),

          if (procesando)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: LinearProgressIndicator(),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...acciones,
                if (alConsultar != null && acciones.isNotEmpty)
                  const SizedBox(height: 8),
                if (alConsultar != null)
                  OutlinedButton.icon(
                    onPressed: alConsultar,
                    icon: const Icon(Icons.visibility_outlined, size: 18),
                    label: const Text('Ver ficha'),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Mensaje para secciones sin registros.
class EstadoVacioRevision extends StatelessWidget {
  final SeccionRevisionAnimal seccion;

  const EstadoVacioRevision({super.key, required this.seccion});

  @override
  Widget build(BuildContext context) {
    final mensaje = switch (seccion) {
      SeccionRevisionAnimal.pendientes =>
        'No hay fichas esperando una revision.',
      SeccionRevisionAnimal.enRevision =>
        'No hay fichas en proceso de revision.',
      SeccionRevisionAnimal.pendientesDecision =>
        'No hay recomendaciones esperando una decision.',
      SeccionRevisionAnimal.devueltas =>
        'No hay fichas pendientes de correcciones.',
      SeccionRevisionAnimal.aprobadas => 'Todavia no hay fichas aprobadas.',
      SeccionRevisionAnimal.rechazadas => 'No hay fichas rechazadas.',
      SeccionRevisionAnimal.archivadas => 'No hay fichas archivadas.',
    };

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: seccion.fondo,
                shape: BoxShape.circle,
              ),
              child: Icon(seccion.icono, size: 36, color: seccion.color),
            ),
            const SizedBox(height: 16),
            Text(
              seccion.etiqueta,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: Color(0xFF594434),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              mensaje,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF6B6259), fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
