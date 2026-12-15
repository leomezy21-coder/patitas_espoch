import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/revision_animal_modelo.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_revision_animales.dart';

void main() {
  const idAnimal = 'animal-prueba';

  late String funcionInvocada;
  late Map<String, dynamic> parametrosRecibidos;
  late int llamadas;
  late dynamic respuesta;

  AnimalModelo crearAnimal({
    String estado = 'pendiente',
    bool activo = true,
    String? responsable,
    int version = 1,
  }) {
    return AnimalModelo(
      id: idAnimal,
      identificador: 'CAN-001',
      nombre: 'Animal de prueba',
      especie: 'Perro',
      caracteristicasFisicas: 'Pelaje cafe',
      zonaHabitual: '',
      comportamiento: '',
      recomendaciones: '',
      vacunasAplicadas: const [],
      ultimoAvistamiento: '',
      revisionAdministrativa: estado,
      activo: activo,
      revisionAsignadaA: responsable,
      versionFicha: version,
    );
  }

  setUp(() {
    llamadas = 0;
    funcionInvocada = '';
    parametrosRecibidos = {};
    respuesta = <String, dynamic>{};

    ServicioRevisionAnimales.configurarEjecutorPrueba((
      funcion,
      parametros,
    ) async {
      llamadas++;
      funcionInvocada = funcion;
      parametrosRecibidos = parametros;

      return respuesta;
    });
  });

  tearDown(() {
    ServicioRevisionAnimales.restaurarEjecutor();
  });

  group('Modelo de revision', () {
    test('Reconoce los seis estados administrativos', () {
      const estados = [
        'pendiente',
        'en_revision',
        'pendiente_decision',
        'devuelta',
        'aprobada',
        'rechazada',
      ];

      for (final estado in estados) {
        expect(
          EstadoRevisionFicha.desdeValor(estado),
          isNot(EstadoRevisionFicha.desconocido),
        );
      }
    });

    test('Reconoce estados desconocidos', () {
      expect(
        EstadoRevisionFicha.desdeValor('invalido'),
        EstadoRevisionFicha.desconocido,
      );
    });

    test('Solo las fichas activas aprobadas son comunitarias', () {
      expect(crearAnimal(estado: 'aprobada').disponibleParaComunidad, isTrue);

      expect(crearAnimal().disponibleParaComunidad, isFalse);

      expect(
        crearAnimal(estado: 'aprobada', activo: false).disponibleParaComunidad,
        isFalse,
      );
    });

    test('Diferencia archivo ordinario y rechazo', () {
      final archivada = crearAnimal(estado: 'aprobada', activo: false);

      final rechazada = crearAnimal(estado: 'rechazada', activo: false);

      expect(archivada.estaArchivada, isTrue);
      expect(archivada.permiteRestauracionOrdinaria, isTrue);

      expect(rechazada.estaArchivada, isFalse);
      expect(rechazada.permiteRestauracionOrdinaria, isFalse);
      expect(rechazada.permiteReapertura, isTrue);
    });

    test('Bloquea edicion durante la decision administrativa', () {
      final animal = crearAnimal(estado: 'pendiente_decision');

      expect(animal.permiteEdicionBasica, isFalse);
      expect(animal.permiteDecisionAdministrativa, isTrue);
    });

    test('Verificacion requiere responsable asignado', () {
      expect(
        crearAnimal(estado: 'en_revision').permiteVerificacionFisica,
        isFalse,
      );

      expect(
        crearAnimal(
          estado: 'en_revision',
          responsable: 'responsable-prueba',
        ).permiteVerificacionFisica,
        isTrue,
      );
    });
  });

  group('Servicio de revision', () {
    test('Tomar revision envia la version esperada', () async {
      await ServicioRevisionAnimales.tomarRevision(crearAnimal(version: 4));

      expect(funcionInvocada, 'tomar_revision_animal');
      expect(parametrosRecibidos['p_id_animal'], idAnimal);
      expect(parametrosRecibidos['p_version_esperada'], 4);
      expect(llamadas, 1);
    });

    test('Asignacion envia responsable y motivo', () async {
      await ServicioRevisionAnimales.asignarRevision(
        animal: crearAnimal(),
        idResponsable: 'responsable-prueba',
        motivo: 'Asignacion de trabajo',
      );

      expect(funcionInvocada, 'asignar_revision_animal');
      expect(parametrosRecibidos['p_responsable'], 'responsable-prueba');
    });

    test('Liberacion exige motivo', () {
      expect(
        () => ServicioRevisionAnimales.liberarRevision(
          animal: crearAnimal(),
          motivo: ' ',
        ),
        throwsA(isA<ErrorAnimales>()),
      );

      expect(llamadas, 0);
    });

    test('Verificacion completa devuelve identificador', () async {
      respuesta = 'verificacion-prueba';

      final resultado = await ServicioRevisionAnimales.registrarVerificacion(
        const SolicitudVerificacionFisica(
          idAnimal: idAnimal,
          versionEsperada: 2,
          resultado: ResultadoVerificacionFisica.verificada,
          animalLocalizado: true,
          coincideCaracteristicas: true,
          coincideFotografia: true,
          observaciones: 'Coincide con la ficha',
        ),
      );

      expect(resultado, 'verificacion-prueba');
      expect(funcionInvocada, 'registrar_verificacion_fisica_animal');
    });

    test('Animal no localizado conserva comprobaciones nulas', () async {
      respuesta = 'verificacion-prueba';

      await ServicioRevisionAnimales.registrarVerificacion(
        const SolicitudVerificacionFisica(
          idAnimal: idAnimal,
          versionEsperada: 1,
          resultado: ResultadoVerificacionFisica.noLocalizada,
          animalLocalizado: false,
          coincideCaracteristicas: null,
          coincideFotografia: null,
          observaciones: 'No se encontro al animal',
        ),
      );

      expect(parametrosRecibidos['p_animal_localizado'], isFalse);
      expect(parametrosRecibidos['p_coincide_caracteristicas'], isNull);
      expect(parametrosRecibidos['p_coincide_fotografia'], isNull);
    });

    test('Recomendacion desfavorable exige aspectos pendientes', () {
      expect(
        () => ServicioRevisionAnimales.emitirRecomendacion(
          const SolicitudRecomendacionRevision(
            idAnimal: idAnimal,
            versionEsperada: 1,
            recomendacion: TipoRecomendacionRevision.desfavorable,
            motivo: 'Datos incorrectos',
          ),
        ),
        throwsA(isA<ErrorAnimales>()),
      );

      expect(llamadas, 0);
    });

    test('Recomendacion favorable devuelve identificador', () async {
      respuesta = 'recomendacion-prueba';

      final resultado = await ServicioRevisionAnimales.emitirRecomendacion(
        const SolicitudRecomendacionRevision(
          idAnimal: idAnimal,
          versionEsperada: 1,
          recomendacion: TipoRecomendacionRevision.favorable,
          motivo: 'Verificacion correcta',
        ),
      );

      expect(resultado, 'recomendacion-prueba');
      expect(funcionInvocada, 'emitir_recomendacion_revision_animal');
    });

    test('Rechazo exige categoria', () {
      expect(
        () => ServicioRevisionAnimales.decidirRevision(
          const SolicitudDecisionAdministrativa(
            idAnimal: idAnimal,
            versionEsperada: 1,
            idRecomendacion: 'recomendacion-prueba',
            decision: DecisionAdministrativaAnimal.rechazada,
            motivo: 'Ficha incorrecta',
          ),
        ),
        throwsA(isA<ErrorAnimales>()),
      );

      expect(llamadas, 0);
    });

    test('Devolucion exige instrucciones', () {
      expect(
        () => ServicioRevisionAnimales.decidirRevision(
          const SolicitudDecisionAdministrativa(
            idAnimal: idAnimal,
            versionEsperada: 1,
            idRecomendacion: 'recomendacion-prueba',
            decision: DecisionAdministrativaAnimal.devuelta,
            motivo: 'Corregir ficha',
          ),
        ),
        throwsA(isA<ErrorAnimales>()),
      );

      expect(llamadas, 0);
    });

    test('Reapertura envia motivo, instrucciones y aspectos', () async {
      await ServicioRevisionAnimales.reabrirFicha(
        const SolicitudReaperturaFicha(
          idAnimal: idAnimal,
          versionEsperada: 3,
          motivo: 'Nueva informacion',
          instrucciones: 'Localizar nuevamente',
          aspectosRevision: 'Identidad del animal',
        ),
      );

      expect(funcionInvocada, 'reabrir_ficha_animal');
      expect(parametrosRecibidos['p_version_esperada'], 3);
      expect(
        parametrosRecibidos['p_aspectos_revision'],
        'Identidad del animal',
      );
    });

    test('Consulta historial sin modificar la ficha', () async {
      respuesta = [
        {'accion': 'registro'},
        {'accion': 'asignacion'},
      ];

      final cambiosAntes = ServicioAnimales.cambios.value;

      final historial = await ServicioRevisionAnimales.historialRevision(
        idAnimal,
      );

      expect(historial.length, 2);
      expect(funcionInvocada, 'obtener_historial_revision_animal');
      expect(ServicioAnimales.cambios.value, cambiosAntes);
    });

    test('Operacion confirmada notifica un cambio', () async {
      final cambiosAntes = ServicioAnimales.cambios.value;

      await ServicioRevisionAnimales.tomarRevision(crearAnimal());

      expect(ServicioAnimales.cambios.value, cambiosAntes + 1);

      expect(ServicioRevisionAnimales.operacionEnCurso(idAnimal), isFalse);
    });
  });
}
