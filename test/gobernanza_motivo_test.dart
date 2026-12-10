import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/servicios/servicio_gobernanza.dart';

void main() {
  test('Normaliza NUL y conserva texto Unicode y saltos de línea', () {
    expect(
      ServicioGobernanza.normalizarMotivo(
        '  Nom\u0000bramiento\n válido\u0000 ',
      ),
      'Nombramiento\n válido',
    );
  });
  test('Solicitud colectiva envía motivo sin NUL', () async {
    final servicio = ServicioGobernanza(
      invocar: (nombre, parametros) async {
        expect(nombre, 'crear_solicitud_gobernanza');
        expect(parametros['p_motivo'], 'Motivo válido');
        return 'id-prueba';
      },
    );
    await servicio.crear(
      afectado: '11111111-1111-4111-8111-111111111111',
      tipo: 'nombramiento',
      motivo: ' Motivo válido\u0000 ',
    );
  });
  test('Motivo vacío no llega a la RPC', () async {
    final servicio = ServicioGobernanza(
      invocar: (_, _) async {
        fail('No debe invocar la RPC');
      },
    );
    await expectLater(
      servicio.crear(
        afectado: '11111111-1111-4111-8111-111111111111',
        tipo: 'nombramiento',
        motivo: '\u0000 ',
      ),
      throwsFormatException,
    );
  });
  test(
    'Motivo individual vacío se rechaza antes de consultar la sesión',
    () async {
      const servicio = ServicioGobernanza();
      await expectLater(
        servicio.ejecutarIndividual(
          idOperacion: '22222222-2222-4222-8222-222222222222',
          afectado: '11111111-1111-4111-8111-111111111111',
          tipo: 'renuncia',
          motivo: '\u0000 ',
          contrasena: 'prueba',
        ),
        throwsFormatException,
      );
    },
  );
}
