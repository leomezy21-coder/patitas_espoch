import 'package:patitas_espoch/modelos/catalogo_avatares.dart';
import 'package:patitas_espoch/servicios/servicio_avatares.dart';

/// Proveedor de avatares en memoria, sin conexión a Supabase.
class ProveedorAvataresMemoria implements ProveedorAvatares {
  int avatarId;
  bool autenticado;
  bool simularError;

  int llamadasConsulta = 0;
  int llamadasActualizacion = 0;

  ProveedorAvataresMemoria({
    this.avatarId = CatalogoAvatares.avatarPredeterminado,
    this.autenticado = true,
    this.simularError = false,
  });

  @override
  bool get tieneUsuarioAutenticado => autenticado;

  @override
  Future<int> obtenerMiAvatar() async {
    llamadasConsulta++;

    if (simularError) {
      throw StateError('Error simulado al consultar avatar');
    }

    return avatarId;
  }

  @override
  Future<int> actualizarMiAvatar(int nuevoAvatarId) async {
    llamadasActualizacion++;

    if (simularError) {
      throw StateError('Error simulado al actualizar avatar');
    }

    avatarId = nuevoAvatarId;

    return avatarId;
  }
}
