import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/componentes/selector_animal_incidencia.dart';
import 'package:patitas_espoch/componentes/ubicacion_inicial_registro.dart';
import 'package:patitas_espoch/componentes/ubicacion_inicial_revision.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/servicios/servicio_ubicacion_campus.dart';
import 'package:patitas_espoch/servicios/servicio_ubicacion_inicial.dart';

import 'mapa_ubicacion_campus_test.dart' show ProveedorUbicacionSimulado;

void main() {
  tearDown(ServicioUbicacionCampus.restaurarProveedor);

  testWidgets(
    'Sin GPS o sin permiso no se inventa una posición y sigue disponible el ingreso manual',
    (tester) async {
      for (final p in [
        ProveedorUbicacionSimulado(servicioActivo: false),
        ProveedorUbicacionSimulado(
          permisoActual: EstadoPermisoUbicacion.denegado,
          permisoTrasSolicitud: EstadoPermisoUbicacion.denegado,
        ),
        ProveedorUbicacionSimulado(
          permisoActual: EstadoPermisoUbicacion.denegadoPermanentemente,
        ),
      ]) {
        ServicioUbicacionCampus.configurarProveedorPrueba(p);
        DatosUbicacionInicial? dato;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: UbicacionInicialRegistro(
                key: ObjectKey(p),
                editable: true,
                alCambiar: (v) => dato = v,
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('inicial_gps')));
        await tester.pumpAndSettle();
        expect(dato, isNull);
        expect(p.llamadasObtenerPosicion, 0);
        expect(find.byKey(const Key('inicial_manual')), findsOneWidget);
        expect(find.byKey(const Key('inicial_confirmar')), findsNothing);
      }
    },
  );

  testWidgets(
    'La posición necesita confirmación y editar la referencia la invalida',
    (tester) async {
      final p = ProveedorUbicacionSimulado();
      ServicioUbicacionCampus.configurarProveedorPrueba(p);
      DatosUbicacionInicial? dato;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: UbicacionInicialRegistro(
                editable: true,
                alCambiar: (v) => dato = v,
                previsualizar: (punto) async => {
                  ...punto,
                  'sede': 'Matriz',
                  'sector': 'Comedor',
                },
              ),
            ),
          ),
        ),
      );
      expect(p.llamadasObtenerPosicion, 0);
      await tester.tap(find.byKey(const Key('inicial_gps')));
      await tester.pumpAndSettle();
      expect(dato, isNull);
      final confirmar = find.byKey(const Key('inicial_confirmar'));
      await tester.ensureVisible(confirmar);
      await tester.tap(confirmar);
      await tester.pumpAndSettle();
      expect(dato?['origen'], 'gps');
      expect(dato?['latitud'], p.posicionSimulada.latitud);
      expect(dato?.containsKey('id_zona_habitual'), isFalse);
      await tester.enterText(
        find.byKey(const Key('inicial_referencia')),
        'Entrada del comedor',
      );
      await tester.pump();
      expect(dato, isNull);
    },
  );

  testWidgets(
    'Ficha antigua y referencia manual no tienen ruta. Una captura GPS sí.',
    (tester) async {
      Future<void> mostrar(DatosUbicacionInicial? dato) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: UbicacionInicialRevision(
                key: UniqueKey(),
                idAnimal: 'ficha',
                consultar: (_) async => dato,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      const ruta = 'Cómo llegar al lugar del registro';
      await mostrar(null);
      expect(
        find.text('No se dispone de una ubicación inicial para este registro.'),
        findsOneWidget,
      );
      expect(find.text(ruta), findsNothing);
      await mostrar({
        'sede': 'Matriz',
        'sector': 'Comedor',
        'referencia': 'Al lado',
        'origen': 'manual',
      });
      expect(find.text('Al lado'), findsOneWidget);
      expect(find.text(ruta), findsNothing);
      await mostrar({
        'sede': 'Matriz',
        'origen': 'gps',
        'latitud': -1.654,
        'longitud': -78.677,
      });
      expect(find.text(ruta), findsOneWidget);
    },
  );

  testWidgets(
    'El buscador filtra por nombre, excluye fichas pendientes y archivadas y admite cero coincidencias',
    (tester) async {
      AnimalModelo ficha(
        String nombre, {
        bool activa = true,
        String revision = 'aprobada',
      }) => AnimalModelo.desdeSupabase({
        'id_animal': nombre,
        'identificador': 'PAT',
        'nombre': nombre,
        'activo': activa,
        'revision_administrativa': revision,
      });
      await tester.pumpWidget(
        MaterialApp(
          home: SelectorAnimalIncidencia(
            animales: [
              ficha('Canela'),
              ficha('Negro'),
              ficha('Pendiente', revision: 'pendiente'),
              ficha('Archivado', activa: false),
            ],
          ),
        ),
      );
      expect(find.byType(AnimalDeIncidencia), findsNWidgets(2));
      final buscar = find.byKey(const Key('buscar_animal_incidencia'));
      await tester.enterText(buscar, 'cANe');
      await tester.pump();
      expect(find.text('Canela · PAT'), findsOneWidget);
      expect(find.text('Negro · PAT'), findsNothing);
      await tester.enterText(buscar, 'sin coincidencia');
      await tester.pump();
      expect(
        find.text('No se encontraron animales disponibles.'),
        findsOneWidget,
      );
    },
  );
}
