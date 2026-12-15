import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/componentes/comparacion_edicion_animal.dart';

Future<void> mostrarComparacion(
  WidgetTester tester, {
  required Map<String, dynamic> anteriores,
  required Map<String, dynamic> nuevos,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: ComparacionEdicionAnimal(
            anteriores: anteriores,
            nuevos: nuevos,
          ),
        ),
      ),
    ),
  );

  await tester.pumpAndSettle();
}

void main() {
  testWidgets('01 - Muestra un campo modificado', (tester) async {
    await mostrarComparacion(
      tester,
      anteriores: {'nombre': 'Firulais'},
      nuevos: {'nombre': 'Max'},
    );

    expect(find.text('Nombre'), findsOneWidget);
    expect(find.text('Firulais'), findsOneWidget);
    expect(find.text('Max'), findsOneWidget);
    expect(find.text('1 campo modificado'), findsOneWidget);
  });

  testWidgets('02 - Oculta campos sin modificaciones', (tester) async {
    await mostrarComparacion(
      tester,
      anteriores: {'nombre': 'Max', 'especie': 'Perro'},
      nuevos: {'nombre': 'Rocky', 'especie': 'Perro'},
    );

    expect(find.text('Nombre'), findsOneWidget);
    expect(find.text('Especie'), findsNothing);
    expect(find.text('Perro'), findsNothing);
  });

  testWidgets('03 - Identifica registros sin diferencias', (tester) async {
    await mostrarComparacion(
      tester,
      anteriores: {'nombre': 'Max'},
      nuevos: {'nombre': 'Max'},
    );

    expect(
      find.text('No se registraron diferencias entre los valores.'),
      findsOneWidget,
    );
  });

  testWidgets('04 - Muestra valores anteriormente nulos', (tester) async {
    await mostrarComparacion(
      tester,
      anteriores: {'observaciones': null},
      nuevos: {'observaciones': 'Animal localizado'},
    );

    expect(find.text('Sin información'), findsOneWidget);

    expect(find.text('Animal localizado'), findsOneWidget);
  });

  testWidgets('05 - Muestra valores eliminados', (tester) async {
    await mostrarComparacion(
      tester,
      anteriores: {'raza': 'Mestizo'},
      nuevos: {'raza': null},
    );

    expect(find.text('Mestizo'), findsOneWidget);
    expect(find.text('Sin información'), findsOneWidget);
  });

  testWidgets('06 - Compara varios campos', (tester) async {
    await mostrarComparacion(
      tester,
      anteriores: {'nombre': 'Max', 'sexo': 'No identificado'},
      nuevos: {'nombre': 'Luna', 'sexo': 'Hembra'},
    );

    expect(find.text('2 campos modificados'), findsOneWidget);

    expect(find.text('Nombre'), findsOneWidget);
    expect(find.text('Sexo'), findsOneWidget);
  });

  testWidgets('07 - Compara identificadores de fotografia', (tester) async {
    await mostrarComparacion(
      tester,
      anteriores: {'id_fotografia': 'foto-anterior'},
      nuevos: {'id_fotografia': 'foto-nueva'},
    );

    expect(find.text('Identificador de fotografía'), findsOneWidget);

    expect(find.text('foto-anterior'), findsOneWidget);

    expect(find.text('foto-nueva'), findsOneWidget);
  });

  testWidgets('08 - Permite campos adicionales', (tester) async {
    await mostrarComparacion(
      tester,
      anteriores: {'campo_adicional': 'Anterior'},
      nuevos: {'campo_adicional': 'Nuevo'},
    );

    expect(find.text('campo adicional'), findsOneWidget);

    expect(find.text('Anterior'), findsOneWidget);
    expect(find.text('Nuevo'), findsOneWidget);
  });

  testWidgets('09 - Soporta historiales vacios', (tester) async {
    await mostrarComparacion(tester, anteriores: {}, nuevos: {});

    expect(
      find.text('No se registraron diferencias entre los valores.'),
      findsOneWidget,
    );
  });

  testWidgets('10 - Presenta valores booleanos', (tester) async {
    await mostrarComparacion(
      tester,
      anteriores: {'verificado': false},
      nuevos: {'verificado': true},
    );

    expect(find.text('No'), findsOneWidget);
    expect(find.text('Sí'), findsOneWidget);
  });
}
