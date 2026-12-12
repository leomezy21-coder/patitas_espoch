import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'soporte/navegacion_ficha_prueba.dart';

import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:patitas_espoch/componentes/avistamientos_recientes.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/avistamiento_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_ficha_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_registro_avistamiento.dart';
import 'package:patitas_espoch/pantallas/vista_mapa_campus.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_avistamientos.dart';
import 'package:patitas_espoch/servicios/servicio_rutas.dart';
import 'package:patitas_espoch/servicios/servicio_ubicacion_campus.dart';

import 'soporte/proveedor_animales_memoria.dart';
import 'soporte/proveedor_avistamientos_memoria.dart';
import 'mapa_ubicacion_campus_test.dart'
    show ProveedorUbicacionSimulado, ProveedorTeselasMemoria;

class ProveedorRutasSimulado implements ProveedorRutas {
  bool fallarConexion = false;
  LatLng? ultimoOrigen;
  LatLng? ultimoDestino;
  int llamadasCalcular = 0;

  @override
  Future<RutaCalculada> calcular({
    required LatLng origen,
    required LatLng destino,
  }) async {
    llamadasCalcular++;
    ultimoOrigen = origen;
    ultimoDestino = destino;
    if (fallarConexion) {
      throw const ErrorRutas(
        'Error de conexión al calcular la ruta. Verifica tu acceso a internet e inténtalo de nuevo.',
      );
    }
    return RutaCalculada(
      origen: origen,
      destino: destino,
      puntos: [
        origen,
        LatLng(
          (origen.latitude + destino.latitude) / 2,
          (origen.longitude + destino.longitude) / 2,
        ),
        destino,
      ],
      distanciaMetros: 340.0,
      duracionSegundos: 250.0,
    );
  }
}

const perfil = PerfilUsuarioModelo(
  idUsuario: '11111111-1111-4111-8111-111111111111',
  idRol: 1,
  rol: RolUsuario.usuarioGeneral,
  nombreCompleto: 'Prueba',
  correo: 'prueba@espoch.edu.ec',
  activo: true,
);
const idAnimal = '33333333-3333-4333-8333-333333333333';
final foto = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

AvistamientoModelo reporte(String id, int minutos) => AvistamientoModelo(
  id: id,
  idAnimal: idAnimal,
  nombreAnimal: 'Canela',
  observaciones: '',
  latitud: -1.6548,
  longitud: -78.6795,
  fecha: DateTime.now().subtract(Duration(minutes: minutos)),
);

Future<void> abrir(
  WidgetTester tester, {
  Future<Uint8List?> Function()? seleccionar,
  String? idAnimalInicial,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (contexto) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push(
              contexto,
              MaterialPageRoute<bool>(
                builder: (_) => PantallaRegistroAvistamiento(
                  perfil: perfil,
                  idAnimalInicial: idAnimalInicial,
                  seleccionarFotografia: (_) async =>
                      seleccionar == null ? foto : await seleccionar(),
                ),
              ),
            ),
            child: const Text('Abrir formulario'),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('Abrir formulario'));
  await tester.pumpAndSettle();
}

Future<void> completar(WidgetTester tester, {bool conUbicacion = true}) async {
  await tester.tap(find.byKey(const Key('avistamiento_animal')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Canela · PAT-prueba').last);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const Key('avistamiento_galeria')));
  await tester.tap(find.byKey(const Key('avistamiento_galeria')));
  await tester.pumpAndSettle();
  if (conUbicacion) {
    await tester.ensureVisible(find.byKey(const Key('avistamiento_ubicacion')));
    await tester.tap(find.byKey(const Key('avistamiento_ubicacion')));
    await tester.pumpAndSettle();
  }
}

Future<void> revisar(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const Key('avistamiento_guardar')));
  await tester.tap(find.byKey(const Key('avistamiento_guardar')));
  await tester.pumpAndSettle();
}

Future<void> abrirFichaG04(WidgetTester tester) async {
  const animalRegistrado = AnimalModelo(
    id: idAnimal,
    identificador: 'PAT-prueba',
    nombre: 'Canela',
    especie: 'Perro',
    caracteristicasFisicas: 'Pelaje canela',
    zonaHabitual: 'Sector FIE',
    comportamiento: 'Tranquila',
    recomendaciones: 'Acercarse con calma',
    vacunasAplicadas: [],
    ultimoAvistamiento: '',
    activo: true,
  );

  await tester.pumpWidget(
    MaterialApp(
      home: PantallaFichaAnimal(
        animal: animalRegistrado,
        perfil: perfil,
        recargarAlIniciar: false,
        proveedorTeselasMapa: ProveedorTeselasMemoria(),
      ),
    ),
  );

  await tester.pumpAndSettle();

  await abrirPestanaFicha(tester, 'ubicacion');
  final boton = find.byKey(const ValueKey('reportar_desde_ficha'));

  await tester.ensureVisible(boton);
  await tester.pumpAndSettle();
  await tester.tap(boton);
  await tester.pumpAndSettle();
}

