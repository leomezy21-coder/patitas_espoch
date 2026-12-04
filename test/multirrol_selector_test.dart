import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/componentes/selector_rol_perfil.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';

PerfilUsuarioModelo perfil(
  List<RolUsuario>? asignados, {
  RolUsuario rol = RolUsuario.usuarioGeneral,
  bool activo = true,
}) => PerfilUsuarioModelo(
  idUsuario: '12345678-1234-1234-1234-123456789abc',
  idRol: rol.idRol,
  rol: rol,
  nombreCompleto: 'Prueba',
  correo: 'prueba@espoch.edu.ec',
  activo: activo,
  rolesAsignados: asignados,
);

Future<void> montar(
  WidgetTester tester,
  PerfilUsuarioModelo p,
  ValueChanged<RolUsuario> callback,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SelectorRolPerfil(perfil: p, alSeleccionar: callback),
      ),
    ),
  );
}

void main() {
  const clave = ValueKey('selector_rol_activo');
  testWidgets('oculta selector para una sola asignación', (tester) async {
    await montar(tester, perfil([RolUsuario.usuarioGeneral]), (_) {});
    expect(find.byKey(clave), findsNothing);
  });
  testWidgets('oculta selector sin datos multirrol o con cuenta inactiva', (
    tester,
  ) async {
    await montar(tester, perfil(null), (_) {});
    expect(find.byKey(clave), findsNothing);
    await montar(
      tester,
      perfil([
        RolUsuario.usuarioGeneral,
        RolUsuario.administrador,
      ], activo: false),
      (_) {},
    );
    expect(find.byKey(clave), findsNothing);
  });
  testWidgets(
    'solo ofrece asignaciones y notifica selección sin mutar el perfil',
    (tester) async {
      RolUsuario? elegido;
      final p = perfil([
        RolUsuario.usuarioGeneral,
        RolUsuario.personalAutorizado,
      ]);
      await montar(tester, p, (rol) => elegido = rol);
      final menu = tester.widget<DropdownButton<RolUsuario>>(find.byKey(clave));
      expect(menu.items!.map((i) => i.value), [
        RolUsuario.usuarioGeneral,
        RolUsuario.personalAutorizado,
      ]);
      expect(menu.value, RolUsuario.usuarioGeneral);
      await tester.tap(find.byKey(clave));
      await tester.pumpAndSettle();
      expect(find.text('Administrador'), findsNothing);
      await tester.tap(find.text('Personal Autorizado').last);
      await tester.pumpAndSettle();
      expect(elegido, RolUsuario.personalAutorizado);
      expect(p.rol, RolUsuario.usuarioGeneral);
    },
  );
  testWidgets('muestra el rol activo confirmado tras reconstrucción', (
    tester,
  ) async {
    await montar(
      tester,
      perfil([
        RolUsuario.usuarioGeneral,
        RolUsuario.administrador,
      ], rol: RolUsuario.administrador),
      (_) {},
    );
    expect(
      tester.widget<DropdownButton<RolUsuario>>(find.byKey(clave)).value,
      RolUsuario.administrador,
    );
    await montar(tester, perfil([RolUsuario.usuarioGeneral]), (_) {});
    expect(find.byKey(clave), findsNothing);
  });
}
