import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/servicios/servicio_autenticacion.dart';

const id = '12345678-1234-1234-1234-123456789abc';
const otroId = '12345678-1234-1234-1234-123456789abd';

ResultadoConsultaPerfil perfil({RolUsuario rol = RolUsuario.usuarioGeneral}) =>
    ResultadoConsultaPerfil.exitoso(
      PerfilUsuarioModelo(
        idUsuario: id,
        idRol: rol.idRol,
        rol: rol,
        nombreCompleto: 'Prueba multirrol',
        correo: 'prueba@espoch.edu.ec',
        activo: true,
        fechaRegistro: DateTime.utc(2026, 9, 7),
        descripcionRol: 'Descripción de prueba',
      ),
    );

EstadoRolesUsuarioModelo estado({
  String idUsuario = id,
  RolUsuario rol = RolUsuario.usuarioGeneral,
}) => EstadoRolesUsuarioModelo.desdeServidor({
  'id_usuario': idUsuario,
  'id_rol': rol.idRol,
  'rol': rol.codigoBd,
  'roles_asignados': [
    {'id_rol': 1, 'rol': 'usuario_general'},
    {'id_rol': 2, 'rol': 'personal_autorizado'},
  ],
});

void main() {
  test('integra las asignaciones sin alterar el perfil institucional', () {
    final resultado = ServicioAutenticacion.vincularRolesVerificados(
      perfil(),
      estado(),
    );
    expect(resultado.exito, isTrue);
    final p = resultado.perfil!;
    expect(p.tieneDatosMultirrol, isTrue);
    expect(p.rol, RolUsuario.usuarioGeneral);
    expect(p.rolesAsignados, [
      RolUsuario.usuarioGeneral,
      RolUsuario.personalAutorizado,
    ]);
    expect(p.nombreCompleto, 'Prueba multirrol');
    expect(p.correo, 'prueba@espoch.edu.ec');
    expect(p.fechaRegistro, DateTime.utc(2026, 9, 7));
    expect(p.descripcionRol, 'Descripción de prueba');
  });

  test('conserva el rol seleccionado de personal autorizado', () {
    final resultado = ServicioAutenticacion.vincularRolesVerificados(
      perfil(rol: RolUsuario.personalAutorizado),
      estado(rol: RolUsuario.personalAutorizado),
    );
    expect(resultado.perfil?.rol, RolUsuario.personalAutorizado);
    expect(resultado.perfil?.rolesAsignados, hasLength(2));
  });

  test('rechaza estado de una cuenta diferente', () {
    final resultado = ServicioAutenticacion.vincularRolesVerificados(
      perfil(),
      estado(idUsuario: otroId),
    );
    expect(resultado.exito, isFalse);
    expect(resultado.perfil, isNull);
  });

  test('rechaza cambio concurrente del rol seleccionado', () {
    final resultado = ServicioAutenticacion.vincularRolesVerificados(
      perfil(),
      estado(rol: RolUsuario.personalAutorizado),
    );
    expect(resultado.exito, isFalse);
    expect(resultado.perfil, isNull);
  });

  test('no concede permisos a una cuenta institucional inactiva', () {
    final resultado = ServicioAutenticacion.vincularRolesVerificados(
      const ResultadoConsultaPerfil.inactivo(correo: 'prueba@espoch.edu.ec'),
      estado(),
    );
    expect(resultado.cuentaInactiva, isTrue);
    expect(resultado.perfil, isNull);
  });

  test('conserva estado restringido si la consulta inicial falla', () {
    final resultado = ServicioAutenticacion.vincularRolesVerificados(
      const ResultadoConsultaPerfil.fallido('Error de prueba'),
      estado(),
    );
    expect(resultado.exito, isFalse);
    expect(resultado.mensajeError, 'Error de prueba');
    expect(resultado.perfil, isNull);
  });
}
