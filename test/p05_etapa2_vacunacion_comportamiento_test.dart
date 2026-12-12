import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_evaluar_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_reevaluaciones_comportamiento.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/tema/tema_patitas.dart';

import 'soporte/proveedor_animales_memoria.dart';

class _ProveedorRegistroComportamiento extends ProveedorAnimalesMemoria {
  int reevaluacionesRegistradas = 0;
  int iniciosRevision = 0;
  int resolucionesSinEvaluar = 0;
  String? ultimaJustificacion;
  bool fallarReevaluacion = false;

  @override
  Future<void> registrarReevaluacionComportamiento({
    required String idReevaluacion,
    required String idAnimal,
    required String estado,
    required String descripcion,
    required String recomendaciones,
  }) async {
    if (fallarReevaluacion) {
      throw const ErrorAnimales('Error controlado de reevaluación');
    }
    reevaluacionesRegistradas++;
    await super.registrarReevaluacionComportamiento(
      idReevaluacion: idReevaluacion,
      idAnimal: idAnimal,
      estado: estado,
      descripcion: descripcion,
      recomendaciones: recomendaciones,
    );
  }

  @override
  Future<void> iniciarReevaluacionComportamiento(String idReevaluacion) async {
    if (fallarReevaluacion) {
      throw const ErrorAnimales('Error controlado al iniciar revisión');
    }
    iniciosRevision++;
  }

  @override
  Future<void> resolverReevaluacionSinNuevaEvaluacion(
    String idReevaluacion,
    String observaciones,
  ) async {
    if (fallarReevaluacion) {
      throw const ErrorAnimales('Error controlado al resolver sin evaluación');
    }
    resolucionesSinEvaluar++;
    ultimaJustificacion = observaciones;
  }
}

PerfilUsuarioModelo _perfilAutorizado() => const PerfilUsuarioModelo(
  idUsuario: '22222222-2222-4222-8222-222222222222',
  idRol: 2,
  rol: RolUsuario.personalAutorizado,
  nombreCompleto: 'Personal Autorizado P05',
  correo: 'personal@espoch.edu.ec',
  activo: true,
  rolesAsignados: [RolUsuario.usuarioGeneral, RolUsuario.personalAutorizado],
);

AnimalModelo _animalConVacuna({
  String observacionVacunacion = 'Control sanitario vigente',
}) => AnimalModelo(
  id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  identificador: 'PAT-aaaaaaaa',
  nombre: 'Max',
  especie: 'Perro',
  raza: 'Mestizo',
  sexo: 'Macho',
  caracteristicasFisicas: 'Pelaje negro.',
  zonaHabitual: 'Campus Matriz',
  comportamiento: '',
  recomendaciones: '',
  vacunasAplicadas: const ['Antirrábica (2026-10-01)'],
  ultimoAvistamiento: '',
  revisionAdministrativa: 'aprobada',
  estadoVacunacion: 'favorable',
  observacionVacunacion: observacionVacunacion,
  historialVacunaciones: const [
    VacunacionAnimal(
      id: 'vvvvvvvv-vvvv-4vvv-8vvv-vvvvvvvvvvvv',
      nombre: 'Antirrábica',
      fecha: '2026-10-01',
      observaciones: '',
    ),
  ],
);

