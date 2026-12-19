import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_trabajo_revision_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_verificacion_fisica_animal.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_revision_animales.dart';

import 'soporte/proveedor_animales_memoria.dart';

const _idAnimal = '11111111-1111-4111-8111-111111111111';
const _idUsuario = '33333333-3333-4333-8333-333333333333';
const _otroUsuario = '44444444-4444-4444-8444-444444444444';
const _idVerificacion = '55555555-5555-4555-8555-555555555555';

AnimalModelo _ficha(int version, String responsable) =>
    AnimalModelo.desdeSupabase({
      'id_animal': _idAnimal,
      'nombre': 'Ficha de prueba',
      'especie': 'Perro',
      'activo': true,
      'revision_administrativa': 'en_revision',
      'revision_asignada_a': responsable,
      'version_ficha': version,
      'ciclo_revision': 1,
      'estado_vacunacion': 'pendiente',
      'estado_comportamiento': 'pendiente',
      'vacunaciones': <dynamic>[],
    });

class _Entorno {
  final proveedor = ProveedorAnimalesMemoria();
  int llamadas = 0;
  bool reabierta = false;
  bool fallar = false;

  Future<void> montar(
    WidgetTester tester, {
    String responsable = _idUsuario,
  }) async {
    final animal = _ficha(1, responsable);
    proveedor.animales = [animal];
    ServicioAnimales.configurarProveedorPrueba(proveedor);
    addTearDown(ServicioAnimales.restaurarProveedor);
    ServicioRevisionAnimales.configurarEjecutorPrueba((
      funcion,
      parametros,
    ) async {
      if (funcion == 'obtener_verificacion_fisica_animal') {
        return <String, dynamic>{
          'id_verificacion': _idVerificacion,
          'existe': true,
          'vigente': !reabierta,
          'version_actual': reabierta ? 2 : 1,
          'resultado': 'verificada',
          'version_ficha': 1,
          'ciclo_revision': 1,
          'realizado_por': responsable,
          'observaciones': 'Prueba',
        };
      }
      if (funcion == 'reabrir_verificacion_fisica_animal') {
        llamadas++;
        expect(parametros['p_id_animal'], _idAnimal);
        expect(parametros['p_version_esperada'], 1);
        expect(parametros['p_id_verificacion_esperada'], _idVerificacion);
        expect(parametros['p_motivo'], 'Revisar nuevamente');
        if (fallar) throw const ErrorAnimales('Fallo de prueba');
        reabierta = true;
        proveedor.animales = [_ficha(2, responsable)];
        return <String, dynamic>{
          'id_animal': _idAnimal,
          'id_verificacion_invalidada': _idVerificacion,
          'version_actual': 2,
          'vigente': false,
        };
      }
      throw StateError('RPC inesperada: $funcion');
    });
    addTearDown(ServicioRevisionAnimales.restaurarEjecutor);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: PantallaTrabajoRevisionAnimal(
          animal: animal,
          perfil: PerfilUsuarioModelo(
            idUsuario: _idUsuario,
            idRol: RolUsuario.personalAutorizado.idRol,
            rol: RolUsuario.personalAutorizado,
            nombreCompleto: 'Usuario de prueba',
            correo: 'prueba@espoch.edu.ec',
            activo: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _abrirDialogo(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Opciones de verificación'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Reabrir verificación'));
  await tester.pumpAndSettle();
  expect(find.byType(AlertDialog), findsOneWidget);
}

Future<void> _confirmar(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const ValueKey('motivo_reapertura_verificacion')),
    '  Revisar nuevamente  ',
  );
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Reabrir'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('RVI-01: motivo obligatorio y cancelar no invoca reapertura', (
    tester,
  ) async {
    final entorno = _Entorno();
    await entorno.montar(tester);
    await _abrirDialogo(tester);
    final boton = find.widgetWithText(FilledButton, 'Reabrir');
    expect(tester.widget<FilledButton>(boton).onPressed, isNull);
    await tester.enterText(
      find.byKey(const ValueKey('motivo_reapertura_verificacion')),
      '   ',
    );
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(boton).onPressed, isNull);
    await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
    await tester.pumpAndSettle();
    expect(entorno.llamadas, 0);
    expect(entorno.reabierta, isFalse);
    expect(entorno.proveedor.animales.single.versionFicha, 1);
    expect(
      find.widgetWithText(FilledButton, 'Evaluación de vacunación'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('emitir_recomendacion_$_idAnimal')),
      findsNothing,
    );
  });

  testWidgets(
    'RVI-02: reapertura confirmada invalida antes de abrir el formulario',
    (tester) async {
      final entorno = _Entorno();
      await entorno.montar(tester);
      await _abrirDialogo(tester);
      await _confirmar(tester);
      expect(entorno.llamadas, 1);
      expect(entorno.proveedor.animales.single.versionFicha, 2);
      expect(find.byType(PantallaVerificacionFisicaAnimal), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(PantallaTrabajoRevisionAnimal), findsOneWidget);
      expect(
        find.byKey(const ValueKey('verificar_fisicamente_$_idAnimal')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('emitir_recomendacion_$_idAnimal')),
        findsNothing,
      );
      expect(entorno.llamadas, 1);
    },
  );

  testWidgets('RVI-03: una revisión ajena no muestra reapertura', (
    tester,
  ) async {
    final entorno = _Entorno();
    await entorno.montar(tester, responsable: _otroUsuario);
    expect(find.byTooltip('Opciones de verificación'), findsNothing);
    expect(entorno.llamadas, 0);
  });

  testWidgets('RVI-04: error del servidor no abre una nueva verificación', (
    tester,
  ) async {
    final entorno = _Entorno()..fallar = true;
    await entorno.montar(tester);
    await _abrirDialogo(tester);
    await _confirmar(tester);
    expect(entorno.llamadas, 1);
    expect(entorno.reabierta, isFalse);
    expect(find.byType(PantallaVerificacionFisicaAnimal), findsNothing);
    expect(find.text('Fallo de prueba'), findsOneWidget);
    expect(find.byType(PantallaTrabajoRevisionAnimal), findsOneWidget);
  });
}
