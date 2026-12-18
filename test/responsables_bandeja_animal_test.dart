import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/vista_catalogo_animales.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_revision_animales.dart';

import 'soporte/proveedor_animales_memoria.dart';

AnimalModelo ficha(String id, String? responsable) =>
    AnimalModelo.desdeSupabase({
      'id_animal': id,
      'nombre': id,
      'especie': 'Perro',
      'sexo': 'Macho',
      'activo': true,
      'revision_administrativa': 'en_revision',
      'revision_asignada_a': responsable,
      'estado_vacunacion': 'pendiente',
      'estado_comportamiento': 'pendiente',
      'estado_general': 'pendiente',
      'vacunaciones': <dynamic>[],
    });

PerfilUsuarioModelo get perfil => PerfilUsuarioModelo(
  idUsuario: 'yo',
  idRol: RolUsuario.administrador.idRol,
  rol: RolUsuario.administrador,
  nombreCompleto: 'Prueba',
  correo: 'prueba@espoch.edu.ec',
  activo: true,
);

void main() {
  tearDown(ServicioRevisionAnimales.restaurarEjecutor);
  tearDown(ServicioAnimales.restaurarProveedor);

  test('RBA-01: no consulta si no hay fichas', () async {
    ServicioRevisionAnimales.configurarEjecutorPrueba((_, _) async {
      fail('No debe llamar al servidor');
    });
    expect(
      await ServicioRevisionAnimales.obtenerResponsablesBandeja([' ']),
      isEmpty,
    );
  });

  test('RBA-02: deduplica y divide la consulta en lotes', () async {
    final lotes = <List<String>>[];
    ServicioRevisionAnimales.configurarEjecutorPrueba((
      funcion,
      parametros,
    ) async {
      expect(funcion, 'obtener_responsables_bandeja_animal');
      final ids = parametros['p_ids_animales'] as List<String>;
      lotes.add(ids);
      return {'u${lotes.length}': ' Ana ', 'vacio': ' ', 'nulo': null};
    });
    final ids = List.generate(101, (i) => 'a$i');
    final nombres = await ServicioRevisionAnimales.obtenerResponsablesBandeja([
      ...ids,
      'a0',
      ' ',
    ]);
    expect(lotes.map((l) => l.length), [100, 1]);
    expect(lotes.expand((l) => l), ids);
    expect(nombres, {'u1': 'Ana', 'u2': 'Ana'});
  });

  testWidgets('RBA-03: muestra nombres y conserva la asignacion propia', (
    tester,
  ) async {
    final proveedor = ProveedorAnimalesMemoria();
    proveedor.animales = [ficha('Propia', 'yo'), ficha('Ajena', 'u2')];
    ServicioAnimales.configurarProveedorPrueba(proveedor);
    var consultas = 0;
    ServicioRevisionAnimales.configurarEjecutorPrueba((
      funcion,
      parametros,
    ) async {
      expect(funcion, 'obtener_responsables_bandeja_animal');
      expect(parametros['p_ids_animales'], ['Ajena']);
      consultas++;
      return {'u2': 'Ana Pérez'};
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1300);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VistaCatalogoAnimales(
            perfil: perfil,
            revisionCompleta: true,
            iniciarPorAtender: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Todas'));
    await tester.pumpAndSettle();
    expect(find.text('Asignada a ti'), findsOneWidget);
    expect(find.text('Ana Pérez'), findsOneWidget);
    expect(find.text('u2'), findsNothing);
    expect(consultas, 1);
  });

  testWidgets('RBA-04: una consulta fallida no impide consultar fichas', (
    tester,
  ) async {
    final proveedor = ProveedorAnimalesMemoria();
    proveedor.animales = [ficha('Ajena', 'u2')];
    ServicioAnimales.configurarProveedorPrueba(proveedor);
    ServicioRevisionAnimales.configurarEjecutorPrueba((_, _) async {
      throw StateError('Sin conexion');
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VistaCatalogoAnimales(
            perfil: perfil,
            revisionCompleta: true,
            iniciarPorAtender: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Todas'));
    await tester.pumpAndSettle();
    expect(find.text('Responsable asignado'), findsOneWidget);
    expect(find.text('Consultar revisión'), findsOneWidget);
    expect(find.text('u2'), findsNothing);
  });
}
