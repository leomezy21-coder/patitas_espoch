import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/componentes/dialogo_eliminar_ficha_animal.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/vista_catalogo_animales.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';

import 'soporte/proveedor_animales_memoria.dart';

AnimalModelo _animal(String id, {bool activo = false, bool muestra = false}) =>
    AnimalModelo(
      id: id, identificador: id, nombre: 'Animal $id', especie: 'Perro',
      caracteristicasFisicas: '', zonaHabitual: '', comportamiento: '',
      recomendaciones: '', vacunasAplicadas: const [], ultimoAvistamiento: '',
      activo: activo, esDemostracion: muestra,
    );

PerfilUsuarioModelo _perfil(RolUsuario rol, {bool activo = true}) =>
    PerfilUsuarioModelo(
      idUsuario: 'usuario-prueba', idRol: rol.idRol, rol: rol,
      nombreCompleto: 'Prueba', correo: 'prueba@example.invalid', activo: activo,
    );

void main() {
  late ProveedorAnimalesMemoria memoria;
  setUp(() {
    memoria = ProveedorAnimalesMemoria()..animales = [
      _animal('archivado'), _animal('activo', activo: true),
      _animal('muestra', muestra: true),
    ];
    ServicioAnimales.configurarProveedorPrueba(memoria);
  });
  tearDown(ServicioAnimales.restaurarProveedor);

  Future<void> eliminar(String id, {String motivo = 'Prueba', String confirmacion = 'ELIMINAR'}) =>
      ServicioAnimales.eliminarFicha(id, motivo: motivo, confirmacion: confirmacion);

  test('Elimina de las consultas y conserva la ficha en el historial simulado', () async {
    final cambios = ServicioAnimales.cambios.value;
    await eliminar('archivado', motivo: '  Prueba controlada  ');
    expect(memoria.eliminaciones, 1);
    expect(memoria.ultimoMotivoEliminacion, 'Prueba controlada');
    expect(memoria.fichasEliminadas['archivado']?.id, 'archivado');
    expect((await memoria.listar()).map((a) => a.id), isNot(contains('archivado')));
    await expectLater(memoria.obtener('archivado'), throwsA(isA<ErrorAnimales>()));
    expect(ServicioAnimales.cambios.value, cambios + 1);
  });

  test('Rechaza motivo vacío, confirmación incorrecta y motivo mayor a 500', () async {
    await expectLater(eliminar('archivado', motivo: ' \n '), throwsA(isA<ErrorAnimales>()));
    await expectLater(eliminar('archivado', confirmacion: 'eliminar'), throwsA(isA<ErrorAnimales>()));
    await expectLater(eliminar('archivado', motivo: List.filled(501, 'a').join()), throwsA(isA<ErrorAnimales>()));
    expect(memoria.eliminaciones, 0);
  });

  test('Acepta exactamente 500 caracteres Unicode', () async {
    final motivo = List.filled(500, '🐾').join();
    await eliminar('archivado', motivo: motivo);
    expect(memoria.ultimoMotivoEliminacion, motivo);
  });

  test('No elimina fichas activas ni demostraciones', () async {
    await expectLater(eliminar('activo'), throwsA(isA<ErrorAnimales>()));
    await expectLater(eliminar('muestra'), throwsA(isA<ErrorAnimales>()));
    expect(memoria.eliminaciones, 0);
  });

  test('Fallo del proveedor conserva la ficha y no notifica cambio', () async {
    memoria.fallar = true;
    final cambios = ServicioAnimales.cambios.value;
    await expectLater(eliminar('archivado'), throwsA(isA<ErrorAnimales>()));
    expect(memoria.animales.any((a) => a.id == 'archivado'), isTrue);
    expect(ServicioAnimales.cambios.value, cambios);
    memoria.fallar = false;
    await eliminar('archivado');
    expect(memoria.eliminaciones, 1);
  });

  test('Dos solicitudes simultáneas no eliminan dos veces', () async {
    final primera = eliminar('archivado');
    final segunda = eliminar('archivado');
    await expectLater(segunda, throwsA(isA<ErrorAnimales>()));
    await primera;
    expect(memoria.eliminaciones, 1);
  });

  testWidgets('Diálogo exige ambos campos y permite cancelar sin escribir', (tester) async {
    String? resultado;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) => TextButton(
        onPressed: () async { resultado = await confirmarEliminacionFichaAnimal(context, 'Prueba'); },
        child: const Text('Abrir'),
      ),
    ))));
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    final boton = find.byKey(const ValueKey('confirmar_eliminar_ficha'));
    bool habilitado() => tester.widget<FilledButton>(boton).onPressed != null;
    expect(habilitado(), isFalse);
    await tester.enterText(find.byKey(const ValueKey('motivo_eliminar_ficha')), 'Prueba');
    await tester.pump();
    expect(habilitado(), isFalse);
    await tester.enterText(find.byKey(const ValueKey('texto_confirmar_eliminar_ficha')), 'ELIMINAR');
    await tester.pump();
    expect(habilitado(), isTrue);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(resultado, isNull);
    expect(memoria.eliminaciones, 0);
  });

  Future<void> abrirCatalogo(WidgetTester tester, PerfilUsuarioModelo perfil) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: VistaCatalogoAnimales(
      perfil: perfil, soloActivos: true, habilitarGestionArchivadas: true,
    ))));
    await tester.pumpAndSettle();
  }

  testWidgets('Catálogo permite eliminar solo fichas archivadas no demostrativas', (tester) async {
    await abrirCatalogo(tester, _perfil(RolUsuario.administrador));
    final boton = find.byKey(const ValueKey('boton_eliminar_catalogo_archivado'));
    expect(boton, findsNothing);
    await tester.tap(find.byKey(const ValueKey('filtro_archivadas')));
    await tester.pumpAndSettle();
    final listaCatalogo = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    expect(listaCatalogo, findsOneWidget);
    // El botón puede estar construido en la zona de caché del SliverList
    // sin ser visible en la pantalla. Desplazar hasta que reciba un toque.
    await tester.scrollUntilVisible(
      boton.hitTestable(),
      150,
      scrollable: listaCatalogo,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(boton);
    await tester.pumpAndSettle();
    expect(boton.hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('boton_eliminar_catalogo_muestra')), findsNothing);
    await tester.tap(boton.hitTestable());
    // El catálogo conserva un indicador indeterminado mientras el diálogo
    // está abierto. No usar pumpAndSettle hasta cerrar la confirmación.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final motivo = find.byKey(const ValueKey('motivo_eliminar_ficha'));
    final textoConfirmacion = find.byKey(
      const ValueKey('texto_confirmar_eliminar_ficha'),
    );
    final confirmar = find.byKey(const ValueKey('confirmar_eliminar_ficha'));
    expect(motivo, findsOneWidget);
    expect(textoConfirmacion, findsOneWidget);
    expect(confirmar, findsOneWidget);
    expect(memoria.eliminaciones, 0);
    expect(tester.widget<FilledButton>(confirmar).onPressed, isNull);

    await tester.ensureVisible(motivo);
    await tester.enterText(motivo, 'Prueba');
    await tester.pump();
    expect(tester.widget<FilledButton>(confirmar).onPressed, isNull);
    await tester.ensureVisible(textoConfirmacion);
    await tester.enterText(textoConfirmacion, 'ELIMINAR');
    await tester.pump();
    await tester.ensureVisible(confirmar);
    await tester.pump(const Duration(milliseconds: 400));
    expect(confirmar.hitTestable(), findsOneWidget);
    expect(tester.widget<FilledButton>(confirmar).onPressed, isNotNull);
    expect(memoria.eliminaciones, 0);

    await tester.tap(confirmar.hitTestable());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // Verificar la operación antes de esperar el fin de las animaciones.
    expect(memoria.eliminaciones, 1);
    expect(motivo, findsNothing);
    await tester.pumpAndSettle();
    expect(memoria.eliminaciones, 1);
    expect(boton, findsNothing);
    expect(find.byKey(const ValueKey('tarjeta_animal_archivado')), findsNothing);
  });

  for (final rol in [RolUsuario.usuarioGeneral, RolUsuario.personalAutorizado, RolUsuario.administrador]) {
    testWidgets('Sin gestión de archivadas para ${rol.name} no autorizado o inactivo', (tester) async {
      await abrirCatalogo(tester, _perfil(rol, activo: rol != RolUsuario.administrador));
      expect(find.byKey(const ValueKey('filtro_archivadas')), findsNothing);
      expect(find.byKey(const ValueKey('boton_eliminar_catalogo_archivado')), findsNothing);
    });
  }
}
