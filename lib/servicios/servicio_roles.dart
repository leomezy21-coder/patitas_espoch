import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/usuario_administracion_modelo.dart';
import 'configuracion_supabase.dart';

class ErrorRoles implements Exception {
  final String mensaje;
  const ErrorRoles(this.mensaje);
  @override
  String toString() => mensaje;
}

abstract class ProveedorRoles {
  Future<List<UsuarioAdministracionModelo>> listar({
    String busqueda = '',
    int pagina = 0,
  });
  Future<UsuarioAdministracionModelo> asignar({
    required String idUsuario,
    required RolUsuario rolActual,
    required RolUsuario rolNuevo,
  });
}

/// Interfaz ampliada sin romper los proveedores de pruebas existentes.
abstract class ProveedorRolesMultirrol implements ProveedorRoles {
  Future<EstadoRolesUsuarioModelo> obtenerMisRoles({
    required String idUsuarioEsperado,
  });
  Future<EstadoRolesUsuarioModelo> seleccionarRolActivo({
    required String idUsuarioEsperado,
    required RolUsuario rol,
  });
  Future<UsuarioAdministracionModelo> agregarRol({
    required String idUsuario,
    required RolUsuario rol,
  });
  Future<UsuarioAdministracionModelo> retirarRol({
    required String idUsuario,
    required RolUsuario rol,
  });
}

abstract final class ServicioRoles {
  static const tamanoPagina = 25;
  static ProveedorRoles _proveedor = ProveedorRolesSupabase();
  static ProveedorRoles get proveedor => _proveedor;
  static ProveedorRolesMultirrol get proveedorMultirrol {
    final actual = _proveedor;
    if (actual is ProveedorRolesMultirrol) return actual;
    throw const ErrorRoles('El proveedor multirrol no está disponible.');
  }

  @visibleForTesting
  static void configurarProveedorPrueba(ProveedorRoles proveedor) =>
      _proveedor = proveedor;
  @visibleForTesting
  static void restaurarProveedor() => _proveedor = ProveedorRolesSupabase();

  static String mensajeError(Object error) {
    if (error is ErrorRoles) return error.mensaje;
    if (error is PostgrestException) {
      switch (error.code) {
        case '42501':
          return 'Solo un administrador activo puede gestionar roles. Regresa y recarga tu perfil.';
        case 'PT409':
          return 'El rol cambió mientras lo revisabas. Actualiza la lista antes de reintentar.';
        case 'PGRST202':
        case '42883':
          return 'La asignación de roles está pendiente de configuración en el servidor.';
        case '22023':
          return 'No se puede realizar ese cambio. Actualiza la lista y revisa la cuenta seleccionada.';
        case '40001':
        case '55P03':
        case '40P01':
          return 'Otra operación está actualizando los perfiles. Actualiza la lista y reintenta.';
      }
    }
    if (error is FormatException) {
      return 'El servidor devolvió datos de usuarios no válidos.';
    }
    return 'No se pudo confirmar la operación. Comprueba tu conexión y actualiza la lista.';
  }
}

typedef InvocarRpcRoles = Future<dynamic> Function(
  String nombre,
  Map<String, dynamic> parametros,
);

/// Cliente normal de la sesion. La autorizacion definitiva se hace en PostgreSQL.
class ProveedorRolesSupabase implements ProveedorRolesMultirrol {
  final InvocarRpcRoles? _invocar;
  ProveedorRolesSupabase({this._invocar});

  Future<dynamic> _rpc(String nombre, Map<String, dynamic> parametros) async {
    if (_invocar != null) return _invocar(nombre, parametros);
    if (!ConfiguracionSupabase.estaInicializado) {
      throw const ErrorRoles(
        'El módulo de roles no está conectado. Reintenta más tarde.',
      );
    }
    return Supabase.instance.client.rpc(nombre, params: parametros);
  }

  @override
  Future<List<UsuarioAdministracionModelo>> listar({
    String busqueda = '',
    int pagina = 0,
  }) async {
    if (pagina < 0 || busqueda.trim().length > 150) {
      throw const ErrorRoles('La búsqueda debe tener hasta 150 caracteres.');
    }
    try {
      final datos = await _rpc('listar_usuarios_administracion', {
        'p_busqueda': busqueda.trim(),
        'p_limite': ServicioRoles.tamanoPagina,
        'p_desplazamiento': pagina * ServicioRoles.tamanoPagina,
      });
      if (datos is! List) throw const FormatException();
      return datos
          .map(
            (dato) => UsuarioAdministracionModelo.desdeServidor(
              Map<String, dynamic>.from(dato as Map),
            ),
          )
          .toList();
    } catch (error) {
      throw ErrorRoles(ServicioRoles.mensajeError(error));
    }
  }

