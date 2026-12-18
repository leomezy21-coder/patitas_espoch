import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/presentacion_revision_animal.dart';
import 'package:patitas_espoch/servicios/servicio_revision_animales.dart';

void main() {
  tearDown(ServicioRevisionAnimales.restaurarEjecutor);

  test(
    'El autor se identifica por el ID del evento, no del responsable actual',
    () {
      const nombres = {'anterior': 'Ana', 'actual': 'Luis'};
      expect(nombreAutorRevision('anterior', nombres), 'Ana');
      expect(nombreAutorRevision('actual', nombres), 'Luis');
    },
  );

  test('Un nombre ausente no expone identificadores ni inventa autores', () {
    expect(nombreAutorRevision('id-desconocido', {}), 'Nombre no disponible');
    expect(nombreAutorRevision(null, {}), 'Responsable no registrado');
    expect(nombreAutorRevision('id', {'id': '  '}), 'Nombre no disponible');
  });

  test(
    'Las fechas se muestran en formato legible y toleran valores inválidos',
    () {
      final local = DateTime(2026, 12, 16, 9, 5);
      expect(
        fechaHoraRevision(local.toUtc().toIso8601String()),
        '16/12/2026 · 09:05',
      );
      expect(fechaHoraRevision(null), 'Fecha no disponible');
      expect(fechaHoraRevision('incorrecta'), 'Fecha no disponible');
    },
  );

  test(
    'Consulta de responsables usa la RPC de la ficha y filtra nombres vacíos',
    () async {
      ServicioRevisionAnimales.configurarEjecutorPrueba((
        funcion,
        parametros,
      ) async {
        expect(funcion, 'obtener_responsables_historial_animal');
        expect(parametros, {'p_id_animal': 'animal-prueba'});
        return {'u1': ' Ana ', 'u2': '', 'u3': null};
      });
      final nombres =
          await ServicioRevisionAnimales.obtenerResponsablesHistorial(
            'animal-prueba',
          );
      expect(nombres, {'u1': 'Ana'});
    },
  );
}
