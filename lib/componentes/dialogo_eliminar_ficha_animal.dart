import 'package:flutter/material.dart';

import 'componentes_animales_patitas.dart';
import '../servicios/servicio_animales.dart';

/// Devuelve el motivo validado o null al cancelar. No realiza escrituras.
Future<String?> confirmarEliminacionFichaAnimal(
  BuildContext context,
  String nombre,
) => showDialog<String>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _DialogoEliminarFicha(nombre: nombre),
);

class _DialogoEliminarFicha extends StatefulWidget {
  final String nombre;
  const _DialogoEliminarFicha({required this.nombre});

  @override
  State<_DialogoEliminarFicha> createState() => _EstadoDialogoEliminarFicha();
}

class _EstadoDialogoEliminarFicha extends State<_DialogoEliminarFicha> {
  String _motivo = '';
  String _confirmacion = '';

  bool get _valido {
    try {
      ServicioAnimales.validarDatosEliminacion(_motivo, _confirmacion);
      return true;
    } on ErrorAnimales {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    const rojo = Color(0xFF991B1B);
    final longitud = _motivo.trim().runes.length;
    return AlertDialog(
      scrollable: true,
      backgroundColor: ColoresAnimalesPatitas.crema,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      icon: const Icon(Icons.delete_forever_outlined, color: rojo, size: 42),
      title: const Text('Eliminar ficha animal'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '¿Eliminar definitivamente la ficha de ${widget.nombre}?\n\n'
            'Ya no estará disponible en la aplicación y no podrás desarchivarla. '
            'El historial se conservará en la base de datos.',
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('motivo_eliminar_ficha'),
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (valor) => setState(() => _motivo = valor),
            decoration: InputDecoration(
              labelText: 'Motivo de eliminación *',
              border: const OutlineInputBorder(),
              counterText: '$longitud/500',
              errorText: longitud > 500 ? 'Máximo 500 caracteres' : null,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('texto_confirmar_eliminar_ficha'),
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (valor) => setState(() => _confirmacion = valor),
            decoration: const InputDecoration(
              labelText: 'Escribe ELIMINAR',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          key: const ValueKey('confirmar_eliminar_ficha'),
          onPressed: !_valido ? null : () {
            final motivo = ServicioAnimales.validarDatosEliminacion(
              _motivo, _confirmacion,
            );
            Navigator.of(context).pop(motivo);
          },
          style: FilledButton.styleFrom(
            backgroundColor: rojo,
            foregroundColor: Colors.white,
          ),
          icon: const Icon(Icons.delete_outline),
          label: const Text('Eliminar ficha'),
        ),
      ],
    );
  }
}