  @override
  Future<UsuarioAdministracionModelo> asignar({
    required String idUsuario,
    required RolUsuario rolActual,
    required RolUsuario rolNuevo,
  }) async {
    try {
      final datos = await _rpc('asignar_rol_usuario', {
        'p_id_usuario': idUsuario,
        'p_id_rol': rolNuevo.idRol,
        'p_rol_esperado': rolActual.idRol,
      });
      if (datos is! Map) throw const FormatException();
      final usuario = UsuarioAdministracionModelo.desdeServidor(
        Map<String, dynamic>.from(datos),
      );
      // La RPC heredada ya no cambia el rol seleccionado de otra cuenta.
      final cambioConfirmado = usuario.tieneDatosMultirrol
          ? (rolNuevo == RolUsuario.usuarioGeneral
                ? !usuario.rolesAsignados.contains(
                    RolUsuario.personalAutorizado,
                  )
                : usuario.rolesAsignados.contains(rolNuevo))
          : usuario.rol == rolNuevo;
      if (usuario.idUsuario != idUsuario || !cambioConfirmado) {
        throw const FormatException();
      }
      return usuario;
    } catch (error) {
      throw ErrorRoles(ServicioRoles.mensajeError(error));
    }
  }

  @override
  Future<EstadoRolesUsuarioModelo> obtenerMisRoles({
    required String idUsuarioEsperado,
  }) => _consultarEstadoRoles(
    'obtener_mis_roles_asignados',
    <String, dynamic>{},
    idUsuarioEsperado,
  );

  @override
  Future<EstadoRolesUsuarioModelo> seleccionarRolActivo({
    required String idUsuarioEsperado,
    required RolUsuario rol,
  }) => _consultarEstadoRoles(
    'seleccionar_rol_activo',
    {'p_id_rol': rol.idRol},
    idUsuarioEsperado,
    rolEsperado: rol,
  );

  Future<EstadoRolesUsuarioModelo> _consultarEstadoRoles(
    String rpc,
    Map<String, dynamic> parametros,
    String idUsuarioEsperado, {
    RolUsuario? rolEsperado,
  }) async {
    try {
      if (idUsuarioEsperado.trim().isEmpty) throw const FormatException();
      final datos = await _rpc(rpc, parametros);
      if (datos is! Map) throw const FormatException();
      final estado = EstadoRolesUsuarioModelo.desdeServidor(
        Map<String, dynamic>.from(datos),
      );
      if (estado.idUsuario != idUsuarioEsperado ||
          (rolEsperado != null && estado.rolActivo != rolEsperado)) {
        throw const FormatException();
      }
      return estado;
    } on PostgrestException catch (error) {
      if (error.code == '42501') {
        throw const ErrorRoles(
          'El rol no está autorizado o la cuenta está inactiva.',
        );
      }
      throw ErrorRoles(ServicioRoles.mensajeError(error));
    } catch (error) {
      throw ErrorRoles(ServicioRoles.mensajeError(error));
    }
  }

  @override
  Future<UsuarioAdministracionModelo> agregarRol({
    required String idUsuario,
    required RolUsuario rol,
  }) => _modificarAsignacion(idUsuario, rol, agregar: true);

  @override
  Future<UsuarioAdministracionModelo> retirarRol({
    required String idUsuario,
    required RolUsuario rol,
  }) => _modificarAsignacion(idUsuario, rol, agregar: false);

  Future<UsuarioAdministracionModelo> _modificarAsignacion(
    String idUsuario,
    RolUsuario rol, {
    required bool agregar,
  }) async {
    if (rol != RolUsuario.personalAutorizado) {
      throw const ErrorRoles(
        'Solo se puede gestionar directamente el rol Personal Autorizado.',
      );
    }
    try {
      final datos = await _rpc(
        agregar ? 'agregar_rol_usuario' : 'retirar_rol_usuario',
        {'p_id_usuario': idUsuario, 'p_id_rol': rol.idRol},
      );
      if (datos is! Map) throw const FormatException();
      final usuario = UsuarioAdministracionModelo.desdeServidor(
        Map<String, dynamic>.from(datos),
      );
      if (usuario.idUsuario != idUsuario ||
          !usuario.tieneDatosMultirrol ||
          usuario.rolesAsignados.contains(rol) != agregar) {
        throw const FormatException();
      }
      return usuario;
    } catch (error) {
      throw ErrorRoles(ServicioRoles.mensajeError(error));
    }
  }
}
