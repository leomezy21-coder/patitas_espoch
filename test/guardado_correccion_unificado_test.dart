import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/revision_animal_modelo.dart';
import 'package:patitas_espoch/servicios/guardado_correccion_animal.dart';
import 'package:patitas_espoch/servicios/servicio_correccion_animal.dart';
import 'package:patitas_espoch/servicios/servicio_fotografias_animales.dart';

import 'servicio_correccion_animal_test.dart'
    show idAnimal, idSolicitud, otroId, fotografiaPrueba, errorCodigo;

const motivo = 'Corrección de la ficha del animal';

SolicitudEdicionFichaAnimal datosPrueba({
  String animal = idAnimal,
  int version = 1,
  String justificacion = motivo,
}) {
  return SolicitudEdicionFichaAnimal(
    idAnimal: animal,
    versionEsperada: version,
    nombre: 'Luna',
    especie: 'Perro',
    raza: 'Mestiza',
    sexo: 'Hembra',
    caracteristicasFisicas: 'Pelaje blanco',
    observaciones: '',
    motivo: justificacion,
  );
}

SolicitudSustitucionFotografia fotoPrueba({
  String animal = idAnimal,
  int version = 1,
  String justificacion = motivo,
}) {
  return SolicitudSustitucionFotografia(
    idAnimal: animal,
    idFotografia: idSolicitud,
    versionEsperada: version,
    motivo: justificacion,
    fotografia: fotografiaPrueba(),
  );
}

Map<String, dynamic> confirmar(SolicitudCorreccionAnimal solicitud) {
  final incremento =
      (solicitud.corregirDatos ? 1 : 0) +
      (solicitud.corregirFotografia ? 1 : 0);

  return {
    'correcto': true,
    'estado': 'completada',
    'id_solicitud': solicitud.idSolicitud,
    'id_animal': solicitud.idAnimal,
    'version_anterior': solicitud.versionEsperada,
    'version_resultante': solicitud.versionEsperada + incremento,
    'id_fotografia': solicitud.corregirFotografia
        ? solicitud.idSolicitud
        : null,
    'requiere_verificacion': true,
  };
}

