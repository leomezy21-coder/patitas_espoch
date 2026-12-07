import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/servicios/servicio_avatares.dart';

import 'soporte/proveedor_avatares_memoria.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ServicioAvatares.configurarProveedorParaPruebas(ProveedorAvataresMemoria());
  });

  tearDown(() {
    ServicioAvatares.restaurarProveedor();
  });

  await testMain();
}
