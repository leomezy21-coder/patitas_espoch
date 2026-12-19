import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/vista_catalogo_animales.dart';
import 'package:patitas_espoch/pantallas/pantalla_trabajo_revision_animal.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_revision_animales.dart';

import 'soporte/proveedor_animales_memoria.dart';

const idFicha = '11111111-1111-4111-8111-111111111111';
const idAdministrador = '33333333-3333-4333-8333-333333333333';

PerfilUsuarioModelo perfil(RolUsuario rol) {
  return PerfilUsuarioModelo(
    idUsuario: idAdministrador,
    idRol: rol.idRol,
    rol: rol,
    nombreCompleto: 'Usuario de prueba',
    correo: 'prueba@espoch.edu.ec',
    activo: true,
  );
}

AnimalModelo ficha({
  String estado = 'pendiente',
  bool activa = true,
  String? responsable,
  int version = 1,
  String vacunacion = 'pendiente',
  String comportamiento = 'pendiente',
}) {
  return AnimalModelo.desdeSupabase({
    'id_animal': idFicha,
    'nombre': 'Luna GFA',
    'especie': 'Perro',
    'activo': activa,
    'revision_administrativa': estado,
    'revision_asignada_a': responsable,
    'version_ficha': version,
    'ciclo_revision': 1,
    'estado_vacunacion': vacunacion,
    'estado_comportamiento': comportamiento,
    'vacunaciones': <dynamic>[],
  });
}

Finder accion(String nombre) =>
    find.byKey(ValueKey('${nombre}_revision_$idFicha'));

