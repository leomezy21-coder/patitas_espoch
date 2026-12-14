import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/componentes/componentes_listados_patitas.dart';

import 'soporte/navegacion_ficha_prueba.dart';

import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_ficha_animal.dart';
import 'package:patitas_espoch/pantallas/vista_catalogo_animales.dart';
import 'package:patitas_espoch/pantallas/pantalla_reportes_animales.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';

import 'soporte/proveedor_animales_memoria.dart';

Future<void> montarVista(
  WidgetTester tester,
  Widget vista, {
  Size tamano = const Size(390, 844),
  double escalaTexto = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = tamano;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (contexto, hijo) => MediaQuery(
        data: MediaQuery.of(contexto)
            .copyWith(textScaler: TextScaler.linear(escalaTexto)),
        child: hijo!,
      ),
      home: Scaffold(body: vista),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  const perfilRevision = PerfilUsuarioModelo(
    idUsuario: '33333333-3333-4333-8333-333333333333',
    idRol: 3,
    rol: RolUsuario.administrador,
    nombreCompleto: 'Admin',
    correo: 'admin@espoch.edu.ec',
    activo: true,
  );
  testWidgets('RAD: revisión completa usa estados reales y combina filtros', (
    tester,
  ) async {
    AnimalModelo ficha(
      String id,
      String nombre,
      String especie,
      String estado,
    ) => AnimalModelo.desdeSupabase({
      'id_animal': id,
      'identificador': 'PAT-$id',
      'nombre': nombre,
      'especie': especie,
      'activo': true,
      'revision_administrativa': estado,
      'estado_vacunacion': 'pendiente',
      'estado_comportamiento': 'pendiente',
    });
    final animales = [
      ficha('a', 'Copito', 'Perro', 'pendiente'),
      ficha('b', 'Michi', 'Gato', 'aprobada'),
      ficha('c', 'Luna', 'Gato', 'rechazada'),
    ];
    await montarVista(
      tester,
      VistaCatalogoAnimales(
        animales: animales,
        perfil: perfilRevision,
        revisionCompleta: true,
      ),
      tamano: const Size(760, 1300),
    );
    expect(find.byType(FondoListadoPatitas), findsOneWidget);
    expect(find.text('3 fichas encontradas'), findsOneWidget);
    expect(
      tester
          .widget<IndicadorResumenPatitas>(
            find.byKey(const ValueKey('revision_filtro_aprobada')),
          )
          .contador,
      1,
    );
    await tester.tap(find.byKey(const ValueKey('revision_filtro_aprobada')));
    await tester.pumpAndSettle();
    expect(find.text('1 ficha encontrada'), findsOneWidget);
    expect(find.text('Michi'), findsOneWidget);
    expect(find.text('Aprobada'), findsOneWidget);
    expect(find.text('Pendiente'), findsOneWidget);
    expect(find.text('Copito'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('filtro_Perros')));
    await tester.pumpAndSettle();
    expect(find.text('No encontramos coincidencias'), findsOneWidget);
    await tester.tap(find.text('Restablecer filtros'));
    await tester.pumpAndSettle();
    expect(find.text('3 fichas encontradas'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('busqueda_catalogo')),
      'PAT-c',
    );
    await tester.pumpAndSettle();
    expect(find.text('Luna'), findsOneWidget);
    expect(find.text('Revisar ficha'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await montarVista(
      tester,
      VistaCatalogoAnimales(
        key: const ValueKey('publico'),
        animales: animales,
        perfil: perfilRevision,
      ),
    );
    expect(
      find.byKey(const ValueKey('revision_animales_resumen')),
      findsNothing,
    );
    expect(find.text('Nuestros amigos del campus'), findsOneWidget);
  });
  testWidgets(
    'RAD: revisión accesible y sin extender modo administrativo a otros roles',
    (tester) async {
      final animal = AnimalModelo.desdeSupabase({
        'id_animal': 'rad-accesible',
        'nombre': 'Animal de nombre largo',
        'especie': 'Gato',
        'activo': true,
        'revision_administrativa': 'rechazada',
      });
      await montarVista(
        tester,
        VistaCatalogoAnimales(
          animales: [animal],
          perfil: perfilRevision,
          revisionCompleta: true,
        ),
        tamano: const Size(320, 568),
        escalaTexto: 2,
      );
      final boton = find.text('Revisar ficha');
      await tester.scrollUntilVisible(
        boton,
        170,
        scrollable: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
        maxScrolls: 30,
      );
      await tester.pumpAndSettle();
      expect(boton, findsOneWidget);
      expect(tester.takeException(), isNull);
      const general = PerfilUsuarioModelo(
        idUsuario: '11111111-1111-4111-8111-111111111111',
        idRol: 1,
        rol: RolUsuario.usuarioGeneral,
        nombreCompleto: 'General',
        correo: 'general@espoch.edu.ec',
        activo: true,
      );
      await montarVista(
        tester,
        VistaCatalogoAnimales(
          key: const ValueKey('otro-rol'),
          animales: [animal],
          perfil: general,
          revisionCompleta: true,
        ),
      );
      expect(
        find.byKey(const ValueKey('revision_animales_resumen')),
        findsNothing,
      );
      expect(find.text('Revisar ficha'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('MAC: animales propios conservan estados y combinan filtros', (
    tester,
  ) async {
    final animales = [
      AnimalModelo.desdeSupabase({
        'id_animal': 'mac-perro',
        'nombre': 'Copito',
        'especie': 'Perro',
        'activo': true,
      }),
      AnimalModelo.desdeSupabase({
        'id_animal': 'mac-gato',
        'nombre': 'Michi',
        'especie': 'Gato',
        'activo': false,
      }),
    ];
    await montarVista(
      tester,
      VistaCatalogoAnimales(animales: animales, soloPropios: true),
      tamano: const Size(600, 1100),
    );
    expect(find.byType(FondoListadoPatitas), findsOneWidget);
    expect(find.text('2 animales registrados'), findsOneWidget);
    expect(find.text('2 animales encontrados'), findsOneWidget);
    expect(find.text('Ficha inactiva'), findsOneWidget);
    expect(find.text('Ver ficha del animal'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('filtro_Gatos')));
    await tester.pumpAndSettle();
    expect(find.text('1 animal encontrado'), findsOneWidget);
    expect(find.text('Copito'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('busqueda_catalogo')),
      'no existe',
    );
    await tester.pumpAndSettle();
    expect(find.text('No encontramos coincidencias'), findsOneWidget);
    expect(find.text('Aún no has registrado animales.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MAC: animales propios vacíos con texto ampliado', (
    tester,
  ) async {
    await montarVista(
      tester,
      const VistaCatalogoAnimales(animales: [], soloPropios: true),
      tamano: const Size(320, 568),
      escalaTexto: 2,
    );
    final vacio = find.text('Aún no has registrado animales.');
    await tester.scrollUntilVisible(
      vacio,
      120,
      scrollable: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      ),
    );
    await tester.pumpAndSettle();
    expect(vacio, findsOneWidget);
    expect(find.text('No encontramos coincidencias'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'SEG-03.2 pendientes: solo tres filtros, conserva especies antiguas en Todos',
    (tester) async {
      final animal = AnimalModelo.desdeSupabase({
        'id_animal': 'legado',
        'nombre': 'Animal legado',
        'especie': 'Conejo',
        'activo': true,
        'revision_administrativa': 'pendiente',
      });
      await montarVista(
        tester,
        VistaCatalogoAnimales(
          animales: [animal],
          soloRegistrosPendientesRevision: true,
        ),
      );
      expect(
        tester
            .widgetList<FiltroEspecieListadoPatitas>(
              find.byType(FiltroEspecieListadoPatitas),
            )
            .map((f) => f.etiqueta),
        orderedEquals(['Todos', 'Perros', 'Gatos']),
      );
      expect(find.text('1 registro pendiente'), findsOneWidget);
      expect(find.text('Animal legado'), findsOneWidget);
      for (final especie in ['Perros', 'Gatos']) {
        await tester.tap(find.byKey(ValueKey('filtro_$especie')));
        await tester.pumpAndSettle();
        expect(find.text('Animal legado'), findsNothing);
      }
      await tester.tap(find.byKey(const ValueKey('filtro_Todos')));
      await tester.pumpAndSettle();
      expect(find.text('1 registro pendiente'), findsOneWidget);
      expect(find.text('Animal legado'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SEG-03 registros pendientes con pantalla estrecha y texto al 200 por ciento',
    (tester) async {
      final animal = AnimalModelo.desdeSupabase({
        'id_animal': 'pendiente-accesible',
        'nombre': 'Un nombre de animal bastante largo',
        'especie': 'Gato',
        'zona_habitual': 'Facultad de Informática y Electrónica',
        'activo': true,
        'revision_administrativa': 'pendiente',
      });
      await montarVista(
        tester,
        VistaCatalogoAnimales(
          animales: [animal],
          soloRegistrosPendientesRevision: true,
        ),
        tamano: const Size(320, 568),
        escalaTexto: 2,
      );
      final detalle = find.byKey(
        const ValueKey('detalle_registro_pendiente_pendiente-accesible'),
      );
      await tester.scrollUntilVisible(
        detalle,
        150,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(detalle, findsOneWidget);
      expect(tester.getSize(detalle).height, greaterThanOrEqualTo(48));
      expect(find.text('Un nombre de animal bastante largo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'SEG-02 recarga registros desde la barra y conserva los filtros',
    (tester) async {
      final proveedor = ProveedorAnimalesMemoria();
      AnimalModelo animal(String id, String nombre, String especie) =>
          AnimalModelo.desdeSupabase({
            'id_animal': id,
            'nombre': nombre,
            'especie': especie,
            'activo': true,
            'revision_administrativa': 'pendiente',
          });
      proveedor.animales = [
        animal('p-1', 'Michi', 'Gato'),
        animal('p-2', 'Copito', 'Perro'),
      ];
      ServicioAnimales.configurarProveedorPrueba(proveedor);
      addTearDown(ServicioAnimales.restaurarProveedor);
      final perfil = PerfilUsuarioModelo(
        idUsuario: '11111111-1111-4111-8111-111111111111',
        idRol: RolUsuario.administrador.idRol,
        rol: RolUsuario.administrador,
        nombreCompleto: 'Prueba',
        correo: 'prueba@espoch.edu.ec',
        activo: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PantallaReportesAnimales(
            perfil: perfil,
            soloRegistrosPendientesRevision: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final recargar = find.byKey(
        const ValueKey('registros_pendientes_recargar'),
      );
      expect(
        find.descendant(of: find.byType(AppBar), matching: recargar),
        findsOneWidget,
      );
      expect(find.byTooltip('Actualizar catálogo'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('filtro_Gatos')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('busqueda_catalogo')),
        'Mi',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 registro pendiente'), findsOneWidget);
      proveedor.animales = [
        animal('p-3', 'Mimi', 'Gato'),
        animal('p-4', 'Milo', 'Perro'),
      ];
      await tester.tap(recargar);
      await tester.pumpAndSettle();
      expect(find.text('Mimi'), findsOneWidget);
      expect(find.text('Michi'), findsNothing);
      expect(find.text('Milo'), findsNothing);
      expect(find.text('1 registro pendiente'), findsOneWidget);
      expect(find.text('Mi'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Seguimiento: registros pendientes conservan criterio y filtros',
    (tester) async {
      final animales = [
        AnimalModelo.desdeSupabase({
          'id_animal': 'p-gato',
          'nombre': 'Michi',
          'especie': 'Gato',
          'zona_habitual': 'Biblioteca',
          'activo': true,
          'revision_administrativa': 'pendiente',
        }),
        AnimalModelo.desdeSupabase({
          'id_animal': 'p-perro',
          'nombre': 'Copito',
          'especie': 'Perro',
          'activo': true,
          'revision_administrativa': 'pendiente',
        }),
        AnimalModelo.desdeSupabase({
          'id_animal': 'p-aprobado',
          'nombre': 'Aprobado',
          'especie': 'Perro',
          'activo': true,
          'revision_administrativa': 'aprobada',
        }),
        AnimalModelo.desdeSupabase({
          'id_animal': 'p-archivado',
          'nombre': 'Archivado',
          'especie': 'Gato',
          'activo': false,
          'revision_administrativa': 'pendiente',
        }),
      ];
      await montarVista(
        tester,
        VistaCatalogoAnimales(
          animales: animales,
          soloRegistrosPendientesRevision: true,
        ),
      );
      expect(find.text('2 registros pendientes'), findsOneWidget);
      expect(find.text('Aprobado'), findsNothing);
      expect(find.text('Archivado'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('filtro_Gatos')));
      await tester.pumpAndSettle();
      expect(find.text('Michi'), findsOneWidget);
      expect(find.text('Copito'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('busqueda_catalogo')),
        'Biblioteca',
      );
      await tester.pumpAndSettle();
      expect(find.text('1 registro pendiente'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('detalle_registro_pendiente_p-gato')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  final animalesR04 = [
    AnimalModelo.desdeSupabase({
      'id_animal': 'r04-activo',
      'nombre': 'Animal activo R04',
      'especie': 'Perro',
      'activo': true,
    }),
    AnimalModelo.desdeSupabase({
      'id_animal': 'r04-archivado',
      'nombre': 'Animal archivado R04',
      'especie': 'Perro',
      'activo': false,
    }),
  ];

  testWidgets('R04: catalogo principal oculta fichas archivadas', (
    tester,
  ) async {
    await montarVista(
      tester,
      VistaCatalogoAnimales(animales: animalesR04, soloActivos: true),
    );

    expect(find.text('Animal activo R04'), findsOneWidget);
    expect(find.text('Animal archivado R04'), findsNothing);
    expect(find.text('Ficha inactiva'), findsNothing);
  });

  testWidgets('R04: consulta de registros propios conserva fichas archivadas', (
    tester,
  ) async {
    await montarVista(
      tester,
      VistaCatalogoAnimales(animales: animalesR04, soloPropios: true),
    );

    expect(find.text('Animal activo R04'), findsOneWidget);
    expect(find.text('Animal archivado R04'), findsOneWidget);
    expect(find.text('Ficha inactiva'), findsOneWidget);
  });

  testWidgets(
    'Combina especie y búsqueda por zona o rasgos sin exigir tildes',
    (tester) async {
      await montarVista(
        tester,
        VistaCatalogoAnimales(
          animales: AnimalModelo.obtenerAnimalesDeMuestra(),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('filtro_Gatos')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('busqueda_catalogo')),
        'biblioteca',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tarjeta_animal_2')), findsOneWidget);
      expect(find.byKey(const ValueKey('tarjeta_animal_1')), findsNothing);
      expect(find.byKey(const ValueKey('tarjeta_animal_4')), findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey('busqueda_catalogo')),
        'ambar',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tarjeta_animal_4')), findsOneWidget);
      expect(find.byKey(const ValueKey('tarjeta_animal_2')), findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey('busqueda_catalogo')),
        'inexistente',
      );
      await tester.pumpAndSettle();
      expect(find.text('No encontramos coincidencias'), findsOneWidget);
      await tester.ensureVisible(find.text('Restablecer filtros'));
      await tester.tap(find.text('Restablecer filtros'));
      await tester.pumpAndSettle();
      expect(find.text('4 amigos encontrados'), findsOneWidget);
      expect(find.text('No encontramos coincidencias'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Abre el animal seleccionado y conserva filtros y desplazamiento',
    (tester) async {
      await montarVista(
        tester,
        VistaCatalogoAnimales(
          animales: AnimalModelo.obtenerAnimalesDeMuestra(),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('filtro_Gatos')));
      await tester.enterText(
        find.byKey(const ValueKey('busqueda_catalogo')),
        'Luna',
      );
      await tester.pumpAndSettle();
      final tarjeta = find.byKey(const ValueKey('tarjeta_animal_4'));
      await tester.ensureVisible(tarjeta);
      await tester.pumpAndSettle();
      final desplazamiento = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .pixels;
      await tester.tap(tarjeta);
      await tester.pumpAndSettle();
      expect(find.byType(PantallaFichaAnimal), findsOneWidget);
      expect(find.text('Luna'), findsOneWidget);
      expect(find.textContaining('Datos de demostración'), findsOneWidget);
      await abrirPestanaFicha(tester, 'qr');
      expect(find.text('FEL-PEC-004'), findsOneWidget);
      await tester.tap(find.byTooltip('Volver al catálogo'));
      await tester.pumpAndSettle();
      expect(find.byType(PantallaFichaAnimal), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('busqueda_catalogo')))
            .controller!
            .text,
        'Luna',
      );
      expect(
        tester
            .widget<ChoiceChip>(find.byKey(const ValueKey('filtro_Gatos')))
            .selected,
        isTrue,
      );
      expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels,
        closeTo(desplazamiento, 1),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Ficha con datos ausentes no inventa fotografía ni estado de salud',
    (tester) async {
      const animal = AnimalModelo(
        id: 'sin-datos',
        identificador: '',
        nombre: 'Sin datos',
        especie: '',
        caracteristicasFisicas: '',
        zonaHabitual: '',
        urlFotografia: 'no-es-una-url',
        comportamiento: '',
        recomendaciones: '',
        vacunasAplicadas: [],
        ultimoAvistamiento: '',
      );
      await montarVista(tester, const PantallaFichaAnimal(animal: animal));
      expect(find.text('Sin fotografía'), findsOneWidget);
      expect(find.text('Sin información disponible'), findsWidgets);
      expect(find.text('Seguro'), findsNothing);
      expect(find.text('Vacunado'), findsNothing);
      expect(find.textContaining('Datos de demostración'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('No permite reportar avistamientos de animales de demostración', (
    tester,
  ) async {
    final animal = AnimalModelo.obtenerAnimalesDeMuestra().first;
    await montarVista(tester, PantallaFichaAnimal(animal: animal));
    await abrirPestanaFicha(tester, 'ubicacion');
    final boton = find.byKey(const ValueKey('reportar_desde_ficha'));
    await tester.ensureVisible(boton);
    await tester.pumpAndSettle();
    await tester.tap(boton);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('animales registrados'), findsOneWidget);
    await tester.tap(find.text('Entendido'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Catálogo estrecho con texto grande se desplaza sin overflow', (
    tester,
  ) async {
    await montarVista(
      tester,
      VistaCatalogoAnimales(animales: AnimalModelo.obtenerAnimalesDeMuestra()),
      tamano: const Size(320, 568),
      escalaTexto: 2,
    );
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -650));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Ficha estrecha con texto grande muestra sus acciones al desplazar',
    (tester) async {
      await montarVista(
        tester,
        PantallaFichaAnimal(
          animal: AnimalModelo.obtenerAnimalesDeMuestra().last,
        ),
        tamano: const Size(320, 568),
        escalaTexto: 2,
      );
      final volver = find.byKey(const ValueKey('volver_catalogo_desde_ficha'));
      await mostrarControlFicha(tester, volver);
      expect(volver.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
