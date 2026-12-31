import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../modelos/evento_trazabilidad.dart';
import '../modelos/evidencia_fotografica_informe.dart';
import '../modelos/informe_trazabilidad.dart';
import 'servicio_imagenes_informe.dart';
import 'servicio_seguridad_informes.dart';
import 'plantilla_pdf_ficha.dart';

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

    final esFicha = informe.modulo == 'Gestión de fichas de animales';

    documento.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(30),
        maxPages: 200,
        header: (_) =>
            esFicha ? PlantillaPdfFicha.encabezado(logo) : _encabezado(logo),
        footer: esFicha ? PlantillaPdfFicha.piePagina : _piePagina,
        build: (_) => esFicha
            ? _contenidoFicha(informe, imagenes)
            : [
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

  static String _etiquetaFicha(String valor) {
    const etiquetas = <String, String>{
      'pendiente': 'Pendiente',
      'en_revision': 'En revisión',
      'pendiente_decision': 'Pendiente de decisión',
      'aprobada': 'Aprobada',
      'aprobado': 'Aprobado',
      'devuelta': 'Devuelta',
      'rechazada': 'Rechazada',
      'archivada': 'Archivada',
      'favorable': 'Favorable',
      'desfavorable': 'Desfavorable',
      'condicionado': 'Condicionado',
      'no_evaluado': 'No evaluado',
      'sin_evaluar': 'Sin evaluar',
      'en_observacion': 'En observación',
    };

    return etiquetas[valor.trim().toLowerCase()] ?? valor;
  }

  static PdfColor _colorEventoFicha(TipoEventoTrazabilidad tipo) {
    switch (tipo) {
      case TipoEventoTrazabilidad.registro:
        return PlantillaPdfFicha.marronMedio;
      case TipoEventoTrazabilidad.asignacion:
      case TipoEventoTrazabilidad.verificacion:
        return PlantillaPdfFicha.azul;
      case TipoEventoTrazabilidad.modificacion:
        return PlantillaPdfFicha.naranja;
      case TipoEventoTrazabilidad.recomendacion:
        return PlantillaPdfFicha.marronMedio;
      case TipoEventoTrazabilidad.decisionAdministrativa:
      case TipoEventoTrazabilidad.vacunacion:
        return PlantillaPdfFicha.verde;
      case TipoEventoTrazabilidad.reapertura:
        return PlantillaPdfFicha.naranja;
      default:
        return PlantillaPdfFicha.gris;
    }
  }

  static bool _esCampoSanitario(String etiqueta) {
    final texto = etiqueta.toLowerCase();

    return texto.contains('vacun') ||
        texto.contains('dosis') ||
        texto.contains('comportamiento');
  }

  static List<pw.Widget> _camposFicha(
    Iterable<MapEntry<String, String>> datos,
  ) {
    final resultado = <pw.Widget>[];
    final pendientes = <MapEntry<String, String>>[];

    void agregarFila() {
      if (pendientes.isEmpty) return;

      final primero = pendientes.first;
      final segundo = pendientes.length > 1 ? pendientes[1] : null;

      resultado.add(
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: PlantillaPdfFicha.campo(
                primero.key,
                _etiquetaFicha(primero.value),
              ),
            ),
            pw.SizedBox(width: 10),
            pw.Expanded(
              child: segundo == null
                  ? pw.SizedBox()
                  : PlantillaPdfFicha.campo(
                      segundo.key,
                      _etiquetaFicha(segundo.value),
                    ),
            ),
          ],
        ),
      );

      pendientes.clear();
    }

    for (final dato in datos) {
      final etiqueta = dato.key.toLowerCase();

      final filaCompleta =
          dato.value.length > 95 ||
          etiqueta.contains('observaci') ||
          etiqueta.contains('características') ||
          etiqueta.contains('descripci') ||
          dato.value.contains('\n');

      if (filaCompleta) {
        agregarFila();

        resultado.add(
          PlantillaPdfFicha.campo(dato.key, _etiquetaFicha(dato.value)),
        );
      } else {
        pendientes.add(dato);

        if (pendientes.length == 2) {
          agregarFila();
        }
      }
    }

    agregarFila();

    return resultado;
  }

  static pw.Widget _datoEventoFicha(String etiqueta, String valor) {
    return pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 132,
            child: pw.Text(
              etiqueta,
              style: pw.TextStyle(
                fontSize: 8,
                fontWeight: pw.FontWeight.bold,
                color: PlantillaPdfFicha.marronMedio,
              ),
            ),
          ),
          pw.Expanded(
            child: pw.Text(
              _etiquetaFicha(valor),
              style: const pw.TextStyle(fontSize: 9),
            ),
          ),
        ],
      ),
    );
  }

  static List<pw.Widget> _eventoFicha(EventoTrazabilidad evento, int numero) {
    final color = _colorEventoFicha(evento.tipo);
    final datos = <pw.Widget>[];
    final referencias = <String>[];

    datos.add(_datoEventoFicha('Responsable', evento.responsableVisible));

    if (evento.rolResponsable != null) {
      datos.add(_datoEventoFicha('Rol', evento.rolResponsable!));
    }

    if (evento.estadoAnterior != null) {
      datos.add(_datoEventoFicha('Estado anterior', evento.estadoAnterior!));
    }

    if (evento.estadoNuevo != null) {
      datos.add(_datoEventoFicha('Estado nuevo', evento.estadoNuevo!));
    }

    if (evento.descripcion.trim().isNotEmpty &&
        evento.descripcion != 'Registro disponible en ${evento.origen}.') {
      datos.add(_datoEventoFicha('Descripción', evento.descripcion));
    }

    for (final detalle in evento.detalles.entries) {
      final etiqueta = detalle.key;
      final valor = detalle.value;

      if (etiqueta == 'Referencia del evento') {
        referencias.add('$etiqueta: $valor');
        continue;
      }

      if (etiqueta == 'Verificación relacionada' &&
          evento.id == 'verificacion_$valor') {
        continue;
      }

      if (etiqueta == 'Recomendación relacionada' &&
          evento.id == 'recomendacion_$valor') {
        continue;
      }

      if (etiqueta.toLowerCase().contains('relacionada')) {
        referencias.add('$etiqueta: $valor');
        continue;
      }

      datos.add(_datoEventoFicha(etiqueta, valor));
    }

    final encabezado = pw.Container(
      padding: const pw.EdgeInsets.all(6),
      decoration: pw.BoxDecoration(
        color: PlantillaPdfFicha.cremaCampo,
        border: pw.Border(left: pw.BorderSide(color: color, width: 3)),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Container(
            width: 22,
            height: 22,
            alignment: pw.Alignment.center,
            decoration: pw.BoxDecoration(
              color: color,
              shape: pw.BoxShape.circle,
            ),
            child: pw.Text(
              '$numero',
              style: const pw.TextStyle(color: PdfColors.white, fontSize: 9),
            ),
          ),
          pw.SizedBox(width: 7),
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  evento.titulo,
                  style: pw.TextStyle(
                    fontSize: 11,
                    color: color,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  _formatearFecha(evento.fecha),
                  style: const pw.TextStyle(
                    fontSize: 8,
                    color: PlantillaPdfFicha.gris,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final contenido = <pw.Widget>[
      encabezado,
      pw.SizedBox(height: 5),
      ...datos,
      pw.Text(
        'Origen: ${evento.origen}',
        style: const pw.TextStyle(fontSize: 8, color: PlantillaPdfFicha.gris),
      ),
      for (final referencia in referencias)
        pw.Text(
          referencia,
          style: const pw.TextStyle(
            fontSize: 7.5,
            color: PlantillaPdfFicha.gris,
          ),
        ),
      pw.SizedBox(height: 4),
      pw.Divider(color: PlantillaPdfFicha.borde, thickness: 0.5),
      pw.SizedBox(height: 3),
    ];

    final longitud =
        evento.descripcion.length +
        evento.detalles.values.fold<int>(
          0,
          (total, valor) => total + valor.length,
        );

    // Los eventos pequenos se mantienen unidos.
    // Los extensos conservan la paginacion flexible.
    if (longitud <= 650 &&
        evento.detalles.length <= 12 &&
        evento.responsableVisible.length <= 120) {
      return [
        pw.Inseparable(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: contenido,
          ),
        ),
      ];
    }

    return contenido;
  }

  static pw.Widget _resumenAnimalFicha(
    InformeTrazabilidad informe,
    Map<String, Uint8List> imagenes,
  ) {
    final datos = informe.datosGenerales;
    final fotos = informe.fotografiasActuales.toList();
    final foto = fotos.isEmpty ? null : fotos.first;
    final bytes = foto == null ? null : imagenes[foto.id];

    String valor(String clave) {
      final texto = datos[clave]?.trim() ?? '';
      return texto.isEmpty ? 'Sin informaci\u00f3n' : _etiquetaFicha(texto);
    }

    return pw.Inseparable(
      child: pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          color: PlantillaPdfFicha.cremaCampo,
          borderRadius: pw.BorderRadius.circular(8),
          border: pw.Border.all(color: PlantillaPdfFicha.borde, width: 0.7),
        ),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.SizedBox(
              width: 104,
              child: pw.Column(
                children: [
                  pw.Container(
                    width: 104,
                    height: 105,
                    alignment: pw.Alignment.center,
                    decoration: pw.BoxDecoration(
                      color: PlantillaPdfFicha.salvia,
                      borderRadius: pw.BorderRadius.circular(5),
                    ),
                    child: bytes == null
                        ? pw.Text(
                            'Fotograf\u00eda no disponible',
                            textAlign: pw.TextAlign.center,
                            style: const pw.TextStyle(
                              fontSize: 8,
                              color: PlantillaPdfFicha.gris,
                            ),
                          )
                        : pw.Image(
                            pw.MemoryImage(bytes),
                            fit: pw.BoxFit.contain,
                          ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'Fotograf\u00eda actual de referencia',
                    textAlign: pw.TextAlign.center,
                    style: const pw.TextStyle(
                      fontSize: 7,
                      color: PlantillaPdfFicha.gris,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'IDENTIFICACI\u00d3N ANIMAL',
                    style: pw.TextStyle(
                      fontSize: 8,
                      color: PlantillaPdfFicha.marronMedio,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    valor('Animal'),
                    style: pw.TextStyle(
                      fontSize: 19,
                      color: PlantillaPdfFicha.marron,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  pw.Text(
                    '${valor('Especie')} | ${valor('Sexo')}',
                    style: const pw.TextStyle(fontSize: 10),
                  ),
                  pw.SizedBox(height: 6),
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: pw.BoxDecoration(
                      color: PlantillaPdfFicha.salvia,
                      borderRadius: pw.BorderRadius.circular(4),
                    ),
                    child: pw.Text(
                      valor('Estado de revisi\u00f3n'),
                      style: pw.TextStyle(
                        fontSize: 9,
                        color: PlantillaPdfFicha.verdeOscuro,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.SizedBox(height: 6),
                  PlantillaPdfFicha.campo(
                    'Sector habitual actual',
                    valor('Sector habitual actual'),
                  ),
                  PlantillaPdfFicha.campo(
                    'Ficha activa',
                    valor('Ficha activa'),
                  ),
                  if (foto != null) ...[
                    pw.Text(
                      'Procedencia: ${foto.origen}',
                      style: const pw.TextStyle(
                        fontSize: 7.5,
                        color: PlantillaPdfFicha.gris,
                      ),
                    ),
                    if (foto.fecha != null)
                      pw.Text(
                        'Fecha registrada: '
                        '${_formatearFecha(foto.fecha)}',
                        style: const pw.TextStyle(fontSize: 7.5),
                      )
                    else
                      pw.Text(
                        'Fecha de captura no disponible.',
                        style: const pw.TextStyle(fontSize: 7.5),
                      ),
                    if (foto.descripcion != null)
                      pw.Text(
                        foto.descripcion!,
                        style: const pw.TextStyle(fontSize: 7.5),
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

  static List<pw.Widget> _contenidoFicha(
    InformeTrazabilidad informe,
    Map<String, Uint8List> imagenes,
  ) {
    final datos = informe.datosGenerales;

    const camposResumen = <String>{
      'Animal',
      'Especie',
      'Sexo',
      'Estado de revisi\u00f3n',
      'Sector habitual actual',
      'Ficha activa',
      'Ciclo de revisi\u00f3n',
      'Versi\u00f3n de ficha',
    };

    final generales = datos.entries.where(
      (dato) =>
          !_esCampoSanitario(dato.key) && !camposResumen.contains(dato.key),
    );

    final sanitarios = datos.entries.where(
      (dato) => _esCampoSanitario(dato.key),
    );

    final noDisponibles = informe.evidencias
        .where((e) => !imagenes.containsKey(e.id))
        .length;

    final idsEventos = informe.eventos.map((e) => e.id).toSet();

    final complementarias = informe.evidencias.where(
      (e) =>
          !e.esFotografiaActual &&
          (!e.perteneceAEvento || !idsEventos.contains(e.idEvento)),
    );

    return [
      pw.SizedBox(height: 9),
      pw.Text(
        informe.titulo,
        style: pw.TextStyle(
          fontSize: 19,
          color: PlantillaPdfFicha.marron,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
      pw.SizedBox(height: 3),
      pw.Text(
        'Generado: ${_formatearFecha(informe.fechaGeneracion)}',
        style: const pw.TextStyle(fontSize: 8, color: PlantillaPdfFicha.gris),
      ),
      pw.SizedBox(height: 8),

      // Resumen administrativo.
      pw.Row(
        children: [
          pw.Expanded(
            child: PlantillaPdfFicha.indicador(
              'Registros históricos',
              '${informe.totalEventos}',
            ),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: PlantillaPdfFicha.indicador(
              'Ciclo de revisión',
              datos['Ciclo de revisión'] ?? '-',
            ),
          ),
          pw.SizedBox(width: 6),
          pw.Expanded(
            child: PlantillaPdfFicha.indicador(
              'Versión actual',
              datos['Versión de ficha'] ?? '-',
            ),
          ),
        ],
      ),

      PlantillaPdfFicha.seccion('01. Información general'),

      _resumenAnimalFicha(informe, imagenes),
      pw.SizedBox(height: 6),

      for (final evidencia in informe.fotografiasActuales.skip(1))
        _evidencia(evidencia, imagenes[evidencia.id]),

      PlantillaPdfFicha.campo('Módulo', informe.modulo),
      PlantillaPdfFicha.campo(
        'Identificador del registro',
        informe.identificador,
      ),

      ..._camposFicha(generales),

      if (informe.tieneEvidencias)
        PlantillaPdfFicha.campo(
          'Fotografías incorporadas',
          '${informe.totalEvidencias - noDisponibles}'
              ' de ${informe.totalEvidencias}',
        ),

      if (sanitarios.isNotEmpty)
        if (sanitarios.length <= 12 &&
            sanitarios.every((dato) => dato.value.length <= 150) &&
            sanitarios.fold<int>(
                  0,
                  (total, dato) => total + dato.value.length,
                ) <=
                600)
          pw.Inseparable(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                PlantillaPdfFicha.seccion(
                  '02. Informaci\u00f3n sanitaria y comportamiento',
                ),
                ..._camposFicha(sanitarios),
              ],
            ),
          )
        else ...[
          PlantillaPdfFicha.seccion(
            '02. Informaci\u00f3n sanitaria y comportamiento',
          ),
          ..._camposFicha(sanitarios),
        ],

      PlantillaPdfFicha.seccion('03. Trayectoria cronológica'),

      if (!informe.tieneEventos)
        pw.Text(
          'No existen eventos históricos disponibles.',
          style: const pw.TextStyle(fontSize: 9),
        ),

      for (var i = 0; i < informe.eventos.length; i++) ...[
        ..._eventoFicha(informe.eventos[i], i + 1),

        for (final evidencia in informe.evidenciasDeEvento(
          informe.eventos[i].id,
        ))
          if (!evidencia.esFotografiaActual)
            _evidencia(evidencia, imagenes[evidencia.id]),
      ],

      if (complementarias.isNotEmpty) ...[
        PlantillaPdfFicha.seccion('04. Evidencias complementarias'),
        for (final evidencia in complementarias)
          _evidencia(evidencia, imagenes[evidencia.id]),
      ],

      PlantillaPdfFicha.seccion('Observaciones del informe'),

      if (informe.eventosSinFecha > 0)
        PlantillaPdfFicha.observacion(
          '${informe.eventosSinFecha} evento(s) sin fecha '
          'registrada se presentan al final.',
        ),

      if (noDisponibles > 0)
        PlantillaPdfFicha.observacion(
          '$noDisponibles fotografía(s) no pudieron '
          'incorporarse por disponibilidad, restricciones '
          'del entorno o límites de procesamiento.',
        ),

      if (informe.totalEvidencias > ServicioImagenesInforme.maximoFotografias)
        PlantillaPdfFicha.observacion(
          'La descarga está limitada a '
          '${ServicioImagenesInforme.maximoFotografias} '
          'referencias fotográficas por informe.',
        ),

      for (final observacion in informe.observaciones)
        PlantillaPdfFicha.observacion(observacion),

      PlantillaPdfFicha.observacion(
        'Las fotografías actuales no constituyen evidencia '
        'de eventos históricos anteriores.',
      ),

      PlantillaPdfFicha.observacion(
        'El documento refleja únicamente la información '
        'disponible al momento de su generación.',
      ),

      PlantillaPdfFicha.observacion(
        'La ausencia de un evento no demuestra que este '
        'no haya ocurrido.',
      ),
    ];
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
