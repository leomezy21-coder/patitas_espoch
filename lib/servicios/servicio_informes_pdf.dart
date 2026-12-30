import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../modelos/evento_trazabilidad.dart';
import '../modelos/evidencia_fotografica_informe.dart';
import '../modelos/informe_trazabilidad.dart';
import 'servicio_imagenes_informe.dart';
import 'servicio_seguridad_informes.dart';

import 'package:image/image.dart' as img;

/// Generador reutilizable de informes administrativos.
class ServicioInformesPdf {
  ServicioInformesPdf._();

  static const _verde = PdfColor.fromInt(0xFF174B3A);
  static const _gris = PdfColor.fromInt(0xFF64748B);
  static const _fondo = PdfColor.fromInt(0xFFF1F5F3);
  static const _borde = PdfColor.fromInt(0xFFCBD5E1);

  static Future<Uint8List> generar({
    required InformeTrazabilidad informe,
    required String idUsuarioEsperado,
  }) async {
    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    final imagenes = await ServicioImagenesInforme.obtenerImagenes(
      evidencias: informe.evidencias,
      idUsuarioEsperado: idUsuarioEsperado,
    );

    final logo = await _cargarLogo();

    final documento = pw.Document(
      title: informe.titulo,
      author: 'Patitas ESPOCH',
      creator: 'Patitas ESPOCH',
    );

    final idsEventos = informe.eventos.map((e) => e.id).toSet();

    final evidenciasComplementarias = informe.evidencias.where(
      (evidencia) =>
          !evidencia.esFotografiaActual &&
          (!evidencia.perteneceAEvento ||
              !idsEventos.contains(evidencia.idEvento)),
    );

    final noDisponibles = informe.evidencias
        .where((evidencia) => !imagenes.containsKey(evidencia.id))
        .length;

    documento.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(30),
        maxPages: 200,
        header: (_) => _encabezado(logo),
        footer: _piePagina,
        build: (_) => [
          pw.SizedBox(height: 15),
          pw.Text(
            informe.titulo,
            style: pw.TextStyle(
              fontSize: 20,
              fontWeight: pw.FontWeight.bold,
              color: _verde,
            ),
          ),
          pw.SizedBox(height: 5),
          pw.Text(
            'Generado: ${_formatearFecha(informe.fechaGeneracion)}',
            style: const pw.TextStyle(fontSize: 9, color: _gris),
          ),
          pw.SizedBox(height: 15),

          // Información general.
          _tituloSeccion('01. Información general'),
          pw.SizedBox(height: 8),
          _campo('Módulo', informe.modulo),
          _campo('Identificador', informe.identificador),

          ..._informacionGeneral(informe.datosGenerales),

          _campo('Eventos registrados', '${informe.totalEventos}'),

          if (informe.tieneEvidencias)
            _campo(
              'Fotografías incorporadas',
              '${informe.totalEvidencias - noDisponibles}'
                  ' de ${informe.totalEvidencias}',
            ),

          // Fotografías actuales.
          for (final evidencia in informe.fotografiasActuales)
            _evidencia(evidencia, imagenes[evidencia.id]),

          pw.SizedBox(height: 18),

          // Trayectoria cronológica.
          _tituloSeccion('02. Trayectoria cronológica'),
          pw.SizedBox(height: 10),

          if (!informe.tieneEventos)
            pw.Text(
              'No existen eventos históricos disponibles.',
              style: const pw.TextStyle(fontSize: 10, color: _gris),
            ),

          for (var i = 0; i < informe.eventos.length; i++) ...[
            ..._evento(informe.eventos[i], i + 1),

            for (final evidencia in informe.evidenciasDeEvento(
              informe.eventos[i].id,
            ))
              if (!evidencia.esFotografiaActual)
                _evidencia(evidencia, imagenes[evidencia.id]),

            pw.SizedBox(height: 3),
            pw.Divider(color: _borde, thickness: 0.5),
            pw.SizedBox(height: 4),
          ],

          // Evidencias complementarias.
          if (evidenciasComplementarias.isNotEmpty) ...[
            pw.SizedBox(height: 12),
            _tituloSeccion('03. Evidencias complementarias'),
            pw.SizedBox(height: 8),

            for (final evidencia in evidenciasComplementarias)
              _evidencia(evidencia, imagenes[evidencia.id]),
          ],

          pw.SizedBox(height: 15),
          _tituloSeccion('Observaciones del informe'),
          pw.SizedBox(height: 8),

          if (informe.eventosSinFecha > 0)
            _observacion(
              '${informe.eventosSinFecha} evento(s) sin fecha '
              'registrada se presentan al final.',
            ),

          if (noDisponibles > 0)
            _observacion(
              '$noDisponibles fotografía(s) no pudieron '
              'incorporarse por disponibilidad, restricciones '
              'del entorno o límites de procesamiento.',
            ),

          if (informe.totalEvidencias >
              ServicioImagenesInforme.maximoFotografias)
            _observacion(
              'La descarga está limitada a '
              '${ServicioImagenesInforme.maximoFotografias} '
              'referencias fotográficas por informe.',
            ),

          for (final observacion in informe.observaciones)
            _observacion(observacion),

          _observacion(
            'Las fotografías actuales no constituyen evidencia '
            'de eventos históricos anteriores.',
          ),

          _observacion(
            'El documento refleja únicamente la información '
            'disponible al momento de su generación.',
          ),

          _observacion(
            'La ausencia de un evento no demuestra que este '
            'no haya ocurrido.',
          ),
        ],
      ),
    );

    final bytes = await documento.save();

    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    return bytes;
  }

  static Future<pw.MemoryImage?> _cargarLogo() async {
    try {
      final datos = await rootBundle.load('assets/imagenes/logo_patitas.png');

      final bytes = datos.buffer.asUint8List(
        datos.offsetInBytes,
        datos.lengthInBytes,
      );

      final original = img.decodeImage(bytes);

      if (original == null) return null;

      final mayor = original.width > original.height
          ? original.width
          : original.height;

      final optimizado = mayor <= 180
          ? original
          : img.copyResize(
              original,
              width: original.width >= original.height ? 180 : null,
              height: original.height > original.width ? 180 : null,
              interpolation: img.Interpolation.average,
            );

      return pw.MemoryImage(img.encodePng(optimizado));
    } catch (_) {
      return null;
    }
  }

  static pw.Widget _encabezado(pw.MemoryImage? logo) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 10),
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: _verde, width: 2)),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          if (logo != null) ...[
            pw.Image(logo, width: 45, height: 45, fit: pw.BoxFit.contain),
            pw.SizedBox(width: 10),
          ],
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'PATITAS ESPOCH',
                  style: pw.TextStyle(
                    fontSize: 18,
                    color: _verde,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  'Sistema de gestión de fauna urbana',
                  style: const pw.TextStyle(fontSize: 9, color: _gris),
                ),
              ],
            ),
          ),
          pw.Text(
            'TRAZABILIDAD',
            style: const pw.TextStyle(fontSize: 9, color: _verde),
          ),
        ],
      ),
    );
  }

  static pw.Widget _tituloSeccion(String titulo) {
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.all(6),
      color: _fondo,
      child: pw.Text(
        titulo,
        style: pw.TextStyle(
          fontSize: 12,
          color: _verde,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
    );
  }

  static List<pw.Widget> _informacionGeneral(Map<String, String> datos) {
    final resultado = <pw.Widget>[];
    final pendientes = <MapEntry<String, String>>[];

    void agregarFila() {
      if (pendientes.isEmpty) return;

      resultado.add(
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 4),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: _campoCompacto(
                  pendientes.first.key,
                  pendientes.first.value,
                ),
              ),
              pw.SizedBox(width: 12),
              pw.Expanded(
                child: pendientes.length > 1
                    ? _campoCompacto(pendientes[1].key, pendientes[1].value)
                    : pw.SizedBox(),
              ),
            ],
          ),
        ),
      );

      pendientes.clear();
    }

    for (final dato in datos.entries) {
      final etiqueta = dato.key.toLowerCase();

      final ocupaFilaCompleta =
          dato.value.length > 90 ||
          etiqueta.contains('descrip') ||
          etiqueta.contains('observaci') ||
          etiqueta.contains('recomendaci');

      if (ocupaFilaCompleta) {
        agregarFila();

        resultado.add(
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 4),
            child: _campoCompacto(dato.key, dato.value),
          ),
        );

        continue;
      }

      pendientes.add(dato);

      if (pendientes.length == 2) {
        agregarFila();
      }
    }

    agregarFila();

    return resultado;
  }

  static pw.Widget _campoCompacto(String etiqueta, String valor) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          etiqueta,
          style: pw.TextStyle(
            fontSize: 8,
            color: _gris,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          valor.trim().isEmpty ? 'No registrado' : valor,
          style: const pw.TextStyle(fontSize: 9),
        ),
      ],
    );
  }

  static pw.Widget _campo(String etiqueta, String valor) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 125,
            child: pw.Text(
              etiqueta,
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
            ),
          ),
          pw.Expanded(
            child: pw.Text(
              valor.trim().isEmpty ? 'No registrado' : valor,
              style: const pw.TextStyle(fontSize: 10),
            ),
          ),
        ],
      ),
    );
  }

  static List<pw.Widget> _evento(EventoTrazabilidad evento, int numero) {
    return [
      // Mantiene juntos el encabezado y los datos principales.
      pw.Container(
        padding: const pw.EdgeInsets.all(6),
        decoration: const pw.BoxDecoration(
          color: _fondo,
          border: pw.Border(left: pw.BorderSide(color: _verde, width: 3)),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Container(
                  width: 22,
                  height: 22,
                  alignment: pw.Alignment.center,
                  decoration: const pw.BoxDecoration(
                    color: _verde,
                    shape: pw.BoxShape.circle,
                  ),
                  child: pw.Text(
                    '$numero',
                    style: const pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 10,
                    ),
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        _formatearFecha(evento.fecha),
                        style: const pw.TextStyle(fontSize: 9, color: _gris),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        evento.titulo,
                        style: pw.TextStyle(
                          fontSize: 12,
                          color: _verde,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            pw.SizedBox(height: 4),
            _campo('Responsable', evento.responsableVisible),
            if (evento.rolResponsable != null)
              _campo('Rol', evento.rolResponsable!),
            if (evento.estadoAnterior != null)
              _campo('Estado anterior', evento.estadoAnterior!),
            if (evento.estadoNuevo != null)
              _campo('Estado nuevo', evento.estadoNuevo!),
          ],
        ),
      ),
      pw.SizedBox(height: 3),

      if (evento.descripcion.trim().isNotEmpty)
        pw.Text(evento.descripcion, style: const pw.TextStyle(fontSize: 10)),

      for (final detalle in evento.detalles.entries)
        _campo(detalle.key, detalle.value),

      _campo('Origen del registro', evento.origen),
    ];
  }

  static pw.Widget _evidencia(
    EvidenciaFotograficaInforme evidencia,
    Uint8List? bytes,
  ) {
    final fechaVisible = evidencia.fecha == null
        ? evidencia.esFotografiaActual
              ? 'Fecha de captura no disponible'
              : 'No registrada'
        : _formatearFecha(evidencia.fecha);

    return pw.Inseparable(
      child: pw.Container(
        margin: const pw.EdgeInsets.symmetric(vertical: 5),
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: _borde, width: 0.7),
        ),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(
              width: 155,
              child: bytes != null
                  ? pw.Image(
                      pw.MemoryImage(bytes),
                      width: 155,
                      height: 115,
                      fit: pw.BoxFit.contain,
                    )
                  : pw.Container(
                      height: 85,
                      padding: const pw.EdgeInsets.all(8),
                      alignment: pw.Alignment.center,
                      color: _fondo,
                      child: pw.Text(
                        'Fotograf\u00eda no disponible',
                        textAlign: pw.TextAlign.center,
                        style: const pw.TextStyle(fontSize: 9, color: _gris),
                      ),
                    ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    evidencia.titulo,
                    style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                      color: _verde,
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  _campoCompacto('Fecha', fechaVisible),
                  pw.SizedBox(height: 4),
                  _campoCompacto('Procedencia', evidencia.origen),
                  if (evidencia.descripcion != null &&
                      evidencia.descripcion!.trim().isNotEmpty) ...[
                    pw.SizedBox(height: 4),
                    _campoCompacto('Descripci\u00f3n', evidencia.descripcion!),
                  ],
                  if (evidencia.esFotografiaActual) ...[
                    pw.SizedBox(height: 5),
                    pw.Text(
                      'Imagen actual de referencia. '
                      'No constituye evidencia de la fecha '
                      'del evento hist\u00f3rico.',
                      style: const pw.TextStyle(fontSize: 8, color: _gris),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _observacion(String texto) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2),
      child: pw.Text(
        '- $texto',
        style: const pw.TextStyle(fontSize: 8.5, color: _gris),
      ),
    );
  }

  static pw.Widget _piePagina(pw.Context context) {
    return pw.Container(
      padding: const pw.EdgeInsets.only(top: 8),
      decoration: const pw.BoxDecoration(
        border: pw.Border(top: pw.BorderSide(color: _borde)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'Patitas ESPOCH | Uso administrativo',
            style: const pw.TextStyle(fontSize: 8, color: _gris),
          ),
          pw.Text(
            'Página ${context.pageNumber} de ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: _gris),
          ),
        ],
      ),
    );
  }

  static String _formatearFecha(DateTime? fecha) {
    if (fecha == null) return 'Fecha no registrada';

    final local = fecha.toLocal();

    String dos(int valor) => valor.toString().padLeft(2, '0');

    return '${dos(local.day)}/${dos(local.month)}/${local.year}'
        ' - ${dos(local.hour)}:${dos(local.minute)}'
        ':${dos(local.second)}';
  }
}
