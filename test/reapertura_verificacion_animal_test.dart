import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_revision_animales.dart';

void main() {
  const idAnimal = 'animal-prueba';
  const idVerificacion = 'verificacion-prueba';
  var llamadas = 0;
  var funcion = '';
  var parametros = <String, dynamic>{};
  Map<String, dynamic> respuesta = {};

  Future<Map<String, dynamic>> reabrir({
    String motivo = 'Volver a comprobar la evidencia',
    int version = 4,
  }) => ServicioRevisionAnimales.reabrirVerificacion(
    idAnimal: idAnimal,
    versionEsperada: version,
    idVerificacion: idVerificacion,
    motivo: motivo,
  );

  setUp(() {
    llamadas = 0;
    funcion = '';
    parametros = {};
    respuesta = {
      'id_animal': idAnimal,
      'id_verificacion_invalidada': idVerificacion,
      'version_actual': 5,
      'ciclo_revision': 1,
      'vigente': false,
    };
    ServicioRevisionAnimales.configurarEjecutorPrueba((nombre, datos) async {
      llamadas++;
      funcion = nombre;
      parametros = datos;
      return respuesta;
    });
  });

  tearDown(ServicioRevisionAnimales.restaurarEjecutor);

  test('reapertura envia version, evidencia exacta y motivo', () async {
    final resultado = await reabrir(motivo: '  Nueva comprobacion  ');
    expect(funcion, 'reabrir_verificacion_fisica_animal');
    expect(parametros, {
      'p_id_animal': idAnimal,
      'p_version_esperada': 4,
      'p_id_verificacion_esperada': idVerificacion,
      'p_motivo': 'Nueva comprobacion',
    });
    expect(resultado['vigente'], isFalse);
    expect(resultado['version_actual'], 5);
    expect(llamadas, 1);
  });

  test('rechaza motivo vacio o excesivo sin llamar al servidor', () {
    expect(() => reabrir(motivo: '  '), throwsA(isA<ErrorAnimales>()));
    expect(
      () => reabrir(motivo: List.filled(2001, 'a').join()),
      throwsA(isA<ErrorAnimales>()),
    );
    expect(llamadas, 0);
  });

  test('rechaza version invalida antes de llamar al servidor', () {
    expect(() => reabrir(version: 0), throwsA(isA<ErrorAnimales>()));
    expect(llamadas, 0);
  });

  test('no confirma una respuesta que deja vigente la evidencia', () async {
    respuesta['vigente'] = true;
    await expectLater(reabrir(), throwsA(isA<ErrorAnimales>()));
    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);
  });

  test('no confirma una respuesta con version incorrecta', () async {
    respuesta['version_actual'] = 4;
    await expectLater(reabrir(), throwsA(isA<ErrorAnimales>()));
    expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);
  });
}
