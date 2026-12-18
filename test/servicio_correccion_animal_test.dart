import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/servicios/servicio_correccion_animal.dart';

const idAnimal = '11111111-1111-4111-8111-111111111111';
const idSolicitud = '22222222-2222-4222-8222-222222222222';
const otroId = '33333333-3333-4333-8333-333333333333';

Uint8List fotografiaPrueba() => Uint8List.fromList([
  0xff,
  0xd8,
  0xff,
  0xe0,
  0x00,
  0x10,
  0x4a,
  0x46,
  0x49,
  0x46,
  0x00,
  0x01,
  0xff,
  0xd9,
]);

SolicitudCorreccionAnimal solicitudPrueba({
  String identificador = idSolicitud,
  int version = 1,
  String motivo = 'Corrección de identificación fotográfica',
  Uint8List? fotografia,
}) {
  return SolicitudCorreccionAnimal(
    idSolicitud: identificador,
    idAnimal: idAnimal,
    versionEsperada: version,
    motivo: motivo,
    fotografia: fotografia ?? fotografiaPrueba(),
  );
}

Map<String, dynamic> respuestaCorrecta(SolicitudCorreccionAnimal solicitud) {
  return {
    'correcto': true,
    'estado': 'completada',
    'id_solicitud': solicitud.idSolicitud,
    'id_animal': solicitud.idAnimal,
    'version_anterior': solicitud.versionEsperada,
    'version_resultante': solicitud.versionEsperada + 1,
    'id_fotografia': solicitud.idSolicitud,
    'requiere_verificacion': true,
  };
}

Matcher errorCodigo(String codigo) {
  return isA<ErrorCorreccionAnimal>().having(
    (error) => error.codigo,
    'codigo',
    codigo,
  );
}

