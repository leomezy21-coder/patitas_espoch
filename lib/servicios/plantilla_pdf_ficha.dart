import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Estilos exclusivos del informe de fichas animales.
/// Conserva la identidad visual de Patitas ESPOCH.
abstract final class PlantillaPdfFicha {
  static const verde = PdfColor.fromInt(0xFF1B6F50);
  static const verdeOscuro = PdfColor.fromInt(0xFF134836);
  static const marron = PdfColor.fromInt(0xFF5A240E);
  static const marronMedio = PdfColor.fromInt(0xFF7A411E);
  static const crema = PdfColor.fromInt(0xFFFFFDF7);
  static const cremaCampo = PdfColor.fromInt(0xFFFAF8F3);
  static const durazno = PdfColor.fromInt(0xFFFDE6C4);
  static const salvia = PdfColor.fromInt(0xFFD4E4CF);
  static const borde = PdfColor.fromInt(0xFFDED8CE);
  static const azul = PdfColor.fromInt(0xFF2C4A6F);
  static const naranja = PdfColor.fromInt(0xFFD97724);
  static const gris = PdfColor.fromInt(0xFF64748B);

  static pw.Widget encabezado(pw.MemoryImage? logo) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 7),
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: verde, width: 2)),
      ),
      child: pw.Row(
        children: [
          if (logo != null) ...[
            pw.Image(logo, width: 40, height: 35, fit: pw.BoxFit.contain),
            pw.SizedBox(width: 9),
          ],
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'PATITAS ESPOCH',
                  style: pw.TextStyle(
                    fontSize: 14,
                    fontWeight: pw.FontWeight.bold,
                    color: marron,
                  ),
                ),
                pw.Text(
                  'Sistema de gesti\u00f3n de fauna urbana',
                  style: const pw.TextStyle(fontSize: 8, color: gris),
                ),
              ],
            ),
          ),
          pw.Container(
            padding: const pw.EdgeInsets.all(6),
            decoration: pw.BoxDecoration(
              color: salvia,
              borderRadius: pw.BorderRadius.circular(5),
            ),
            child: pw.Text(
              'USO ADMINISTRATIVO',
              style: pw.TextStyle(
                fontSize: 7,
                color: verdeOscuro,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget piePagina(pw.Context contexto) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(top: 7),
      decoration: const pw.BoxDecoration(
        border: pw.Border(top: pw.BorderSide(color: borde, width: 0.6)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'Patitas ESPOCH | Uso administrativo',
            style: const pw.TextStyle(fontSize: 8, color: gris),
          ),
          pw.Text(
            'P\u00e1gina ${contexto.pageNumber} de '
            '${contexto.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: gris),
          ),
        ],
      ),
    );
  }

  static pw.Widget seccion(String titulo) {
    return pw.Container(
      width: double.infinity,
      margin: const pw.EdgeInsets.only(top: 8, bottom: 5),
      padding: const pw.EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: pw.BoxDecoration(
        color: durazno,
        borderRadius: pw.BorderRadius.circular(5),
      ),
      child: pw.Text(
        titulo,
        style: pw.TextStyle(
          color: marron,
          fontSize: 11,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
    );
  }

  static pw.Widget campo(String etiqueta, String valor) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 4),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            etiqueta,
            style: pw.TextStyle(
              color: marronMedio,
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            valor.trim().isEmpty ? 'Sin informaci\u00f3n' : valor,
            style: const pw.TextStyle(fontSize: 9),
          ),
        ],
      ),
    );
  }

  static pw.Widget indicador(String etiqueta, String valor) {
    return pw.Container(
      padding: const pw.EdgeInsets.all(7),
      decoration: pw.BoxDecoration(
        color: salvia,
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Column(
        children: [
          pw.Text(
            valor,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              color: verdeOscuro,
              fontSize: 15,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            etiqueta,
            textAlign: pw.TextAlign.center,
            style: const pw.TextStyle(color: marron, fontSize: 8),
          ),
        ],
      ),
    );
  }

  static pw.Widget observacion(String contenido) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 3),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Container(
            margin: const pw.EdgeInsets.only(top: 3),
            width: 4,
            height: 4,
            decoration: const pw.BoxDecoration(
              color: verde,
              shape: pw.BoxShape.circle,
            ),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: pw.Text(
              contenido,
              style: const pw.TextStyle(fontSize: 8, color: gris),
            ),
          ),
        ],
      ),
    );
  }
}
