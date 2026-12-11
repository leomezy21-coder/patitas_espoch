import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

/// Construye el mismo PNG para la vista previa y la descarga.
/// No cambia el contenido del QR ni hace solicitudes a QuickChart.
class PlacaQrPatitas {
  static const _crema = Color(0xFFFDF2E3);
  static const _cafe = Color(0xFF542B18);
  static const _verde = Color(0xFF196B53);
  static const _naranja = Color(0xFFF47721);
  static const _blanco = Color(0xFFFFFFFF);
  static const _ancho = 1080;
  static const _alto = 1600;

  static Future<Uint8List> generar({
    required Uint8List qr,
    required String nombre,
    required String? urlFotografia,
  }) async {
    ui.Image? codigo;
    ui.Image? logo;
    ui.Image? foto;
    ui.Picture? dibujo;
    ui.Image? salida;
    try {
      codigo = await _decodificar(qr);
      if (codigo.width != codigo.height) {
        throw const FormatException('La imagen QR no es cuadrada.');
      }
      final asset = await rootBundle.load('assets/imagenes/logo_placa_qr.png');
      logo = await _decodificar(
        asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
      );
      final url = urlFotografia?.trim() ?? '';
      if (url.isNotEmpty) {
        final uri = Uri.tryParse(url);
        if (uri == null ||
            !uri.hasAuthority ||
            !['http', 'https'].contains(uri.scheme)) {
          throw const FormatException('URL de fotografía inválida.');
        }
        final cliente = http.Client();
        try {
          final respuesta = await cliente
              .get(uri)
              .timeout(const Duration(seconds: 12));
          if (respuesta.statusCode < 200 || respuesta.statusCode >= 300) {
            throw StateError('No se pudo obtener la fotografía.');
          }
          foto = await _decodificar(respuesta.bodyBytes, ancho: 600);
        } finally {
          cliente.close();
        }
      }
      final grabador = ui.PictureRecorder();
      final lienzo = Canvas(grabador);
      const marco = Rect.fromLTWH(16, 16, 1048, 1568);
      final borde = RRect.fromRectAndRadius(marco, const Radius.circular(56));
      lienzo.drawColor(_crema, BlendMode.src);
      lienzo.save();
      lienzo.clipRRect(borde);
      lienzo.drawRect(
        const Rect.fromLTWH(0, 0, 1080, 1600),
        Paint()..color = _crema,
      );
      lienzo.drawRect(
        const Rect.fromLTWH(0, 1540, 1080, 60),
        Paint()..color = _naranja,
      );
      _huella(lienzo, const Offset(142, 312), 0.85, const Color(0xFFF8D299));
      _huella(lienzo, const Offset(938, 470), 0.85, const Color(0xFFF8D299));
      _huella(lienzo, const Offset(540, 1561), 0.27, _blanco);

      // Logo suministrado, sin sustituirlo por texto ni redibujarlo.
      const rectLogo = Rect.fromLTWH(411, 26, 258, 258);
      lienzo.save();
      lienzo.clipRRect(
        RRect.fromRectAndRadius(rectLogo, const Radius.circular(129)),
      );
      _imagenCubierta(lienzo, logo, rectLogo);
      lienzo.restore();

      const centroFoto = Offset(540, 405);
      lienzo.drawCircle(centroFoto, 146, Paint()..color = _verde);
      lienzo.drawCircle(
        centroFoto,
        137,
        Paint()..color = const Color(0xFFE4F1E8),
      );
      if (foto != null) {
        final recorte = ui.Path()
          ..addOval(Rect.fromCircle(center: centroFoto, radius: 137));
        lienzo.save();
        lienzo.clipPath(recorte);
        _imagenCubierta(
          lienzo,
          foto,
          Rect.fromCircle(center: centroFoto, radius: 137),
        );
        lienzo.restore();
      } else {
        _huella(lienzo, const Offset(540, 378), 1.2, _verde);
        _texto(lienzo, 'Sin fotografía', 540, 451, 210, 23, _verde);
      }

      // Fondo blanco y margen exterior adicional; nada se superpone al QR.
      const marcoQr = Rect.fromLTWH(176, 568, 728, 728);
      final redondeadoQr = RRect.fromRectAndRadius(
        marcoQr,
        const Radius.circular(37),
      );
      lienzo.drawRRect(redondeadoQr, Paint()..color = _blanco);
      lienzo.drawRRect(
        redondeadoQr,
        Paint()
          ..color = _verde
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6,
      );
      const areaQr = Rect.fromLTWH(220, 612, 640, 640);
      lienzo.drawImageRect(
        codigo,
        Rect.fromLTWH(0, 0, codigo.width.toDouble(), codigo.height.toDouble()),
        areaQr,
        Paint()..filterQuality = FilterQuality.none,
      );

      // Nombre en un hueso, con tamaño adaptable para nombres largos.
      final hueso = ui.Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            const Rect.fromLTWH(222, 1330, 636, 96),
            const Radius.circular(48),
          ),
        )
        ..addOval(const Rect.fromLTWH(188, 1314, 92, 72))
        ..addOval(const Rect.fromLTWH(188, 1370, 92, 72))
        ..addOval(const Rect.fromLTWH(800, 1314, 92, 72))
        ..addOval(const Rect.fromLTWH(800, 1370, 92, 72));
      lienzo.drawPath(hueso, Paint()..color = _cafe);
      _texto(
        lienzo,
        _nombreVisible(nombre),
        540,
        1378,
        568,
        66,
        _blanco,
        negrita: true,
      );
      _texto(
        lienzo,
        'Animal comunitario',
        540,
        1464,
        920,
        39,
        _cafe,
        negrita: true,
      );
      _texto(lienzo, 'Escanea para conocerme', 540, 1506, 920, 36, _cafe);
      lienzo.restore();
      lienzo.drawRRect(
        borde,
        Paint()
          ..color = _cafe
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8,
      );
      dibujo = grabador.endRecording();
      salida = await dibujo.toImage(_ancho, _alto);
      final datos = await salida.toByteData(format: ui.ImageByteFormat.png);
      if (datos == null) {
        throw StateError('No se pudo crear el PNG de la placa.');
      }
      return datos.buffer.asUint8List(datos.offsetInBytes, datos.lengthInBytes);
    } finally {
      codigo?.dispose();
      logo?.dispose();
      foto?.dispose();
      salida?.dispose();
      dibujo?.dispose();
    }
  }

  // Capitalización de presentación: no modifica el nombre almacenado.
  static String _nombreVisible(String nombre) {
    final limpio = nombre.trim();
    if (limpio.isEmpty) return 'Animal';
    final inicial = String.fromCharCode(limpio.runes.first);
    return '${inicial.toUpperCase()}${limpio.substring(inicial.length)}';
  }

  static Future<ui.Image> _decodificar(Uint8List bytes, {int? ancho}) async {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: ancho,
      allowUpscaling: false,
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  static void _imagenCubierta(Canvas canvas, ui.Image imagen, Rect destino) {
    final ancho = imagen.width.toDouble();
    final alto = imagen.height.toDouble();
    final proporcion = destino.width / destino.height;
    final anchoFuente = ancho / alto > proporcion ? alto * proporcion : ancho;
    final altoFuente = ancho / alto > proporcion ? alto : ancho / proporcion;
    canvas.drawImageRect(
      imagen,
      Rect.fromLTWH(
        (ancho - anchoFuente) / 2,
        (alto - altoFuente) / 2,
        anchoFuente,
        altoFuente,
      ),
      destino,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  static void _texto(
    Canvas canvas,
    String texto,
    double x,
    double y,
    double ancho,
    double tamano,
    Color color, {
    bool negrita = false,
  }) {
    final pintor = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 1,
      ellipsis: '…',
    );
    var fuente = tamano;
    try {
      while (true) {
        pintor.text = TextSpan(
          text: texto,
          style: TextStyle(
            color: color,
            fontSize: fuente,
            fontWeight: negrita ? FontWeight.w800 : FontWeight.w600,
          ),
        );
        pintor.layout(maxWidth: ancho);
        if (!pintor.didExceedMaxLines || fuente <= 27) {
          break;
        }
        fuente -= 3;
      }
      pintor.paint(canvas, Offset(x - pintor.width / 2, y - pintor.height / 2));
    } finally {
      pintor.dispose();
    }
  }

  static void _huella(
    Canvas canvas,
    Offset centro,
    double escala,
    Color color,
  ) {
    canvas.save();
    canvas.translate(centro.dx, centro.dy);
    canvas.scale(escala);
    final pintura = Paint()..color = color;
    canvas.drawOval(const Rect.fromLTWH(-40, -2, 80, 60), pintura);
    canvas.drawOval(const Rect.fromLTWH(-58, -42, 27, 38), pintura);
    canvas.drawOval(const Rect.fromLTWH(-25, -60, 29, 43), pintura);
    canvas.drawOval(const Rect.fromLTWH(9, -60, 29, 43), pintura);
    canvas.drawOval(const Rect.fromLTWH(42, -42, 27, 38), pintura);
    canvas.restore();
  }
}
