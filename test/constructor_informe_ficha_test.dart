import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/evento_trazabilidad.dart';
import 'package:patitas_espoch/modelos/evidencia_fotografica_informe.dart';
import 'package:patitas_espoch/servicios/constructor_informe_ficha.dart';
import 'package:patitas_espoch/servicios/servicio_trazabilidad_fichas.dart';

const urlActual = 'https://res.cloudinary.com/patitas/image/upload/actual.jpg';

const urlAnterior =
    'https://res.cloudinary.com/patitas/image/upload/anterior.jpg';

AnimalModelo animalPrueba({
  String? fotografia,
  List<VacunacionAnimal> vacunas = const [],
}) {
  return AnimalModelo(
    id: 'animal-1',
    identificador: 'PAT-animal-1',
    nombre: 'Peluche',
    especie: 'Perro',
    raza: 'Bichon',
    sexo: 'Macho',
    caracteristicasFisicas: 'Pelaje blanco',
    zonaHabitual: 'Facultad de Mecanica',
    comportamiento: 'Tranquilo',
    recomendaciones: '',
    vacunasAplicadas: const [],
    ultimoAvistamiento: '',
    urlFotografia: fotografia,
    historialVacunaciones: vacunas,
    revisionAdministrativa: 'aprobada',
    cicloRevision: 2,
    versionFicha: 5,
    estadoVacunacion: 'favorable',
    estadoComportamiento: 'favorable',
  );
}

DatosTrazabilidadFicha datosPrueba({
  AnimalModelo? animal,
  List<Map<String, dynamic>> revision = const [],
  List<Map<String, dynamic>> ediciones = const [],
  List<Map<String, dynamic>> fotografias = const [],
  List<Map<String, dynamic>> verificaciones = const [],
  List<Map<String, dynamic>> recomendaciones = const [],
  List<Map<String, dynamic>> decisiones = const [],
  List<Map<String, dynamic>> reaperturas = const [],
  Map<String, String> responsables = const {
    'usuario-1': 'Responsable de prueba',
  },
}) {
  return DatosTrazabilidadFicha(
    animal: animal ?? animalPrueba(),
    revision: revision,
    ediciones: ediciones,
    fotografias: fotografias,
    verificaciones: verificaciones,
    recomendaciones: recomendaciones,
    decisiones: decisiones,
    reaperturas: reaperturas,
    responsables: responsables,
  );
}

