import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/servicios/servicio_fotografias_animales.dart';

const idAnimal = 'a2000000-0000-4000-8000-000000000001';

const idFotografia = 'a3000000-0000-4000-8000-000000000001';

const urlFotografia =
    'https://res.cloudinary.com/prueba/image/upload/'
    'v123456789/patitas_espoch/animales/'
    '$idAnimal/$idFotografia.jpg';

Uint8List imagenJpeg() {
  return Uint8List.fromList([255, 216, 255, 224, 0, 0, 0, 0]);
}

SolicitudSustitucionFotografia solicitud({
  String animal = idAnimal,
  String fotografia = idFotografia,
  int version = 1,
  String motivo = 'Actualizar fotografía.',
  Uint8List? bytes,
}) {
  return SolicitudSustitucionFotografia(
    idAnimal: animal,
    idFotografia: fotografia,
    versionEsperada: version,
    motivo: motivo,
    fotografia: bytes ?? imagenJpeg(),
  );
}

Map<String, dynamic> respuestaCorrecta({bool reintento = false}) {
  return {
    'correcto': true,
    'id_animal': idAnimal,
    'id_fotografia': idFotografia,
    'url_fotografia': urlFotografia,
    'reintento': reintento,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    ServicioFotografiasAnimales.restaurarEjecutor();
  });

  group('Validaciones de fotografías', () {
    test('01 - Reconoce JPEG', () {
      expect(ServicioFotografiasAnimales.detectarFormato(imagenJpeg()), 'jpg');
    });

    test('02 - Reconoce PNG', () {
      final bytes = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);

      expect(ServicioFotografiasAnimales.detectarFormato(bytes), 'png');
    });

    test('03 - Reconoce WebP', () {
      final bytes = Uint8List.fromList([
        82,
        73,
        70,
        70,
        0,
        0,
        0,
        0,
        87,
        69,
        66,
        80,
      ]);

      expect(ServicioFotografiasAnimales.detectarFormato(bytes), 'webp');
    });

    test('04 - Rechaza imagen vacía', () {
      expect(
        () => ServicioFotografiasAnimales.detectarFormato(Uint8List(0)),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('05 - Rechaza formato desconocido', () {
      expect(
        () => ServicioFotografiasAnimales.detectarFormato(Uint8List(20)),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('06 - Rechaza imágenes mayores a 5 MB', () {
      expect(
        () => ServicioFotografiasAnimales.detectarFormato(
          Uint8List(ServicioFotografiasAnimales.limiteFotografia + 1),
        ),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('07 - Acepta solicitud válida', () {
      expect(
        () => ServicioFotografiasAnimales.validarSolicitud(solicitud()),
        returnsNormally,
      );
    });

    test('08 - Rechaza animal inválido', () {
      expect(
        () => ServicioFotografiasAnimales.validarSolicitud(
          solicitud(animal: 'incorrecto'),
        ),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('09 - Rechaza fotografía inválida', () {
      expect(
        () => ServicioFotografiasAnimales.validarSolicitud(
          solicitud(fotografia: 'incorrecto'),
        ),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('10 - Rechaza versión cero', () {
      expect(
        () =>
            ServicioFotografiasAnimales.validarSolicitud(solicitud(version: 0)),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('11 - Rechaza motivo vacío', () {
      expect(
        () => ServicioFotografiasAnimales.validarSolicitud(
          solicitud(motivo: '   '),
        ),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('12 - Rechaza motivo superior a 500 caracteres', () {
      expect(
        () => ServicioFotografiasAnimales.validarSolicitud(
          solicitud(motivo: List.filled(501, 'a').join()),
        ),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('13 - Normaliza espacios del motivo', () {
      expect(
        solicitud(motivo: '  Nueva fotografía  ').datos['motivo'],
        'Nueva fotografía',
      );
    });
  });

  group('Operaciones de sustitución', () {
    test('14 - Procesa respuesta correcta', () async {
      ServicioFotografiasAnimales.configurarEjecutorPrueba(
        (_) async => respuestaCorrecta(),
      );

      final resultado = await ServicioFotografiasAnimales.sustituir(
        solicitud(),
      );

      expect(resultado.idAnimal, idAnimal);
      expect(resultado.idFotografia, idFotografia);
      expect(resultado.urlFotografia, urlFotografia);
      expect(resultado.reintento, isFalse);
    });

    test('15 - Reconoce operación recuperada', () async {
      ServicioFotografiasAnimales.configurarEjecutorPrueba(
        (_) async => respuestaCorrecta(reintento: true),
      );

      final resultado = await ServicioFotografiasAnimales.sustituir(
        solicitud(),
      );

      expect(resultado.reintento, isTrue);
    });

    test('16 - Rechaza respuesta de otro animal', () async {
      ServicioFotografiasAnimales.configurarEjecutorPrueba(
        (_) async => {...respuestaCorrecta(), 'id_animal': 'otro-animal'},
      );

      await expectLater(
        ServicioFotografiasAnimales.sustituir(solicitud()),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('17 - Rechaza URL de servidor externo', () async {
      ServicioFotografiasAnimales.configurarEjecutorPrueba(
        (_) async => {
          ...respuestaCorrecta(),
          'url_fotografia': 'https://ejemplo.invalid/foto.jpg',
        },
      );

      await expectLater(
        ServicioFotografiasAnimales.sustituir(solicitud()),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('18 - Rechaza fotografía con ruta incorrecta', () async {
      ServicioFotografiasAnimales.configurarEjecutorPrueba(
        (_) async => {
          ...respuestaCorrecta(),
          'url_fotografia':
              'https://res.cloudinary.com/prueba/image/upload/'
              'v123456789/otra-fotografia.jpg',
        },
      );

      await expectLater(
        ServicioFotografiasAnimales.sustituir(solicitud()),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );
    });

    test('19 - Bloquea operaciones simultáneas', () async {
      final completer = Completer<Map<String, dynamic>>();

      ServicioFotografiasAnimales.configurarEjecutorPrueba(
        (_) => completer.future,
      );

      final primera = ServicioFotografiasAnimales.sustituir(solicitud());

      try {
        expect(ServicioFotografiasAnimales.operacionEnCurso(idAnimal), isTrue);

        await expectLater(
          ServicioFotografiasAnimales.sustituir(solicitud()),
          throwsA(isA<ErrorFotografiaAnimal>()),
        );
      } finally {
        completer.complete(respuestaCorrecta());
        await primera;
      }

      expect(ServicioFotografiasAnimales.operacionEnCurso(idAnimal), isFalse);
    });

    test('20 - Libera bloqueo después de un error', () async {
      ServicioFotografiasAnimales.configurarEjecutorPrueba((_) async {
        throw const ErrorFotografiaAnimal('Error simulado.');
      });

      await expectLater(
        ServicioFotografiasAnimales.sustituir(solicitud()),
        throwsA(isA<ErrorFotografiaAnimal>()),
      );

      expect(ServicioFotografiasAnimales.operacionEnCurso(idAnimal), isFalse);
    });
  });
}
