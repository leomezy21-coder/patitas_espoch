import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/vista_catalogo_animales.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';

import 'soporte/proveedor_animales_memoria.dart';

const idFicha = '11111111-1111-4111-8111-111111111111';
const idAdministrador = '33333333-3333-4333-8333-333333333333';

PerfilUsuarioModelo perfil(RolUsuario rol) {
  return PerfilUsuarioModelo(
    idUsuario: idAdministrador,
    idRol: rol.idRol,
    rol: rol,
    nombreCompleto: 'Usuario de prueba',
    correo: 'prueba@espoch.edu.ec',
    activo: true,
  );
}

AnimalModelo ficha({
  String estado = 'pendiente',
  bool activa = true,
  String? responsable,
}) {
  return AnimalModelo.desdeSupabase({
    'id_animal': idFicha,
    'nombre': 'Luna GFA',
    'especie': 'Perro',
    'activo': activa,
    'revision_administrativa': estado,
    'revision_asignada_a': responsable,
    'version_ficha': 1,
    'ciclo_revision': 1,
    'estado_vacunacion': 'pendiente',
    'estado_comportamiento': 'pendiente',
    'vacunaciones': <dynamic>[],
  });
}

Finder accion(String nombre) =>
    find.byKey(ValueKey('${nombre}_revision_$idFicha'));

Future<void> pulsar(WidgetTester tester, Finder elemento) async {
  expect(elemento, findsOneWidget);
  await tester.ensureVisible(elemento);
  await tester.pumpAndSettle();
  await tester.tap(elemento);
  await tester.pumpAndSettle();
}

Future<void> seleccionarSeccion(WidgetTester tester, String seccion) async {
  final selector = find.byKey(ValueKey('revision_seccion_$seccion'));
  await pulsar(tester, selector);
}

Future<void> montar(
  WidgetTester tester,
  ProveedorAnimalesMemoria proveedor,
  AnimalModelo animal, {
  RolUsuario rol = RolUsuario.administrador,
  String seccion = 'pendientes',
}) async {
  proveedor.animales = [animal];

  ServicioAnimales.configurarProveedorPrueba(proveedor);
  addTearDown(ServicioAnimales.restaurarProveedor);

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1000, 1100);

  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: VistaCatalogoAnimales(
          perfil: perfil(rol),
          revisionCompleta: true,
        ),
      ),
    ),
  );

  await tester.pumpAndSettle();

  if (rol != RolUsuario.usuarioGeneral && seccion != 'pendientes') {
    await seleccionarSeccion(tester, seccion);
  }
}

Finder get dialogo => find.byType(AlertDialog);

Finder get confirmarArchivado => find.descendant(
  of: dialogo,
  matching: find.widgetWithText(FilledButton, 'Archivar ficha'),
);

Future<void> confirmarEliminacion(WidgetTester tester) async {
  final motivo = find.byKey(const ValueKey('motivo_eliminar_ficha'));

  final texto = find.byKey(const ValueKey('texto_confirmar_eliminar_ficha'));

  final confirmar = find.byKey(const ValueKey('confirmar_eliminar_ficha'));

  expect(tester.widget<FilledButton>(confirmar).onPressed, isNull);

  await tester.ensureVisible(motivo);
  await tester.enterText(motivo, 'Registro duplicado de prueba');
  await tester.pumpAndSettle();

  expect(tester.widget<FilledButton>(confirmar).onPressed, isNull);

  await tester.ensureVisible(texto);
  await tester.enterText(texto, 'ELIMINAR');
  await tester.pumpAndSettle();

  expect(tester.widget<FilledButton>(confirmar).onPressed, isNotNull);

  await pulsar(tester, confirmar);
}

class ProveedorArchivadoLento extends ProveedorAnimalesMemoria {
  final finalizar = Completer<void>();
  int solicitudes = 0;

  @override
  Future<AnimalModelo> archivar(String id) async {
    solicitudes++;
    await finalizar.future;
    return super.archivar(id);
  }
}

