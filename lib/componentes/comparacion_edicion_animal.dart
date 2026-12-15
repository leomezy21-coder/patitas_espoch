import 'package:flutter/material.dart';

class ComparacionEdicionAnimal extends StatelessWidget {
  final Map<String, dynamic> anteriores;
  final Map<String, dynamic> nuevos;

  const ComparacionEdicionAnimal({
    super.key,
    required this.anteriores,
    required this.nuevos,
  });

  static const Map<String, String> _etiquetas = {
    'nombre': 'Nombre',
    'especie': 'Especie',
    'raza': 'Raza',
    'sexo': 'Sexo',
    'descripcion': 'Descripción',
    'caracteristicas_fisicas': 'Características físicas',
    'observaciones': 'Observaciones',
    'id_fotografia': 'Identificador de fotografía',
    'id_fotografia_anterior': 'Fotografía anterior',
    'id_fotografia_nueva': 'Nueva fotografía',
  };

  String _formatear(dynamic valor) {
    if (valor == null) return 'Sin información';

    if (valor is bool) {
      return valor ? 'Sí' : 'No';
    }

    final texto = valor.toString().trim();

    return texto.isEmpty ? 'Sin información' : texto;
  }

  Widget _valor({
    required String titulo,
    required String contenido,
    required Color color,
    required IconData icono,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.20)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icono, color: color, size: 17),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  titulo,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(contenido),
        ],
      ),
    );
  }

  Widget _comparacionCampo(String campo) {
    final anterior = _valor(
      titulo: 'Valor anterior',
      contenido: _formatear(anteriores[campo]),
      color: const Color(0xFFB71C1C),
      icono: Icons.remove_circle_outline,
    );

    final nuevo = _valor(
      titulo: 'Nuevo valor',
      contenido: _formatear(nuevos[campo]),
      color: const Color(0xFF2E7D32),
      icono: Icons.check_circle_outline,
    );

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _etiquetas[campo] ?? campo.replaceAll('_', ' '),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, restricciones) {
              if (restricciones.maxWidth >= 500) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: anterior),
                    const Padding(
                      padding: EdgeInsets.all(10),
                      child: Icon(Icons.arrow_forward),
                    ),
                    Expanded(child: nuevo),
                  ],
                );
              }

              return Column(
                children: [
                  anterior,
                  const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.arrow_downward),
                  ),
                  nuevo,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final campos = {...anteriores.keys, ...nuevos.keys};

    final modificados = campos.where((campo) {
      return _formatear(anteriores[campo]) != _formatear(nuevos[campo]);
    }).toList();

    if (modificados.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 12),
        child: Text(
          'No se registraron diferencias entre los valores.',
          style: TextStyle(color: Colors.black54),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(),
          const SizedBox(height: 8),
          const Row(
            children: [
              Icon(Icons.compare_arrows, color: Color(0xFF6A1B9A)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Detalle de modificaciones',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${modificados.length} '
            '${modificados.length == 1 ? 'campo modificado' : 'campos modificados'}',
            style: const TextStyle(color: Colors.black54),
          ),
          ...modificados.map(_comparacionCampo),
        ],
      ),
    );
  }
}
