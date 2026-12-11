import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Busca un control desplazando la ficha real (cabecera o pestaña activa).
Future<void> mostrarControlFicha(WidgetTester tester, Finder control) async {
  await tester.pumpAndSettle();
  final ficha = find.byKey(const ValueKey('contenido_ficha_animal'));
  final scrollExterior = find
      .descendant(of: ficha, matching: find.byType(Scrollable))
      .first;
  if (control.evaluate().isEmpty) {
    await tester.scrollUntilVisible(control, 200, scrollable: scrollExterior);
  }
  await tester.ensureVisible(control);
  await tester.pumpAndSettle();
  expect(control.hitTestable(), findsOneWidget);
}

Future<void> abrirPestanaFicha(WidgetTester tester, String pestana) async {
  final tab = find.byKey(ValueKey('pestana_$pestana'));
  await mostrarControlFicha(tester, tab);
  await tester.tap(tab);
  await tester.pumpAndSettle();
}

Future<void> abrirGestionFicha(WidgetTester tester) async {
  final boton = find.byKey(const ValueKey('gestionar_ficha_animal'));
  await mostrarControlFicha(tester, boton);
  await tester.tap(boton);
  await tester.pumpAndSettle();
  expect(find.text('Gestionar ficha'), findsWidgets);
}

Future<void> cerrarGestionFicha(WidgetTester tester) async {
  final cerrar = find.widgetWithText(OutlinedButton, 'Cerrar');
  await tester.ensureVisible(cerrar);
  await tester.tap(cerrar);
  await tester.pumpAndSettle();
}
