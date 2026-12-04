import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/modelos/usuario_administracion_modelo.dart';
import 'package:patitas_espoch/servicios/servicio_roles.dart';

const id = '12345678-1234-1234-1234-123456789abc';
Map<String, dynamic> respuesta({
  bool personal = true,
  bool seleccionado = false,
}) => {
  'id_usuario': id,
  'id_rol': seleccionado ? 2 : 1,
  'rol': seleccionado ? 'personal_autorizado' : 'usuario_general',
  'correo': 'prueba@espoch.edu.ec',
  'nombre_completo': 'Prueba',
  'activo': true,
  'roles_asignados': [
    {'id_rol': 1, 'rol': 'usuario_general'},
    if (personal) {'id_rol': 2, 'rol': 'personal_autorizado'},
  ],
};

void main() {
  test('distingue rol seleccionado de asignaciones', () {
    final usuario = UsuarioAdministracionModelo.desdeServidor(respuesta());
    expect(usuario.rolActivo, RolUsuario.usuarioGeneral);
    expect(usuario.rolesAsignados, [
      RolUsuario.usuarioGeneral,
      RolUsuario.personalAutorizado,
    ]);
  });
  test('rechaza rol seleccionado no asignado', () {
    expect(
      () => EstadoRolesUsuarioModelo.desdeServidor(
        respuesta(personal: false, seleccionado: true),
      ),
      throwsFormatException,
    );
  });
  test('rechaza roles duplicados y lista ausente', () {
    final duplicada = respuesta()
      ..['roles_asignados'] = [
        {'id_rol': 1, 'rol': 'usuario_general'},
        {'id_rol': 1, 'rol': 'usuario_general'},
      ];
    expect(
      () => EstadoRolesUsuarioModelo.desdeServidor(duplicada),
      throwsFormatException,
    );
    final ausente = respuesta()..remove('roles_asignados');
    expect(
      () => EstadoRolesUsuarioModelo.desdeServidor(ausente),
      throwsFormatException,
    );
  });
  test('selecciona rol asignado con la RPC correcta', () async {
    final proveedor = ProveedorRolesSupabase(
      invocar: (nombre, parametros) async {
        expect(nombre, 'seleccionar_rol_activo');
        expect(parametros['p_id_rol'], 2);
        return respuesta(seleccionado: true);
      },
    );
    final estado = await proveedor.seleccionarRolActivo(
      idUsuarioEsperado: id,
      rol: RolUsuario.personalAutorizado,
    );
    expect(estado.rolActivo, RolUsuario.personalAutorizado);
  });
  test('rechaza respuesta de otra cuenta', () async {
    final proveedor = ProveedorRolesSupabase(
      invocar: (nombre, parametros) async => respuesta(),
    );
    await expectLater(
      proveedor.obtenerMisRoles(idUsuarioEsperado: 'otra-cuenta'),
      throwsA(isA<ErrorRoles>()),
    );
  });
  test(
    'agrega sin cambiar rol seleccionado y retira sin eliminar rol general',
    () async {
      final proveedor = ProveedorRolesSupabase(
        invocar: (nombre, parametros) async {
          expect(parametros, {'p_id_usuario': id, 'p_id_rol': 2});
          expect(nombre, anyOf('agregar_rol_usuario', 'retirar_rol_usuario'));
          return respuesta(personal: nombre == 'agregar_rol_usuario');
        },
      );
      final agregado = await proveedor.agregarRol(
        idUsuario: id,
        rol: RolUsuario.personalAutorizado,
      );
      expect(agregado.rolActivo, RolUsuario.usuarioGeneral);
      expect(agregado.rolesAsignados, contains(RolUsuario.personalAutorizado));
      final retirado = await proveedor.retirarRol(
        idUsuario: id,
        rol: RolUsuario.personalAutorizado,
      );
      expect(retirado.rolesAsignados, [RolUsuario.usuarioGeneral]);
    },
  );
  test('bloquea asignación administrativa ordinaria en el cliente', () async {
    final proveedor = ProveedorRolesSupabase(
      invocar: (nombre, parametros) async =>
          throw StateError('RPC no esperada'),
    );
    await expectLater(
      proveedor.agregarRol(idUsuario: id, rol: RolUsuario.administrador),
      throwsA(isA<ErrorRoles>()),
    );
  });
  test(
    'RPC heredada confirma asignación sin exigir cambio de rol activo',
    () async {
      final proveedor = ProveedorRolesSupabase(
        invocar: (nombre, _) async {
          expect(nombre, 'asignar_rol_usuario');
          return respuesta();
        },
      );
      final usuario = await proveedor.asignar(
        idUsuario: id,
        rolActual: RolUsuario.usuarioGeneral,
        rolNuevo: RolUsuario.personalAutorizado,
      );
      expect(usuario.rolActivo, RolUsuario.usuarioGeneral);
      expect(usuario.rolesAsignados, contains(RolUsuario.personalAutorizado));
    },
  );
}