void main() {
  late ProveedorAvistamientosMemoria avistamientos;
  late ProveedorUbicacionSimulado ubicacion;
  late ProveedorRutasSimulado rutas;
  setUp(() {
    final animales = ProveedorAnimalesMemoria()
      ..animales = [
        const AnimalModelo(
          id: idAnimal,
          identificador: 'PAT-prueba',
          nombre: 'Canela',
          especie: 'Perro',
          caracteristicasFisicas: '',
          zonaHabitual: '',
          comportamiento: '',
          recomendaciones: '',
          vacunasAplicadas: [],
          ultimoAvistamiento: '',
        ),
      ];
    ServicioAnimales.configurarProveedorPrueba(animales);
    avistamientos = ProveedorAvistamientosMemoria();
    ServicioAvistamientos.configurarProveedorPrueba(avistamientos);
    ubicacion = ProveedorUbicacionSimulado();
    ServicioUbicacionCampus.configurarProveedorPrueba(ubicacion);
    rutas = ProveedorRutasSimulado();
    ServicioRutas.configurarProveedorPrueba(rutas);
  });
  tearDown(() {
    ServicioAnimales.restaurarProveedor();
    ServicioAvistamientos.restaurarProveedor();
    ServicioUbicacionCampus.restaurarProveedor();
    ServicioRutas.restaurarProveedor();
  });
  test('Modelo rechaza posiciones/fechas invalidas y solicitud envia UTC sin autor ni rol', () {
    final datos = {
      'id_avistamiento': 'id',
      'id_animal': idAnimal,
      'nombre_animal': 'Canela',
      'latitud': -1.65,
      'longitud': -78.67,
      'fecha_avistamiento': '2026-11-01T10:00:00Z',
    };
    expect(AvistamientoModelo.desdeMapa(datos).fecha.isUtc, isTrue);
    for (final cambio in [
      {'latitud': 91},
      {'longitud': double.nan},
      {'fecha_avistamiento': ''},
    ]) {
      expect(
        () => AvistamientoModelo.desdeMapa({...datos, ...cambio}),
        throwsFormatException,
      );
    }
    final solicitud = SolicitudAvistamiento(
      id: 'id',
      idAnimal: idAnimal,
      latitud: -1.65,
      longitud: -78.67,
      fecha: DateTime(2026, 11, 1),
      observaciones: '',
      fotografia: foto,
    );
    expect(solicitud.datos['fecha_avistamiento'], endsWith('Z'));
    expect(solicitud.datos.containsKey('id_usuario'), isFalse);
    expect(solicitud.datos.containsKey('dentro_campus'), isFalse);
  });
  testWidgets(
    'G04.1: Ficha abre formulario con animal preseleccionado y bloqueado',
    (tester) async {
      await abrirFichaG04(tester);

      expect(find.byType(PantallaRegistroAvistamiento), findsOneWidget);

      final formulario = tester.widget<PantallaRegistroAvistamiento>(
        find.byType(PantallaRegistroAvistamiento),
      );

      expect(formulario.idAnimalInicial, idAnimal);

      final selector = find.byKey(const Key('avistamiento_animal'));

      expect(selector, findsOneWidget);

      expect(tester.state<FormFieldState<String>>(selector).value, idAnimal);

      final desplegable = tester.widget<DropdownButton<String>>(
        find.descendant(
          of: selector,
          matching: find.byType(DropdownButton<String>),
        ),
      );

      expect(desplegable.onChanged, isNull);
      expect(ubicacion.llamadasObtenerPosicion, 0);
      expect(avistamientos.solicitudes, isEmpty);

      // Cancelar debe regresar a la ficha sin registrar datos.
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(PantallaFichaAnimal), findsOneWidget);
      expect(avistamientos.solicitudes, isEmpty);
    },
  );

  testWidgets(
    'G04.2: Formulario con animal fijo permite editar y guardar el reporte',
    (tester) async {
      await abrir(tester, idAnimalInicial: idAnimal);

      final selector = find.byKey(const Key('avistamiento_animal'));

      expect(tester.state<FormFieldState<String>>(selector).value, idAnimal);

      // La fecha debe continuar habilitada.
      final fecha = tester.widget<ListTile>(
        find.byKey(const Key('avistamiento_fecha')),
      );

      expect(fecha.onTap, isNotNull);

      // Seleccionar fotografía.
      final galeria = find.byKey(const Key('avistamiento_galeria'));

      await tester.ensureVisible(galeria);
      await tester.tap(galeria);
      await tester.pumpAndSettle();

      // Capturar ubicación.
      final botonUbicacion = find.byKey(const Key('avistamiento_ubicacion'));

      await tester.ensureVisible(botonUbicacion);
      await tester.tap(botonUbicacion);
      await tester.pumpAndSettle();

      expect(ubicacion.llamadasObtenerPosicion, 1);

      // Escribir observaciones.
      final observaciones = find.byKey(const Key('avistamiento_observaciones'));

      await tester.ensureVisible(observaciones);

      expect(tester.widget<TextField>(observaciones).enabled, isTrue);

      await tester.enterText(observaciones, 'Avistamiento de prueba G04');

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      // Confirmar el registro.
      await revisar(tester);

      expect(find.text('Confirmar avistamiento'), findsOneWidget);

      await tester.tap(find.text('Confirmar y guardar'));
      await tester.pumpAndSettle();

      expect(avistamientos.solicitudes, hasLength(1));

      final solicitud = avistamientos.solicitudes.single;

      expect(solicitud.idAnimal, idAnimal);
      expect(solicitud.observaciones, 'Avistamiento de prueba G04');

      expect(find.text('Abrir formulario'), findsOneWidget);
    },
  );

  testWidgets('G04.3: Ficha actualiza el ultimo avistamiento al regresar', (
    tester,
  ) async {
    await abrirFichaG04(tester);

    // Simular un nuevo reporte almacenado correctamente.
    avistamientos.reportes = [
      AvistamientoModelo(
        id: 'nuevo_reporte_g04',
        idAnimal: idAnimal,
        nombreAnimal: 'Canela',
        observaciones: 'Nuevo reporte confirmado G04',
        latitud: -1.6548,
        longitud: -78.6795,
        fecha: DateTime.now(),
        zonaDetectada: 'Sector Administrativo',
      ),
    ];

    // Simular el resultado exitoso del formulario.
    Navigator.of(tester.element(find.byType(PantallaRegistroAvistamiento)))
        .pop(true);

    await tester.pumpAndSettle();

    expect(find.byType(PantallaFichaAnimal), findsOneWidget);

    await abrirPestanaFicha(tester, 'ubicacion');
    expect(find.textContaining('Nuevo reporte confirmado G04'), findsWidgets);

    expect(find.textContaining('Sector Administrativo'), findsWidgets);
  });

  testWidgets('G04.4: Animal no disponible impide guardar el avistamiento', (
    tester,
  ) async {
    await abrir(
      tester,
      idAnimalInicial: '99999999-9999-4999-8999-999999999999',
    );

    expect(
      find.text('El animal seleccionado ya no está disponible para reportar.'),
      findsOneWidget,
    );

    final botonGuardar = tester.widget<FilledButton>(
      find.byKey(const Key('avistamiento_guardar')),
    );

    expect(botonGuardar.onPressed, isNull);
    expect(avistamientos.solicitudes, isEmpty);
  });
  testWidgets(
    'Formulario exige foto y posicion sin pedir ubicacion automaticamente',
    (tester) async {
      await abrir(tester);
      expect(ubicacion.llamadasObtenerPosicion, 0);
      await revisar(tester);
      expect(
        find.text(
          'Selecciona el animal, una foto y la ubicación del avistamiento.',
        ),
        findsOneWidget,
      );
      expect(avistamientos.solicitudes, isEmpty);
    },
  );
  testWidgets(
    'Cancelar selector y denegar permiso no inventa foto ni coordenadas',
    (tester) async {
      ubicacion.permisoActual = EstadoPermisoUbicacion.denegado;
      ubicacion.permisoTrasSolicitud = EstadoPermisoUbicacion.denegado;
      await abrir(tester, seleccionar: () async => null);
      await completar(tester);
      await revisar(tester);
      expect(avistamientos.solicitudes, isEmpty);
      expect(ubicacion.llamadasObtenerPosicion, 0);
    },
  );
  testWidgets(
    'COM: formulario de avistamiento adaptable sin solicitar GPS al abrir',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(2)),
              child: PantallaRegistroAvistamiento(
                perfil: perfil,
                seleccionarFotografia: (_) async => foto,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Animal avistado'), findsOneWidget);
      expect(find.text('Evidencia fotográfica'), findsOneWidget);
      expect(find.text('Ubicación aún no capturada.'), findsOneWidget);
      final galeria = find.byKey(const Key('avistamiento_galeria'));
      await tester.ensureVisible(galeria);
      expect(tester.getSize(galeria).height, greaterThanOrEqualTo(48));
      final guardar = find.byKey(const Key('avistamiento_guardar'));
      await tester.ensureVisible(guardar);
      expect(tester.getSize(guardar).height, greaterThanOrEqualTo(48));
      expect(ubicacion.llamadasObtenerPosicion, 0);
      expect(avistamientos.solicitudes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('COM: revision de avistamiento legible y cancelable', (
    tester,
  ) async {
    await abrir(tester);
    await completar(tester);
    await revisar(tester);
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final dialogo = find.byType(AlertDialog);
    expect(find.text('Confirmar avistamiento'), findsOneWidget);
    expect(
      find.descendant(
        of: dialogo,
        matching: find.text('Ubicación del reporte'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialogo, matching: find.byType(Image)),
      findsOneWidget,
    );
    expect(
      tester
          .getSize(find.byKey(const Key('avistamiento_confirmar_guardar')))
          .height,
      greaterThanOrEqualTo(48),
    );
    expect(avistamientos.solicitudes, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Corregir'));
    await tester.pumpAndSettle();
    expect(avistamientos.solicitudes, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Corregir confirmacion no envia el reporte', (tester) async {
    await abrir(tester);
    await completar(tester);
    await revisar(tester);
    await tester.tap(find.text('Corregir'));
    await tester.pumpAndSettle();
    expect(avistamientos.solicitudes, isEmpty);
    expect(find.byKey(const Key('avistamiento_observaciones')), findsOneWidget);
  });
  testWidgets('Error de red conserva UUID, foto y datos para reintentar', (
    tester,
  ) async {
    avistamientos.fallarRegistro = true;
    await abrir(tester);
    await completar(tester);
    await revisar(tester);
    await tester.tap(find.text('Confirmar y guardar'));
    await tester.pumpAndSettle();
    expect(avistamientos.solicitudes, hasLength(1));
    final original = avistamientos.solicitudes.single;
    avistamientos.fallarRegistro = false;
    await revisar(tester);
    await tester.pumpAndSettle();
    expect(avistamientos.solicitudes, hasLength(2));
    expect(identical(avistamientos.solicitudes.last, original), isTrue);
    expect(find.text('Abrir formulario'), findsOneWidget);
  });
  testWidgets('Guardado en curso bloquea un segundo envio', (tester) async {
    final pendiente = Completer<String>();
    avistamientos.alRegistrar = (_) => pendiente.future;
    await abrir(tester);
    await completar(tester);
    await revisar(tester);
    await tester.tap(find.text('Confirmar y guardar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('avistamiento_guardar')))
          .onPressed,
      isNull,
    );
    expect(avistamientos.solicitudes, hasLength(1));
    pendiente.complete(avistamientos.solicitudes.single.id);
    await tester.pumpAndSettle();
  });
  testWidgets(
    'Un reporte propio pendiente permite adjuntar foto con el UUID original',
    (tester) async {
      final pendiente = AvistamientoModelo(
        id: 'pendiente',
        idAnimal: idAnimal,
        idUsuario: perfil.idUsuario,
        nombreAnimal: 'Canela',
        observaciones: 'Ya guardado',
        latitud: -1.6548,
        longitud: -78.6795,
        fecha: DateTime.now().subtract(const Duration(hours: 2)),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (contexto) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  contexto,
                  MaterialPageRoute<bool>(
                    builder: (_) => PantallaRegistroAvistamiento(
                      perfil: perfil,
                      avistamientoPendiente: pendiente,
                      seleccionarFotografia: (_) async => foto,
                    ),
                  ),
                ),
                child: const Text('Completar'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Completar'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('avistamiento_galeria')));
      await tester.tap(find.byKey(const Key('avistamiento_galeria')));
      await tester.pumpAndSettle();
      await revisar(tester);
      await tester.tap(find.text('Confirmar y guardar'));
      await tester.pumpAndSettle();
      expect(avistamientos.solicitudes.single.id, 'pendiente');
      expect(avistamientos.solicitudes.single.fecha, pendiente.fecha.toLocal());
      expect(ubicacion.llamadasObtenerPosicion, 0);
    },
  );
  testWidgets(
    'COM: Inicio muestra tres reportes y expande los cinco consultados',
    (tester) async {
      avistamientos.reportes = [
        for (var i = 1; i <= 6; i++) reporte('com$i', i),
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AvistamientosRecientes(
                perfil: perfil,
                estiloInicio: true,
                maximoVisible: 3,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avistamiento_com1')), findsOneWidget);
      expect(find.byKey(const ValueKey('avistamiento_com3')), findsOneWidget);
      expect(find.byKey(const ValueKey('avistamiento_com4')), findsNothing);
      expect(find.text('Sin sector registrado'), findsNWidgets(3));
      expect(find.textContaining('-1.65480'), findsNothing);
      final alternar = find.byKey(
        const ValueKey('alternar_avistamientos_inicio'),
      );
      await tester.ensureVisible(alternar);
      await tester.tap(alternar);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avistamiento_com5')), findsOneWidget);
      expect(find.byKey(const ValueKey('avistamiento_com6')), findsNothing);
      await tester.ensureVisible(alternar);
      await tester.tap(alternar);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avistamiento_com4')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'COM: Inicio adaptable conserva sector y no ofrece ruta sin coordenadas',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      avistamientos.reportes = [
        AvistamientoModelo(
          id: 'com_sin_coords',
          idAnimal: idAnimal,
          nombreAnimal: 'Nombre comunitario especialmente largo',
          observaciones: '',
          latitud: 0,
          longitud: 0,
          fecha: DateTime(2026, 12, 12, 15, 54),
          sedeDetectada: 'Campus Matriz ESPOCH',
          zonaDetectada: 'Facultad de Informática y Electrónica',
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(2)),
              child: const Scaffold(
                body: SingleChildScrollView(
                  child: AvistamientosRecientes(
                    perfil: perfil,
                    estiloInicio: true,
                    maximoVisible: 3,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Campus Matriz ESPOCH · Facultad de Informática y Electrónica',
        ),
        findsOneWidget,
      );
      expect(find.text('12 dic. 2026 · 15:54'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('como_llegar_avistamiento_com_sin_coords')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('alternar_avistamientos_inicio')),
        findsNothing,
      );
      final detalle = find.byKey(
        const ValueKey('detalle_avistamiento_com_sin_coords'),
      );
      await tester.ensureVisible(detalle);
      expect(tester.getSize(detalle).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('Lista diferencia ausencia de reportes de un fallo de consulta', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AvistamientosRecientes(perfil: perfil)),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('No hay avistamientos registrados disponibles.'),
      findsOneWidget,
    );
    avistamientos.fallarConsulta = true;
    await tester.tap(find.byTooltip('Actualizar avistamientos'));
    await tester.pumpAndSettle();
    expect(find.text('Fallo de consulta de prueba'), findsOneWidget);
    expect(
      find.text('No hay avistamientos registrados disponibles.'),
      findsNothing,
    );
  });
  testWidgets(
    'MAP: tres tarjetas iniciales, consulta de 50 y marcadores independientes de la expansion',
    (tester) async {
      avistamientos.reportes = [
        for (var i = 1; i <= 51; i++)
          AvistamientoModelo(
            id: 'map$i',
            idAnimal: i == 50
                ? '44444444-4444-4444-8444-444444444444'
                : idAnimal,
            nombreAnimal: i == 50 ? 'Segundo animal' : 'Canela',
            observaciones: '',
            latitud: -1.6548,
            longitud: -78.6795,
            fecha: DateTime(2026, 12, 12, 12).subtract(Duration(minutes: i)),
            sedeDetectada: 'Campus Matriz ESPOCH',
            zonaDetectada: 'Área Este',
          ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VistaMapaCampus(
              perfil: perfil,
              proveedorTeselas: ProveedorTeselasMemoria(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Reportes de toda la comunidad, independientemente del campus seleccionado.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('avistamiento_map1')), findsOneWidget);
      expect(find.byKey(const ValueKey('avistamiento_map3')), findsOneWidget);
      expect(find.byKey(const ValueKey('avistamiento_map4')), findsNothing);
      expect(
        find.byKey(const ValueKey('marcador_avistamiento_map50')),
        findsOneWidget,
      );
      expect(find.text('Campus Matriz ESPOCH · Área Este'), findsNWidgets(3));
      final alternar = find.byKey(
        const ValueKey('alternar_avistamientos_inicio'),
      );
      await tester.ensureVisible(alternar);
      await tester.pumpAndSettle();
      await tester.tap(alternar);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avistamiento_map50')), findsOneWidget);
      expect(find.byKey(const ValueKey('avistamiento_map51')), findsNothing);
      await tester.ensureVisible(alternar);
      await tester.pumpAndSettle();
      await tester.tap(alternar);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('avistamiento_map4')), findsNothing);
      expect(
        find.byKey(const ValueKey('marcador_avistamiento_map50')),
        findsOneWidget,
      );
      expect(ubicacion.llamadasObtenerPosicion, 0);
      expect(tester.takeException(), isNull);
      final ruta = find.byKey(const ValueKey('como_llegar_avistamiento_map1'));
      await tester.ensureVisible(ruta);
      await tester.pumpAndSettle();
      await tester.tap(ruta);
      await tester.pumpAndSettle();
      expect(rutas.llamadasCalcular, 1);
      expect(find.text('Ruta hacia Canela'), findsOneWidget);
      expect(find.byKey(const Key('marcador_destino_ruta')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Mapa usa solo el ultimo reporte por animal y abre el detalle fechado',
    (tester) async {
      avistamientos.reportes = [reporte('anterior', 20), reporte('ultimo', 2)];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VistaMapaCampus(
              perfil: perfil,
              proveedorTeselas: ProveedorTeselasMemoria(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final marcador = find.byKey(
        const ValueKey('marcador_avistamiento_ultimo'),
      );
      expect(marcador, findsOneWidget);
      expect(
        find.byKey(const ValueKey('marcador_avistamiento_anterior')),
        findsNothing,
      );
      await tester.tap(marcador);
      await tester.pumpAndSettle();
      expect(find.text('Detalle del avistamiento'), findsOneWidget);
      expect(find.textContaining('Coordenadas del reporte:'), findsNothing);
      final datos = find.byKey(const ValueKey('datos_tecnicos_avistamiento'));
      await tester.ensureVisible(datos);
      await tester.tap(datos);
      await tester.pumpAndSettle();
      expect(find.textContaining('Coordenadas del reporte:'), findsOneWidget);
    },
  );
  testWidgets(
    'Tarjetas de avistamientos muestran boton Como llegar solo con coordenadas validas y abren la ruta en el mapa',
    (tester) async {
      final conCoordenadas = reporte('valido', 5);
      final sinCoordenadas = AvistamientoModelo(
        id: 'sin_coords',
        idAnimal: idAnimal,
        nombreAnimal: 'Canela',
        observaciones: '',
        latitud: double.nan,
        longitud: -78.6795,
        fecha: DateTime.now().subtract(const Duration(minutes: 10)),
      );
      avistamientos.reportes = [conCoordenadas, sinCoordenadas];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AvistamientosRecientes(
              perfil: perfil,
              proveedorTeselasMapa: ProveedorTeselasMemoria(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final botonValido = find.byKey(
        const ValueKey('como_llegar_avistamiento_valido'),
      );
      final botonInvalido = find.byKey(
        const ValueKey('como_llegar_avistamiento_sin_coords'),
      );
      expect(botonValido, findsOneWidget);
      expect(botonInvalido, findsNothing);

      await tester.tap(botonValido);
      await tester.pumpAndSettle();

      expect(rutas.llamadasCalcular, 1);
      expect(rutas.ultimoDestino?.latitude, closeTo(-1.6548, 0.0001));
      expect(rutas.ultimoDestino?.longitude, closeTo(-78.6795, 0.0001));
      expect(find.text('Ruta hacia Canela'), findsOneWidget);
      expect(
        find.byKey(const Key('tarjeta_resumen_ruta_mapa')),
        findsOneWidget,
      );
      expect(find.text('Ruta al avistamiento de Canela'), findsOneWidget);
      expect(find.text('Distancia: 0.34 km'), findsOneWidget);
      expect(find.text('Tiempo estimado: 4.2 min'), findsOneWidget);
      expect(find.byKey(const Key('marcador_destino_ruta')), findsOneWidget);
    },
  );
  testWidgets(
    'Como llegar maneja ubicacion no autorizada y errores de conexion con OpenRouteService',
    (tester) async {
      avistamientos.reportes = [reporte('valido', 5)];
      ubicacion.permisoActual = EstadoPermisoUbicacion.denegado;
      ubicacion.permisoTrasSolicitud = EstadoPermisoUbicacion.denegado;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AvistamientosRecientes(
              perfil: perfil,
              proveedorTeselasMapa: ProveedorTeselasMemoria(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final botonComoLlegar = find.byKey(
        const ValueKey('como_llegar_avistamiento_valido'),
      );
      await tester.tap(botonComoLlegar);
      await tester.pumpAndSettle();

      expect(rutas.llamadasCalcular, 0);
      expect(
        find.textContaining('No se concedió el permiso de ubicación'),
        findsOneWidget,
      );
      ScaffoldMessenger.of(tester.element(find.byType(AvistamientosRecientes)))
          .clearSnackBars();
      await tester.pumpAndSettle();

      // Al autorizar ubicación pero fallar la conexión de OpenRouteService, informa error controlado
      ubicacion.permisoActual = EstadoPermisoUbicacion.permitido;
      rutas.fallarConexion = true;

      await tester.tap(botonComoLlegar);
      await tester.pumpAndSettle();

      expect(rutas.llamadasCalcular, 1);
      expect(
        find.textContaining('Error de conexión al calcular la ruta'),
        findsOneWidget,
      );
    },
  );
  testWidgets('Ficha sin ubicación desactiva Cómo llegar', (tester) async {
    final animal = await ServicioAnimales.proveedor.obtener(idAnimal);
    await tester.pumpWidget(
      MaterialApp(
        home: PantallaFichaAnimal(
          animal: animal,
          perfil: perfil,
          recargarAlIniciar: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await abrirPestanaFicha(tester, 'ubicacion');
    final botonTrazar = find.byKey(
      const ValueKey('trazar_ruta_ultimo_avistamiento'),
    );
    expect(tester.widget<OutlinedButton>(botonTrazar).onPressed, isNull);
    expect(
      find.textContaining('Todavía no existen avistamientos'),
      findsOneWidget,
    );
    expect(rutas.llamadasCalcular, 0);
  });

  testWidgets(
    'Ficha del animal muestra informacion util del ultimo avistamiento y permite consultar Cómo llegar',
    (tester) async {
      const animalRegistrado = AnimalModelo(
        id: idAnimal,
        identificador: 'PAT-prueba',
        nombre: 'Canela',
        especie: 'Perro',
        caracteristicasFisicas: 'Pelaje canela',
        zonaHabitual: 'Sector FIE',
        comportamiento: 'Tranquila',
        recomendaciones: 'Acercarse con calma',
        vacunasAplicadas: [],
        ultimoAvistamiento: '16/11/2026 · 09:00',
        activo: true,
      );
      avistamientos.reportes = [
        AvistamientoModelo(
          id: 'rep_ficha',
          idAnimal: idAnimal,
          nombreAnimal: 'Canela',
          observaciones: 'Frente al edificio central',
          latitud: -1.6548,
          longitud: -78.6795,
          fecha: DateTime.utc(2026, 11, 16, 14, 0),
          zonaDetectada: 'Sector Administrativo',
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: PantallaFichaAnimal(
            animal: animalRegistrado,
            perfil: perfil,
            recargarAlIniciar: false,
            proveedorTeselasMapa: ProveedorTeselasMemoria(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await abrirPestanaFicha(tester, 'ubicacion');
      expect(find.text('Mapa pendiente de integración'), findsNothing);
      expect(find.text('Último avistamiento'), findsOneWidget);
      expect(find.textContaining('-1.65480, -78.67950'), findsOneWidget);
      expect(find.text('Sector Administrativo'), findsOneWidget);

      final botonTrazar = find.byKey(
        const ValueKey('trazar_ruta_ultimo_avistamiento'),
      );
      expect(botonTrazar, findsOneWidget);
      expect(find.text('Cómo llegar'), findsOneWidget);

      await tester.ensureVisible(botonTrazar);
      await tester.pumpAndSettle();
      await tester.tap(botonTrazar);
      await tester.pumpAndSettle();

      expect(rutas.llamadasCalcular, 1);
      expect(find.text('Ruta hacia Canela'), findsOneWidget);
      expect(
        find.byKey(const Key('tarjeta_resumen_ruta_mapa')),
        findsOneWidget,
      );
    },
  );

  test('G08: ServicioRutas y ProveedorRutasSupabase validan coordenadas, sesion, contrato JSON de calcular-ruta, puntos, distancia, duracion y errores', () async {
    const origenValido = LatLng(-1.6548, -78.6795);
    const destinoValido = LatLng(-1.6555, -78.6802);

    // 1. Coordenadas válidas vs. coordenadas inválidas
    expect(ServicioRutas.coordenadasValidas(origenValido), isTrue);
    expect(ServicioRutas.coordenadasValidas(null), isFalse);
    expect(ServicioRutas.coordenadasValidas(const LatLng(0.0, 0.0)), isFalse);
    expect(
      ServicioRutas.coordenadasValidas(const LatLng(95.0, -78.6)),
      isFalse,
    );
    expect(
      ServicioRutas.coordenadasValidas(const LatLng(-1.65, -185.0)),
      isFalse,
    );
    expect(
      ServicioRutas.coordenadasValidas(const LatLng(double.nan, -78.6)),
      isFalse,
    );

    await expectLater(
      ServicioRutas.calcular(
        origen: const LatLng(91.0, -78.6795),
        destino: destinoValido,
      ),
      throwsA(
        isA<ErrorRutas>().having(
          (e) => e.mensaje,
          'mensaje',
          contains(
            'Las coordenadas de origen o del avistamiento no son válidas',
          ),
        ),
      ),
    );

    // 2. Usuario sin sesión activa
    final proveedorSinSesion = ProveedorRutasSupabase(
      tieneSesionActiva: () => false,
      invocar: (_, _) async => FunctionResponse(status: 200, data: const {}),
    );
    await expectLater(
      proveedorSinSesion.calcular(origen: origenValido, destino: destinoValido),
      throwsA(
        isA<ErrorRutas>().having(
          (e) => e.mensaje,
          'mensaje',
          contains('Debes iniciar sesión para calcular rutas.'),
        ),
      ),
    );

    // 3. Respuesta válida respetando el contrato exacto de calcular-ruta
    String? funcionInvocada;
    Map<String, dynamic>? cuerpoEnviado;
    final proveedorExitoso = ProveedorRutasSupabase(
      tieneSesionActiva: () => true,
      invocar: (nombre, cuerpo) async {
        funcionInvocada = nombre;
        cuerpoEnviado = cuerpo;
        return FunctionResponse(
          status: 200,
          data: <String, dynamic>{
            'success': true,
            'puntos': <List<double>>[
              [-1.6548, -78.6795],
              [-1.6551, -78.6799],
              [-1.6555, -78.6802],
            ],
            'distanciaMetros': 412.5,
            'duracionSegundos': 297.0,
          },
        );
      },
    );

    final ruta = await proveedorExitoso.calcular(
      origen: origenValido,
      destino: destinoValido,
    );
    expect(funcionInvocada, 'calcular-ruta');
    expect(cuerpoEnviado, <String, dynamic>{
      'origen': {'lat': -1.6548, 'lon': -78.6795},
      'destino': {'lat': -1.6555, 'lon': -78.6802},
    });
    expect(ruta.puntos, hasLength(3));
    expect(ruta.puntos.first.latitude, closeTo(-1.6548, 0.00001));
    expect(ruta.puntos.last.longitude, closeTo(-78.6802, 0.00001));
    expect(ruta.distanciaMetros, 412.5);
    expect(ruta.duracionSegundos, 297.0);

    // 4. Respuesta con error de negocio desde la Edge Function (404 / 502 / success: false)
    final proveedorErrorRespuesta = ProveedorRutasSupabase(
      tieneSesionActiva: () => true,
      invocar: (_, _) async => FunctionResponse(
        status: 404,
        data: const <String, dynamic>{'error': 'No existe una ruta disponible'},
      ),
    );
    await expectLater(
      proveedorErrorRespuesta.calcular(
        origen: origenValido,
        destino: destinoValido,
      ),
      throwsA(
        isA<ErrorRutas>().having(
          (e) => e.mensaje,
          'mensaje',
          'No existe una ruta disponible',
        ),
      ),
    );

    // 5. Puntos mal formados o insuficientes (< 2 puntos o coordenadas no numéricas)
    final proveedorPocosPuntos = ProveedorRutasSupabase(
      tieneSesionActiva: () => true,
      invocar: (_, _) async => FunctionResponse(
        status: 200,
        data: const <String, dynamic>{
          'success': true,
          'puntos': <List<double>>[
            [-1.6548, -78.6795],
          ],
          'distanciaMetros': 10,
          'duracionSegundos': 8,
        },
      ),
    );
    await expectLater(
      proveedorPocosPuntos.calcular(
        origen: origenValido,
        destino: destinoValido,
      ),
      throwsA(
        isA<ErrorRutas>().having(
          (e) => e.mensaje,
          'mensaje',
          contains('OpenRouteService devolvió una ruta inválida'),
        ),
      ),
    );

    final proveedorPuntosInvalidos = ProveedorRutasSupabase(
      tieneSesionActiva: () => true,
      invocar: (_, _) async => FunctionResponse(
        status: 200,
        data: const <String, dynamic>{
          'success': true,
          'puntos': <dynamic>[
            [-1.6548, -78.6795],
            ['lat_invalida', -78.6802],
          ],
          'distanciaMetros': 120,
          'duracionSegundos': 90,
        },
      ),
    );
    await expectLater(
      proveedorPuntosInvalidos.calcular(
        origen: origenValido,
        destino: destinoValido,
      ),
      throwsA(
        isA<ErrorRutas>().having(
          (e) => e.mensaje,
          'mensaje',
          contains('La ruta contiene coordenadas inválidas'),
        ),
      ),
    );

    // 6. Distancia o duración faltantes / inválidas
    final proveedorSinDistancia = ProveedorRutasSupabase(
      tieneSesionActiva: () => true,
      invocar: (_, _) async => FunctionResponse(
        status: 200,
        data: const <String, dynamic>{
          'success': true,
          'puntos': <List<double>>[
            [-1.6548, -78.6795],
            [-1.6555, -78.6802],
          ],
          'distanciaMetros': null,
          'duracionSegundos': 120,
        },
      ),
    );
    await expectLater(
      proveedorSinDistancia.calcular(
        origen: origenValido,
        destino: destinoValido,
      ),
      throwsA(
        isA<ErrorRutas>().having(
          (e) => e.mensaje,
          'mensaje',
          contains('OpenRouteService no devolvió la distancia o duración'),
        ),
      ),
    );

    // 7. Error de conexión (SocketException / TimeoutException) y FunctionException (401 / 502)
    final proveedorSinRed = ProveedorRutasSupabase(
      tieneSesionActiva: () => true,
      invocar: (_, _) async =>
          throw const SocketException('Network unreachable'),
    );
    await expectLater(
      proveedorSinRed.calcular(origen: origenValido, destino: destinoValido),
      throwsA(
        isA<ErrorRutas>().having(
          (e) => e.mensaje,
          'mensaje',
          contains('Error de conexión al calcular la ruta'),
        ),
      ),
    );

    final proveedorTimeout = ProveedorRutasSupabase(
      tieneSesionActiva: () => true,
      invocar: (_, _) async => throw TimeoutException('Tiempo agotado'),
    );
    await expectLater(
      proveedorTimeout.calcular(origen: origenValido, destino: destinoValido),
      throwsA(
        isA<ErrorRutas>().having(
          (e) => e.mensaje,
          'mensaje',
          contains('Se agotó el tiempo de espera al calcular la ruta peatonal'),
        ),
      ),
    );

    final proveedorErrorEdgeFunction = ProveedorRutasSupabase(
      tieneSesionActiva: () => true,
      invocar: (_, _) async => throw const FunctionException(
        status: 502,
        details: <String, dynamic>{'error': 'No se pudo calcular la ruta'},
      ),
    );
    await expectLater(
      proveedorErrorEdgeFunction.calcular(
        origen: origenValido,
        destino: destinoValido,
      ),
      throwsA(
        isA<ErrorRutas>().having(
          (e) => e.mensaje,
          'mensaje',
          'No se pudo calcular la ruta',
        ),
      ),
    );

    expect(
      ServicioRutas.mensajeError(
        const FunctionException(status: 401, details: 'Unauthorized'),
      ),
      contains('Debes iniciar sesión activa'),
    );
  });
}
