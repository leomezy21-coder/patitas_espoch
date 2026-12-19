import 'package:flutter/material.dart';

import '../modelos/animal_modelo.dart';
import '../tema/tema_patitas.dart';
import 'componentes_animales_patitas.dart';

/// La selección solo identifica la ficha. El GPS se solicita en el formulario.
class AnimalDeIncidencia extends StatelessWidget {
  final AnimalModelo animal;
  final VoidCallback? alSeleccionar;
  const AnimalDeIncidencia({
    super.key,
    required this.animal,
    this.alSeleccionar,
  });

  @override
  Widget build(BuildContext context) {
    final fila = Row(
      children: [
        SizedBox.square(
          dimension: 64,
          child: FotografiaAnimalPatitas(animal: animal),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            '${animal.nombre} · ${animal.identificador}',
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
        ),
      ],
    );
    return alSeleccionar == null
        ? fila
        : InkWell(
            onTap: alSeleccionar,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: fila,
            ),
          );
  }
}

class SelectorAnimalIncidencia extends StatefulWidget {
  final List<AnimalModelo> animales;
  const SelectorAnimalIncidencia({super.key, required this.animales});
  @override
  State<SelectorAnimalIncidencia> createState() => _EstadoSelector();
}

class _EstadoSelector extends State<SelectorAnimalIncidencia> {
  String _busqueda = '';

  @override
  Widget build(BuildContext context) {
    final lista = widget.animales
        .where(
          (animal) =>
              animal.disponibleParaComunidad &&
              (animal.nombre.toLowerCase().contains(_busqueda) ||
                  animal.identificador.toLowerCase().contains(_busqueda)),
        )
        .toList();
    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        title: const Text('Seleccionar animal'),
        backgroundColor: TemaPatitas.colorCremaFondo,
      ),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: lista.isEmpty ? 2 : lista.length + 1,
          itemBuilder: (context, indice) {
            if (indice == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  key: const Key('buscar_animal_incidencia'),
                  decoration: const InputDecoration(
                    hintText: 'Buscar por nombre o código',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (valor) =>
                      setState(() => _busqueda = valor.trim().toLowerCase()),
                ),
              );
            }
            if (lista.isEmpty) {
              return const Text('No se encontraron animales disponibles.');
            }
            final animal = lista[indice - 1];
            return AnimalDeIncidencia(
              key: ValueKey(animal.id),
              animal: animal,
              alSeleccionar: () => Navigator.of(context).pop(animal),
            );
          },
        ),
      ),
    );
  }
}