void main() {
  late ProveedorAnimalesMemoria proveedor;

  setUp(() {
    proveedor = ProveedorAnimalesMemoria();
  });

  testWidgets('GFA-01: archiva ficha pendiente sin responsable', (
    tester,
  ) async {
    await montar(tester, proveedor, ficha());

    await pulsar(tester, accion('archivar'));
    await pulsar(tester, confirmarArchivado);

    expect(proveedor.archivos, 1);
    expect(proveedor.animales.single.activo, isFalse);
    expect(proveedor.animales.single.revisionAdministrativa, 'pendiente');

    await seleccionarSeccion(tester, 'archivadas');

    expect(accion('restaurar'), findsOneWidget);
    expect(accion('eliminar'), findsOneWidget);
  });

  testWidgets('GFA-02: archiva ficha aprobada', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada'),
      seccion: 'aprobadas',
    );

    await pulsar(tester, accion('archivar'));
    await pulsar(tester, confirmarArchivado);

    expect(proveedor.archivos, 1);
    expect(proveedor.animales.single.activo, isFalse);
    expect(proveedor.animales.single.revisionAdministrativa, 'aprobada');
  });

  testWidgets('GFA-03: cancelar archivado conserva la ficha', (tester) async {
    await montar(tester, proveedor, ficha());

    await pulsar(tester, accion('archivar'));

    await pulsar(
      tester,
      find.descendant(of: dialogo, matching: find.text('Cancelar')),
    );

    expect(proveedor.archivos, 0);
    expect(proveedor.animales.single.activo, isTrue);
    expect(accion('archivar'), findsOneWidget);
  });

  testWidgets('GFA-04: ficha asignada no permite archivado', (tester) async {
    await montar(tester, proveedor, ficha(responsable: idAdministrador));

    expect(find.text('Luna GFA'), findsWidgets);
    expect(accion('archivar'), findsNothing);
    expect(proveedor.archivos, 0);
  });

  testWidgets('GFA-05: ficha en revision no permite archivado', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'en_revision', responsable: idAdministrador),
      seccion: 'enRevision',
    );

    expect(find.text('Luna GFA'), findsWidgets);
    expect(accion('archivar'), findsNothing);
    expect(proveedor.archivos, 0);
  });

  testWidgets('GFA-06: restaura ficha archivada', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada', activa: false),
      seccion: 'archivadas',
    );

    await pulsar(tester, accion('restaurar'));

    await pulsar(
      tester,
      find.byKey(const ValueKey('confirmar_desarchivar_ficha')),
    );

    expect(proveedor.desarchivos, 1);
    expect(proveedor.animales.single.activo, isTrue);

    await seleccionarSeccion(tester, 'aprobadas');

    expect(accion('archivar'), findsOneWidget);
  });

  testWidgets('GFA-07: ficha rechazada no permite restauracion ordinaria', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'rechazada', activa: false),
      seccion: 'rechazadas',
    );

    expect(find.text('Luna GFA'), findsWidgets);
    expect(accion('restaurar'), findsNothing);
    expect(accion('eliminar'), findsOneWidget);
    expect(proveedor.desarchivos, 0);
  });

  testWidgets('GFA-08: elimina ficha archivada y conserva historial', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada', activa: false),
      seccion: 'archivadas',
    );

    await pulsar(tester, accion('eliminar'));
    await confirmarEliminacion(tester);

    expect(proveedor.eliminaciones, 1);
    expect(proveedor.animales, isEmpty);
    expect(proveedor.fichasEliminadas[idFicha], isNotNull);
    expect(proveedor.ultimoMotivoEliminacion, 'Registro duplicado de prueba');
    expect(accion('eliminar'), findsNothing);
  });

  testWidgets('GFA-09: elimina ficha rechazada', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'rechazada', activa: false),
      seccion: 'rechazadas',
    );

    await pulsar(tester, accion('eliminar'));
    await confirmarEliminacion(tester);

    expect(proveedor.eliminaciones, 1);
    expect(proveedor.animales, isEmpty);
    expect(
      proveedor.fichasEliminadas[idFicha]?.revisionAdministrativa,
      'rechazada',
    );
  });

  testWidgets('GFA-10: cancelar eliminacion conserva la ficha', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada', activa: false),
      seccion: 'archivadas',
    );

    await pulsar(tester, accion('eliminar'));

    await pulsar(
      tester,
      find.descendant(of: dialogo, matching: find.text('Cancelar')),
    );

    expect(proveedor.eliminaciones, 0);
    expect(proveedor.animales.length, 1);
    expect(proveedor.fichasEliminadas, isEmpty);
  });

  testWidgets('GFA-11: personal autorizado sin acciones administrativas', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(),
      rol: RolUsuario.personalAutorizado,
    );

    expect(find.text('Luna GFA'), findsWidgets);
    expect(accion('archivar'), findsNothing);

    proveedor.animales = [ficha(estado: 'aprobada', activa: false)];

    ServicioAnimales.notificarCambio();
    await tester.pumpAndSettle();

    await seleccionarSeccion(tester, 'archivadas');

    expect(find.text('Luna GFA'), findsWidgets);
    expect(accion('restaurar'), findsNothing);
    expect(accion('eliminar'), findsNothing);
    expect(proveedor.archivos, 0);
    expect(proveedor.desarchivos, 0);
    expect(proveedor.eliminaciones, 0);
  });

  testWidgets('GFA-12: usuario general sin acciones administrativas', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada'),
      rol: RolUsuario.usuarioGeneral,
    );

    expect(find.text('Luna GFA'), findsWidgets);
    expect(accion('archivar'), findsNothing);
    expect(accion('restaurar'), findsNothing);
    expect(accion('eliminar'), findsNothing);
    expect(proveedor.archivos, 0);
    expect(proveedor.desarchivos, 0);
    expect(proveedor.eliminaciones, 0);
  });

  testWidgets('GFA-13: error de archivado conserva ficha y muestra mensaje', (
    tester,
  ) async {
    await montar(tester, proveedor, ficha());

    await pulsar(tester, accion('archivar'));

    proveedor.fallar = true;

    await pulsar(tester, confirmarArchivado);

    expect(proveedor.archivos, 1);
    expect(proveedor.animales.single.activo, isTrue);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(accion('archivar'), findsOneWidget);

    expect(
      tester.widget<OutlinedButton>(accion('archivar')).onPressed,
      isNotNull,
    );
  });

  testWidgets('GFA-14: impide repetir archivado mientras esta en curso', (
    tester,
  ) async {
    final lento = ProveedorArchivadoLento();

    await montar(tester, lento, ficha());

    await pulsar(tester, accion('archivar'));

    await tester.tap(confirmarArchivado);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(lento.solicitudes, 1);

    final boton = accion('archivar');

    if (boton.evaluate().isNotEmpty) {
      expect(tester.widget<OutlinedButton>(boton).onPressed, isNull);
    }

    expect(lento.archivos, 0);

    lento.finalizar.complete();

    await tester.pumpAndSettle();

    expect(lento.solicitudes, 1);
    expect(lento.archivos, 1);
    expect(lento.animales.single.activo, isFalse);
  });
}
