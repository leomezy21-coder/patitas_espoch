import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/componentes/contadores_perfil.dart';
import 'package:patitas_espoch/servicios/servicio_perfil_usuario.dart';

const claves = [
  ValueKey('contador_perfil_avistamientos'),
  ValueKey('boton_perfil_incidencias'),
  ValueKey('contador_perfil_animales'),
];
const destinos = ['Historial A', 'Historial I', 'Historial N'];

Widget pantallaPrueba(
  Future<EstadisticasPerfil> Function(String) consultar, {
  double escala = 1,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(escala)),
    child: child!,
  ),
  home: Scaffold(
    body: Builder(
      builder: (context) {
        Future<void> abrir(String titulo) async {
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(appBar: AppBar(title: Text(titulo))),
            ),
          );
        }

        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            ContadoresPerfil(
              idUsuario: 'usuario-prueba',
              obtenerEstadisticas: consultar,
              alAbrirAvistamientos: () => abrir(destinos[0]),
              alAbrirIncidencias: () => abrir(destinos[1]),
              alAbrirAnimales: () => abrir(destinos[2]),
            ),
          ],
        );
      },
    ),
  ),
);

void main() {
  testWidgets(
    'MAC: los tres contadores abren su historial incluso con cero y se actualizan al volver',
    (tester) async {
      var consultas = 0;
      await tester.pumpWidget(
        pantallaPrueba((usuario) async {
          expect(usuario, 'usuario-prueba');
          consultas++;
          return EstadisticasPerfil(
            avistamientos: 0,
            incidencias: 8,
            animales: consultas - 1,
          );
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('0'), findsNWidgets(2));
      expect(find.text('8'), findsOneWidget);
      for (var i = 0; i < claves.length; i++) {
        final tarjeta = find.byKey(claves[i]);
        await tester.ensureVisible(tarjeta);
        await tester.tap(tarjeta);
        await tester.pumpAndSettle();
        expect(find.text(destinos[i]), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(consultas, 4);
      expect(find.text('3'), findsOneWidget);
    },
  );

  testWidgets(
    'MAC: error y carga no simulan ceros ni bloquean los accesos; reintento recupera datos',
    (tester) async {
      var consultas = 0;
      final primera = Completer<EstadisticasPerfil>();
      await tester.pumpWidget(
        pantallaPrueba((_) {
          consultas++;
          if (consultas == 1) return primera.future;
          return Future.value(
            const EstadisticasPerfil(
              avistamientos: 4,
              incidencias: 5,
              animales: 6,
            ),
          );
        }),
      );
      expect(find.text('Cargando contribuciones...'), findsOneWidget);
      expect(find.text('—'), findsNWidgets(3));
      for (final clave in claves) {
        expect(tester.widget<InkWell>(find.byKey(clave)).onTap, isNotNull);
      }
      primera.completeError(StateError('Fallo simulado'));
      await tester.pumpAndSettle();
      expect(
        find.text('No se pudieron cargar tus contribuciones.'),
        findsOneWidget,
      );
      expect(find.text('0'), findsNothing);
      for (final clave in claves) {
        expect(tester.widget<InkWell>(find.byKey(clave)).onTap, isNotNull);
      }
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('4'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.text('6'), findsOneWidget);
      expect(find.text('—'), findsNothing);
    },
  );

  testWidgets(
    'MAC: tarjetas accesibles con texto al 200 por ciento y pantalla de 320 x 568',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        pantallaPrueba(
          (_) async => const EstadisticasPerfil(
            avistamientos: 0,
            incidencias: 0,
            animales: 0,
          ),
          escala: 2,
        ),
      );
      await tester.pumpAndSettle();
      for (final clave in claves) {
        final tarjeta = find.byKey(clave);
        await tester.ensureVisible(tarjeta);
        await tester.pumpAndSettle();
        expect(tarjeta.hitTestable(), findsOneWidget);
        expect(tester.getSize(tarjeta).height, greaterThanOrEqualTo(48));
      }
      await tester.tap(find.byKey(claves[2]));
      await tester.pumpAndSettle();
      expect(find.text(destinos[2]), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
