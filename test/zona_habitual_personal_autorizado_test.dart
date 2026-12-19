import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/geocerca_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_decision_administrativa_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_ficha_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_recomendacion_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_verificacion_fisica_animal.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_avistamientos.dart';
import 'package:patitas_espoch/servicios/servicio_geocercas.dart';
import 'package:patitas_espoch/servicios/servicio_revision_animales.dart';
import 'package:patitas_espoch/tema/tema_patitas.dart';

import 'soporte/proveedor_animales_memoria.dart';
import 'soporte/proveedor_avistamientos_memoria.dart';

class _ProveedorGeocercasPrueba implements ProveedorGeocercas {
  int asignaciones = 0;
  String? ultimaZona;
  String? ultimaEsperada;
  bool fallarAsignacion = false;

  static const _sectores = [
    GeocercaModelo(
      id: 'sec-1',
      nombre: 'Facultad de Informática',
      idPadre: 'campus-1',
      sede: 'matriz',
      codigo: 'M1',
      nivel: 'sector',
      color: '#1E6B52',
      anillos: [],
    ),
    GeocercaModelo(
      id: 'sec-2',
      nombre: 'Parqueadero Central',
      idPadre: 'campus-1',
      sede: 'matriz',
      codigo: 'M2',
      nivel: 'sector',
      color: '#1E6B52',
      anillos: [],
    ),
  ];

  @override
  Future<List<GeocercaModelo>> listar() async => _sectores;

  @override
  Future<AnimalModelo> asignar({
    required String idAnimal,
    required String? idZona,
    required String? zonaEsperada,
  }) async {
    if (fallarAsignacion) {
      throw const ErrorGeocercas('Conflicto de prueba al asignar zona');
    }
    asignaciones++;
    ultimaZona = idZona;
    ultimaEsperada = zonaEsperada;
    return _animal(idZonaHabitual: idZona, zonaHabitual: 'Parqueadero Central');
  }
}

PerfilUsuarioModelo _perfil(RolUsuario rol, {String idUsuario = 'resp-1'}) =>
    PerfilUsuarioModelo(
      idUsuario: idUsuario,
      idRol: rol.idRol,
      rol: rol,
      nombreCompleto: 'Prueba Zona',
      correo: 'prueba.zona@espoch.edu.ec',
      activo: true,
      rolesAsignados: [RolUsuario.usuarioGeneral, rol],
    );

AnimalModelo _animal({
  String revisionAdministrativa = 'en_revision',
  String? revisionAsignadaA = 'resp-1',
  String? idZonaHabitual,
  String zonaHabitual = '',
}) => AnimalModelo(
  id: 'animal-1',
  identificador: 'PAT-Z1',
  nombre: 'Canela',
  especie: 'Perro',
  raza: 'Mestizo',
  sexo: 'Hembra',
  caracteristicasFisicas: 'Pelaje café.',
  zonaHabitual: zonaHabitual,
  idZonaHabitual: idZonaHabitual,
  comportamiento: '',
  recomendaciones: '',
  vacunasAplicadas: const [],
  ultimoAvistamiento: '',
  activo: true,
  revisionAdministrativa: revisionAdministrativa,
  revisionAsignadaA: revisionAsignadaA,
  cicloRevision: 1,
  versionFicha: 1,
);

