import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/etapa_trabajo_revision.dart';
import 'package:patitas_espoch/modelos/revision_animal_modelo.dart';
import 'package:patitas_espoch/servicios/guardado_correccion_animal.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_fotografias_animales.dart';
import 'package:patitas_espoch/servicios/servicio_revision_animales.dart';

const idAnimal = 'a2000000-0000-4000-8000-000000000001';
const idFoto = 'a3000000-0000-4000-8000-000000000001';
const motivo = 'Corregir identificación';

SolicitudSustitucionFotografia foto() => SolicitudSustitucionFotografia(
  idAnimal: idAnimal,
  idFotografia: idFoto,
  versionEsperada: 3,
  motivo: motivo,
  fotografia: Uint8List.fromList([255, 216, 255, 224, 0, 0, 0, 0]),
);

SolicitudEdicionFichaAnimal datos(int version) => SolicitudEdicionFichaAnimal(
  idAnimal: idAnimal,
  versionEsperada: version,
  nombre: 'Max',
  especie: 'Perro',
  raza: 'Mestizo',
  sexo: 'Hembra',
  caracteristicasFisicas: 'Pelaje café',
  observaciones: '',
  motivo: motivo,
);

Map<String, dynamic> respuestaFoto() => {
  'correcto': true,
  'id_animal': idAnimal,
  'id_fotografia': idFoto,
  'url_fotografia':
      'https://res.cloudinary.com/prueba/image/upload/'
      'v123456789/patitas_espoch/animales/$idAnimal/$idFoto.jpg',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    ServicioFotografiasAnimales.restaurarEjecutor();
    ServicioRevisionAnimales.restaurarEjecutor();
  });

  test('verificación dirige a corrección o recomendación según resultado', () {
    const verificar = EtapaTrabajoRevision.verificar;
    for (final etapa in [
      EtapaTrabajoRevision.corregir,
      EtapaTrabajoRevision.recomendar,
      EtapaTrabajoRevision.identidadNoConfirmada,
    ]) {
      expect(siguienteEtapaAutomatica(verificar, etapa), etapa);
    }
    expect(
      siguienteEtapaAutomatica(
        verificar,
        EtapaTrabajoRevision.volverAVerificar,
      ),
      isNull,
    );
    expect(siguienteEtapaAutomatica(verificar, verificar), isNull);
  });

  test('corrección exige verificar y recomendación deriva a decisión', () {
    expect(
      siguienteEtapaAutomatica(
        EtapaTrabajoRevision.corregir,
        EtapaTrabajoRevision.verificar,
      ),
      EtapaTrabajoRevision.verificar,
    );
    expect(
      siguienteEtapaAutomatica(
        EtapaTrabajoRevision.corregir,
        EtapaTrabajoRevision.recomendar,
      ),
      isNull,
    );
    expect(
      siguienteEtapaAutomatica(
        EtapaTrabajoRevision.recomendar,
        EtapaTrabajoRevision.decision,
      ),
      EtapaTrabajoRevision.decision,
    );
    expect(
      siguienteEtapaAutomatica(
        EtapaTrabajoRevision.decision,
        EtapaTrabajoRevision.verificar,
      ),
      isNull,
    );
  });

  test('guarda foto antes de datos y usa versión siguiente', () async {
    final llamadas = <String>[];
    ServicioFotografiasAnimales.configurarEjecutorPrueba((solicitud) async {
      llamadas.add('foto');
      expect(solicitud.versionEsperada, 3);
      return respuestaFoto();
    });
    ServicioRevisionAnimales.configurarEjecutorPrueba((
      funcion,
      parametros,
    ) async {
      llamadas.add('datos');
      expect(funcion, 'editar_datos_ficha_animal');
      expect(parametros['p_version_esperada'], 4);
      return <String, dynamic>{'version_ficha': 5};
    });
    final guardado = GuardadoCorreccionAnimal(
      fotografia: foto(),
      datos: datos(4),
    );
    await guardado.guardar();
    expect(guardado.completa, isTrue);
    await guardado.guardar();
    expect(llamadas, ['foto', 'datos']);
  });

  test('si falla la foto no modifica los datos y conserva su UUID', () async {
    final identificadores = <String>[];
    var llamadasDatos = 0;
    ServicioFotografiasAnimales.configurarEjecutorPrueba((solicitud) async {
      identificadores.add(solicitud.idFotografia);
      if (identificadores.length == 1) {
        throw const ErrorFotografiaAnimal('Sin conexión');
      }
      return respuestaFoto();
    });
    ServicioRevisionAnimales.configurarEjecutorPrueba((_, _) async {
      llamadasDatos++;
      return <String, dynamic>{};
    });
    final guardado = GuardadoCorreccionAnimal(
      fotografia: foto(),
      datos: datos(4),
    );
    await expectLater(
      guardado.guardar(),
      throwsA(isA<ErrorFotografiaAnimal>()),
    );
    expect(llamadasDatos, 0);
    expect(guardado.completa, isFalse);
    await guardado.guardar();
    expect(identificadores, [idFoto, idFoto]);
    expect(llamadasDatos, 1);
    expect(guardado.completa, isTrue);
  });

  test('si fallan los datos tras subir foto no repite la foto', () async {
    var fotos = 0;
    var intentosDatos = 0;
    ServicioFotografiasAnimales.configurarEjecutorPrueba((_) async {
      fotos++;
      return respuestaFoto();
    });
    ServicioRevisionAnimales.configurarEjecutorPrueba((_, parametros) async {
      intentosDatos++;
      expect(parametros['p_version_esperada'], 4);
      if (intentosDatos == 1) throw const ErrorAnimales('Sin conexión');
      return <String, dynamic>{};
    });
    final guardado = GuardadoCorreccionAnimal(
      fotografia: foto(),
      datos: datos(4),
    );
    await expectLater(guardado.guardar(), throwsA(isA<ErrorAnimales>()));
    expect(guardado.fotoConfirmada, isTrue);
    expect(guardado.completa, isFalse);
    await guardado.guardar();
    expect(fotos, 1);
    expect(intentosDatos, 2);
    expect(guardado.completa, isTrue);
  });

  test('rechaza combinación con versión inconsistente y permite una sola operación', () async {
    expect(
      () => GuardadoCorreccionAnimal(fotografia: foto(), datos: datos(3)),
      throwsA(isA<ErrorAnimales>()),
    );
    ServicioRevisionAnimales.configurarEjecutorPrueba((_, parametros) async {
      expect(parametros['p_version_esperada'], 3);
      return <String, dynamic>{};
    });
    final guardado = GuardadoCorreccionAnimal(datos: datos(3));
    await guardado.guardar();
    expect(guardado.completa, isTrue);
  });
}
