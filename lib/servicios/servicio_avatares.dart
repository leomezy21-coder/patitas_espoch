import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../modelos/catalogo_avatares.dart';

/// Contrato para acceder a los datos de avatares.
abstract class ProveedorAvatares {
  bool get tieneUsuarioAutenticado;

  Future<Object?> obtenerMiAvatar();

  Future<Object?> actualizarMiAvatar(int avatarId);
}

/// Proveedor real utilizado por la aplicación.
class ProveedorAvataresSupabase implements ProveedorAvatares {
  SupabaseClient get _cliente => Supabase.instance.client;

  @override
  bool get tieneUsuarioAutenticado => _cliente.auth.currentUser != null;

  @override
  Future<Object?> obtenerMiAvatar() async {
    return await _cliente.rpc('obtener_mi_avatar');
  }

  @override
  Future<Object?> actualizarMiAvatar(int avatarId) async {
    return await _cliente.rpc(
      'actualizar_mi_avatar',
      params: {'p_avatar_id': avatarId},
    );
  }
}

/// Servicio encargado de gestionar los avatares del usuario.
class ServicioAvatares {
  ServicioAvatares._();

  static ProveedorAvatares _proveedor = ProveedorAvataresSupabase();

  /// Permite utilizar un proveedor simulado durante las pruebas.
  @visibleForTesting
  static void configurarProveedorParaPruebas(ProveedorAvatares proveedor) {
    _proveedor = proveedor;
  }

  /// Restablece el proveedor original de Supabase.
  @visibleForTesting
  static void restaurarProveedor() {
    _proveedor = ProveedorAvataresSupabase();
  }

  /// Obtiene el avatar del usuario autenticado.
  static Future<int> obtenerMiAvatar() async {
    if (!_proveedor.tieneUsuarioAutenticado) {
      throw StateError('Usuario no autenticado');
    }

    final respuesta = await _proveedor.obtenerMiAvatar();

    return _validarRespuesta(respuesta);
  }

  /// Actualiza el avatar del usuario autenticado.
  static Future<int> actualizarMiAvatar(int avatarId) async {
    if (!_proveedor.tieneUsuarioAutenticado) {
      throw StateError('Usuario no autenticado');
    }

    if (!CatalogoAvatares.esValido(avatarId)) {
      throw ArgumentError('Identificador de avatar no válido');
    }

    final respuesta = await _proveedor.actualizarMiAvatar(avatarId);

    final avatarGuardado = _validarRespuesta(respuesta);

    if (avatarGuardado != avatarId) {
      throw StateError('No se pudo confirmar el avatar guardado');
    }

    return avatarGuardado;
  }

  /// Restaura el avatar genérico predeterminado.
  static Future<int> restaurarAvatarPredeterminado() {
    return actualizarMiAvatar(CatalogoAvatares.avatarPredeterminado);
  }

  /// Comprueba que la respuesta del proveedor sea válida.
  static int _validarRespuesta(Object? respuesta) {
    if (respuesta is! int) {
      throw StateError('Respuesta de avatar no válida');
    }

    if (!CatalogoAvatares.esValido(respuesta)) {
      throw StateError('El avatar recibido no existe en el catálogo');
    }

    return respuesta;
  }
}