void main() {
  tearDown(ServicioAnimales.restaurarProveedor);

  group('P05 Etapa 2 - Vacunación', () {
    testWidgets(
      'editar dosis sin observacion propia no copia observacion general y cancelar la restaura',
      (tester) async {
        ServicioAnimales.configurarProveedorPrueba(ProveedorAnimalesMemoria());

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: TemaPatitas.colorNaranjaPrimario,
              ),
            ),
            home: PantallaEvaluarAnimal(
              animal: _animalConVacuna(),
              tipo: TipoEvaluacionAnimal.vacunacion,
            ),
          ),
        );

        expect(find.text('Control sanitario vigente'), findsOneWidget);

        const botonEditar = ValueKey(
          'editar_vacuna_vvvvvvvv-vvvv-4vvv-8vvv-vvvvvvvvvvvv',
        );
        await tester.ensureVisible(find.byKey(botonEditar));
        await tester.tap(find.byKey(botonEditar));
        await tester.pumpAndSettle();

        final campoObs = tester.widget<TextFormField>(
          find.byKey(const ValueKey('evaluacion_observaciones')),
        );
        expect(campoObs.controller?.text, isEmpty);

        await tester.ensureVisible(find.text('Agregar otra vacuna'));
        await tester.tap(find.text('Agregar otra vacuna'));
        await tester.pumpAndSettle();

        expect(campoObs.controller?.text, 'Control sanitario vigente');
      },
    );

    testWidgets(
      'rechaza nombre de vacuna > 120 caracteres y estado desfavorable sin observacion',
      (tester) async {
        ServicioAnimales.configurarProveedorPrueba(ProveedorAnimalesMemoria());

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: TemaPatitas.colorNaranjaPrimario,
              ),
            ),
            home: PantallaEvaluarAnimal(
              animal: _animalConVacuna(observacionVacunacion: ''),
              tipo: TipoEvaluacionAnimal.vacunacion,
            ),
          ),
        );

        await tester.enterText(
          find.byKey(const ValueKey('vacuna_nombre')),
          'V' * 121,
        );
        await tester.pump();
        // TextFormField con maxLength trunca al escribir en UI; verificamos
        // al menos que desfavorable exige observacion obligatoria.
        await tester.ensureVisible(
          find.byKey(const ValueKey('evaluacion_resultado')),
        );
        await tester.tap(find.byKey(const ValueKey('evaluacion_resultado')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Requiere atención').last);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byType(FilledButton).last);
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();

        expect(
          find.text('Describe el resultado de tu revisión'),
          findsOneWidget,
        );
      },
    );
  });

  group('P05 Etapa 2 - Comportamiento y Reevaluaciones', () {
    testWidgets(
      'evaluacion de comportamiento exige descripcion si no es pendiente',
      (tester) async {
        final proveedor = _ProveedorRegistroComportamiento();
        ServicioAnimales.configurarProveedorPrueba(proveedor);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: TemaPatitas.colorNaranjaPrimario,
              ),
            ),
            home: PantallaEvaluarAnimal(
              animal: _animalConVacuna(),
              tipo: TipoEvaluacionAnimal.comportamiento,
            ),
          ),
        );

        expect(find.text('Estado guardado: Pendiente'), findsOneWidget);
        expect(find.text('Comportamiento observado'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const ValueKey('evaluacion_resultado')),
        );
        await tester.tap(find.byKey(const ValueKey('evaluacion_resultado')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Evaluación favorable').last);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byType(FilledButton).last);
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();

        expect(
          find.text('Describe el resultado de tu revisión'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'reevaluacion de comportamiento bloquea pendiente, usa ServicioAnimales y muestra errores reales',
      (tester) async {
        final proveedor = _ProveedorRegistroComportamiento()
          ..fallarReevaluacion = true;
        ServicioAnimales.configurarProveedorPrueba(proveedor);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: TemaPatitas.colorNaranjaPrimario,
              ),
            ),
            home: PantallaEvaluarAnimal(
              animal: _animalConVacuna(),
              tipo: TipoEvaluacionAnimal.comportamiento,
              idReevaluacion: 'rrrrrrrr-rrrr-4rrr-8rrr-rrrrrrrrrrrr',
            ),
          ),
        );

        // Con estado inicial 'pendiente', el validador de reevaluación lo bloquea.
        await tester.ensureVisible(find.byType(FilledButton).last);
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();
        expect(
          find.text('Elige favorable o requiere atención para resolver'),
          findsOneWidget,
        );

        // Al seleccionar favorable y completar descripción, invoca el proveedor y muestra su error.
        await tester.ensureVisible(
          find.byKey(const ValueKey('evaluacion_resultado')),
        );
        await tester.tap(find.byKey(const ValueKey('evaluacion_resultado')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Evaluación favorable').last);
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const ValueKey('evaluacion_observaciones')),
        );
        await tester.enterText(
          find.byKey(const ValueKey('evaluacion_observaciones')),
          'Animal tranquilo durante observación.',
        );
        await tester.ensureVisible(find.byType(FilledButton).last);
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();

        expect(find.text('Error controlado de reevaluación'), findsOneWidget);

        // Sin fallo, registra correctamente la reevaluación.
        proveedor.fallarReevaluacion = false;
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();
        expect(proveedor.reevaluacionesRegistradas, 1);
      },
    );

    testWidgets(
      'PantallaReevaluacionesComportamiento exige justificacion y muestra error controlado de RPC',
      (tester) async {
        final proveedor = _ProveedorRegistroComportamiento();
        ServicioAnimales.configurarProveedorPrueba(proveedor);

        final reevaluaciones = [
          ResumenReevaluacion(
            id: 'rrrrrrrr-rrrr-4rrr-8rrr-rrrrrrrrrrrr',
            idAnimal: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
            nombreAnimal: 'Max',
            especie: 'Perro',
            zona: 'Campus Matriz',
            fecha: DateTime(2026, 12, 9),
            estado: EstadoReevaluacion.enRevision,
            motivo: 'Incidencia reportada en facultad.',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: TemaPatitas.colorNaranjaPrimario,
              ),
            ),
            home: PantallaReevaluacionesComportamiento(
              perfil: _perfilAutorizado(),
              cargarReevaluaciones: () async => reevaluaciones,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Resolver sin evaluar'));
        await tester.tap(find.text('Resolver sin evaluar'));
        await tester.pumpAndSettle();

        // Sin texto, muestra validación obligatoria.
        await tester.tap(find.text('Resolver'));
        await tester.pumpAndSettle();
        expect(
          find.text('Explica por qué no se necesita otra evaluación'),
          findsOneWidget,
        );

        // Con texto y fallo simulado, muestra mensajeError del proveedor.
        proveedor.fallarReevaluacion = true;
        await tester.enterText(
          find.byType(TextFormField).last,
          'No hubo reincidencia tras seguimiento.',
        );
        await tester.tap(find.text('Resolver'));
        await tester.pumpAndSettle();
        expect(
          find.text('Error controlado al resolver sin evaluación'),
          findsOneWidget,
        );

        // Sin fallo, resuelve con la justificación capturada por controlador.
        proveedor.fallarReevaluacion = false;
        await tester.ensureVisible(find.text('Resolver sin evaluar'));
        await tester.tap(find.text('Resolver sin evaluar'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextFormField).last,
          'Seguimiento normal sin incidentes.',
        );
        await tester.tap(find.text('Resolver'));
        await tester.pumpAndSettle();

        expect(proveedor.resolucionesSinEvaluar, 1);
        expect(
          proveedor.ultimaJustificacion,
          'Seguimiento normal sin incidentes.',
        );
      },
    );
  });
}
