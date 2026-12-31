import '../modelos/perfil_usuario_modelo.dart';
import 'servicio_autenticacion.dart';

/// Control de acceso administrativo para los informes de trazabilidad.
class ServicioSeguridadInformes {
  ServicioSeguridadInformes._();

  /// Determina si el perfil puede acceder a la exportación.
  /// Se utiliza también para controlar la visibilidad de los botones.
  static bool puedeExportar(PerfilUsuarioModelo? perfil) {
    return perfil != null &&
        perfil.activo &&
        perfil.idRol == RolUsuario.administrador.idRol &&
        perfil.rolActivo == RolUsuario.administrador;
  }

  /// Comprueba la sesión y consulta el perfil actualizado del servidor.
  /// Ante cualquier inconsistencia, se deniega la exportación.
  static Future<PerfilUsuarioModelo> verificarAcceso({
    required String idUsuarioEsperado,
  }) async {
    if (!ServicioAutenticacion.tieneSesionActiva) {
      throw const AccesoInformeDenegado(
        'Debes iniciar sesión para exportar informes.',
      );
    }

    final usuarioInicial = ServicioAutenticacion.usuarioActual;

    if (usuarioInicial == null || usuarioInicial.id != idUsuarioEsperado) {
      throw const AccesoInformeDenegado(
        'No se pudo verificar la identidad del usuario.',
      );
    }

    final ResultadoConsultaPerfil resultado;

    try {
      resultado = await ServicioAutenticacion.obtenerPerfilUsuarioActual();
    } catch (_) {
      throw const AccesoInformeDenegado(
        'No se pudieron comprobar los permisos administrativos.',
      );
    }

    final perfil = resultado.perfil;
    final usuarioActual = ServicioAutenticacion.usuarioActual;

    if (!ServicioAutenticacion.tieneSesionActiva ||
        usuarioActual?.id != idUsuarioEsperado ||
        !resultado.exito ||
        resultado.cuentaInactiva ||
        perfil == null ||
        perfil.idUsuario != idUsuarioEsperado ||
        !puedeExportar(perfil)) {
      throw const AccesoInformeDenegado(
        'Solo los administradores activos pueden exportar informes.',
      );
    }

    return perfil;
  }
}

/// Excepción controlada para accesos no autorizados.
class AccesoInformeDenegado implements Exception {
  final String mensaje;

  const AccesoInformeDenegado(this.mensaje);

  @override
  String toString() => mensaje;
}