void main() {
  tearDown(() {
    ServicioCorreccionAnimal.restaurarEjecutor();
  });

  test('G07-C01 guarda exclusivamente datos', () async {
    var llamadas = 0;

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      llamadas++;

      expect(solicitud.corregirDatos, isTrue);
      expect(solicitud.corregirFotografia, isFalse);
      expect(solicitud.fotografia, isNull);

      final datos = solicitud.contenido['datos'] as Map;

      expect(datos['nombre'], 'Luna');
      expect(datos['especie'], 'Perro');
      expect(datos['observaciones'], isNull);

      return confirmar(solicitud);
    });

    final guardado = GuardadoCorreccionAnimal(datos: datosPrueba());

    await guardado.guardar();

    expect(llamadas, 1);
    expect(guardado.completa, isTrue);
    expect(guardado.fotoConfirmada, isFalse);
    expect(guardado.resultado!.versionResultante, 2);
    expect(guardado.resultado!.idFotografia, isNull);
  });

  test('G07-C02 guarda exclusivamente fotografia', () async {
    var llamadas = 0;

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      llamadas++;

      expect(solicitud.corregirDatos, isFalse);
      expect(solicitud.corregirFotografia, isTrue);
      expect(solicitud.idSolicitud, idSolicitud);

      return confirmar(solicitud);
    });

    final guardado = GuardadoCorreccionAnimal(fotografia: fotoPrueba());

    await guardado.guardar();

    expect(llamadas, 1);
    expect(guardado.completa, isTrue);
    expect(guardado.fotoConfirmada, isTrue);
    expect(guardado.resultado!.idFotografia, idSolicitud);
  });

  test('G07-C03 guarda datos y fotografia en una llamada', () async {
    var llamadas = 0;

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      llamadas++;

      expect(solicitud.corregirDatos, isTrue);
      expect(solicitud.corregirFotografia, isTrue);
      expect(solicitud.versionEsperada, 1);

      return confirmar(solicitud);
    });

    final guardado = GuardadoCorreccionAnimal(
      datos: datosPrueba(),
      fotografia: fotoPrueba(),
    );

    await guardado.guardar();

    expect(llamadas, 1);
    expect(guardado.completa, isTrue);
    expect(guardado.fotoConfirmada, isTrue);
    expect(guardado.resultado!.versionResultante, 3);
  });

  test('G07-C04 rechaza un coordinador sin correcciones', () {
    expect(() => GuardadoCorreccionAnimal(), throwsA(isA<Exception>()));
  });

  test('G07-C05 rechaza animales diferentes', () {
    expect(
      () => GuardadoCorreccionAnimal(
        datos: datosPrueba(animal: otroId),
        fotografia: fotoPrueba(),
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('G07-C06 rechaza el incremento anticipado de version', () {
    expect(
      () => GuardadoCorreccionAnimal(
        datos: datosPrueba(version: 2),
        fotografia: fotoPrueba(version: 1),
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('G07-C07 rechaza motivos diferentes', () {
    expect(
      () => GuardadoCorreccionAnimal(
        datos: datosPrueba(justificacion: 'Otro motivo'),
        fotografia: fotoPrueba(),
      ),
      throwsA(isA<Exception>()),
    );
  });

  test('G07-C08 no confirma guardados parciales', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba((_) async {
      throw const ErrorCorreccionAnimal(
        'Error temporal',
        codigo: 'ERROR_POSTGRESQL',
      );
    });

    final guardado = GuardadoCorreccionAnimal(
      datos: datosPrueba(),
      fotografia: fotoPrueba(),
    );

    await expectLater(
      guardado.guardar(),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );

    expect(guardado.completa, isFalse);
    expect(guardado.fotoConfirmada, isFalse);
    expect(guardado.resultado, isNull);
  });

  test('G07-C09 reintenta la correccion combinada original', () async {
    final solicitudes = <SolicitudCorreccionAnimal>[];

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      solicitudes.add(solicitud);

      if (solicitudes.length == 1) {
        throw const ErrorCorreccionAnimal(
          'Error de conexión',
          codigo: 'ERROR_CONEXION',
        );
      }

      return confirmar(solicitud);
    });

    final guardado = GuardadoCorreccionAnimal(
      datos: datosPrueba(),
      fotografia: fotoPrueba(),
    );

    await expectLater(
      guardado.guardar(),
      throwsA(errorCodigo('ERROR_CONEXION')),
    );

    await guardado.guardar();

    expect(solicitudes.length, 2);
    expect(identical(solicitudes.first, solicitudes.last), isTrue);
    expect(solicitudes.first.contenido, solicitudes.last.contenido);
    expect(solicitudes.first.fotografia, solicitudes.last.fotografia);
    expect(guardado.completa, isTrue);
  });

  test('G07-C10 no vuelve a enviar una correccion completada', () async {
    var llamadas = 0;

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      llamadas++;
      return confirmar(solicitud);
    });

    final guardado = GuardadoCorreccionAnimal(datos: datosPrueba());

    await guardado.guardar();
    await guardado.guardar();
    await guardado.guardar();

    expect(llamadas, 1);
    expect(guardado.completa, isTrue);
  });

  test('G07-C11 respeta el tiempo de espera del backend', () async {
    var llamadas = 0;

    final fecha = DateTime.now().add(const Duration(minutes: 5));

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      llamadas++;

      return {
        'correcto': false,
        'estado': 'ocupada',
        'id_solicitud': solicitud.idSolicitud,
        'reintentar_despues': fecha.toIso8601String(),
      };
    });

    final guardado = GuardadoCorreccionAnimal(fotografia: fotoPrueba());

    await expectLater(
      guardado.guardar(),
      throwsA(errorCodigo('SOLICITUD_OCUPADA')),
    );

    await expectLater(
      guardado.guardar(),
      throwsA(errorCodigo('SOLICITUD_OCUPADA')),
    );

    expect(llamadas, 1);
    expect(guardado.completa, isFalse);
  });

  test('G07-C12 impide guardar dos veces simultaneamente', () async {
    final pendiente = Completer<Map<String, dynamic>>();

    var llamadas = 0;

    ServicioCorreccionAnimal.configurarEjecutorPrueba((_) {
      llamadas++;
      return pendiente.future;
    });

    final guardado = GuardadoCorreccionAnimal(
      datos: datosPrueba(),
      fotografia: fotoPrueba(),
    );

    final primera = guardado.guardar();

    try {
      await expectLater(guardado.guardar(), throwsA(isA<Exception>()));

      expect(llamadas, 1);
      expect(guardado.completa, isFalse);
    } finally {
      pendiente.complete(confirmar(guardado.solicitud));

      await primera;
    }

    expect(guardado.completa, isTrue);
    expect(llamadas, 1);
  });
}
