import 'package:patitas_espoch/servicios/servicio_correccion_animal.dart';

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

  test(
    'corrección sigue la etapa consultada y recomendación deriva a decisión',
    () {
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
        EtapaTrabajoRevision.recomendar,
      );
      expect(
        siguienteEtapaAutomatica(
          EtapaTrabajoRevision.corregir,
          EtapaTrabajoRevision.corregir,
        ),
        EtapaTrabajoRevision.corregir,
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
    },
  );

  tearDown(() {
    ServicioCorreccionAnimal.restaurarEjecutor();
  });

  Map<String, dynamic> confirmarCorreccion(
    SolicitudCorreccionAnimal solicitud,
  ) {
    return {
      'correcto': true,
      'estado': 'completada',
      'id_solicitud': solicitud.idSolicitud,
      'id_animal': solicitud.idAnimal,
      'version_anterior': solicitud.versionEsperada,
      'version_resultante':
          solicitud.versionEsperada +
          (solicitud.corregirDatos ? 1 : 0) +
          (solicitud.corregirFotografia ? 1 : 0),
      'id_fotografia': solicitud.corregirFotografia
          ? solicitud.idSolicitud
          : null,
      'requiere_verificacion': true,
    };
  }

  test('guarda datos y fotografia con la misma version inicial', () async {
    var llamadas = 0;

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      llamadas++;

      expect(solicitud.versionEsperada, 3);
      expect(solicitud.corregirDatos, isTrue);
      expect(solicitud.corregirFotografia, isTrue);

      return confirmarCorreccion(solicitud);
    });

    final guardado = GuardadoCorreccionAnimal(
      fotografia: foto(),
      datos: datos(3),
    );

    await guardado.guardar();

    expect(llamadas, 1);
    expect(guardado.completa, isTrue);
    expect(guardado.resultado!.versionResultante, 5);
    expect(guardado.resultado!.requiereVerificacion, isTrue);
  });

  test('si falla Cloudinary conserva la solicitud completa', () async {
    final identificadores = <String>[];

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      identificadores.add(solicitud.idSolicitud);

      if (identificadores.length == 1) {
        throw const ErrorCorreccionAnimal(
          'Error fotografico temporal',
          codigo: 'ERROR_CLOUDINARY',
        );
      }

      return confirmarCorreccion(solicitud);
    });

    final guardado = GuardadoCorreccionAnimal(
      fotografia: foto(),
      datos: datos(3),
    );

    await expectLater(
      guardado.guardar(),
      throwsA(isA<ErrorCorreccionAnimal>()),
    );

    expect(guardado.completa, isFalse);
    expect(guardado.fotoConfirmada, isFalse);

    await guardado.guardar();

    expect(identificadores, [idFoto, idFoto]);
    expect(guardado.completa, isTrue);
  });

  test('si falla PostgreSQL no confirma resultados parciales', () async {
    final solicitudes = <SolicitudCorreccionAnimal>[];

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      solicitudes.add(solicitud);

      if (solicitudes.length == 1) {
        throw const ErrorCorreccionAnimal(
          'Error temporal de PostgreSQL',
          codigo: 'ERROR_POSTGRESQL',
        );
      }

      return confirmarCorreccion(solicitud);
    });

    final guardado = GuardadoCorreccionAnimal(
      fotografia: foto(),
      datos: datos(3),
    );

    await expectLater(
      guardado.guardar(),
      throwsA(isA<ErrorCorreccionAnimal>()),
    );

    expect(guardado.fotoConfirmada, isFalse);
    expect(guardado.completa, isFalse);
    expect(guardado.resultado, isNull);

    await guardado.guardar();

    expect(solicitudes.length, 2);
    expect(identical(solicitudes.first, solicitudes.last), isTrue);

    expect(guardado.completa, isTrue);
  });

  test('rechaza version anticipada y admite correccion individual', () async {
    expect(
      () => GuardadoCorreccionAnimal(fotografia: foto(), datos: datos(4)),
      throwsA(isA<ErrorAnimales>()),
    );

    ServicioCorreccionAnimal.configurarEjecutorPrueba((solicitud) async {
      expect(solicitud.versionEsperada, 3);
      expect(solicitud.corregirDatos, isTrue);
      expect(solicitud.corregirFotografia, isFalse);

      return confirmarCorreccion(solicitud);
    });

    final guardado = GuardadoCorreccionAnimal(datos: datos(3));

    await guardado.guardar();

    expect(guardado.completa, isTrue);
    expect(guardado.resultado!.versionResultante, 4);
  });
}
