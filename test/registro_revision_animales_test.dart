import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'soporte/navegacion_ficha_prueba.dart';

import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/geocerca_modelo.dart';
import 'package:patitas_espoch/servicios/servicio_geocercas.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_evaluar_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_registro_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_ficha_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_reportes_animales.dart';
import 'package:patitas_espoch/pantallas/vista_catalogo_animales.dart';
import 'package:patitas_espoch/pantallas/vista_inicio_comunidad.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/tema/tema_patitas.dart';

import 'soporte/proveedor_animales_memoria.dart';

const perfilPrueba = PerfilUsuarioModelo(
  idUsuario: '11111111-1111-4111-8111-111111111111',
  idRol: 1,
  rol: RolUsuario.usuarioGeneral,
  nombreCompleto: 'Prueba',
  correo: 'prueba@espoch.edu.ec',
  activo: true,
);
AnimalModelo ficha(
  String revision,
  String vacunas,
  String conducta, {
  String estado = 'seguro',
}) => AnimalModelo.desdeSupabase({
  'id_animal': 'prueba',
  'activo': true,
  'revision_administrativa': revision,
  'estado_vacunacion': vacunas,
  'estado_comportamiento': conducta,
  'estado_general': estado,
  'comportamiento': 'Amigable',
  'vacunaciones': <dynamic>[],
});

Future<void> hacerVisible(WidgetTester tester, Finder objetivo) async {
  await tester.pumpAndSettle();
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.ensureVisible(objetivo);
  await tester.pumpAndSettle();
  expect(objetivo.hitTestable(), findsOneWidget);
}

class _ZonasDePrueba implements ProveedorGeocercas {
  @override
  Future<List<GeocercaModelo>> listar() async => const [
    GeocercaModelo(
      id: 'sede',
      nombre: 'Matriz',
      sede: 'matriz',
      codigo: 'C',
      nivel: 'campus',
      color: '#ffffff',
      anillos: [],
    ),
    GeocercaModelo(
      id: 'sector',
      nombre: 'Comedor',
      sede: 'matriz',
      codigo: 'S1',
      nivel: 'sector',
      color: '#ffffff',
      idPadre: 'sede',
      anillos: [],
    ),
  ];
  @override
  Future<AnimalModelo> asignar({
    required String idAnimal,
    required String? idZona,
    required String? zonaEsperada,
  }) => throw StateError('Un registro inicial nunca asigna zona habitual');
}