void main() {
  tearDown(() {
    ServicioCorreccionAnimal.restaurarEjecutor();
  });

  test('G07-01 confirma una correccion fotografica', () async {
    final solicitud = solicitudPrueba();

    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => respuestaCorrecta(entrada),
    );

    final resultado = await ServicioCorreccionAnimal.corregir(solicitud);

    expect(resultado.idSolicitud, idSolicitud);
    expect(resultado.idAnimal, idAnimal);
    expect(resultado.versionAnterior, 1);
    expect(resultado.versionResultante, 2);
    expect(resultado.idFotografia, idSolicitud);
    expect(resultado.requiereVerificacion, isTrue);
  });

  test('G07-02 conserva el contenido fotografico original', () {
    final bytes = fotografiaPrueba();
    final solicitud = solicitudPrueba(fotografia: bytes);

    bytes[0] = 0;

    expect(solicitud.fotografia!.first, 0xff);

    final copia = solicitud.fotografia!;
    copia[0] = 0;

    expect(solicitud.fotografia!.first, 0xff);
  });

  test('G07-03 construye el contrato fotografico', () {
    final solicitud = solicitudPrueba();
    final contenido = solicitud.contenido;

    expect(contenido['id_solicitud'], idSolicitud);
    expect(contenido['id_animal'], idAnimal);
    expect(contenido['version_esperada'], 1);
    expect(contenido['corregir_datos'], isFalse);
    expect(contenido['corregir_fotografia'], isTrue);
    expect(contenido['datos'], isNull);
  });

  test('G07-04 rechaza un UUID incorrecto', () async {
    var llamadas = 0;

    ServicioCorreccionAnimal.configurarEjecutorPrueba((entrada) async {
      llamadas++;
      return respuestaCorrecta(entrada);
    });

    await expectLater(
      ServicioCorreccionAnimal.corregir(
        solicitudPrueba(identificador: 'incorrecto'),
      ),
      throwsA(errorCodigo('DATOS_INVALIDOS')),
    );

    expect(llamadas, 0);
  });

  test('G07-05 rechaza una version invalida', () async {
    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba(version: 0)),
      throwsA(errorCodigo('DATOS_INVALIDOS')),
    );
  });

  test('G07-06 rechaza un motivo vacio', () async {
    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba(motivo: '   ')),
      throwsA(errorCodigo('DATOS_INVALIDOS')),
    );
  });

  test('G07-07 rechaza una solicitud sin correcciones', () async {
    final solicitud = SolicitudCorreccionAnimal(
      idSolicitud: idSolicitud,
      idAnimal: idAnimal,
      versionEsperada: 1,
      motivo: 'Corrección de ficha',
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitud),
      throwsA(errorCodigo('DATOS_INVALIDOS')),
    );
  });

  test('G07-08 rechaza un identificador de respuesta distinto', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {
        ...respuestaCorrecta(entrada),
        'id_solicitud': otroId,
      },
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );
  });

  test('G07-09 rechaza otro animal en la respuesta', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {...respuestaCorrecta(entrada), 'id_animal': otroId},
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );
  });

  test('G07-10 rechaza una version anterior incorrecta', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {...respuestaCorrecta(entrada), 'version_anterior': 9},
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );
  });

  test('G07-11 rechaza una version resultante sin incremento', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {
        ...respuestaCorrecta(entrada),
        'version_resultante': 1,
      },
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );
  });

  test('G07-12 rechaza un incremento excesivo', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {
        ...respuestaCorrecta(entrada),
        'version_resultante': 3,
      },
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );
  });

  test('G07-13 rechaza una fotografia diferente', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {
        ...respuestaCorrecta(entrada),
        'id_fotografia': otroId,
      },
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );
  });

  test('G07-14 exige una nueva verificacion', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {
        ...respuestaCorrecta(entrada),
        'requiere_verificacion': false,
      },
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );
  });

  test('G07-15 exige confirmacion explicita del backend', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {...respuestaCorrecta(entrada), 'correcto': false},
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );
  });

  test('G07-16 recupera la fecha de una solicitud ocupada', () async {
    final fecha = DateTime.utc(2030, 1, 1);

    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {
        'correcto': false,
        'estado': 'ocupada',
        'id_solicitud': entrada.idSolicitud,
        'reintentar_despues': fecha.toIso8601String(),
      },
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(
        isA<ErrorCorreccionAnimal>()
            .having((error) => error.codigo, 'codigo', 'SOLICITUD_OCUPADA')
            .having((error) => error.reintentarDespues, 'fecha', fecha),
      ),
    );
  });

  test('G07-17 rechaza una fecha de espera invalida', () async {
    ServicioCorreccionAnimal.configurarEjecutorPrueba(
      (entrada) async => {
        'correcto': false,
        'estado': 'ocupada',
        'id_solicitud': entrada.idSolicitud,
        'reintentar_despues': 'fecha incorrecta',
      },
    );

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitudPrueba()),
      throwsA(errorCodigo('ERROR_POSTGRESQL')),
    );
  });

  test('G07-18 impide operaciones simultaneas por animal', () async {
    final pendiente = Completer<Map<String, dynamic>>();
    final solicitud = solicitudPrueba();

    ServicioCorreccionAnimal.configurarEjecutorPrueba((_) => pendiente.future);

    final primera = ServicioCorreccionAnimal.corregir(solicitud);

    try {
      expect(ServicioCorreccionAnimal.operacionEnCurso(idAnimal), isTrue);

      await expectLater(
        ServicioCorreccionAnimal.corregir(
          solicitudPrueba(identificador: otroId),
        ),
        throwsA(errorCodigo('OPERACION_EN_CURSO')),
      );
    } finally {
      pendiente.complete(respuestaCorrecta(solicitud));
      await primera;
    }

    expect(ServicioCorreccionAnimal.operacionEnCurso(idAnimal), isFalse);
  });

  test('G07-19 conserva UUID y contenido al reintentar', () async {
    final solicitud = solicitudPrueba();
    final identificadores = <String>[];
    final contenidos = <Map<String, dynamic>>[];

    ServicioCorreccionAnimal.configurarEjecutorPrueba((entrada) async {
      identificadores.add(entrada.idSolicitud);
      contenidos.add(entrada.contenido);

      if (identificadores.length == 1) {
        throw const ErrorCorreccionAnimal(
          'Error temporal',
          codigo: 'ERROR_CONEXION',
        );
      }

      return respuestaCorrecta(entrada);
    });

    await expectLater(
      ServicioCorreccionAnimal.corregir(solicitud),
      throwsA(errorCodigo('ERROR_CONEXION')),
    );

    expect(ServicioCorreccionAnimal.operacionEnCurso(idAnimal), isFalse);

    await ServicioCorreccionAnimal.corregir(solicitud);

    expect(identificadores, [idSolicitud, idSolicitud]);
    expect(contenidos.first, contenidos.last);
  });

  test('G07-20 impide reutilizar la solicitud con otro usuario', () {
    final solicitud = solicitudPrueba();

    solicitud.vincularUsuario('usuario-a');
    solicitud.vincularUsuario('usuario-a');

    expect(
      () => solicitud.vincularUsuario('usuario-b'),
      throwsA(errorCodigo('PERMISOS_RETIRADOS')),
    );
  });
}
