import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_asignacion_roles.dart';
import 'package:patitas_espoch/servicios/servicio_roles.dart';

const actor = '11111111-1111-1111-1111-111111111111';
const destino = '22222222-2222-2222-2222-222222222222';

PerfilUsuarioModelo perfil(RolUsuario rol) => PerfilUsuarioModelo(
  idUsuario: actor,
  idRol: rol.idRol,
  rol: rol,
  nombreCompleto: 'Admin',
  correo: 'admin@espoch.edu.ec',
  activo: true,
);

Map<String, dynamic> datos({
  bool personal = false,
  bool admin = false,
  bool verificado = true,
  bool propio = false,
}) => {
  'id_usuario': propio ? actor : destino,
  'correo': 'prueba@espoch.edu.ec',
  'nombre_completo': 'Prueba',
  'activo': true,
  'id_rol': 1,
  'rol': 'usuario_general',
  if (verificado)
    'roles_asignados': [
      {'id_rol': 1, 'rol': 'usuario_general'},
      if (personal) {'id_rol': 2, 'rol': 'personal_autorizado'},
      if (admin) {'id_rol': 3, 'rol': 'administrador'},
    ],
};

Future<void> abrir(
  WidgetTester tester, {
  RolUsuario rol = RolUsuario.administrador,
}) async {
  await tester.pumpWidget(
    MaterialApp(home: PantallaAsignacionRoles(perfil: perfil(rol))),
  );
  await tester.pumpAndSettle();
}

Finder boton([String id = destino]) => find.byKey(ValueKey('cambiar_rol_$id'));

void main() {
  tearDown(ServicioRoles.restaurarProveedor);

  testWidgets('agrega y retira rol 2 sin sustituir rol general ni rol activo', (
    tester,
  ) async {
    var personal = false;
    final operaciones = <String>[];
    ServicioRoles.configurarProveedorPrueba(
      ProveedorRolesSupabase(
        invocar: (nombre, parametros) async {
          if (nombre == 'listar_usuarios_administracion') {
            return [datos(personal: personal)];
          }
          operaciones.add(nombre);
          expect(parametros, {'p_id_usuario': destino, 'p_id_rol': 2});
          expect(
            nombre,
            personal ? 'retirar_rol_usuario' : 'agregar_rol_usuario',
          );
          personal = !personal;
          return datos(personal: personal);
        },
      ),
    );
    await abrir(tester);
    await tester.ensureVisible(boton());
    expect(find.text('Usuario General (obligatorio)'), findsOneWidget);
    await tester.tap(boton());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmar_cambio_rol')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(boton());
    expect(
      find.byKey(const ValueKey('rol_asignado_${destino}_2')),
      findsOneWidget,
    );
    expect(find.text('Rol activo: Usuario General'), findsOneWidget);
    await tester.tap(boton());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirmar_cambio_rol')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(boton());
    expect(
      find.byKey(const ValueKey('rol_asignado_${destino}_2')),
      findsNothing,
    );
    expect(find.text('Usuario General (obligatorio)'), findsOneWidget);
    expect(operaciones, ['agregar_rol_usuario', 'retirar_rol_usuario']);
  });

  testWidgets('protege administrador aun con rol activo general', (
    tester,
  ) async {
    ServicioRoles.configurarProveedorPrueba(
      ProveedorRolesSupabase(
        invocar: (nombre, _) async {
          expect(nombre, 'listar_usuarios_administracion');
          return [datos(admin: true)];
        },
      ),
    );
    await abrir(tester);
    await tester.ensureVisible(boton());
    expect(tester.widget<OutlinedButton>(boton()).onPressed, isNull);
    expect(
      find.textContaining('Cuenta administrativa protegida'),
      findsOneWidget,
    );
  });

  testWidgets('bloquea cambios sobre cuenta propia', (tester) async {
    ServicioRoles.configurarProveedorPrueba(
      ProveedorRolesSupabase(
        invocar: (nombre, _) async {
          expect(nombre, 'listar_usuarios_administracion');
          return [datos(propio: true, admin: true)];
        },
      ),
    );
    await abrir(tester);
    await tester.ensureVisible(boton(actor));
    expect(tester.widget<OutlinedButton>(boton(actor)).onPressed, isNull);
  });

  testWidgets('datos sin lista multirrol no autorizan cambios', (tester) async {
    ServicioRoles.configurarProveedorPrueba(
      ProveedorRolesSupabase(
        invocar: (nombre, _) async {
          expect(nombre, 'listar_usuarios_administracion');
          return [datos(verificado: false)];
        },
      ),
    );
    await abrir(tester);
    await tester.ensureVisible(boton());
    expect(tester.widget<OutlinedButton>(boton()).onPressed, isNull);
    expect(
      find.textContaining('Roles asignados no verificados'),
      findsOneWidget,
    );
  });

  testWidgets('cancelar no modifica permisos', (tester) async {
    ServicioRoles.configurarProveedorPrueba(
      ProveedorRolesSupabase(
        invocar: (nombre, _) async {
          expect(nombre, 'listar_usuarios_administracion');
          return [datos()];
        },
      ),
    );
    await abrir(tester);
    await tester.ensureVisible(boton());
    await tester.tap(boton());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.text('Agregar Personal Autorizado'), findsOneWidget);
  });

  testWidgets('usuario general no puede abrir modulo administrativo', (
    tester,
  ) async {
    ServicioRoles.configurarProveedorPrueba(
      ProveedorRolesSupabase(
        invocar: (_, _) async {
          fail('No debe consultar el listado administrativo.');
        },
      ),
    );
    await abrir(tester, rol: RolUsuario.usuarioGeneral);
    expect(
      find.text('Solo un administrador activo puede gestionar roles.'),
      findsOneWidget,
    );
  });
}
