import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

import '../modelos/evidencia_fotografica_informe.dart';
import 'configuracion_entorno.dart';
import 'servicio_fotografias_animales.dart';
import 'servicio_seguridad_informes.dart';

import 'package:image/image.dart' as img;

/// Recupera imágenes existentes exclusivamente para informes.
/// No modifica fotografías ni realiza escrituras en Supabase.
abstract final class ServicioImagenesInforme {
  static const int limiteBytes = 5 * 1024 * 1024;
  static const int dimensionMaxima = 800;
  static const int maximoFotografias = 20;
  static const int calidadJpeg = 80;
  static const Duration tiempoMaximo = Duration(seconds: 12);

  /// Solo admite direcciones HTTPS de Cloudinary.
  static bool urlPermitida(String url) {
    final uri = Uri.tryParse(url.trim());

    return uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'res.cloudinary.com' &&
        uri.userInfo.isEmpty &&
        !uri.hasPort &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        uri.pathSegments.length >= 4 &&
        uri.pathSegments[1] == 'image' &&
        uri.pathSegments[2] == 'upload';
  }

  static Future<Map<String, Uint8List>> obtenerImagenes({
    required Iterable<EvidenciaFotograficaInforme> evidencias,
    required String idUsuarioEsperado,
  }) async {
    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    if (!ConfiguracionEntorno.habilitarServiciosExternos) {
      return const {};
    }

    final resultado = <String, Uint8List>{};
    final imagenesPorUrl = <String, Uint8List?>{};

    for (final evidencia in evidencias.take(maximoFotografias)) {
      await ServicioSeguridadInformes.verificarAcceso(
        idUsuarioEsperado: idUsuarioEsperado,
      );

      final url = evidencia.url.trim();

      if (!urlPermitida(url)) continue;

      if (!imagenesPorUrl.containsKey(url)) {
        imagenesPorUrl[url] = await _descargarImagen(url);
      }

      final imagen = imagenesPorUrl[url];

      if (imagen != null) {
        resultado[evidencia.id] = imagen;
      }
    }

    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    return Map.unmodifiable(resultado);
  }

  static Future<Uint8List?> _descargarImagen(String url) async {
    final cliente = http.Client();

    try {
      return await _recuperarBytes(cliente, url).timeout(tiempoMaximo);
    } catch (_) {
      // Una fotografía no disponible no impide generar el informe.
      return null;
    } finally {
      cliente.close();
    }
  }

  static Future<Uint8List?> _recuperarBytes(
    http.Client cliente,
    String url,
  ) async {
    final solicitud = http.Request('GET', Uri.parse(url))
      ..followRedirects = false;

    final respuesta = await cliente.send(solicitud);

    if (respuesta.statusCode != 200) return null;

    final longitud = respuesta.contentLength;

    if (longitud != null && longitud > limiteBytes) {
      return null;
    }

    final tipo = respuesta.headers['content-type']
        ?.split(';')
        .first
        .trim()
        .toLowerCase();

    if (!const {'image/jpeg', 'image/png', 'image/webp'}.contains(tipo)) {
      return null;
    }

    final acumulador = BytesBuilder(copy: false);
    var total = 0;

    await for (final fragmento in respuesta.stream) {
      total += fragmento.length;

      if (total > limiteBytes) return null;

      acumulador.add(fragmento);
    }

    final bytes = acumulador.takeBytes();

    // Reutiliza la validación fotográfica existente.
    ServicioFotografiasAnimales.detectarFormato(bytes);

    return _redimensionar(bytes);
  }

  static Future<Uint8List?> _redimensionar(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);

    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? imagen;

    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);

      final ancho = descriptor.width;
      final alto = descriptor.height;

      if (ancho <= 0 || alto <= 0) return null;

      if (ancho > 12000 || alto > 12000 || ancho * alto > 40000000) {
        return null;
      }

      final mayor = ancho > alto ? ancho : alto;

      final escala = mayor > dimensionMaxima ? dimensionMaxima / mayor : 1.0;

      final anchoFinal = (ancho * escala).round().clamp(1, dimensionMaxima);

      final altoFinal = (alto * escala).round().clamp(1, dimensionMaxima);

      codec = await descriptor.instantiateCodec(
        targetWidth: anchoFinal,
        targetHeight: altoFinal,
      );

      final fotograma = await codec.getNextFrame();
      imagen = fotograma.image;

      final datos = await imagen.toByteData(format: ui.ImageByteFormat.png);

      if (datos == null) return null;

      final bytesPng = datos.buffer.asUint8List(
        datos.offsetInBytes,
        datos.lengthInBytes,
      );

      final imagenProcesada = img.decodePng(bytesPng);

      if (imagenProcesada == null) return null;

      // Fondo blanco para imágenes con transparencia.
      final fondo = img.Image(
        width: imagenProcesada.width,
        height: imagenProcesada.height,
        numChannels: 3,
      );

      img.fill(fondo, color: img.ColorRgb8(255, 255, 255));

      img.compositeImage(fondo, imagenProcesada);

      return img.encodeJpg(fondo, quality: calidadJpeg);
    } finally {
      imagen?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }
}
