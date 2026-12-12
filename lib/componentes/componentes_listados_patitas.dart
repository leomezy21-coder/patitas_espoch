import 'package:flutter/material.dart';

import '../tema/tema_patitas.dart';

/// Estilo común para listados de seguimiento. No contiene reglas de negocio.
abstract final class EstiloListadoPatitas {
  static const naranja = Color(0xFFB84705);
  static const borde = Color(0xFFF0CDA8);
  static const crema = Color(0xFFFFF6E9);

  static const opcionesEspecie = <(String, String)>[
    ('Todos', 'Todos'),
    ('Perro', 'Perros'),
    ('Gato', 'Gatos'),
  ];

  static String iconoEspecie(String especie) => switch (especie) {
    'Perro' => '🐶',
    'Gato' => '🐱',
    _ => '🐾',
  };

  static InputDecoration buscador({Widget? accionLimpiar}) {
    return InputDecoration(
      hintText: 'Buscar animal por nombre',
      hintStyle: const TextStyle(color: TemaPatitas.colorTextoSecundario),
      prefixIcon: const Icon(Icons.search_rounded, color: naranja),
      suffixIcon: accionLimpiar,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(30),
        borderSide: const BorderSide(color: naranja),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(30),
        borderSide: const BorderSide(color: naranja),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(30),
        borderSide: const BorderSide(color: naranja, width: 2),
      ),
    );
  }
}

class FondoListadoPatitas extends StatelessWidget {
  final Widget child;

  const FondoListadoPatitas({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: TemaPatitas.colorCremaFondo,
        image: DecorationImage(
          image: AssetImage('assets/imagenes/fondo_autenticacion.png'),
          fit: BoxFit.cover,
        ),
      ),
      child: child,
    );
  }
}

/// Los tres indicadores mantienen su fila habitual y se apilan cuando el
/// espacio o el tamaño del texto no permiten leerlos cómodamente.
class FilaIndicadoresListadoPatitas extends StatelessWidget {
  final List<Widget> indicadores;

  const FilaIndicadoresListadoPatitas({super.key, required this.indicadores});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, limites) {
        final apilar =
            limites.maxWidth < 280 ||
            MediaQuery.textScalerOf(context).scale(12) > 18;
        if (apilar) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < indicadores.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                indicadores[i],
              ],
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < indicadores.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: indicadores[i]),
              ],
            ],
          ),
        );
      },
    );
  }
}

class IndicadorResumenPatitas extends StatelessWidget {
  final String etiqueta;
  final int? contador;
  final IconData icono;
  final Color colorFondo;
  final Color colorBorde;
  final Color colorTexto;
  final bool seleccionada;
  final VoidCallback alPresionar;

  const IndicadorResumenPatitas({
    super.key,
    required this.etiqueta,
    required this.contador,
    required this.icono,
    required this.colorFondo,
    required this.colorBorde,
    required this.colorTexto,
    required this.seleccionada,
    required this.alPresionar,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: seleccionada,
      child: Material(
        color: colorFondo,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: seleccionada ? colorTexto : colorBorde,
            width: seleccionada ? 2.2 : 1,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: alPresionar,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 98),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icono, size: 22, color: colorTexto),
                  const SizedBox(height: 3),
                  Text(
                    etiqueta,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: colorTexto,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    contador == null ? '—' : '$contador',
                    style: TextStyle(
                      fontSize: 26,
                      height: 1.1,
                      fontWeight: FontWeight.w900,
                      color: colorTexto,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FiltroEspecieListadoPatitas extends StatelessWidget {
  final String especie;
  final String etiqueta;
  final bool seleccionado;
  final ValueChanged<bool> alSeleccionar;

  const FiltroEspecieListadoPatitas({
    super.key,
    required this.especie,
    required this.etiqueta,
    required this.seleccionado,
    required this.alSeleccionar,
  });

  @override
  Widget build(BuildContext context) {
    return ChoiceChip(
      label: Text('${EstiloListadoPatitas.iconoEspecie(especie)} $etiqueta'),
      selected: seleccionado,
      onSelected: alSeleccionar,
      selectedColor: EstiloListadoPatitas.naranja,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      backgroundColor: EstiloListadoPatitas.crema,
      checkmarkColor: Colors.white,
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w800,
        color: seleccionado ? Colors.white : TemaPatitas.colorMarronOscuro,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      side: BorderSide(
        color: seleccionado
            ? EstiloListadoPatitas.naranja
            : EstiloListadoPatitas.borde,
      ),
    );
  }
}

class InsigniaListadoPatitas extends StatelessWidget {
  final String etiqueta;
  final Color fondo;
  final Color borde;
  final Color texto;
  final IconData icono;

  const InsigniaListadoPatitas({
    super.key,
    required this.etiqueta,
    required this.fondo,
    required this.borde,
    required this.texto,
    required this.icono,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borde),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icono, size: 13, color: texto),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              etiqueta,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: texto,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DatoListadoPatitas extends StatelessWidget {
  final IconData icono;
  final Color colorIcono;
  final String texto;
  final bool destacado;

  const DatoListadoPatitas({
    super.key,
    required this.icono,
    required this.colorIcono,
    required this.texto,
    this.destacado = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icono, size: 15, color: colorIcono),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            texto,
            style: TextStyle(
              fontSize: 12.5,
              color: destacado
                  ? TemaPatitas.colorMarronOscuro
                  : TemaPatitas.colorTextoSecundario,
              fontWeight: destacado ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class BotonDetalleListadoPatitas extends StatelessWidget {
  final VoidCallback alPresionar;
  final Key? claveBoton;

  const BotonDetalleListadoPatitas({
    super.key,
    required this.alPresionar,
    this.claveBoton,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      key: claveBoton,
      onPressed: alPresionar,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        tapTargetSize: MaterialTapTargetSize.padded,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        backgroundColor: EstiloListadoPatitas.crema,
        foregroundColor: TemaPatitas.colorMarronOscuro,
        side: const BorderSide(color: EstiloListadoPatitas.borde),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
      ),
      icon: const Icon(Icons.find_in_page_outlined, size: 17),
      label: const Text('Ver detalle'),
    );
  }
}

/// Sin altura fija: mantiene visibles nombres, fechas y zonas largas.
class TarjetaListadoPatitas extends StatelessWidget {
  final Widget fotografia;
  final String nombre;
  final Widget estado;
  final List<Widget> datos;
  final Widget accion;

  const TarjetaListadoPatitas({
    super.key,
    required this.fotografia,
    required this.nombre,
    required this.estado,
    required this.datos,
    required this.accion,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: EstiloListadoPatitas.borde, width: 1.2),
      ),
      child: LayoutBuilder(
        builder: (context, limites) {
          final compacto =
              limites.maxWidth < 250 ||
              MediaQuery.textScalerOf(context).scale(14) > 20;
          final foto = SizedBox(width: 80, height: 80, child: fotografia);
          final contenido = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      nombre,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                    estado,
                  ],
                ),
              ),
              for (final dato in datos) ...[const SizedBox(height: 4), dato],
              const SizedBox(height: 3),
              accion,
            ],
          );
          if (compacto) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [foto, const SizedBox(height: 8), contenido],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              foto,
              const SizedBox(width: 10),
              Expanded(child: contenido),
            ],
          );
        },
      ),
    );
  }
}