Future<void> completar(WidgetTester tester) async {
  ServicioGeocercas.configurarProveedorPrueba(_ZonasDePrueba());
  addTearDown(ServicioGeocercas.restaurarProveedor);
  await tester.enterText(find.byKey(const ValueKey('animal_nombre')), 'Luna');
  await tester.tap(find.byKey(const ValueKey('animal_especie')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Gato').last);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('animal_sexo')));
  await tester.tap(find.byKey(const ValueKey('animal_sexo')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Hembra').last);
  await tester.pumpAndSettle();
  final foto = find.byKey(const ValueKey('seleccionar_foto_animal'));
  await tester.ensureVisible(foto);
  await tester.tap(foto);
  await tester.pumpAndSettle();
  Future<void> pulsar(Finder objetivo) async {
    await hacerVisible(tester, objetivo);
    await tester.tap(objetivo);
    await tester.pumpAndSettle();
  }

  await pulsar(find.byKey(const Key('inicial_manual')));
  await pulsar(find.byKey(const Key('inicial_Sede_')));
  await tester.tap(find.text('Matriz').last);
  await tester.pumpAndSettle();
  await pulsar(find.byKey(const Key('inicial_Sector_sede')));
  await tester.tap(find.text('Comedor').last);
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('inicial_referencia')),
    'Junto a la puerta',
  );
  await pulsar(find.byKey(const Key('inicial_confirmar')));
}

Future<void> confirmarGuardadoSanitario(WidgetTester tester) async {
  final confirmar = find.byKey(const ValueKey('confirmar_guardado_sanitario'));
  await hacerVisible(tester, confirmar);
  await tester.tap(confirmar);
  await tester.pumpAndSettle();
}

Future<void> abrirPanelSanitarioPrueba(
  WidgetTester tester,
  AnimalModelo animal,
  String clave,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => PantallaGestionSanitaria(animal: animal),
              ),
            ),
            child: const Text('Abrir panel prueba'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Abrir panel prueba'));
  await tester.pumpAndSettle();
  final acceso = find.byKey(ValueKey(clave));
  await hacerVisible(tester, acceso);
  await tester.tap(acceso);
  await tester.pumpAndSettle();
}

Future<void> completarDosisPrueba(WidgetTester tester) async {
  final nombre = find.byKey(const ValueKey('vacuna_nombre'));
  final fecha = find.byKey(const ValueKey('vacuna_fecha_aplicacion'));
  await hacerVisible(tester, nombre);
  await tester.enterText(nombre, 'Antirrábica');
  await hacerVisible(tester, fecha);
  await tester.enterText(fecha, '2026-04-10');
  final guardar = find.byKey(const ValueKey('guardar_evaluacion_animal'));
  await hacerVisible(tester, guardar);
  await tester.tap(guardar);
  await tester.pumpAndSettle();
}

void main() {
  late ProveedorAnimalesMemoria proveedor;
  setUp(() {
    proveedor = ProveedorAnimalesMemoria();
    ServicioAnimales.configurarProveedorPrueba(proveedor);
  });
  tearDown(ServicioAnimales.restaurarProveedor);

  testWidgets(
    'Dosis aplicada exige datos, permite cancelar y requiere motivo de atención',
    (tester) async {
      final animal = ficha('aprobada', 'pendiente', 'favorable');
      proveedor.animales = [animal];
      await abrirPanelSanitarioPrueba(tester, animal, 'panel_registrar_vacuna');
      final guardar = find.byKey(const ValueKey('guardar_evaluacion_animal'));
      await hacerVisible(tester, guardar);
      await tester.tap(guardar);
      await tester.pumpAndSettle();
      expect(find.text('Indica el nombre de la vacuna'), findsOneWidget);
      expect(find.text('Confirmar vacunación'), findsNothing);
      await completarDosisPrueba(tester);
      expect(find.text('Confirmar vacunación'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(proveedor.animales.single.historialVacunaciones, isEmpty);
      await hacerVisible(tester, guardar);
      await tester.tap(guardar);
      await tester.pumpAndSettle();
      final resultado = find.byKey(
        const ValueKey('confirmacion_resultado_vacuna'),
      );
      await hacerVisible(tester, resultado);
      await tester.tap(resultado);
      await tester.pumpAndSettle();
      expect(find.text('Pendiente'), findsNothing);
      await tester.tap(find.text('Requiere atención').last);
      await tester.pumpAndSettle();
      final confirmar = find.byKey(
        const ValueKey('confirmar_guardado_sanitario'),
      );
      expect(tester.widget<FilledButton>(confirmar).onPressed, isNull);
      final obs = find.byKey(const ValueKey('confirmacion_observacion_vacuna'));
      await hacerVisible(tester, obs);
      await tester.enterText(obs, 'Necesita seguimiento del esquema.');
      await confirmarGuardadoSanitario(tester);
      final guardado = proveedor.animales.single;
      expect(guardado.estadoVacunacion, 'desfavorable');
      expect(
        guardado.observacionVacunacion,
        'Necesita seguimiento del esquema.',
      );
      expect(guardado.historialVacunaciones.single.esAplicada, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Seguimiento resuelve atención a pendiente sin dosis y a favorable con dosis',
    (tester) async {
      for (final tieneDosis in [false, true]) {
        final animal = AnimalModelo.desdeSupabase({
          'id_animal': 'seguimiento',
          'nombre': 'Luna',
          'activo': true,
          'revision_administrativa': 'aprobada',
          'estado_vacunacion': 'desfavorable',
          'estado_comportamiento': 'favorable',
          'observacion_vacunacion': 'Requiere revisión.',
          'vacunaciones': <dynamic>[
            if (tieneDosis)
              {
                'id_vacunacion': 'v1',
                'nombre': 'Antirrábica',
                'fecha_aplicacion': '2026-04-10',
              },
          ],
        });
        proveedor.animales = [animal];
        await abrirPanelSanitarioPrueba(
          tester,
          animal,
          'panel_evaluar_vacunacion',
        );
        final resolver = find.byKey(const ValueKey('seguimiento_resolver'));
        await hacerVisible(tester, resolver);
        await tester.tap(resolver);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Motivo anterior: Requiere revisión.'),
          findsOneWidget,
        );
        await confirmarGuardadoSanitario(tester);
        expect(
          proveedor.animales.single.estadoVacunacion,
          tieneDosis ? 'favorable' : 'pendiente',
        );
        expect(
          proveedor.animales.single.historialVacunaciones,
          hasLength(tieneDosis ? 1 : 0),
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('Programación conserva los tres resultados y sus observaciones', (
    tester,
  ) async {
    for (final estado in ['pendiente', 'favorable', 'desfavorable']) {
      final animal = AnimalModelo.desdeSupabase({
        'id_animal': 'programacion',
        'nombre': 'Luna',
        'activo': true,
        'revision_administrativa': 'aprobada',
        'estado_vacunacion': estado,
        'estado_comportamiento': 'favorable',
        'observacion_vacunacion': 'Observación existente.',
        'vacunaciones': <dynamic>[
          if (estado == 'favorable')
            {
              'id_vacunacion': 'v1',
              'nombre': 'Antirrábica',
              'fecha_aplicacion': '2026-04-10',
            },
        ],
      });
      proveedor.animales = [animal];
      await abrirPanelSanitarioPrueba(tester, animal, 'panel_programar_vacuna');
      final nombre = find.byKey(const ValueKey('vacuna_nombre'));
      final fecha = find.byKey(const ValueKey('vacuna_proxima_dosis'));
      await hacerVisible(tester, nombre);
      await tester.enterText(nombre, 'Refuerzo');
      await hacerVisible(tester, fecha);
      await tester.enterText(
        fecha,
        DateTime.now()
            .add(const Duration(days: 30))
            .toIso8601String()
            .substring(0, 10),
      );
      final guardar = find.byKey(const ValueKey('guardar_evaluacion_animal'));
      await hacerVisible(tester, guardar);
      await tester.tap(guardar);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('confirmacion_resultado_vacuna')),
        findsNothing,
      );
      await confirmarGuardadoSanitario(tester);
      final actual = proveedor.animales.single;
      expect(actual.estadoVacunacion, estado);
      expect(actual.observacionVacunacion, 'Observación existente.');
      expect(
        actual.historialVacunaciones.where((v) => v.esProgramada),
        hasLength(1),
      );
      expect(
        actual.historialVacunaciones.where((v) => v.esAplicada),
        hasLength(estado == 'favorable' ? 1 : 0),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'Dosis con atención previa mantiene el motivo y no guarda si la ficha cambió',
    (tester) async {
      final animal = AnimalModelo.desdeSupabase({
        'id_animal': 'prueba',
        'nombre': 'Luna',
        'activo': true,
        'revision_administrativa': 'aprobada',
        'estado_vacunacion': 'desfavorable',
        'estado_comportamiento': 'favorable',
        'observacion_vacunacion': 'Revisión pendiente.',
        'vacunaciones': <dynamic>[],
      });
      proveedor.animales = [animal];
      await abrirPanelSanitarioPrueba(tester, animal, 'panel_registrar_vacuna');
      await completarDosisPrueba(tester);
      final obs = find.byKey(const ValueKey('confirmacion_observacion_vacuna'));
      expect(
        tester.widget<TextFormField>(obs).controller!.text,
        'Revisión pendiente.',
      );
      proveedor.animales = [ficha('aprobada', 'pendiente', 'favorable')];
      await confirmarGuardadoSanitario(tester);
      expect(proveedor.animales.single.historialVacunaciones, isEmpty);
      expect(find.textContaining('La ficha cambió.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Gestión sanitaria adaptable con texto ampliado y sin escrituras',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final animal = ficha('aprobada', 'pendiente', 'favorable');
      proveedor.animales = [animal];
      await tester.pumpWidget(
        MaterialApp(
          theme: TemaPatitas.obtenerTemaClaro(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: PantallaGestionSanitaria(animal: animal),
        ),
      );
      final acceso = find.byKey(const ValueKey('panel_evaluar_vacunacion'));
      await hacerVisible(tester, acceso);
      await tester.tap(acceso);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('seguimiento_validar')), findsNothing);
      final reportar = find.byKey(const ValueKey('seguimiento_reportar'));
      await hacerVisible(tester, reportar);
      await tester.tap(reportar);
      await tester.pumpAndSettle();
      final guardar = find.byKey(
        const ValueKey('confirmar_guardado_sanitario'),
      );
      await tester.ensureVisible(guardar);
      expect(tester.widget<FilledButton>(guardar).onPressed, isNull);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(proveedor.animales.single.estadoVacunacion, 'pendiente');
      expect(proveedor.animales.single.historialVacunaciones, isEmpty);
    },
  );

  testWidgets('Historial sanitario filtra dosis sin modificar registros', (
    tester,
  ) async {
    final animal = AnimalModelo.desdeSupabase({
      'id_animal': 'historial-filtros',
      'nombre': 'Michi',
      'activo': true,
      'vacunaciones': [
        {
          'id_vacunacion': 'aplicada-1',
          'nombre': 'Antirrábica',
          'fecha_aplicacion': '2020-01-01',
        },
        {
          'id_vacunacion': 'futura-1',
          'nombre': 'Triple felina',
          'proxima_dosis': '2099-01-01',
        },
        {
          'id_vacunacion': 'vencida-1',
          'nombre': 'Leucemia felina',
          'proxima_dosis': '2020-01-02',
        },
      ],
    });
    proveedor.animales = [animal];
    await tester.pumpWidget(
      MaterialApp(home: PantallaGestionSanitaria(animal: animal)),
    );
    final acceso = find.byKey(const ValueKey('panel_historial_vacunas'));
    await hacerVisible(tester, acceso);
    await tester.tap(acceso);
    await tester.pumpAndSettle();
    expect(find.text('Todas (3)'), findsOneWidget);
    expect(find.text('Aplicadas (1)'), findsOneWidget);
    expect(find.text('Programadas (2)'), findsOneWidget);
    expect(find.text('Antirrábica'), findsOneWidget);
    expect(find.text('Triple felina'), findsOneWidget);
    expect(find.text('Leucemia felina'), findsOneWidget);
    expect(find.text('Vencida'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('guardar_evaluacion_animal')),
      findsNothing,
    );
    final aplicadas = find.byKey(const ValueKey('filtro_historial_1'));
    await hacerVisible(tester, aplicadas);
    await tester.tap(aplicadas);
    await tester.pumpAndSettle();
    expect(find.text('Antirrábica'), findsOneWidget);
    expect(find.text('Triple felina'), findsNothing);
    expect(find.text('Leucemia felina'), findsNothing);
    final programadas = find.byKey(const ValueKey('filtro_historial_2'));
    await hacerVisible(tester, programadas);
    await tester.tap(programadas);
    await tester.pumpAndSettle();
    expect(find.text('Antirrábica'), findsNothing);
    expect(find.text('Triple felina'), findsOneWidget);
    expect(find.text('Leucemia felina'), findsOneWidget);
    final todas = find.byKey(const ValueKey('filtro_historial_0'));
    await hacerVisible(tester, todas);
    await tester.tap(todas);
    await tester.pumpAndSettle();
    expect(find.text('Antirrábica'), findsOneWidget);
    expect(identical(proveedor.animales.single, animal), isTrue);
    expect(
      animal.historialVacunaciones.where((v) => v.esProgramada),
      hasLength(2),
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    final soloAplicada = AnimalModelo.desdeSupabase({
      'id_animal': 'historial-solo-aplicada',
      'nombre': 'Michi',
      'activo': true,
      'vacunaciones': [
        {
          'id_vacunacion': 'aplicada-2',
          'nombre': 'Antirrábica',
          'fecha_aplicacion': '2020-01-01',
        },
      ],
    });
    proveedor.animales = [soloAplicada];
    await tester.pumpWidget(
      MaterialApp(home: PantallaGestionSanitaria(animal: soloAplicada)),
    );
    final accesoVacio = find.byKey(const ValueKey('panel_historial_vacunas'));
    await hacerVisible(tester, accesoVacio);
    await tester.tap(accesoVacio);
    await tester.pumpAndSettle();
    final filtroVacio = find.byKey(const ValueKey('filtro_historial_2'));
    await hacerVisible(tester, filtroVacio);
    await tester.tap(filtroVacio);
    await tester.pumpAndSettle();
    expect(find.text('No hay vacunas programadas.'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('editar_vacuna_aplicada-2')),
      findsNothing,
    );
    expect(identical(proveedor.animales.single, soloAplicada), isTrue);
    expect(tester.takeException(), isNull);
  });

  test('Solo tres condiciones verificadas y respuesta del servidor permiten Seguro', () {
    expect(
      ficha('pendiente', 'favorable', 'favorable').estadoGeneral,
      'pendiente',
    );
    expect(
      ficha('aprobada', 'favorable', 'pendiente').estadoGeneral,
      'pendiente',
    );
    expect(
      ficha('aprobada', 'pendiente', 'favorable').estadoGeneral,
      'pendiente',
    );
    expect(ficha('aprobada', 'favorable', 'favorable').estadoGeneral, 'seguro');
    expect(
      ficha(
        'aprobada',
        'favorable',
        'favorable',
        estado: 'pendiente',
      ).estadoGeneral,
      'pendiente',
    );
    expect(
      ficha('rechazada', 'favorable', 'favorable').estadoGeneral,
      'rechazado',
    );
    expect(
      ficha('aprobada', 'desfavorable', 'favorable').estadoGeneral,
      'requiere_atencion',
    );
    expect(
      ficha('aprobada', 'favorable', 'desfavorable').estadoGeneral,
      'requiere_atencion',
    );
  });
  test('Historial y textos antiguos no implican validacion favorable', () {
    final anterior = AnimalModelo.desdeSupabase({
      'id_animal': 'antiguo',
      'activo': true,
      'comportamiento': 'Amigable',
      'vacunaciones': [
        {'nombre': 'Antirrábica', 'fecha_aplicacion': '2026-01-01'},
      ],
    });
    expect(anterior.estadoGeneral, 'pendiente');
    expect(anterior.comportamientoVisible, 'Pendiente');
    expect(anterior.vacunasVisibles, 'Pendiente');
    expect(anterior.historialVacunaciones, hasLength(1));
  });
  test(
    'Roles: registrar los tres, revisar solo admin y validar solo personal',
    () {
      for (final rol in RolUsuario.values) {
        expect(rol.puedeRegistrarAnimal, isTrue);
      }
      expect(RolUsuario.usuarioGeneral.puedeValidarSalud, isFalse);
      expect(RolUsuario.personalAutorizado.puedeValidarSalud, isTrue);
      expect(RolUsuario.personalAutorizado.puedeRevisarRegistros, isFalse);
      expect(RolUsuario.administrador.puedeRevisarRegistros, isTrue);
      expect(RolUsuario.administrador.puedeValidarSalud, isFalse);
    },
  );
  test(
    'Solicitud de registro solo contiene datos basicos y un UUID de reintento',
    () {
      final solicitud = SolicitudRegistroAnimal(
        idAnimal: ServicioAnimales.nuevoIdentificador(),
        nombre: 'Luna',
        especie: 'Gato',
        raza: '',
        sexo: 'Hembra',
        descripcion: '',
        fotografia: Uint8List(1),
      );
      expect(
        solicitud.datos.keys,
        unorderedEquals([
          'id_animal',
          'nombre',
          'especie',
          'raza',
          'sexo',
          'descripcion',
        ]),
      );
      expect(RegExp(r'^[0-9a-f-]{36}$').hasMatch(solicitud.idAnimal), isTrue);
    },
  );
  testWidgets(
    'Los tres roles leen Seguro sin revision directa y conservan sus permisos especializados',
    (tester) async {
      proveedor.animales = [ficha('aprobada', 'favorable', 'favorable')];
      for (final rol in RolUsuario.values) {
        final perfil = PerfilUsuarioModelo(
          idUsuario: perfilPrueba.idUsuario,
          idRol: rol.idRol,
          rol: rol,
          nombreCompleto: 'Prueba',
          correo: perfilPrueba.correo,
          activo: true,
        );
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(rol.idRol),
            home: PantallaFichaAnimal(
              animal: proveedor.animales.first,
              perfil: perfil,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Seguro'), findsOneWidget);
        if (rol == RolUsuario.usuarioGeneral) {
          expect(
            find.byKey(const ValueKey('gestionar_ficha_animal')),
            findsNothing,
          );
        } else {
          await abrirGestionFicha(tester);
        }
        // La consulta de una ficha no permite la revision directa.
        expect(find.text('Revisar registro básico'), findsNothing);
        expect(
          find.byKey(ValueKey('ver_revision_${proveedor.animales.first.id}')),
          findsNothing,
        );
        expect(proveedor.animales.first.revisionAdministrativa, 'aprobada');
        expect(
          find.byKey(const ValueKey('gestion_sanitaria')),
          rol == RolUsuario.personalAutorizado ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('gestion_conductual')),
          rol == RolUsuario.personalAutorizado ? findsOneWidget : findsNothing,
        );
        if (rol == RolUsuario.personalAutorizado) {
          expect(find.text('0 aplicadas · 0 programadas'), findsOneWidget);
          expect(find.text('Validación: Favorable'), findsOneWidget);
          expect(find.text('Evaluación: Favorable'), findsOneWidget);
        }
        if (rol != RolUsuario.usuarioGeneral) {
          await cerrarGestionFicha(tester);
        }
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'Un fallo conserva datos y foto; reintento confirma una vez y abre Mis animales registrados',
    (tester) async {
      proveedor.fallar = true;
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PantallaRegistroAnimal(
            perfil: perfilPrueba,
            seleccionarFotografia: () async => png,
          ),
        ),
      );
      await completar(tester);
      final guardar = find.byKey(const ValueKey('guardar_animal'));
      await tester.ensureVisible(guardar);
      await tester.tap(guardar);
      await tester.pumpAndSettle();
      expect(find.text('¡Animal registrado con éxito!'), findsNothing);
      expect(find.text('Error de conexión de prueba'), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('animal_nombre')))
            .controller!
            .text,
        'Luna',
      );
      final id = proveedor.ultimaSolicitud!.idAnimal;
      final referencia = proveedor.ultimaSolicitud!.ubicacionInicial!;
      expect(referencia['id_sector'], 'sector');
      expect(referencia.containsKey('latitud'), isFalse);
      proveedor.fallar = false;
      await tester.ensureVisible(guardar);
      await tester.tap(guardar);
      await tester.pumpAndSettle();
      expect(proveedor.ultimaSolicitud!.idAnimal, id);
      expect(proveedor.ultimaSolicitud!.ubicacionInicial, referencia);
      expect(proveedor.registros, 2);
      expect(find.text('¡Animal registrado con éxito!'), findsOneWidget);
      expect(find.text('Pendiente de revisión'), findsOneWidget);
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(find.byType(PantallaReportesAnimales), findsOneWidget);
      expect(find.text('Mis animales registrados'), findsOneWidget);
      expect(find.text('Luna'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Mientras se guarda deshabilita el boton y bloquea envios duplicados',
    (tester) async {
      final lento = ProveedorRegistroLento();
      ServicioAnimales.configurarProveedorPrueba(lento);
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PantallaRegistroAnimal(
            perfil: perfilPrueba,
            seleccionarFotografia: () async => png,
          ),
        ),
      );
      await completar(tester);
      final guardar = find.byKey(const ValueKey('guardar_animal'));
      await tester.ensureVisible(guardar);
      await tester.tap(guardar);
      await tester.pump();
      expect(tester.widget<FilledButton>(guardar).onPressed, isNull);
      expect(lento.registros, 1);
      await tester.tap(guardar);
      await tester.pump();
      expect(lento.registros, 1);
      lento.finalizar.complete();
      await tester.pumpAndSettle();
      expect(find.text('¡Animal registrado con éxito!'), findsOneWidget);
      await tester.tap(find.text('Entendido'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Formulario estrecho con texto grande permite desplazar sin campos especializados',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, hijo) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: hijo!,
          ),
          home: PantallaRegistroAnimal(
            perfil: perfilPrueba,
            seleccionarFotografia: () async => null,
          ),
        ),
      );
      await tester.ensureVisible(find.byKey(const ValueKey('guardar_animal')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('gestion_sanitaria')), findsNothing);
      expect(find.byKey(const ValueKey('gestion_conductual')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Error de consulta remota muestra reintento y nunca muestras locales',
    (tester) async {
      proveedor.fallar = true;
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: VistaCatalogoAnimales())),
      );
      await tester.pumpAndSettle();
      expect(find.text('Reintentar consulta'), findsOneWidget);
      expect(find.text('Chocolate'), findsNothing);
      proveedor.fallar = false;
      proveedor.animales = [];
      await tester.tap(find.text('Reintentar consulta'));
      await tester.pumpAndSettle();
      expect(find.text('0 amigos encontrados'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Datos de salud pendientes excluyen animal Seguro y revision permite consultar aprobadas',
    (tester) async {
      final animalSeguro = AnimalModelo.desdeSupabase({
        'id_animal': 'seguro-1',
        'nombre': 'Luna',
        'especie': 'Gato',
        'sexo': 'Hembra',
        'activo': true,
        'revision_administrativa': 'aprobada',
        'estado_vacunacion': 'favorable',
        'estado_comportamiento': 'favorable',
        'estado_general': 'seguro',
        'comportamiento': 'Amigable',
        'vacunaciones': <dynamic>[],
      });
      const perfilPersonal = PerfilUsuarioModelo(
        idUsuario: '22222222-2222-4222-8222-222222222222',
        idRol: 2,
        rol: RolUsuario.personalAutorizado,
        nombreCompleto: 'Personal',
        correo: 'personal@espoch.edu.ec',
        activo: true,
      );
      const perfilAdmin = PerfilUsuarioModelo(
        idUsuario: '33333333-3333-4333-8333-333333333333',
        idRol: 3,
        rol: RolUsuario.administrador,
        nombreCompleto: 'Admin',
        correo: 'admin@espoch.edu.ec',
        activo: true,
      );
      proveedor.animales = [animalSeguro];

      await tester.pumpWidget(
        const MaterialApp(
          home: PantallaReportesAnimales(
            perfil: perfilPersonal,
            soloFichasPendientesSalud: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Datos de salud por completar'), findsOneWidget);
      expect(
        find.text('No hay fichas pendientes por completar'),
        findsOneWidget,
      );
      expect(find.text('Luna'), findsNothing);

      // La revision unificada no muestra aprobadas por atender.
      await tester.pumpWidget(
        const MaterialApp(
          home: PantallaReportesAnimales(
            perfil: perfilAdmin,
            iniciarPorAtender: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Revisión de fichas'), findsOneWidget);
      expect(find.text('No tienes fichas por atender.'), findsOneWidget);
      expect(find.text('Luna'), findsNothing);

      final porEstado = find.widgetWithText(ChoiceChip, 'Por estado');
      await tester.ensureVisible(porEstado);
      await tester.tap(porEstado);
      await tester.pumpAndSettle();

      final aprobadas = find.byKey(
        const ValueKey('revision_seccion_aprobadas'),
      );

      await tester.ensureVisible(aprobadas);
      await tester.tap(aprobadas);
      await tester.pumpAndSettle();

      final luna = find.text('Luna');
      await tester.scrollUntilVisible(
        luna,
        100,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      expect(luna, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Inicio del administrador filtra pendientes, consulta sin modificar y actualiza ante cambios de estado',
    (tester) async {
      final registroAprobadoSeguro = AnimalModelo.desdeSupabase({
        'id_animal': 'aprobado-seguro',
        'nombre': 'Prueba de registro',
        'especie': 'Perro',
        'sexo': 'Macho',
        'activo': true,
        'revision_administrativa': 'aprobada',
        'estado_vacunacion': 'favorable',
        'estado_comportamiento': 'favorable',
        'estado_general': 'seguro',
        'comportamiento': 'Tranquilo',
        'vacunaciones': <dynamic>[],
      });
      final registroAprobadoConSaludPendiente = AnimalModelo.desdeSupabase({
        'id_animal': 'aprobado-salud-pendiente',
        'nombre': 'Canelo',
        'especie': 'Perro',
        'sexo': 'Macho',
        'activo': true,
        'revision_administrativa': 'aprobada',
        'estado_vacunacion': 'pendiente',
        'estado_comportamiento': 'pendiente',
        'estado_general': 'pendiente',
        'comportamiento': '',
        'vacunaciones': <dynamic>[],
      });
      final registroPendienteRevision = AnimalModelo.desdeSupabase({
        'id_animal': 'pendiente-revision',
        'nombre': 'Michi',
        'especie': 'Gato',
        'sexo': 'Hembra',
        'activo': true,
        'revision_administrativa': 'pendiente',
        'estado_vacunacion': 'pendiente',
        'estado_comportamiento': 'pendiente',
        'estado_general': 'pendiente',
        'comportamiento': '',
        'vacunaciones': <dynamic>[],
      });
      const perfilAdmin = PerfilUsuarioModelo(
        idUsuario: '33333333-3333-4333-8333-333333333333',
        idRol: 3,
        rol: RolUsuario.administrador,
        nombreCompleto: 'Admin',
        correo: 'admin@espoch.edu.ec',
        activo: true,
      );

      // 1. Con solo registros ya aprobados (tanto Seguro como con salud pendiente),
      //    no aparece ninguno y muestra el estado vacio de Registros pendientes.
      proveedor.animales = [
        registroAprobadoSeguro,
        registroAprobadoConSaludPendiente,
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VistaInicioComunidad(
              perfil: perfilAdmin,
              alAbrirCatalogo: () {},
              alAbrirMapa: () {},
              alAbrirPerfilYRol: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tarjetaAdmin = find.byKey(
        const ValueKey('tarjeta_admin_revision_fichas'),
      );
      expect(
        find.descendant(of: tarjetaAdmin, matching: find.text('0')),
        findsOneWidget,
      );
      await tester.ensureVisible(tarjetaAdmin);
      await tester.tap(tarjetaAdmin);
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Por atender'))
            .selected,
        isTrue,
      );
      expect(find.text('No tienes fichas por atender.'), findsOneWidget);
      expect(find.text('Prueba de registro'), findsNothing);
      expect(find.text('Canelo'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();

      // 2. Cuando existe un registro basico pendiente de revision administrativa,
      //    aparece ese registro, consultar no lo modifica y una aprobacion confirmada lo retira del listado.
      proveedor.animales = [registroAprobadoSeguro, registroPendienteRevision];
      ServicioAnimales.notificarCambio();
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: tarjetaAdmin, matching: find.text('1')),
        findsOneWidget,
      );
      await tester.ensureVisible(tarjetaAdmin);
      await tester.tap(tarjetaAdmin);
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Por atender'))
            .selected,
        isTrue,
      );
      expect(find.text('Prueba de registro'), findsNothing);
      expect(find.text('Michi'), findsOneWidget);

      final consultarFicha = find.descendant(
        of: find.byKey(const ValueKey('tarjeta_revision_pendiente-revision')),
        matching: find.text('Ver ficha'),
      );

      expect(consultarFicha, findsOneWidget);
      await tester.ensureVisible(consultarFicha);
      await tester.pumpAndSettle();
      await tester.tap(consultarFicha);
      await tester.pumpAndSettle();

      expect(find.byType(PantallaFichaAnimal), findsOneWidget);

      await abrirGestionFicha(tester);

      // La consulta no inicia ni aprueba una revision.
      expect(find.text('Revisar registro básico'), findsNothing);

      expect(
        proveedor.animales
            .firstWhere((animal) => animal.id == 'pendiente-revision')
            .revisionAdministrativa,
        'pendiente',
      );

      await cerrarGestionFicha(tester);

      final botonVolver = find.byKey(
        const ValueKey('volver_catalogo_desde_ficha'),
      );

      await mostrarControlFicha(tester, botonVolver);
      await tester.tap(botonVolver);
      await tester.pumpAndSettle();

      // Consultar y volver conserva el registro pendiente.
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Por atender'))
            .selected,
        isTrue,
      );
      expect(find.text('Michi'), findsOneWidget);

      // Simular una aprobacion confirmada por el servidor
      // mediante el nuevo ciclo de revision.
      final registroAhoraAprobado = AnimalModelo.desdeSupabase({
        'id_animal': 'pendiente-revision',
        'nombre': 'Michi',
        'especie': 'Gato',
        'sexo': 'Hembra',
        'activo': true,
        'revision_administrativa': 'aprobada',
        'estado_vacunacion': 'pendiente',
        'estado_comportamiento': 'pendiente',
        'estado_general': 'pendiente',
        'vacunaciones': <dynamic>[],
      });

      proveedor.animales = [registroAprobadoSeguro, registroAhoraAprobado];

      ServicioAnimales.notificarCambio();
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Por atender'))
            .selected,
        isTrue,
      );
      expect(find.text('Michi'), findsNothing);
      expect(find.text('No tienes fichas por atender.'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: tarjetaAdmin, matching: find.text('0')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test('V01: VacunacionAnimal mapea modalidades Vacuna aplicada y Programar vacuna separando fecha aplicada y próxima dosis', () {
    final sinProxima = VacunacionAnimal.desdeMapa({
      'id_vacunacion': 'vac-1',
      'nombre': 'Antirrábica',
      'fecha_aplicacion': '2026-03-15',
      'proxima_dosis': null,
      'observaciones': 'Dosis única anual',
    });
    expect(sinProxima.fecha, '2026-03-15');
    expect(sinProxima.proximaDosis, isNull);
    expect(sinProxima.esAplicada, isTrue);
    expect(sinProxima.esProgramada, isFalse);
    expect(sinProxima.modalidad, ModalidadVacunacion.aplicada);
    expect(sinProxima.tieneProximaDosis, isFalse);
    expect(sinProxima.texto, 'Antirrábica (2026-03-15)');

    final conProxima = VacunacionAnimal.desdeMapa({
      'id_vacunacion': 'vac-2',
      'nombre': 'Quíntuple canina',
      'fecha_aplicacion': '2026-05-10',
      'proxima_dosis': '2027-05-10',
      'observaciones': 'Refuerzo programado',
    });
    expect(conProxima.fecha, '2026-05-10');
    expect(conProxima.proximaDosis, '2027-05-10');
    expect(conProxima.esAplicada, isTrue);
    expect(conProxima.esProgramada, isFalse);
    expect(conProxima.tieneProximaDosis, isTrue);
    expect(
      conProxima.texto,
      'Quíntuple canina (2026-05-10) · Próxima dosis: 2027-05-10',
    );

    final programadaFutura = VacunacionAnimal.desdeMapa({
      'id_vacunacion': 'vac-3',
      'nombre': 'Triple felina',
      'fecha_aplicacion': null,
      'proxima_dosis': '2027-08-20',
      'observaciones': 'Campaña programada',
    });
    expect(programadaFutura.fecha, isEmpty);
    expect(programadaFutura.proximaDosis, '2027-08-20');
    expect(programadaFutura.esAplicada, isFalse);
    expect(programadaFutura.esProgramada, isTrue);
    expect(programadaFutura.modalidad, ModalidadVacunacion.programada);
    expect(programadaFutura.etiquetaEstado, 'Programada');
    expect(programadaFutura.texto, 'Triple felina (Programada: 2027-08-20)');

    // Una vacuna solo programada NO se contabiliza en vacunasAplicadas
    final fichaConProgramada = AnimalModelo.desdeSupabase({
      'id_animal': 'michi-prog',
      'activo': true,
      'vacunaciones': [
        {
          'id_vacunacion': 'vac-3',
          'nombre': 'Triple felina',
          'fecha_aplicacion': null,
          'proxima_dosis': '2027-08-20',
        },
      ],
    });
    expect(fichaConProgramada.historialVacunaciones, hasLength(1));
    expect(fichaConProgramada.vacunasAplicadas, isEmpty);
  });

  testWidgets(
    'V01: Personal autorizado crea, valida fechas, edita y desprograma próxima dosis; la ficha muestra el historial actualizado',
    (tester) async {
      final animalInicial = AnimalModelo.desdeSupabase({
        'id_animal': 'canela-v01',
        'identificador': 'PAT-canela-v01',
        'nombre': 'Canela',
        'especie': 'Perro',
        'sexo': 'Hembra',
        'activo': true,
        'revision_administrativa': 'aprobada',
        'estado_vacunacion': 'pendiente',
        'estado_comportamiento': 'favorable',
        'estado_general': 'pendiente',
        'comportamiento': 'Dócil',
        'vacunaciones': <dynamic>[],
      });
      const perfilPersonal = PerfilUsuarioModelo(
        idUsuario: '22222222-2222-4222-8222-222222222222',
        idRol: 2,
        rol: RolUsuario.personalAutorizado,
        nombreCompleto: 'Dra. Elena',
        correo: 'elena@espoch.edu.ec',
        activo: true,
      );
      proveedor.animales = [animalInicial];

      await tester.pumpWidget(
        MaterialApp(
          home: PantallaFichaAnimal(
            animal: animalInicial,
            perfil: perfilPersonal,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Abrir pantalla Evaluar vacunación (exclusiva de personal_autorizado)
      await abrirPestanaFicha(tester, 'salud');
      final botonEvaluarVacunacion = find.byKey(
        const ValueKey('evaluar_vacunacion_desde_salud'),
      );
      await hacerVisible(tester, botonEvaluarVacunacion);
      await tester.tap(botonEvaluarVacunacion);
      await tester.pumpAndSettle();

      expect(find.byType(PantallaGestionSanitaria), findsOneWidget);
      expect(find.byKey(const ValueKey('vacuna_nombre')), findsNothing);
      await hacerVisible(
        tester,
        find.byKey(const ValueKey('panel_registrar_vacuna')),
      );
      await tester.tap(find.byKey(const ValueKey('panel_registrar_vacuna')));
      await tester.pumpAndSettle();
      expect(find.byType(PantallaEvaluarAnimal), findsOneWidget);
      expect(find.text('Registrar vacuna aplicada'), findsOneWidget);
      expect(find.text('Datos de la vacuna'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('modalidad_vacuna_aplicada')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('modalidad_programar_vacuna')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('evaluacion_resultado')), findsNothing);
      expect(
        find.byKey(const ValueKey('evaluacion_observaciones')),
        findsNothing,
      );
      expect(proveedor.animales.first.historialVacunaciones, isEmpty);
      expect(find.text('Continuar al guardado'), findsOneWidget);
      expect(find.text('Tipo de vacuna'), findsNothing);

      // El resultado se elige en la confirmación.
      final campoNombre = find.byKey(const ValueKey('vacuna_nombre'));
      final campoFecha = find.byKey(const ValueKey('vacuna_fecha_aplicacion'));
      final campoProxima = find.byKey(const ValueKey('vacuna_proxima_dosis'));
      final botonGuardar = find.byKey(
        const ValueKey('guardar_evaluacion_animal'),
      );

      // 1. Al ingresar fecha de aplicación NO se calcula automáticamente la próxima dosis
      await hacerVisible(tester, campoNombre);
      await tester.enterText(campoNombre, 'Antirrábica');
      await tester.pumpAndSettle();
      await hacerVisible(tester, campoFecha);
      await tester.enterText(campoFecha, '2026-04-10');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(campoProxima).controller!.text,
        isEmpty,
      );

      // 2. Validar rechazo de próxima dosis igual o anterior a la fecha de aplicación
      await hacerVisible(tester, campoProxima);
      await tester.enterText(campoProxima, '2026-04-10');
      await tester.pumpAndSettle();
      await hacerVisible(tester, botonGuardar);
      await tester.tap(botonGuardar);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'La próxima dosis debe ser posterior a la fecha de aplicación',
        ),
        findsOneWidget,
      );

      await hacerVisible(tester, campoProxima);
      await tester.enterText(campoProxima, '2026-03-01');
      await tester.pumpAndSettle();
      await hacerVisible(tester, botonGuardar);
      await tester.tap(botonGuardar);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'La próxima dosis debe ser posterior a la fecha de aplicación',
        ),
        findsOneWidget,
      );

      // 3. Validar rechazo de formato inválido en próxima dosis
      await hacerVisible(tester, campoProxima);
      await tester.enterText(campoProxima, '2026-13-40');
      await tester.pumpAndSettle();
      await hacerVisible(tester, botonGuardar);
      await tester.tap(botonGuardar);
      await tester.pumpAndSettle();
      expect(
        find.text('Indica una fecha válida en formato AAAA-MM-DD'),
        findsOneWidget,
      );

      // 4. Registrar vacunación con próxima dosis válida y evaluación favorable
      await hacerVisible(tester, campoProxima);
      await tester.enterText(campoProxima, '2027-04-10');
      await tester.pumpAndSettle();
      await hacerVisible(tester, botonGuardar);
      await tester.tap(botonGuardar);
      await tester.pumpAndSettle();
      expect(find.text('Confirmar vacunación'), findsOneWidget);
      expect(proveedor.animales.first.historialVacunaciones, isEmpty);
      await confirmarGuardadoSanitario(tester);
      expect(proveedor.animales.first.estadoVacunacion, 'favorable');

      // De vuelta en la ficha del animal, se muestra la vacuna con su fecha aplicada y próxima dosis
      expect(find.byType(PantallaFichaAnimal), findsOneWidget);
      await abrirPestanaFicha(tester, 'salud');
      expect(find.text('Antirrábica'), findsOneWidget);
      expect(find.text('Aplicada'), findsOneWidget);
      expect(find.text('Aplicación'), findsOneWidget);
      expect(find.text('10/04/2026'), findsOneWidget);
      expect(find.text('Próxima dosis'), findsOneWidget);
      expect(find.text('10/04/2027'), findsOneWidget);

      // 5. Volver a abrir Evaluar vacunación para editar la próxima dosis y luego dejarla sin programar
      await hacerVisible(tester, botonEvaluarVacunacion);
      await tester.tap(botonEvaluarVacunacion);
      await tester.pumpAndSettle();

      await hacerVisible(
        tester,
        find.byKey(const ValueKey('panel_historial_vacunas')),
      );
      await tester.tap(find.byKey(const ValueKey('panel_historial_vacunas')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('guardar_evaluacion_animal')),
        findsNothing,
      );
      expect(find.text('Antirrábica'), findsOneWidget);
      expect(find.text('Fecha aplicada: 2026-04-10'), findsOneWidget);
      expect(find.text('Aplicada'), findsOneWidget);
      expect(find.textContaining('Próxima dosis: 2027-04-10'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Editar'), findsOneWidget);

      final botonEditarVacuna = find.widgetWithText(OutlinedButton, 'Editar');
      await hacerVisible(tester, botonEditarVacuna);
      await tester.tap(botonEditarVacuna);
      await tester.pumpAndSettle();

      expect(find.text('Guardar cambios'), findsOneWidget);

      expect(
        tester.widget<TextFormField>(campoNombre).controller!.text,
        'Antirrábica',
      );
      expect(
        tester.widget<TextFormField>(campoFecha).controller!.text,
        '2026-04-10',
      );
      expect(
        tester.widget<TextFormField>(campoProxima).controller!.text,
        '2027-04-10',
      );

      // Limpiar la próxima dosis para dejarla sin programar
      final botonLimpiarProxima = find.byTooltip('Limpiar próxima dosis');
      await hacerVisible(tester, botonLimpiarProxima);
      await tester.tap(botonLimpiarProxima);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(campoProxima).controller!.text,
        isEmpty,
      );

      await hacerVisible(tester, botonGuardar);
      await tester.tap(botonGuardar);
      await tester.pumpAndSettle();
      await confirmarGuardadoSanitario(tester);

      // La ficha ahora muestra la vacunación conservando su fecha de aplicación y 'Próxima dosis: Sin programar'
      await abrirPestanaFicha(tester, 'salud');
      expect(find.text('Antirrábica'), findsOneWidget);
      expect(find.text('Aplicada'), findsOneWidget);
      expect(find.text('Aplicación'), findsOneWidget);
      expect(find.text('10/04/2026'), findsOneWidget);
      expect(find.text('Próxima dosis'), findsOneWidget);
      expect(find.text('Sin programar'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'V01: Modalidad Programar vacuna exige fecha futura, no se registra como aplicada y luego puede editarse a Vacuna aplicada',
    (tester) async {
      final futura = DateTime.now().add(const Duration(days: 365));
      final fechaFutura = futura.toIso8601String().substring(0, 10);
      final fechaFuturaVisible =
          '${fechaFutura.substring(8, 10)}/${fechaFutura.substring(5, 7)}/${fechaFutura.substring(0, 4)}';
      final animalInicial = AnimalModelo.desdeSupabase({
        'id_animal': 'luna-prog-v01',
        'identificador': 'PAT-luna-prog',
        'nombre': 'Luna',
        'especie': 'Gato',
        'sexo': 'Hembra',
        'activo': true,
        'revision_administrativa': 'aprobada',
        'estado_vacunacion': 'pendiente',
        'estado_comportamiento': 'favorable',
        'estado_general': 'pendiente',
        'comportamiento': 'Tranquila',
        'vacunaciones': <dynamic>[],
      });
      const perfilPersonal = PerfilUsuarioModelo(
        idUsuario: '22222222-2222-4222-8222-222222222222',
        idRol: 2,
        rol: RolUsuario.personalAutorizado,
        nombreCompleto: 'Dra. Elena',
        correo: 'elena@espoch.edu.ec',
        activo: true,
      );
      proveedor.animales = [animalInicial];

      await tester.pumpWidget(
        MaterialApp(
          home: PantallaFichaAnimal(
            animal: animalInicial,
            perfil: perfilPersonal,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await abrirPestanaFicha(tester, 'salud');
      final botonEvaluarVacunacion = find.byKey(
        const ValueKey('evaluar_vacunacion_desde_salud'),
      );
      await hacerVisible(tester, botonEvaluarVacunacion);
      await tester.tap(botonEvaluarVacunacion);
      await tester.pumpAndSettle();

      // Seleccionar la modalidad B: "Programar vacuna"
      final tarjetaProgramar = find.byKey(
        const ValueKey('panel_programar_vacuna'),
      );
      await hacerVisible(tester, tarjetaProgramar);
      await tester.tap(tarjetaProgramar);
      await tester.pumpAndSettle();

      // En modalidad Programar vacuna NO existe campo de Fecha de aplicación pasada y el botón indica "Guardar programación y evaluación"
      expect(
        find.byKey(const ValueKey('vacuna_fecha_aplicacion')),
        findsNothing,
      );
      expect(find.text('Guardar programación'), findsOneWidget);
      expect(find.text('Programar vacuna'), findsOneWidget);
      expect(find.text('Datos de la programación'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('modalidad_vacuna_aplicada')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('modalidad_programar_vacuna')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('evaluacion_resultado')), findsNothing);
      expect(
        find.byKey(const ValueKey('evaluacion_observaciones')),
        findsNothing,
      );
      expect(proveedor.animales.first.historialVacunaciones, isEmpty);

      final campoNombre = find.byKey(const ValueKey('vacuna_nombre'));
      final campoFechaProgramada = find.byKey(
        const ValueKey('vacuna_proxima_dosis'),
      );
      final botonGuardar = find.byKey(
        const ValueKey('guardar_evaluacion_animal'),
      );

      await hacerVisible(tester, campoNombre);
      await tester.enterText(campoNombre, 'Triple felina');
      await tester.pumpAndSettle();

      // Rechaza una fecha pasada al programar una vacuna futura
      await hacerVisible(tester, campoFechaProgramada);
      await tester.enterText(campoFechaProgramada, '2025-05-01');
      await tester.pumpAndSettle();
      await hacerVisible(tester, botonGuardar);
      await tester.tap(botonGuardar);
      await tester.pumpAndSettle();

      expect(
        find.text('La fecha para programar una vacuna debe ser futura'),
        findsOneWidget,
      );

      // Ingresar una fecha futura válida
      await hacerVisible(tester, campoFechaProgramada);
      await tester.enterText(campoFechaProgramada, fechaFutura);
      await tester.pumpAndSettle();
      await hacerVisible(tester, botonGuardar);
      await tester.tap(botonGuardar);
      await tester.pumpAndSettle();
      await confirmarGuardadoSanitario(tester);

      // En la ficha del animal aparece como Programada y NO como Vacunado ni Aplicada
      expect(find.byType(PantallaFichaAnimal), findsOneWidget);
      await abrirPestanaFicha(tester, 'salud');
      expect(find.text('Triple felina'), findsOneWidget);
      expect(find.text('Programada'), findsOneWidget);
      expect(find.text('Fecha prevista'), findsOneWidget);
      expect(find.text(fechaFuturaVisible), findsOneWidget);
      expect(proveedor.animales.first.vacunasAplicadas, isEmpty);
      expect(
        proveedor.animales.first.historialVacunaciones.single.esProgramada,
        isTrue,
      );

      // Cuando llega el día de la aplicación, personal autorizado edita la vacuna programada
      // y cambia su modalidad a "Vacuna aplicada"
      await hacerVisible(tester, botonEvaluarVacunacion);
      await tester.tap(botonEvaluarVacunacion);
      await tester.pumpAndSettle();

      await hacerVisible(
        tester,
        find.byKey(const ValueKey('panel_historial_vacunas')),
      );
      await tester.tap(find.byKey(const ValueKey('panel_historial_vacunas')));
      await tester.pumpAndSettle();
      expect(find.text('Programada'), findsOneWidget);
      expect(find.text('Fecha programada: $fechaFutura'), findsOneWidget);

      final botonEditar = find.widgetWithText(OutlinedButton, 'Editar');
      await hacerVisible(tester, botonEditar);
      await tester.tap(botonEditar);
      await tester.pumpAndSettle();

      expect(find.text('Guardar cambios'), findsOneWidget);

      final tarjetaAplicada = find.byKey(
        const ValueKey('modalidad_vacuna_aplicada'),
      );
      await hacerVisible(tester, tarjetaAplicada);
      await tester.tap(tarjetaAplicada);
      await tester.pumpAndSettle();

      final campoFechaAplicacion = find.byKey(
        const ValueKey('vacuna_fecha_aplicacion'),
      );
      await hacerVisible(tester, campoFechaAplicacion);
      await tester.enterText(campoFechaAplicacion, '2026-09-15');
      await tester.pumpAndSettle();
      await hacerVisible(tester, botonGuardar);
      await tester.tap(botonGuardar);
      await tester.pumpAndSettle();
      await confirmarGuardadoSanitario(tester);
      expect(proveedor.animales.first.estadoVacunacion, 'favorable');

      await abrirPestanaFicha(tester, 'salud');
      expect(find.text('Triple felina'), findsOneWidget);
      expect(find.text('Aplicada'), findsOneWidget);
      expect(find.text('Aplicación'), findsOneWidget);
      expect(find.text('15/09/2026'), findsOneWidget);
      expect(find.text('Próxima dosis'), findsOneWidget);
      expect(find.text(fechaFuturaVisible), findsOneWidget);
      expect(proveedor.animales.first.vacunasAplicadas, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Panel sanitario permite evaluar sin crear dosis', (
    tester,
  ) async {
    final animal = ficha('aprobada', 'pendiente', 'favorable');
    proveedor.animales = [animal];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => PantallaGestionSanitaria(animal: animal),
                  ),
                ),
                child: const Text('Abrir gestión'),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.text('Abrir gestión'));
    await tester.pumpAndSettle();
    expect(find.text('Aplicadas'), findsOneWidget);
    expect(find.text('Programadas'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('guardar_evaluacion_animal')),
      findsNothing,
    );
    expect(proveedor.animales.single.historialVacunaciones, isEmpty);
    final evaluar = find.byKey(const ValueKey('panel_evaluar_vacunacion'));
    await hacerVisible(tester, evaluar);
    await tester.tap(evaluar);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vacuna_nombre')), findsNothing);
    expect(find.byKey(const ValueKey('vacuna_fecha_aplicacion')), findsNothing);
    expect(find.byKey(const ValueKey('vacuna_proxima_dosis')), findsNothing);
    expect(find.text('Seguimiento de vacunación'), findsOneWidget);
    expect(find.byKey(const ValueKey('seguimiento_validar')), findsNothing);
    final reportar = find.byKey(const ValueKey('seguimiento_reportar'));
    await hacerVisible(tester, reportar);
    await tester.tap(reportar);
    await tester.pumpAndSettle();
    final obs = find.byKey(const ValueKey('confirmacion_observacion_vacuna'));
    await hacerVisible(tester, obs);
    await tester.enterText(obs, 'Verificación pendiente de revisión.');
    await confirmarGuardadoSanitario(tester);
    expect(find.text('Abrir gestión'), findsOneWidget);
    expect(proveedor.animales.single.estadoVacunacion, 'desfavorable');
    expect(
      proveedor.animales.single.observacionVacunacion,
      'Verificación pendiente de revisión.',
    );
    expect(proveedor.animales.single.historialVacunaciones, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

class ProveedorRegistroLento extends ProveedorAnimalesMemoria {
  final finalizar = Completer<void>();
  @override
  Future<String> registrar(SolicitudRegistroAnimal solicitud) async {
    final id = await super.registrar(solicitud);
    await finalizar.future;
    return id;
  }
}
