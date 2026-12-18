import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/atencion_revision_animal.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_reportes_animales.dart';
import 'package:patitas_espoch/pantallas/vista_inicio_comunidad.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';

import 'soporte/proveedor_animales_memoria.dart';

PerfilUsuarioModelo perfil(RolUsuario rol, {bool activo = true}) =>
    PerfilUsuarioModelo(
      idUsuario: '33333333-3333-4333-8333-333333333333',
      idRol: rol.idRol,
      rol: rol,
      nombreCompleto: 'Prueba',
      correo: 'prueba@espoch.edu.ec',
      activo: activo,
    );

AnimalModelo ficha(String id, String estado, {bool activa = true}) =>
    AnimalModelo.desdeSupabase({
      'id_animal': id,
      'nombre': id,
      'especie': 'Perro',
      'sexo': 'Macho',
      'activo': activa,
      'revision_administrativa': estado,
      'estado_vacunacion': 'pendiente',
      'estado_comportamiento': 'pendiente',
      'estado_general': 'pendiente',
      'vacunaciones': <dynamic>[],
    });

void main() {
  test('Las colas son excluyentes, sin duplicados y según el rol activo', () {
    final pendiente = ficha('Por revisar', 'pendiente');
    final decision = ficha('Por decidir', 'pendiente_decision');
    final lista = [
      pendiente,
      decision,
      decision,
      ficha('Devuelta', 'devuelta'),
      ficha('Aprobada', 'aprobada'),
      ficha('Rechazada', 'rechazada', activa: false),
      ficha('Inactiva', 'pendiente_decision', activa: false),
    ];
    final admin = perfil(RolUsuario.administrador);
    expect(
      fichasUnicasPorRevisar(lista, admin).map((a) => a.id),
      unorderedEquals(['Por revisar', 'Devuelta']),
    );
    expect(fichasUnicasPorDecidir(lista, admin).map((a) => a.id), [
      'Por decidir',
    ]);
    expect(
      fichasUnicasPorDecidir(lista, perfil(RolUsuario.personalAutorizado)),
      isEmpty,
    );
    expect(
      fichasUnicasPorDecidir(
        lista,
        perfil(RolUsuario.administrador, activo: false),
      ),
      isEmpty,
    );
  });

  testWidgets('Inicio administrativo separa los contadores y las bandejas', (
    tester,
  ) async {
    final proveedor = ProveedorAnimalesMemoria();
    final pendiente = ficha('Por revisar', 'pendiente');
    final decision = ficha('Por decidir', 'pendiente_decision');
    proveedor.animales = [pendiente, decision];
    ServicioAnimales.configurarProveedorPrueba(proveedor);
    addTearDown(ServicioAnimales.restaurarProveedor);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1100);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VistaInicioComunidad(
            perfil: perfil(RolUsuario.administrador),
            alAbrirCatalogo: () {},
            alAbrirMapa: () {},
            alAbrirPerfilYRol: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final revisar = find.byKey(const ValueKey('tarjeta_admin_revision_fichas'));
    final decidir = find.byKey(
      const ValueKey('tarjeta_admin_decisiones_pendientes'),
    );
    final roles = find.byKey(const ValueKey('tarjeta_admin_asignacion_roles'));
    expect(
      find.descendant(of: revisar, matching: find.text('1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: decidir, matching: find.text('1')),
      findsOneWidget,
    );
    expect(
      tester.getBottomLeft(roles).dy,
      lessThan(tester.getTopLeft(decidir).dy),
    );
    expect(
      tester.getBottomLeft(decidir).dy,
      lessThan(tester.getTopLeft(revisar).dy),
    );

    await tester.ensureVisible(revisar);
    await tester.tap(revisar);
    await tester.pumpAndSettle();
    expect(find.text('Por revisar'), findsOneWidget);
    expect(find.text('Por decidir'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Todas'));
    await tester.pumpAndSettle();
    expect(find.text('Por decidir'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.ensureVisible(decidir);
    await tester.tap(decidir);
    await tester.pumpAndSettle();
    expect(find.text('Decisiones pendientes'), findsOneWidget);
    expect(find.text('Por decidir'), findsOneWidget);
    expect(find.text('Tomar decisión'), findsOneWidget);
    expect(find.text('Por revisar'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, 'Todas'), findsNothing);

    proveedor.animales = [pendiente, ficha('Por decidir', 'devuelta')];
    ServicioAnimales.notificarCambio();
    await tester.pumpAndSettle();
    expect(find.text('No hay fichas pendientes de decisión.'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: revisar, matching: find.text('2')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: decidir, matching: find.text('0')),
      findsOneWidget,
    );
  });

  testWidgets(
    'El personal autorizado no puede abrir la bandeja administrativa',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PantallaReportesAnimales(
            perfil: perfil(RolUsuario.personalAutorizado),
            soloDecisionesPendientes: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Acceso reservado a administradores.'), findsOneWidget);
      expect(find.text('Tomar decisión'), findsNothing);
    },
  );
}
