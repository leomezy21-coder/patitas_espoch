import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/servicios/servicio_avatares.dart';

import 'soporte/proveedor_avatares_memoria.dart';

void main() {
  late ProveedorAvataresMemoria proveedor;

  setUp(() {
    proveedor = ProveedorAvataresMemoria();

    ServicioAvatares.configurarProveedorParaPruebas(proveedor);
  });

  group('P10 - Servicio de avatares', () {
    test('Obtiene el avatar predeterminado sin Supabase', () async {
      final avatar = await ServicioAvatares.obtenerMiAvatar();

      expect(avatar, 0);
      expect(proveedor.llamadasConsulta, 1);
    });

    test('Permite actualizar un avatar válido', () async {
      final avatar = await ServicioAvatares.actualizarMiAvatar(5);

      expect(avatar, 5);
      expect(proveedor.avatarId, 5);
      expect(proveedor.llamadasActualizacion, 1);
    });

    test('Conserva el avatar seleccionado', () async {
      await ServicioAvatares.actualizarMiAvatar(7);

      expect(await ServicioAvatares.obtenerMiAvatar(), 7);
    });

    test('Rechaza identificadores fuera del catálogo', () async {
      await expectLater(
        ServicioAvatares.actualizarMiAvatar(99),
        throwsArgumentError,
      );

      expect(proveedor.avatarId, 0);
      expect(proveedor.llamadasActualizacion, 0);
    });

    test('Permite restaurar el avatar predeterminado', () async {
      await ServicioAvatares.actualizarMiAvatar(4);

      final avatar = await ServicioAvatares.restaurarAvatarPredeterminado();

      expect(avatar, 0);
      expect(proveedor.avatarId, 0);
    });

    test('Rechaza consultas sin usuario autenticado', () async {
      proveedor.autenticado = false;

      await expectLater(ServicioAvatares.obtenerMiAvatar(), throwsStateError);

      expect(proveedor.llamadasConsulta, 0);
    });

    test('Rechaza actualizaciones sin autenticación', () async {
      proveedor.autenticado = false;

      await expectLater(
        ServicioAvatares.actualizarMiAvatar(3),
        throwsStateError,
      );

      expect(proveedor.llamadasActualizacion, 0);
    });

    test('Detecta errores al consultar el avatar', () async {
      proveedor.simularError = true;

      await expectLater(ServicioAvatares.obtenerMiAvatar(), throwsStateError);
    });

    test('Conserva el avatar anterior cuando falla el guardado', () async {
      proveedor.avatarId = 2;
      proveedor.simularError = true;

      await expectLater(
        ServicioAvatares.actualizarMiAvatar(6),
        throwsStateError,
      );

      expect(proveedor.avatarId, 2);
    });

    test('Rechaza un avatar recibido fuera del catálogo', () async {
      proveedor.avatarId = 99;

      await expectLater(ServicioAvatares.obtenerMiAvatar(), throwsStateError);
    });
  });
}