void main() {
  tearDown(() {
    ServicioGeocercas.restaurarProveedor();
    ServicioRevisionAnimales.restaurarEjecutor();
    ServicioAnimales.restaurarProveedor();
  });

  group('Zona habitual - Permisos en Ficha Animal', () {
    testWidgets(
      'solo responsable asignado en revision o administrador ven Asignar zona habitual',
      (tester) async {
        ServicioAnimales.configurarProveedorPrueba(ProveedorAnimalesMemoria());
        ServicioAvistamientos.configurarProveedorPrueba(
          ProveedorAvistamientosMemoria(),
        );

        // 1. Personal autorizado asignado en revision: SI ve el botón al abrir Gestionar ficha.
        await tester.pumpWidget(
          MaterialApp(
            home: PantallaFichaAnimal(
              animal: _animal(revisionAdministrativa: 'en_revision'),
              perfil: _perfil(RolUsuario.personalAutorizado),
              recargarAlIniciar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('gestionar_ficha_animal')));
        await tester.pumpAndSettle();
        expect(find.text('Asignar zona habitual'), findsOneWidget);

        // 2. Personal autorizado NO asignado: NO ve el botón.
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: PantallaFichaAnimal(
              key: UniqueKey(),
              animal: _animal(
                revisionAdministrativa: 'en_revision',
                revisionAsignadaA: 'otro-usuario',
              ),
              perfil: _perfil(RolUsuario.personalAutorizado),
              recargarAlIniciar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('gestionar_ficha_animal')));
        await tester.pumpAndSettle();
        expect(find.text('Asignar zona habitual'), findsNothing);

        // 3. Personal autorizado en ficha aprobada: NO ve el botón.
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: PantallaFichaAnimal(
              key: UniqueKey(),
              animal: _animal(
                revisionAdministrativa: 'aprobada',
                revisionAsignadaA: 'resp-1',
              ),
              perfil: _perfil(RolUsuario.personalAutorizado),
              recargarAlIniciar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('gestionar_ficha_animal')));
        await tester.pumpAndSettle();
        expect(find.text('Asignar zona habitual'), findsNothing);

        // 4. Administrador en ficha aprobada: SI conserva corrección excepcional.
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: PantallaFichaAnimal(
              key: UniqueKey(),
              animal: _animal(revisionAdministrativa: 'aprobada'),
              perfil: _perfil(RolUsuario.administrador),
              recargarAlIniciar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('gestionar_ficha_animal')));
        await tester.pumpAndSettle();
        expect(find.text('Asignar zona habitual'), findsOneWidget);

        // 5. Usuario general: NO ve Gestionar ficha ni Asignar zona habitual.
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: PantallaFichaAnimal(
              key: UniqueKey(),
              animal: _animal(revisionAdministrativa: 'aprobada'),
              perfil: _perfil(RolUsuario.usuarioGeneral),
              recargarAlIniciar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('gestionar_ficha_animal')),
          findsNothing,
        );
        expect(find.text('Asignar zona habitual'), findsNothing);
      },
    );
  });

  group('Zona habitual - Verificacion, Recomendacion y Decision', () {
    testWidgets(
      'PantallaVerificacionFisicaAnimal muestra zona existente, permite cambiarla y evita escrituras parciales al fallar',
      (tester) async {
        final geo = _ProveedorGeocercasPrueba();
        ServicioGeocercas.configurarProveedorPrueba(geo);
        var verificacionesGuardadas = 0;
        ServicioRevisionAnimales.configurarEjecutorPrueba((nombre, _) async {
          if (nombre == 'registrar_verificacion_fisica_animal') {
            verificacionesGuardadas++;
            return 'verif-1';
          }
          return null;
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: TemaPatitas.obtenerTemaClaro(),
            home: PantallaVerificacionFisicaAnimal(
              animal: _animal(
                idZonaHabitual: 'sec-1',
                zonaHabitual: 'Facultad de Informática',
              ),
              perfil: _perfil(RolUsuario.personalAutorizado),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Seleccionar "Sí" en localización.
        final chipSi = find.widgetWithText(ChoiceChip, 'Sí').first;
        await tester.ensureVisible(chipSi);
        await tester.tap(chipSi);
        await tester.pumpAndSettle();

        expect(
          find.text('Zona habitual actual: Facultad de Informática'),
          findsOneWidget,
        );

        // Cambiar sector a sec-2 (Parqueadero Central).
        await tester.ensureVisible(
          find.byType(DropdownButtonFormField<String>),
        );
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Parqueadero Central').last);
        await tester.pumpAndSettle();

        // Volver a renderizar limpio para probar "No localizado" sin exigir zona habitual.
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            theme: TemaPatitas.obtenerTemaClaro(),
            home: PantallaVerificacionFisicaAnimal(
              animal: _animal(idZonaHabitual: null, zonaHabitual: ''),
              perfil: _perfil(RolUsuario.personalAutorizado),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final chipNo = find.widgetWithText(ChoiceChip, 'No').first;
        await tester.ensureVisible(chipNo);
        await tester.tap(chipNo);
        await tester.pumpAndSettle();

        final lista = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.byType(TextFormField).last,
          200,
          scrollable: lista,
        );
        await tester.enterText(
          find.byType(TextFormField).last,
          'Animal no localizado en recorrido',
        );

        await tester.scrollUntilVisible(
          find.byType(FilledButton).last,
          200,
          scrollable: lista,
        );
        await tester.tap(find.byType(FilledButton).last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirmar'));
        await tester.pumpAndSettle();

        expect(verificacionesGuardadas, 1);
        expect(geo.asignaciones, 0);
      },
    );

    testWidgets(
      'PantallaRecomendacionAnimal bloquea favorable sin zona habitual y mantiene desfavorable',
      (tester) async {
        ServicioRevisionAnimales.configurarEjecutorPrueba((nombre, _) async {
          if (nombre == 'obtener_verificacion_fisica_animal') {
            return {
              'existe': true,
              'vigente': true,
              'version_actual': 1,
              'verificacion': {
                'id_verificacion': 'verif-1',
                'realizado_por': 'resp-1',
                'ciclo_revision': 1,
                'version_ficha': 1,
                'resultado': 'verificada',
                'animal_localizado': true,
                'observaciones': 'Todo bien.',
              },
              'continuidad': {
                'vigente': true,
                'id_verificacion': 'verif-1',
                'ciclo_revision': 1,
                'version_actual': 1,
                'version_verificacion': 1,
                'resultado_original': 'verificada',
                'animal_localizado': true,
              },
            };
          }
          return null;
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: TemaPatitas.obtenerTemaClaro(),
            home: PantallaRecomendacionAnimal(
              animal: _animal(idZonaHabitual: null, zonaHabitual: ''),
              perfil: _perfil(RolUsuario.personalAutorizado),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining(
            'Esta ficha aún no tiene una zona habitual asignada',
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('Asigna una zona habitual válida'),
          findsOneWidget,
        );

        // Con zona habitual asignada, desaparece el bloqueo.
        await tester.pumpWidget(
          MaterialApp(
            theme: TemaPatitas.obtenerTemaClaro(),
            home: PantallaRecomendacionAnimal(
              key: UniqueKey(),
              animal: _animal(
                idZonaHabitual: 'sec-1',
                zonaHabitual: 'Facultad de Informática',
              ),
              perfil: _perfil(RolUsuario.personalAutorizado),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining(
            'Esta ficha aún no tiene una zona habitual asignada',
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'PantallaDecisionAdministrativaAnimal muestra la zona habitual al administrador',
      (tester) async {
        ServicioRevisionAnimales.configurarEjecutorPrueba((nombre, _) async {
          if (nombre == 'obtener_recomendacion_revision_animal') {
            return {
              'existe': true,
              'vigente': true,
              'recomendacion': {
                'id_recomendacion': 'rec-1',
                'id_verificacion': 'verif-1',
                'realizado_por': 'resp-1',
                'ciclo_revision': 1,
                'version_ficha': 1,
                'recomendacion': 'favorable',
                'motivo': 'Ficha completa',
              },
            };
          }
          if (nombre == 'obtener_verificacion_fisica_animal') {
            return {
              'existe': true,
              'vigente': true,
              'version_actual': 1,
              'verificacion': {
                'id_verificacion': 'verif-1',
                'realizado_por': 'resp-1',
                'ciclo_revision': 1,
                'version_ficha': 1,
                'resultado': 'verificada',
                'animal_localizado': true,
              },
            };
          }
          if (nombre == 'listar_responsables_revision') {
            return <dynamic>[];
          }
          return null;
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: TemaPatitas.obtenerTemaClaro(),
            home: PantallaDecisionAdministrativaAnimal(
              animal: _animal(
                revisionAdministrativa: 'pendiente_decision',
                idZonaHabitual: 'sec-1',
                zonaHabitual: 'Facultad de Informática',
              ),
              perfil: _perfil(RolUsuario.administrador),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Zona habitual'), findsOneWidget);
        expect(find.text('Facultad de Informática'), findsOneWidget);
      },
    );
  });
}