Future<void> pulsar(
  WidgetTester tester,
  Finder elemento, {
  bool esperarEstabilidad = true,
}) async {
  expect(elemento, findsOneWidget);
  await tester.ensureVisible(elemento);
  await tester.pump();
  await tester.tap(elemento);
  if (esperarEstabilidad) {
    await tester.pumpAndSettle();
  } else {
    // El indicador indeterminado sigue activo hasta confirmar o cancelar.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Finder get menuFicha => find.byKey(ValueKey('opciones_revision_$idFicha'));

Future<void> abrirMenu(WidgetTester tester) => pulsar(tester, menuFicha);

Future<void> cerrarMenu(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<void> pulsarAccion(WidgetTester tester, String nombre) async {
  await abrirMenu(tester);
  await pulsar(tester, accion(nombre), esperarEstabilidad: false);
  expect(dialogo, findsOneWidget);
}

Future<void> mostrarAccionesTrabajo(WidgetTester tester, Finder accion) async {
  if (accion.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      accion,
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
  }
  await tester.pumpAndSettle();
  expect(accion, findsOneWidget);
}

Future<void> seleccionarSeccion(WidgetTester tester, String seccion) async {
  final selector = find.byKey(ValueKey('revision_seccion_$seccion'));
  await pulsar(tester, selector);
}

Map<String, dynamic> verificacionDePrueba(
  String resultado, {
  int version = 1,
  int ciclo = 1,
  int versionActual = 1,
  String responsable = idAdministrador,
}) => {
  'existe': true,
  'vigente': true,
  'version_actual': versionActual,
  'resultado': resultado,
  'version_ficha': version,
  'ciclo_revision': ciclo,
  'realizado_por': responsable,
  'observaciones': 'Comprobación de prueba',
};

void configurarConsultaRevision({
  Map<String, dynamic>? verificacion,
  bool errorVerificacion = false,
}) {
  ServicioRevisionAnimales.configurarEjecutorPrueba((
    funcion,
    parametros,
  ) async {
    if (funcion == 'obtener_verificacion_fisica_animal') {
      if (errorVerificacion) throw const ErrorAnimales('Sin conexión');
      return verificacion ??
          {'existe': false, 'vigente': false, 'version_actual': 1};
    }
    if (funcion == 'obtener_historial_decisiones_animal') {
      return [
        {
          'decision': 'devuelta',
          'ciclo_revision': 1,
          'instrucciones_correccion': 'Comprobar fotografía y características',
        },
      ];
    }
    throw StateError('RPC inesperada: $funcion');
  });
  addTearDown(ServicioRevisionAnimales.restaurarEjecutor);
}

Future<void> montarTrabajo(
  WidgetTester tester,
  ProveedorAnimalesMemoria proveedor, {
  Map<String, dynamic>? verificacion,
  bool errorVerificacion = false,
  String responsable = idAdministrador,
  int version = 1,
  String vacunacion = 'pendiente',
  String comportamiento = 'pendiente',
}) async {
  final animal = ficha(
    estado: 'en_revision',
    responsable: responsable,
    version: version,
    vacunacion: vacunacion,
    comportamiento: comportamiento,
  );
  proveedor.animales = [animal];
  ServicioAnimales.configurarProveedorPrueba(proveedor);
  addTearDown(ServicioAnimales.restaurarProveedor);
  configurarConsultaRevision(
    verificacion: verificacion,
    errorVerificacion: errorVerificacion,
  );
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(430, 1000);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: PantallaTrabajoRevisionAnimal(
        animal: animal,
        perfil: perfil(RolUsuario.personalAutorizado),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> montar(
  WidgetTester tester,
  ProveedorAnimalesMemoria proveedor,
  AnimalModelo animal, {
  RolUsuario rol = RolUsuario.administrador,
  String seccion = 'pendientes',
}) async {
  proveedor.animales = [animal];
  configurarConsultaRevision();

  ServicioAnimales.configurarProveedorPrueba(proveedor);
  addTearDown(ServicioAnimales.restaurarProveedor);

  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1000, 1100);

  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: VistaCatalogoAnimales(
          perfil: perfil(rol),
          revisionCompleta: true,
        ),
      ),
    ),
  );

  await tester.pumpAndSettle();

  if (rol != RolUsuario.usuarioGeneral && seccion != 'pendientes') {
    await seleccionarSeccion(tester, seccion);
  }
}

Finder get dialogo => find.byType(AlertDialog);

Finder get confirmarArchivado => find.descendant(
  of: dialogo,
  matching: find.widgetWithText(FilledButton, 'Archivar ficha'),
);

Future<void> confirmarEliminacion(WidgetTester tester) async {
  final motivo = find.byKey(const ValueKey('motivo_eliminar_ficha'));

  final texto = find.byKey(const ValueKey('texto_confirmar_eliminar_ficha'));

  final confirmar = find.byKey(const ValueKey('confirmar_eliminar_ficha'));

  expect(tester.widget<FilledButton>(confirmar).onPressed, isNull);

  await tester.ensureVisible(motivo);
  await tester.enterText(motivo, 'Registro duplicado de prueba');
  await tester.pump();

  expect(tester.widget<FilledButton>(confirmar).onPressed, isNull);

  await tester.ensureVisible(texto);
  await tester.enterText(texto, 'ELIMINAR');
  await tester.pump();

  expect(tester.widget<FilledButton>(confirmar).onPressed, isNotNull);

  await pulsar(tester, confirmar);
}

class ProveedorArchivadoLento extends ProveedorAnimalesMemoria {
  final finalizar = Completer<void>();
  int solicitudes = 0;

  @override
  Future<AnimalModelo> archivar(String id) async {
    solicitudes++;
    await finalizar.future;
    return super.archivar(id);
  }
}

void main() {
  late ProveedorAnimalesMemoria proveedor;

  setUp(() {
    proveedor = ProveedorAnimalesMemoria();
  });

  testWidgets('GFA-01: archiva ficha pendiente sin responsable', (
    tester,
  ) async {
    await montar(tester, proveedor, ficha());

    await pulsarAccion(tester, 'archivar');
    await pulsar(tester, confirmarArchivado);

    expect(proveedor.archivos, 1);
    expect(proveedor.animales.single.activo, isFalse);
    expect(proveedor.animales.single.revisionAdministrativa, 'pendiente');

    await seleccionarSeccion(tester, 'archivadas');

    await abrirMenu(tester);
    expect(accion('restaurar'), findsOneWidget);
    expect(accion('eliminar'), findsOneWidget);
    await cerrarMenu(tester);
  });

  testWidgets('GFA-02: archiva ficha aprobada', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada'),
      seccion: 'aprobadas',
    );

    await pulsarAccion(tester, 'archivar');
    await pulsar(tester, confirmarArchivado);

    expect(proveedor.archivos, 1);
    expect(proveedor.animales.single.activo, isFalse);
    expect(proveedor.animales.single.revisionAdministrativa, 'aprobada');
  });

  testWidgets('GFA-03: cancelar archivado conserva la ficha', (tester) async {
    await montar(tester, proveedor, ficha());

    await pulsarAccion(tester, 'archivar');

    await pulsar(
      tester,
      find.descendant(of: dialogo, matching: find.text('Cancelar')),
    );

    expect(proveedor.archivos, 0);
    expect(proveedor.animales.single.activo, isTrue);
    await abrirMenu(tester);
    expect(accion('archivar'), findsOneWidget);
    await cerrarMenu(tester);
  });

  testWidgets('GFA-04: ficha asignada no permite archivado', (tester) async {
    await montar(tester, proveedor, ficha(responsable: idAdministrador));

    expect(find.text('Luna GFA'), findsWidgets);
    await abrirMenu(tester);
    expect(accion('archivar'), findsNothing);
    await cerrarMenu(tester);
    expect(proveedor.archivos, 0);
  });

  testWidgets('GFA-05: ficha en revision no permite archivado', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'en_revision', responsable: idAdministrador),
      seccion: 'enRevision',
    );

    expect(find.text('Luna GFA'), findsWidgets);
    await abrirMenu(tester);
    expect(accion('archivar'), findsNothing);
    await cerrarMenu(tester);
    expect(proveedor.archivos, 0);
  });

  testWidgets('GFA-06: restaura ficha archivada', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada', activa: false),
      seccion: 'archivadas',
    );

    await pulsarAccion(tester, 'restaurar');

    await pulsar(
      tester,
      find.byKey(const ValueKey('confirmar_desarchivar_ficha')),
    );

    expect(proveedor.desarchivos, 1);
    expect(proveedor.animales.single.activo, isTrue);

    await seleccionarSeccion(tester, 'aprobadas');

    await abrirMenu(tester);
    expect(accion('archivar'), findsOneWidget);
    await cerrarMenu(tester);
  });

  testWidgets('GFA-07: ficha rechazada no permite restauracion ordinaria', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'rechazada', activa: false),
      seccion: 'rechazadas',
    );

    expect(find.text('Luna GFA'), findsWidgets);
    await abrirMenu(tester);
    expect(accion('restaurar'), findsNothing);
    expect(accion('eliminar'), findsOneWidget);
    await cerrarMenu(tester);
    expect(proveedor.desarchivos, 0);
  });

  testWidgets('GFA-08: elimina ficha archivada y conserva historial', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada', activa: false),
      seccion: 'archivadas',
    );

    await pulsarAccion(tester, 'eliminar');
    await confirmarEliminacion(tester);

    expect(proveedor.eliminaciones, 1);
    expect(proveedor.animales, isEmpty);
    expect(proveedor.fichasEliminadas[idFicha], isNotNull);
    expect(proveedor.ultimoMotivoEliminacion, 'Registro duplicado de prueba');
    expect(accion('eliminar'), findsNothing);
  });

  testWidgets('GFA-09: elimina ficha rechazada', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'rechazada', activa: false),
      seccion: 'rechazadas',
    );

    await pulsarAccion(tester, 'eliminar');
    await confirmarEliminacion(tester);

    expect(proveedor.eliminaciones, 1);
    expect(proveedor.animales, isEmpty);
    expect(
      proveedor.fichasEliminadas[idFicha]?.revisionAdministrativa,
      'rechazada',
    );
  });

  testWidgets('GFA-10: cancelar eliminacion conserva la ficha', (tester) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada', activa: false),
      seccion: 'archivadas',
    );

    await pulsarAccion(tester, 'eliminar');

    await pulsar(
      tester,
      find.descendant(of: dialogo, matching: find.text('Cancelar')),
    );

    expect(proveedor.eliminaciones, 0);
    expect(proveedor.animales.length, 1);
    expect(proveedor.fichasEliminadas, isEmpty);
  });

  testWidgets('GFA-11: personal autorizado sin acciones administrativas', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(),
      rol: RolUsuario.personalAutorizado,
    );

    expect(find.text('Luna GFA'), findsWidgets);
    expect(menuFicha, findsNothing);
    expect(accion('archivar'), findsNothing);

    proveedor.animales = [ficha(estado: 'aprobada', activa: false)];

    ServicioAnimales.notificarCambio();
    await tester.pumpAndSettle();

    await seleccionarSeccion(tester, 'archivadas');

    expect(find.text('Luna GFA'), findsWidgets);
    await abrirMenu(tester);
    expect(accion('restaurar'), findsNothing);
    expect(accion('eliminar'), findsNothing);
    await cerrarMenu(tester);
    expect(proveedor.archivos, 0);
    expect(proveedor.desarchivos, 0);
    expect(proveedor.eliminaciones, 0);
  });

  testWidgets('GFA-12: usuario general sin acciones administrativas', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'aprobada'),
      rol: RolUsuario.usuarioGeneral,
    );

    expect(find.text('Luna GFA'), findsWidgets);
    expect(accion('archivar'), findsNothing);
    expect(accion('restaurar'), findsNothing);
    expect(accion('eliminar'), findsNothing);
    expect(proveedor.archivos, 0);
    expect(proveedor.desarchivos, 0);
    expect(proveedor.eliminaciones, 0);
  });

  testWidgets('GFA-13: error de archivado conserva ficha y muestra mensaje', (
    tester,
  ) async {
    await montar(tester, proveedor, ficha());

    await pulsarAccion(tester, 'archivar');

    proveedor.fallar = true;

    await pulsar(tester, confirmarArchivado);

    expect(proveedor.archivos, 1);
    expect(proveedor.animales.single.activo, isTrue);
    expect(find.byType(SnackBar), findsOneWidget);
    await abrirMenu(tester);
    expect(accion('archivar'), findsOneWidget);
    expect(
      tester.widget<PopupMenuItem<VoidCallback>>(accion('archivar')).enabled,
      isTrue,
    );
    await cerrarMenu(tester);
  });

  testWidgets('GFA-14: impide repetir archivado mientras esta en curso', (
    tester,
  ) async {
    final lento = ProveedorArchivadoLento();

    await montar(tester, lento, ficha());

    await pulsarAccion(tester, 'archivar');

    await tester.tap(confirmarArchivado);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(lento.solicitudes, 1);

    expect(menuFicha, findsNothing);
    expect(accion('archivar'), findsNothing);

    expect(lento.archivos, 0);

    lento.finalizar.complete();

    await tester.pumpAndSettle();

    expect(lento.solicitudes, 1);
    expect(lento.archivos, 1);
    expect(lento.animales.single.activo, isFalse);
  });

  testWidgets('GFA-15: revisión propia usa una tarjeta compacta', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'en_revision', responsable: idAdministrador),
      rol: RolUsuario.personalAutorizado,
      seccion: 'enRevision',
    );

    final acceso = find.byKey(ValueKey('ver_revision_$idFicha'));
    expect(find.text('Continuar revisión'), findsOneWidget);
    expect(find.text('Ver ficha'), findsOneWidget);
    expect(find.text('Editar ficha'), findsNothing);
    expect(find.text('Verificar físicamente'), findsNothing);
    expect(find.text('Emitir recomendación'), findsNothing);
    expect(find.text('Historial de la ficha'), findsNothing);

    final consulta = find.widgetWithText(OutlinedButton, 'Ver ficha');
    expect(consulta, findsOneWidget);
    expect(menuFicha, findsOneWidget);
    expect(
      tester.getTopLeft(menuFicha).dy,
      lessThan(tester.getTopLeft(acceso).dy),
    );
    expect(
      tester.getTopLeft(menuFicha).dx,
      greaterThan(tester.getCenter(acceso).dx),
    );
    expect(tester.getSize(menuFicha).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(menuFicha).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(acceso).width, tester.getSize(consulta).width);
    expect(tester.getTopLeft(acceso).dx, tester.getTopLeft(consulta).dx);
    expect(
      tester.getTopLeft(consulta).dy - tester.getBottomLeft(acceso).dy,
      greaterThanOrEqualTo(8),
    );

    await abrirMenu(tester);
    expect(find.byKey(ValueKey('liberar_revision_$idFicha')), findsOneWidget);
    expect(find.byKey(ValueKey('asignar_responsable_$idFicha')), findsNothing);
    expect(accion('archivar'), findsNothing);
    await cerrarMenu(tester);

    await pulsar(tester, acceso);
    expect(find.byType(PantallaTrabajoRevisionAnimal), findsOneWidget);
    await mostrarAccionesTrabajo(
      tester,
      find.byKey(ValueKey('verificar_fisicamente_$idFicha')),
    );
    expect(find.byKey(ValueKey('emitir_recomendacion_$idFicha')), findsNothing);
    expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsNothing);
    expect(find.byKey(ValueKey('cambiar_fotografia_$idFicha')), findsNothing);
    await mostrarAccionesTrabajo(
      tester,
      find.byKey(ValueKey('historial_ficha_$idFicha')),
    );
    expect(proveedor.animales.single.revisionAdministrativa, 'en_revision');
  });

  testWidgets('GFA-16: decisión administrativa abre el espacio de trabajo', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'pendiente_decision'),
      seccion: 'pendientesDecision',
    );

    final acceso = find.byKey(ValueKey('ver_revision_$idFicha'));
    expect(find.text('Tomar decisión'), findsOneWidget);
    expect(
      find.byKey(ValueKey('decision_administrativa_$idFicha')),
      findsNothing,
    );
    await pulsar(tester, acceso);
    expect(find.byType(PantallaTrabajoRevisionAnimal), findsOneWidget);
    await mostrarAccionesTrabajo(
      tester,
      find.byKey(ValueKey('decision_administrativa_$idFicha')),
    );
    expect(
      proveedor.animales.single.revisionAdministrativa,
      'pendiente_decision',
    );
    expect(proveedor.animales.single.tieneRevisionAsignada, isFalse);
  });

  testWidgets('GFA-17: personal consulta decisión sin permiso para decidir', (
    tester,
  ) async {
    await montar(
      tester,
      proveedor,
      ficha(estado: 'pendiente_decision', responsable: idAdministrador),
      rol: RolUsuario.personalAutorizado,
      seccion: 'pendientesDecision',
    );

    expect(find.text('Consultar revisión'), findsOneWidget);
    await pulsar(tester, find.byKey(ValueKey('ver_revision_$idFicha')));
    expect(find.byType(PantallaTrabajoRevisionAnimal), findsOneWidget);
    await mostrarAccionesTrabajo(
      tester,
      find.byKey(ValueKey('historial_ficha_$idFicha')),
    );
    expect(
      find.byKey(ValueKey('decision_administrativa_$idFicha')),
      findsNothing,
    );
    expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsNothing);
    expect(
      proveedor.animales.single.revisionAdministrativa,
      'pendiente_decision',
    );
  });

  testWidgets(
    'GFA-18: ficha devuelta muestra instrucciones y verifica primero',
    (tester) async {
      await montar(
        tester,
        proveedor,
        ficha(estado: 'devuelta', responsable: idAdministrador),
        rol: RolUsuario.personalAutorizado,
        seccion: 'devueltas',
      );

      expect(find.text('Continuar corrección'), findsOneWidget);
      await pulsar(tester, find.byKey(ValueKey('ver_revision_$idFicha')));
      expect(find.byType(PantallaTrabajoRevisionAnimal), findsOneWidget);
      await mostrarAccionesTrabajo(
        tester,
        find.byKey(ValueKey('verificar_fisicamente_$idFicha')),
      );
      expect(
        find.text('Comprobar fotografía y características'),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsNothing);
      expect(proveedor.animales.single.revisionAdministrativa, 'devuelta');
    },
  );

  testWidgets(
    'GFA-19: verificación y evaluaciones completas habilitan recomendación',
    (tester) async {
      await montarTrabajo(
        tester,
        proveedor,
        verificacion: verificacionDePrueba('verificada'),
        vacunacion: 'favorable',
        comportamiento: 'favorable',
      );
      expect(
        find.byKey(ValueKey('emitir_recomendacion_$idFicha')),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsNothing);
      expect(find.byKey(ValueKey('cambiar_fotografia_$idFicha')), findsNothing);
      expect(
        find.byKey(ValueKey('verificar_fisicamente_$idFicha')),
        findsNothing,
      );
    },
  );

  testWidgets('GFA-19A: verificación vigente exige vacunación pendiente', (
    tester,
  ) async {
    await montarTrabajo(
      tester,
      proveedor,
      verificacion: verificacionDePrueba('verificada'),
    );
    expect(
      find.widgetWithText(FilledButton, 'Evaluación de vacunación'),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('emitir_recomendacion_$idFicha')), findsNothing);
  });

  testWidgets('GFA-19B: vacunación evaluada exige conducta pendiente', (
    tester,
  ) async {
    await montarTrabajo(
      tester,
      proveedor,
      verificacion: verificacionDePrueba('verificada'),
      vacunacion: 'favorable',
    );
    expect(
      find.widgetWithText(FilledButton, 'Evaluación de comportamiento'),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('emitir_recomendacion_$idFicha')), findsNothing);
  });

  testWidgets(
    'GFA-20: observaciones habilitan corrección pero no recomendación',
    (tester) async {
      await montarTrabajo(
        tester,
        proveedor,
        verificacion: verificacionDePrueba('con_observaciones'),
      );
      expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsOneWidget);
      expect(find.byKey(ValueKey('cambiar_fotografia_$idFicha')), findsNothing);
      expect(
        find.byKey(ValueKey('emitir_recomendacion_$idFicha')),
        findsNothing,
      );
      expect(find.text('Comprobación de prueba'), findsWidgets);
    },
  );

  testWidgets('GFA-21: otra versión obliga a verificar de nuevo', (
    tester,
  ) async {
    await montarTrabajo(
      tester,
      proveedor,
      version: 2,
      verificacion: verificacionDePrueba('con_observaciones', versionActual: 2),
    );
    expect(
      find.byKey(ValueKey('verificar_fisicamente_$idFicha')),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsNothing);
    expect(find.byKey(ValueKey('emitir_recomendacion_$idFicha')), findsNothing);
  });

  testWidgets(
    'GFA-22: animal no localizado no habilita edición ni recomendación',
    (tester) async {
      await montarTrabajo(
        tester,
        proveedor,
        verificacion: verificacionDePrueba('no_localizada'),
      );
      expect(find.text('Volver a verificar'), findsOneWidget);
      expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsNothing);
      expect(
        find.byKey(ValueKey('emitir_recomendacion_$idFicha')),
        findsNothing,
      );
    },
  );

  testWidgets('GFA-23: identidad dudosa permite recomendar sin editar', (
    tester,
  ) async {
    await montarTrabajo(
      tester,
      proveedor,
      verificacion: verificacionDePrueba('no_coincide'),
    );
    expect(find.text('Identidad no confirmada'), findsOneWidget);
    expect(
      find.byKey(ValueKey('emitir_recomendacion_$idFicha')),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsNothing);
  });

  testWidgets(
    'GFA-24: error de consulta no se interpreta como verificación pendiente',
    (tester) async {
      await montarTrabajo(tester, proveedor, errorVerificacion: true);
      expect(find.text('No se pudo consultar la verificación'), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(
        find.byKey(ValueKey('verificar_fisicamente_$idFicha')),
        findsNothing,
      );
      expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsNothing);
      expect(
        find.byKey(ValueKey('emitir_recomendacion_$idFicha')),
        findsNothing,
      );
    },
  );

  testWidgets(
    'GFA-25: revisión ajena no permite corregir aunque tenga observaciones',
    (tester) async {
      const otraPersona = '44444444-4444-4444-8444-444444444444';
      await montarTrabajo(
        tester,
        proveedor,
        responsable: otraPersona,
        verificacion: verificacionDePrueba(
          'con_observaciones',
          responsable: otraPersona,
        ),
      );
      expect(
        find.text('Solo el responsable puede realizar esta actividad.'),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsNothing);
      expect(find.byKey(ValueKey('cambiar_fotografia_$idFicha')), findsNothing);
    },
  );

  testWidgets(
    'GFA-26: sin foto no permite confirmar coincidencia y abre corrección',
    (tester) async {
      await montarTrabajo(tester, proveedor);
      tester.view.physicalSize = const Size(430, 1800);
      await tester.pumpAndSettle();
      Map<String, dynamic>? registrada;
      ServicioRevisionAnimales.configurarEjecutorPrueba((
        funcion,
        parametros,
      ) async {
        if (funcion == 'obtener_verificacion_fisica_animal') {
          return registrada ??
              {'existe': false, 'vigente': false, 'version_actual': 1};
        }
        if (funcion == 'registrar_verificacion_fisica_animal') {
          expect(parametros['p_coincide_fotografia'], false);
          expect(parametros['p_resultado'], 'con_observaciones');
          registrada = verificacionDePrueba('con_observaciones');
          return idFicha;
        }
        throw StateError('RPC inesperada: $funcion');
      });
      await pulsar(
        tester,
        find.byKey(ValueKey('verificar_fisicamente_$idFicha')),
      );
      await pulsar(tester, find.widgetWithText(ChoiceChip, 'Sí').first);
      expect(find.text('¿Coincide la fotografía?'), findsNothing);
      await pulsar(tester, find.widgetWithText(ChoiceChip, 'Sí').last);
      await pulsar(tester, find.text('Mismo animal, requiere correcciones'));
      await tester.enterText(find.byType(TextFormField), 'Falta fotografía.');
      await pulsar(tester, find.text('Registrar verificación'));
      await pulsar(tester, find.widgetWithText(FilledButton, 'Confirmar'));
      expect(registrada, isNotNull);
      expect(find.text('Corregir ficha'), findsOneWidget);
      expect(find.text('Fotografía del animal'), findsOneWidget);
      expect(find.text('Cambiar fotografía'), findsOneWidget);
      final botonGuardar = find.text('Guardar correcciones');

      await tester.scrollUntilVisible(
        botonGuardar,
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );

      await tester.pumpAndSettle();

      expect(botonGuardar, findsOneWidget);
      // Cancelar la corrección no registra cambios ni abre otra actividad.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(PantallaTrabajoRevisionAnimal), findsOneWidget);
      expect(find.byKey(ValueKey('editar_ficha_$idFicha')), findsOneWidget);
      expect(
        find.byKey(ValueKey('emitir_recomendacion_$idFicha')),
        findsNothing,
      );
    },
  );
}
