import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/componentes/componentes_listados_patitas.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_reevaluaciones_comportamiento.dart';

const _admin = PerfilUsuarioModelo(
  idUsuario: '33333333-3333-4333-8333-333333333333',
  idRol: 3,
  rol: RolUsuario.administrador,
  nombreCompleto: 'Admin de prueba',
  correo: 'admin@espoch.edu.ec',
  activo: true,
);

ResumenReevaluacion _registro(
  String id,
  String nombre,
  String especie,
  EstadoReevaluacion estado,
) => ResumenReevaluacion(
  id: id,
  idAnimal: id,
  nombreAnimal: nombre,
  especie: especie,
  zona: 'Facultad de Informática y Electrónica',
  fecha: DateTime(2026, 11, 25, 7, 51),
  estado: estado,
  motivo: 'Motivo de prueba',
);

void main() {
  testWidgets(
    'SEG-03.2 reevaluaciones: solo tres filtros, conserva especie sin identificar',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PantallaReevaluacionesComportamiento(
            perfil: _admin,
            cargarReevaluaciones: () async => [
              _registro(
                'legado',
                'Animal legado',
                '',
                EstadoReevaluacion.resuelto,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<FiltroEspecieListadoPatitas>(
              find.byType(FiltroEspecieListadoPatitas),
            )
            .map((f) => f.etiqueta),
        orderedEquals(['Todos', 'Perros', 'Gatos']),
      );
      expect(find.text('Todas · 1 registro'), findsOneWidget);
      expect(find.text('Animal legado'), findsOneWidget);
      for (final especie in ['Perro', 'Gato']) {
        await tester.tap(
          find.byKey(ValueKey('filtro_especie_reevaluacion_$especie')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Animal legado'), findsNothing);
      }
      await tester.tap(
        find.byKey(const ValueKey('filtro_especie_reevaluacion_Todos')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Todas · 1 registro'), findsOneWidget);
      expect(find.text('Animal legado'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('VIS-02 comparte componentes y conserva filtros independientes', (
    tester,
  ) async {
    final registros = [
      _registro('a', 'Copito', 'Perro', EstadoReevaluacion.resuelto),
      _registro('b', 'Luna', 'Gato', EstadoReevaluacion.enRevision),
      _registro('c', 'Max', 'Perro', EstadoReevaluacion.pendiente),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: PantallaReevaluacionesComportamiento(
          perfil: _admin,
          cargarReevaluaciones: () async => registros,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FondoListadoPatitas), findsOneWidget);
    expect(find.byType(IndicadorResumenPatitas), findsNWidgets(3));
    expect(find.byType(FiltroEspecieListadoPatitas), findsNWidgets(3));
    await tester.tap(
      find.byKey(const ValueKey('filtro_reevaluacion_resuelto')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Resuelto · 1 registro'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('filtro_reevaluacion_todas')),
      findsOneWidget,
    );
    final tarjeta = find.byKey(const ValueKey('tarjeta_reevaluacion_a'));
    final insignia = find.descendant(
      of: tarjeta,
      matching: find.byType(InsigniaListadoPatitas),
    );
    expect(
      tester.getTopLeft(insignia).dx,
      greaterThan(
        tester
            .getTopRight(
              find.descendant(of: tarjeta, matching: find.text('Copito')),
            )
            .dx,
      ),
    );
    expect(
      tester.getTopRight(insignia).dx,
      closeTo(tester.getTopRight(tarjeta).dx - 12, 2),
    );
    expect(
      find.byKey(const ValueKey('tarjeta_reevaluacion_a')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('tarjeta_reevaluacion_b')), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey('filtro_especie_reevaluacion_Gato')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Resuelto · 0 registros'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('filtro_reevaluacion_todas')));
    await tester.pumpAndSettle();
    expect(find.text('Todas · 1 registro'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('filtro_reevaluacion_todas')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('tarjeta_reevaluacion_b')),
      findsOneWidget,
    );
    expect(find.text('Resolver sin evaluar'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('VIS-04 reevaluaciones con texto al 200 por ciento', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const nombre = 'Chocolate de la Facultad de Informática';
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: PantallaReevaluacionesComportamiento(
          perfil: _admin,
          cargarReevaluaciones: () async => [
            _registro('largo', nombre, 'Perro', EstadoReevaluacion.resuelto),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final primero = find.byKey(const ValueKey('filtro_reevaluacion_pendiente'));
    final ultimo = find.byKey(const ValueKey('filtro_reevaluacion_resuelto'));
    expect(
      tester.getTopLeft(ultimo).dy,
      greaterThan(tester.getTopLeft(primero).dy),
    );
    expect(
      tester.getTopLeft(ultimo).dx,
      closeTo(tester.getTopLeft(primero).dx, 1),
    );
    expect(tester.takeException(), isNull);
    final detalle = find.byKey(
      const ValueKey('ver_detalle_reevaluacion_largo'),
    );
    await tester.ensureVisible(detalle);
    await tester.pumpAndSettle();
    expect(find.text(nombre), findsOneWidget);
    expect(tester.getSize(detalle).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });

  testWidgets('VIS-02 tarjeta legible con pantalla pequeña y texto ampliado', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const nombre = 'Chocolate de la Facultad de Informática';
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: PantallaReevaluacionesComportamiento(
          perfil: _admin,
          cargarReevaluaciones: () async => [
            _registro('largo', nombre, 'Perro', EstadoReevaluacion.resuelto),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final detalle = find.byKey(
      const ValueKey('ver_detalle_reevaluacion_largo'),
    );
    await tester.ensureVisible(detalle);
    await tester.pumpAndSettle();
    expect(find.text(nombre), findsOneWidget);
    expect(tester.getSize(detalle).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
    await tester.tap(detalle);
    await tester.pumpAndSettle();
    expect(find.text('Motivo: Motivo de prueba'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
