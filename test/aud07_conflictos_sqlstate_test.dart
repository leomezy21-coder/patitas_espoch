import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_geocercas.dart';
import 'package:patitas_espoch/servicios/servicio_gobernanza.dart';
import 'package:patitas_espoch/servicios/servicio_incidencias.dart';
import 'package:patitas_espoch/servicios/servicio_roles.dart';
import 'package:patitas_espoch/servicios/servicio_revision_animales.dart';

void main() {
  const detalleInterno = 'AUD07_DETALLE_INTERNO_NO_PUBLICO';

  tearDown(ServicioRevisionAnimales.restaurarEjecutor);

  test('FL-AUD07-01 Animales PT409 funcional', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: 'PT409',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioAnimales.mensajeError(error);

    expect(
      mensaje,
      "La ficha está siendo modificada. Actualiza antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('PT409')));
  });

  test('FL-AUD07-02 Animales 40001 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40001',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioAnimales.mensajeError(error);

    expect(
      mensaje,
      "No se pudo confirmar temporalmente la operación. Comprueba el estado de la ficha antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40001')));
  });

  test('FL-AUD07-03 Animales 40P01 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40P01',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioAnimales.mensajeError(error);

    expect(
      mensaje,
      "No se pudo confirmar temporalmente la operación. Comprueba el estado de la ficha antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40P01')));
  });

  test('FL-AUD07-04 Animales 55P03 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '55P03',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioAnimales.mensajeError(error);

    expect(
      mensaje,
      "No se pudo confirmar temporalmente la operación. Comprueba el estado de la ficha antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('55P03')));
  });

  test('FL-AUD07-05 Geocercas PT409 funcional', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: 'PT409',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioGeocercas.mensajeError(error);

    expect(
      mensaje,
      "La zona cambió mientras revisabas la ficha. Regresa y actualízala.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('PT409')));
  });

  test('FL-AUD07-06 Geocercas 40001 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40001',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioGeocercas.mensajeError(error);

    expect(
      mensaje,
      "No se pudo confirmar temporalmente la operación. Comprueba el estado de la zona antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40001')));
  });

  test('FL-AUD07-07 Geocercas 40P01 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40P01',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioGeocercas.mensajeError(error);

    expect(
      mensaje,
      "No se pudo confirmar temporalmente la operación. Comprueba el estado de la zona antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40P01')));
  });

  test('FL-AUD07-08 Geocercas 55P03 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '55P03',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioGeocercas.mensajeError(error);

    expect(
      mensaje,
      "No se pudo confirmar temporalmente la operación. Comprueba el estado de la zona antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('55P03')));
  });

  test('FL-AUD07-09 Gobernanza PT409 funcional', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: 'PT409',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioGobernanza.mensajeError(error);

    expect(
      mensaje,
      "La decisión cambió. Actualiza las solicitudes antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('PT409')));
  });

  test('FL-AUD07-10 Gobernanza 40001 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40001',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioGobernanza.mensajeError(error);

    expect(
      mensaje,
      "Hay otra operación en curso. Actualiza antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40001')));
  });

  test('FL-AUD07-11 Gobernanza 40P01 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40P01',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioGobernanza.mensajeError(error);

    expect(
      mensaje,
      "Hay otra operación en curso. Actualiza antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40P01')));
  });

  test('FL-AUD07-12 Gobernanza 55P03 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '55P03',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioGobernanza.mensajeError(error);

    expect(
      mensaje,
      "Hay otra operación en curso. Actualiza antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('55P03')));
  });

  test('FL-AUD07-13 Incidencias PT409 funcional', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: 'PT409',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioIncidencias.mensajeError(error);

    expect(
      mensaje,
      "El estado de la incidencia cambió recientemente. Recarga la información e inténtalo nuevamente.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('PT409')));
  });

  test('FL-AUD07-14 Incidencias 40001 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40001',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioIncidencias.mensajeError(error);

    expect(
      mensaje,
      "No se pudo confirmar temporalmente la operación. Comprueba el estado de la incidencia antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40001')));
  });

  test('FL-AUD07-15 Incidencias 40P01 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40P01',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioIncidencias.mensajeError(error);

    expect(
      mensaje,
      "No se pudo confirmar temporalmente la operación. Comprueba el estado de la incidencia antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40P01')));
  });

  test('FL-AUD07-16 Incidencias 55P03 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '55P03',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioIncidencias.mensajeError(error);

    expect(
      mensaje,
      "No se pudo confirmar temporalmente la operación. Comprueba el estado de la incidencia antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('55P03')));
  });

  test('FL-AUD07-17 Roles PT409 funcional', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: 'PT409',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioRoles.mensajeError(error);

    expect(
      mensaje,
      "El rol cambió mientras lo revisabas. Actualiza la lista antes de reintentar.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('PT409')));
  });

  test('FL-AUD07-18 Roles 40001 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40001',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioRoles.mensajeError(error);

    expect(
      mensaje,
      "Otra operación está actualizando los perfiles. Actualiza la lista y reintenta.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40001')));
  });

  test('FL-AUD07-19 Roles 40P01 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '40P01',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioRoles.mensajeError(error);

    expect(
      mensaje,
      "Otra operación está actualizando los perfiles. Actualiza la lista y reintenta.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('40P01')));
  });

  test('FL-AUD07-20 Roles 55P03 tecnica', () {
    const error = PostgrestException(
      message: detalleInterno,
      code: '55P03',
      details: detalleInterno,
      hint: detalleInterno,
    );

    final mensaje = ServicioRoles.mensajeError(error);

    expect(
      mensaje,
      "Otra operación está actualizando los perfiles. Actualiza la lista y reintenta.",
    );
    expect(mensaje, isNot(contains(detalleInterno)));
    expect(mensaje, isNot(contains('55P03')));
  });

  test('FL-AUD07-21 Reapertura PT409 funcional', () async {
    const idAnimal = 'animal-aud07';
    const idVerificacion = 'verificacion-aud07';

    var llamadas = 0;

    ServicioRevisionAnimales.configurarEjecutorPrueba((
      funcion,
      parametros,
    ) async {
      llamadas++;

      expect(funcion, 'reabrir_verificacion_fisica_animal');

      expect(parametros, {
        'p_id_animal': idAnimal,
        'p_version_esperada': 4,
        'p_id_verificacion_esperada': idVerificacion,
        'p_motivo': 'Nueva comprobacion AUD07',
      });

      throw const PostgrestException(
        message: detalleInterno,
        code: 'PT409',
        details: detalleInterno,
        hint: detalleInterno,
      );
    });

    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);

    final operacion = ServicioRevisionAnimales.reabrirVerificacion(
      idAnimal: idAnimal,
      versionEsperada: 4,
      idVerificacion: idVerificacion,
      motivo: 'Nueva comprobacion AUD07',
    );

    await expectLater(
      operacion,
      throwsA(
        isA<ErrorAnimales>()
            .having(
              (error) => error.mensaje,
              'mensaje publico',
              "La ficha está siendo modificada. Actualiza antes de reintentar.",
            )
            .having(
              (error) => error.mensaje,
              'detalle interno',
              isNot(contains(detalleInterno)),
            )
            .having(
              (error) => error.mensaje,
              'codigo interno',
              isNot(contains('PT409')),
            ),
      ),
    );

    expect(llamadas, 1);

    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);
  });

  test('FL-AUD07-22 Reapertura 40001 tecnica', () async {
    const idAnimal = 'animal-aud07';
    const idVerificacion = 'verificacion-aud07';

    var llamadas = 0;

    ServicioRevisionAnimales.configurarEjecutorPrueba((
      funcion,
      parametros,
    ) async {
      llamadas++;

      expect(funcion, 'reabrir_verificacion_fisica_animal');

      expect(parametros, {
        'p_id_animal': idAnimal,
        'p_version_esperada': 4,
        'p_id_verificacion_esperada': idVerificacion,
        'p_motivo': 'Nueva comprobacion AUD07',
      });

      throw const PostgrestException(
        message: detalleInterno,
        code: '40001',
        details: detalleInterno,
        hint: detalleInterno,
      );
    });

    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);

    final operacion = ServicioRevisionAnimales.reabrirVerificacion(
      idAnimal: idAnimal,
      versionEsperada: 4,
      idVerificacion: idVerificacion,
      motivo: 'Nueva comprobacion AUD07',
    );

    await expectLater(
      operacion,
      throwsA(
        isA<ErrorAnimales>()
            .having(
              (error) => error.mensaje,
              'mensaje publico',
              "No se pudo confirmar temporalmente la operación. Comprueba el estado de la ficha antes de reintentar.",
            )
            .having(
              (error) => error.mensaje,
              'detalle interno',
              isNot(contains(detalleInterno)),
            )
            .having(
              (error) => error.mensaje,
              'codigo interno',
              isNot(contains('40001')),
            ),
      ),
    );

    expect(llamadas, 1);

    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);
  });

  test('FL-AUD07-23 Reapertura 40P01 tecnica', () async {
    const idAnimal = 'animal-aud07';
    const idVerificacion = 'verificacion-aud07';

    var llamadas = 0;

    ServicioRevisionAnimales.configurarEjecutorPrueba((
      funcion,
      parametros,
    ) async {
      llamadas++;

      expect(funcion, 'reabrir_verificacion_fisica_animal');

      expect(parametros, {
        'p_id_animal': idAnimal,
        'p_version_esperada': 4,
        'p_id_verificacion_esperada': idVerificacion,
        'p_motivo': 'Nueva comprobacion AUD07',
      });

      throw const PostgrestException(
        message: detalleInterno,
        code: '40P01',
        details: detalleInterno,
        hint: detalleInterno,
      );
    });

    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);

    final operacion = ServicioRevisionAnimales.reabrirVerificacion(
      idAnimal: idAnimal,
      versionEsperada: 4,
      idVerificacion: idVerificacion,
      motivo: 'Nueva comprobacion AUD07',
    );

    await expectLater(
      operacion,
      throwsA(
        isA<ErrorAnimales>()
            .having(
              (error) => error.mensaje,
              'mensaje publico',
              "No se pudo confirmar temporalmente la operación. Comprueba el estado de la ficha antes de reintentar.",
            )
            .having(
              (error) => error.mensaje,
              'detalle interno',
              isNot(contains(detalleInterno)),
            )
            .having(
              (error) => error.mensaje,
              'codigo interno',
              isNot(contains('40P01')),
            ),
      ),
    );

    expect(llamadas, 1);

    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);
  });

  test('FL-AUD07-24 Reapertura 55P03 tecnica', () async {
    const idAnimal = 'animal-aud07';
    const idVerificacion = 'verificacion-aud07';

    var llamadas = 0;

    ServicioRevisionAnimales.configurarEjecutorPrueba((
      funcion,
      parametros,
    ) async {
      llamadas++;

      expect(funcion, 'reabrir_verificacion_fisica_animal');

      expect(parametros, {
        'p_id_animal': idAnimal,
        'p_version_esperada': 4,
        'p_id_verificacion_esperada': idVerificacion,
        'p_motivo': 'Nueva comprobacion AUD07',
      });

      throw const PostgrestException(
        message: detalleInterno,
        code: '55P03',
        details: detalleInterno,
        hint: detalleInterno,
      );
    });

    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);

    final operacion = ServicioRevisionAnimales.reabrirVerificacion(
      idAnimal: idAnimal,
      versionEsperada: 4,
      idVerificacion: idVerificacion,
      motivo: 'Nueva comprobacion AUD07',
    );

    await expectLater(
      operacion,
      throwsA(
        isA<ErrorAnimales>()
            .having(
              (error) => error.mensaje,
              'mensaje publico',
              "No se pudo confirmar temporalmente la operación. Comprueba el estado de la ficha antes de reintentar.",
            )
            .having(
              (error) => error.mensaje,
              'detalle interno',
              isNot(contains(detalleInterno)),
            )
            .having(
              (error) => error.mensaje,
              'codigo interno',
              isNot(contains('55P03')),
            ),
      ),
    );

    expect(llamadas, 1);

    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);
  });
}
