import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_mis_avistamientos.dart';
import 'package:patitas_espoch/servicios/servicio_perfil_usuario.dart';

const perfil = PerfilUsuarioModelo(
  idUsuario: 'prueba',
  idRol: 1,
  rol: RolUsuario.usuarioGeneral,
  nombreCompleto: 'Prueba',
  correo: 'prueba@example.org',
  activo: true,
);

ResumenAvistamientoPersonal registro(
  String nombre,
  bool? dentro, {
  String? sector,
}) => ResumenAvistamientoPersonal(
  id: nombre,
  idAnimal: nombre,
  nombreAnimal: nombre,
  observaciones: 'Observación',
  fecha: DateTime(2026, 12, 10, 12, 28),
  dentroCampus: dentro,
  zonaDetectada: sector,
);

Widget pantalla(
  Future<List<ResumenAvistamientoPersonal>> Function(String) consultar, {
  double escala = 1,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(escala)),
    child: child!,
  ),
  home: PantallaMisAvistamientos(perfil: perfil, consultar: consultar),
);

void main() {
  test(
    'MAC: fotos autorizadas por página, ausencia y respuesta incompleta',
    () {
      Map<String, dynamic> fila(String id) => {
        'id_avistamiento': id,
        'fecha_avistamiento': '2026-12-10T12:28:00Z',
        'dentro_campus': null,
        'animal': {'nombre': id},
        'sector': {'nombre': 'Área Este'},
      };
      final filas = [fila('a'), fila('b'), fila('c'), fila('d')];
      final resultado = ServicioPerfilUsuario.interpretarPaginaAvistamientos(
        filas,
        {
          'a': 'https://example.org/a.jpg',
          'b': null,
          'd': 'javascript:invalid',
          'ajeno': 'https://example.org/ajeno.jpg',
        },
        datosAmpliadosDisponibles: true,
      );
      expect(resultado.map((a) => a.id), ['a', 'b', 'c', 'd']);
      expect(resultado.first.urlFotografia, 'https://example.org/a.jpg');
      expect(resultado.first.zonaDetectada, 'Área Este');
      expect(resultado[1].urlFotografia, isNull);
      expect(resultado[1].datosAmpliadosDisponibles, isTrue);
      expect(resultado[2].datosAmpliadosDisponibles, isFalse);
      expect(resultado[3].urlFotografia, isNull);
      expect(resultado[3].datosAmpliadosDisponibles, isFalse);
      final fallo = ServicioPerfilUsuario.interpretarPaginaAvistamientos(
        filas,
        null,
        datosAmpliadosDisponibles: true,
      );
      expect(fallo.length, 4);
      expect(fallo.every((a) => !a.datosAmpliadosDisponibles), isTrue);
      expect(fallo.every((a) => a.urlFotografia == null), isTrue);
    },
  );
  test(
    'MAC: relaciones de foto y zona sin confundir la clasificación nula',
    () {
      final mapa = <String, dynamic>{
        'id_avistamiento': 'v1',
        'id_animal': 'a1',
        'fecha_avistamiento': '2026-12-10T12:28:00Z',
        'dentro_campus': null,
        'animal': {'nombre': 'Negro'},
        'campus': {'nombre': 'Matriz'},
        'sector': {'nombre': 'Área Este'},
        'fotos': [
          {'url_fotografia': 'javascript:invalid'},
          {'url_fotografia': 'https://example.org/foto.jpg'},
        ],
      };
      final a = ResumenAvistamientoPersonal.desdeMapa(mapa);
      expect(a.urlFotografia, 'https://example.org/foto.jpg');
      expect(
        ResumenAvistamientoPersonal.desdeMapa({
          ...mapa,
          'fotos': {'url_fotografia': 'https://example.org/foto.jpg'},
        }).urlFotografia,
        a.urlFotografia,
      );
      expect(a.sedeDetectada, 'Matriz');
      expect(a.zonaDetectada, 'Área Este');
      expect(a.dentroCampus, isNull);
      expect(a.fechaVisible, contains('dic. 2026'));
      final b = ResumenAvistamientoPersonal.desdeMapa({
        ...mapa,
        'fotos': [],
        'sector': null,
      }, datosAmpliadosDisponibles: false);
      expect(b.urlFotografia, isNull);
      expect(b.zonaDetectada, isNull);
      expect(b.datosAmpliadosDisponibles, isFalse);
      expect(
        () => ResumenAvistamientoPersonal.desdeMapa({
          ...mapa,
          'dentro_campus': 'false',
        }),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'MAC: búsqueda y filtros distinguen dentro, fuera y sin verificar',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        pantalla((usuario) async {
          expect(usuario, 'prueba');
          return [
            registro('Negro', true, sector: 'Área Este'),
            registro('Peluche', false),
            registro('Enner', null),
          ];
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 avistamientos'), findsOneWidget);
      expect(find.text('Área Este'), findsOneWidget);
      final fuera = find.byKey(const ValueKey('mac_avistamientos_filtro_2'));
      await tester.tap(fuera);
      await tester.pumpAndSettle();
      expect(find.text('Peluche'), findsOneWidget);
      expect(find.text('Negro'), findsNothing);
      expect(find.text('Enner'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('mac_avistamientos_filtro_0')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('mac_avistamientos_buscar')),
        'ENNER',
      );
      await tester.pumpAndSettle();
      expect(find.text('Enner'), findsOneWidget);
      expect(find.text('Ubicación no verificada'), findsOneWidget);
      expect(find.text('Negro'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('mac_avistamientos_buscar')),
        'no coincide',
      );
      await tester.pumpAndSettle();
      expect(find.text('No hay coincidencias'), findsOneWidget);
      await tester.tap(find.text('Ver todos'));
      await tester.pumpAndSettle();
      expect(find.text('Historial de avistamientos (3)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MAC: error de consulta es distinto del historial vacío y permite reintentar',
    (tester) async {
      var consultas = 0;
      await tester.pumpWidget(
        pantalla((_) async {
          consultas++;
          if (consultas == 1) throw StateError('fallo simulado');
          return [];
        }),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('No se pudieron cargar tus avistamientos.'),
        findsOneWidget,
      );
      expect(find.text('Todavía no tienes avistamientos'), findsNothing);
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('0 avistamientos'), findsOneWidget);
      expect(find.text('Todavía no tienes avistamientos'), findsOneWidget);
      expect(consultas, 2);
    },
  );

  testWidgets('MAC: historial personal accesible a 320x568 y texto al 200%', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      pantalla(
        (_) async => [
          registro(
            'Nombre de animal comunitario bastante largo',
            null,
            sector: 'Facultad de Informática y Electrónica',
          ),
        ],
        escala: 2,
      ),
    );
    await tester.pumpAndSettle();
    final detalle = find.text('Ver detalle');
    await tester.scrollUntilVisible(
      detalle,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(detalle);
    await tester.pumpAndSettle();
    expect(detalle.hitTestable(), findsOneWidget);
    expect(
      tester.getSize(find.byType(OutlinedButton)).height,
      greaterThanOrEqualTo(48),
    );
    expect(tester.takeException(), isNull);
  });
}