void main() {
  group('Constructor de informes de fichas', () {
    test('01. Conserva la identidad y version de la ficha', () {
      final informe = ConstructorInformeFicha.construir(datosPrueba());

      expect(informe.identificador, 'animal-1');
      expect(informe.datosGenerales['Animal'], 'Peluche');
      expect(informe.datosGenerales['Especie'], 'Perro');
      expect(informe.datosGenerales['Ciclo de revisi\u00f3n'], '2');
      expect(informe.datosGenerales['Versi\u00f3n de ficha'], '5');
    });

    test('02. Ordena cronologicamente los eventos', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          revision: [
            {
              'id_historial': 2,
              'accion': 'aprobacion',
              'fecha_evento': '2026-12-20T12:00:00Z',
            },
            {
              'id_historial': 1,
              'accion': 'registro',
              'fecha_evento': '2026-12-19T12:00:00Z',
            },
          ],
        ),
      );

      expect(
        informe.eventos.map((e) => e.id),
        orderedEquals(['revision_1', 'revision_2']),
      );
    });

    test('03. Conserva registros de los siete historiales', () {
      final datos = datosPrueba(
        revision: [
          {'id_historial': 1, 'accion': 'registro'},
        ],
        ediciones: [
          {'id_edicion': 1},
        ],
        fotografias: [
          {'id_fotografia': 'foto-1'},
        ],
        verificaciones: [
          {'id_verificacion': 'verificacion-1'},
        ],
        recomendaciones: [
          {'id_recomendacion': 'recomendacion-1'},
        ],
        decisiones: [
          {'id_decision': 'decision-1'},
        ],
        reaperturas: [
          {'id_reapertura': 'reapertura-1'},
        ],
      );

      final informe = ConstructorInformeFicha.construir(datos);

      expect(datos.totalRegistrosConsultados, 7);
      expect(informe.totalEventos, 7);
      expect(informe.eventos.map((e) => e.id).toSet().length, 7);
    });

    test('04. Rechaza registros de otro animal', () {
      final datos = datosPrueba(
        verificaciones: [
          {'id_verificacion': 'verificacion-1', 'id_animal': 'animal-distinto'},
        ],
      );

      expect(
        () => ConstructorInformeFicha.construir(datos),
        throwsA(isA<FormatException>()),
      );
    });

    test('05. Conserva resultados de verificacion presencial', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          verificaciones: [
            {
              'id_verificacion': 'v1',
              'id_animal': 'animal-1',
              'realizado_por': 'usuario-1',
              'animal_localizado': true,
              'coincide_caracteristicas': false,
              'coincide_fotografia': true,
              'observaciones': 'Corregir raza',
              'version_ficha': 2,
            },
          ],
        ),
      );

      final evento = informe.eventos.single;

      expect(evento.tipo, TipoEventoTrazabilidad.verificacion);
      expect(evento.responsable, 'Responsable de prueba');
      expect(evento.detalles['Animal localizado'], 'S\u00ed');
      expect(evento.detalles['Coinciden caracter\u00edsticas'], 'No');
      expect(evento.detalles['Coincide fotograf\u00eda'], 'S\u00ed');
      expect(evento.detalles['Observaciones'], 'Corregir raza');
    });

    test('06. Conserva valores anteriores y nuevos', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          ediciones: [
            {
              'id_edicion': 1,
              'version_anterior': 2,
              'version_nueva': 3,
              'datos_anteriores': {'nombre': 'Peluchee', 'raza': 'Bichon'},
              'datos_nuevos': {'nombre': 'Peluche', 'raza': 'Bichon'},
            },
          ],
        ),
      );

      final detalles = informe.eventos.single.detalles;

      expect(detalles['Nombre - anterior'], 'Peluchee');
      expect(detalles['Nombre - nuevo'], 'Peluche');
      expect(detalles['Versi\u00f3n anterior'], '2');
      expect(detalles['Versi\u00f3n nueva'], '3');
      expect(detalles.containsKey('Raza - anterior'), isFalse);
    });

    test('07. Conserva referencias entre recomendacion y verificacion', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          verificaciones: [
            {'id_verificacion': 'v1'},
          ],
          recomendaciones: [
            {
              'id_recomendacion': 'r1',
              'id_verificacion': 'v1',
              'recomendacion': 'favorable',
            },
          ],
        ),
      );

      final evento = informe.eventos.firstWhere(
        (e) => e.id == 'recomendacion_r1',
      );

      expect(informe.totalEventos, 2);
      expect(evento.detalles['Verificaci\u00f3n relacionada'], 'v1');
      expect(evento.detalles['Recomendaci\u00f3n registrada'], 'favorable');
    });

    test('08. Conserva decisiones administrativas e instrucciones', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          decisiones: [
            {
              'id_decision': 'd1',
              'decision': 'devuelta',
              'id_recomendacion': 'r1',
              'instrucciones_correccion': 'Corregir nombre',
            },
            {'id_decision': 'd2', 'decision': 'aprobada'},
            {'id_decision': 'd3', 'decision': 'rechazada'},
          ],
        ),
      );

      expect(informe.totalEventos, 3);

      final devuelta = informe.eventos.firstWhere((e) => e.id == 'decision_d1');

      expect(devuelta.tipo, TipoEventoTrazabilidad.decisionAdministrativa);
      expect(devuelta.detalles['Decisi\u00f3n registrada'], 'devuelta');
      expect(
        devuelta.detalles['Instrucciones de correcci\u00f3n'],
        'Corregir nombre',
      );
      expect(devuelta.detalles['Recomendaci\u00f3n relacionada'], 'r1');

      expect(
        informe.eventos.map((e) => e.detalles['Decisi\u00f3n registrada']),
        unorderedEquals(['devuelta', 'aprobada', 'rechazada']),
      );
    });

    test('09. Conserva ciclos y versiones en reaperturas', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          reaperturas: [
            {
              'id_reapertura': 're1',
              'ciclo_anterior': 1,
              'ciclo_nuevo': 2,
              'version_anterior': 4,
              'version_nueva': 5,
              'id_decision_anterior': 'd1',
            },
          ],
        ),
      );

      final evento = informe.eventos.single;

      expect(evento.tipo, TipoEventoTrazabilidad.reapertura);
      expect(evento.detalles['Ciclo anterior'], '1');
      expect(evento.detalles['Ciclo nuevo'], '2');
      expect(evento.detalles['Versi\u00f3n anterior'], '4');
      expect(evento.detalles['Versi\u00f3n nueva'], '5');
      expect(evento.detalles['Decisi\u00f3n anterior relacionada'], 'd1');
    });

    test('10. Diferencia vacunas aplicadas y programadas', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          animal: animalPrueba(
            vacunas: const [
              VacunacionAnimal(
                id: 'vacuna-1',
                nombre: 'Rabia',
                fecha: '2026-12-22',
                proximaDosis: '2027-01-23',
              ),
              VacunacionAnimal(
                id: 'vacuna-2',
                nombre: 'Otra vacuna',
                fecha: '',
                proximaDosis: '2027-02-01',
              ),
              VacunacionAnimal(id: 'vacuna-3', nombre: 'Sin fecha', fecha: ''),
            ],
          ),
        ),
      );

      final datos = informe.datosGenerales;

      expect(datos['Vacunas aplicadas registradas'], '1');
      expect(datos['Dosis programadas registradas'], '2');
      expect(datos['Vacunaciones sin fecha'], '1');
      expect(datos['Vacuna aplicada 1'], contains('2026-12-22'));
      expect(datos['Dosis programada 1'], contains('2027-01-23'));
      expect(informe.totalEventos, 0);
    });

    test('11. Diferencia fotografias actuales e historicas', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          animal: animalPrueba(fotografia: urlActual),
          fotografias: [
            {
              'id_fotografia': 'foto-1',
              'url_fotografia': urlAnterior,
              'fecha_subida': '2026-12-18T12:00:00Z',
            },
            {'id_fotografia': 'foto-2', 'url_fotografia': urlActual},
          ],
        ),
      );

      expect(informe.totalEventos, 2);
      expect(informe.totalEvidencias, 2);

      final actual = informe.fotografiasActuales.single;

      expect(actual.url, urlActual);
      expect(actual.fecha, isNull);
      expect(actual.idEvento, isNull);

      final historica = informe.evidenciasDeEvento('fotografia_foto-1').single;

      expect(historica.tipo, TipoEvidenciaFotografica.fotografiaHistorica);
      expect(historica.url, urlAnterior);
    });

    test('12. Vincula fotografias anteriores y posteriores a ediciones', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          animal: animalPrueba(fotografia: urlActual),
          fotografias: [
            {'id_fotografia': 'foto-1', 'url_fotografia': urlAnterior},
            {'id_fotografia': 'foto-2', 'url_fotografia': urlActual},
          ],
          ediciones: [
            {
              'id_edicion': 1,
              'datos_anteriores': {'id_fotografia': 'foto-1'},
              'datos_nuevos': {'id_fotografia': 'foto-2'},
            },
          ],
        ),
      );

      final evidencias = informe.evidenciasDeEvento('edicion_1');

      expect(evidencias.length, 2);

      expect(
        evidencias.map((e) => e.tipo),
        unorderedEquals([
          TipoEvidenciaFotografica.fotografiaAnterior,
          TipoEvidenciaFotografica.fotografiaPosterior,
        ]),
      );

      expect(
        evidencias.map((e) => e.url),
        unorderedEquals([urlAnterior, urlActual]),
      );
    });

    test('13. Rechaza identificadores fotograficos contradictorios', () {
      final datos = datosPrueba(
        fotografias: [
          {'id_fotografia': 'foto-1', 'url_fotografia': urlActual},
          {'id_fotografia': 'foto-1', 'url_fotografia': urlAnterior},
        ],
      );

      expect(
        () => ConstructorInformeFicha.construir(datos),
        throwsA(isA<FormatException>()),
      );
    });

    test('14. No inventa fechas ni responsables ausentes', () {
      final informe = ConstructorInformeFicha.construir(
        datosPrueba(
          revision: [
            {
              'id_historial': 1,
              'fecha_evento': 'fecha-invalida',
              'realizado_por': 'usuario-desconocido',
            },
            {
              'id_historial': 2,
              'fecha_evento': '2026-12-20T12:00:00Z',
              'realizado_por': 'usuario-1',
            },
          ],
        ),
      );

      expect(informe.eventosSinFecha, 1);
      expect(informe.eventos.last.id, 'revision_1');
      expect(informe.eventos.last.fecha, isNull);
      expect(informe.eventos.last.responsable, isNull);
      expect(
        informe.eventos.last.responsableVisible,
        'Responsable no registrado',
      );
    });

    test('15. Admite historiales vacios sin inventar eventos', () {
      final informe = ConstructorInformeFicha.construir(datosPrueba());

      expect(informe.totalEventos, 0);
      expect(informe.totalEvidencias, 0);
      expect(informe.tieneEventos, isFalse);
      expect(informe.tieneEvidencias, isFalse);
    });
  });
}
