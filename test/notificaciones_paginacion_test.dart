import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/servicios/servicio_notificaciones.dart';

void main() {
  test(
    'NOT: paginas cortas no ocultan avisos ni alteran orden y contador',
    () async {
      final datos = List.generate(
        1505,
        (i) => <String, dynamic>{
          'id_notificacion': i.toString().padLeft(8, '0'),
          'eliminada_en': i < 1001 ? '2026-12-12T00:00:00Z' : null,
          'leida': i.isEven,
          'fecha_envio': i == 1001
              ? null
              : DateTime.utc(
                  2026,
                  1,
                  1,
                ).add(Duration(minutes: i)).toIso8601String(),
        },
      );
      var consultas = 0;
      final visibles = await cargarNotificacionesPorPaginas((cursor) async {
        consultas++;
        return datos
            .where(
              (fila) =>
                  fila['eliminada_en'] == null &&
                  (cursor == null ||
                      (fila['id_notificacion'] as String).compareTo(cursor) >
                          0),
            )
            .take(73)
            .toList();
      });
      expect(consultas, 8);
      expect(visibles, hasLength(504));
      expect(visibles.first['id_notificacion'], '00001504');
      expect(visibles.last['id_notificacion'], '00001001');
      expect(visibles.where((fila) => fila['leida'] == false), hasLength(252));
      expect(
        visibles.map((fila) => fila['id_notificacion']).toSet(),
        hasLength(504),
      );
    },
  );

  test(
    'NOT: cursor sin avance y fallo de consulta no entregan lista parcial',
    () async {
      await expectLater(
        cargarNotificacionesPorPaginas(
          (_) async => [
            {'id_notificacion': 'a', 'eliminada_en': null},
          ],
        ),
        throwsStateError,
      );
      await expectLater(
        cargarNotificacionesPorPaginas((cursor) async {
          if (cursor != null) throw StateError('Fallo de red');
          return [
            {'id_notificacion': 'a', 'eliminada_en': null},
          ];
        }),
        throwsStateError,
      );
    },
  );

  test(
    'NOT: agrupa eventos y vuelve a consultar si llegan durante una carga',
    () async {
      final origen = StreamController<List<Map<String, dynamic>>>();
      final inicio = Completer<void>();
      final primera = Completer<List<Map<String, dynamic>>>();
      var consultas = 0;
      final flujo = actualizarNotificacionesPorEventos(origen.stream, () async {
        consultas++;
        if (consultas == 1) {
          inicio.complete();
          return primera.future;
        }
        return [
          {'id_notificacion': 'b', 'leida': false},
        ];
      }, espera: Duration.zero);
      final resultado = flujo.take(2).toList();
      origen.add([]);
      await inicio.future;
      for (var i = 0; i < 20; i++) {
        origen.add([]);
      }
      await Future<void>.delayed(Duration.zero);
      primera.complete([
        {'id_notificacion': 'a', 'leida': true},
      ]);
      final emisiones = await resultado;
      expect(consultas, 2);
      expect(emisiones.first.single['id_notificacion'], 'a');
      expect(emisiones.last.single['id_notificacion'], 'b');
      await origen.close();
    },
  );
}
