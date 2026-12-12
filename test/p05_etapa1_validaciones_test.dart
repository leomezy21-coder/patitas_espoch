import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'soporte/navegacion_ficha_prueba.dart';

import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/avistamiento_modelo.dart';
import 'package:patitas_espoch/modelos/incidencia_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_evaluar_animal.dart';
import 'package:patitas_espoch/pantallas/pantalla_ficha_animal.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_autenticacion.dart';
import 'package:patitas_espoch/servicios/servicio_avistamientos.dart';
import 'package:patitas_espoch/servicios/servicio_gobernanza.dart';
import 'package:patitas_espoch/tema/tema_patitas.dart';

import 'soporte/proveedor_animales_memoria.dart';
import 'soporte/proveedor_avistamientos_memoria.dart';

class _ProveedorAuthP05 extends Fake implements ProveedorAutenticacion {
  int registros = 0;
  int recuperaciones = 0;
  String? ultimoNombre;

  @override
  Future<ResultadoAutenticacion> registrarUsuario({
    required String nombreCompleto,
    required String correo,
    required String contrasena,
  }) async {
    registros++;
    ultimoNombre = nombreCompleto;
    return const ResultadoAutenticacion(
      exito: true,
      requiereConfirmacionCorreo: true,
      mensaje: 'Registrado.',
    );
  }

  @override
  Future<ResultadoAutenticacion> solicitarRecuperacionContrasena({
    required String correo,
  }) async {
    recuperaciones++;
    return const ResultadoAutenticacion(exito: true, mensaje: 'Enviado.');
  }
}

PerfilUsuarioModelo _perfil(RolUsuario rol) => PerfilUsuarioModelo(
  idUsuario: '11111111-1111-4111-8111-111111111111',
  idRol: rol.idRol,
  rol: rol,
  nombreCompleto: 'Usuario P05',
  correo: 'usuario.p05@espoch.edu.ec',
  activo: true,
  rolesAsignados: [RolUsuario.usuarioGeneral, rol],
);

AnimalModelo _animal({
  bool activo = true,
  String revisionAdministrativa = 'pendiente',
}) => AnimalModelo(
  id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  identificador: 'PAT-aaaaaaaa',
  nombre: 'Canela',
  especie: 'Perro',
  raza: 'Mestizo',
  sexo: 'Hembra',
  caracteristicasFisicas: 'Pelaje café claro.',
  zonaHabitual: 'Campus Matriz',
  comportamiento: '',
  recomendaciones: '',
  vacunasAplicadas: const [],
  ultimoAvistamiento: '',
  activo: activo,
  revisionAdministrativa: revisionAdministrativa,
);

void main() {
  tearDown(() {
    ServicioAutenticacion.restablecerProveedor();
  });

  group('P05 Etapa 1 - Usuarios y Gobernanza', () {
    test(
      'valida dominio @espoch.edu.ec completo en recuperacion y registro',
      () async {
        final proveedor = _ProveedorAuthP05();
        ServicioAutenticacion.configurarProveedorPrueba(proveedor);

        for (final invalido in [
          '@espoch.edu.ec',
          'a b@espoch.edu.ec',
          'otro@gmail.com',
          '',
        ]) {
          final rec =
              await ServicioAutenticacion.solicitarRecuperacionContrasena(
                correo: invalido,
              );
          expect(rec.exito, isFalse);

          final reg = await ServicioAutenticacion.registrarUsuario(
            nombreCompleto: 'Nombre Válido',
            correo: invalido,
            contrasena: 'Password1!',
          );
          expect(reg.exito, isFalse);
        }

        expect(proveedor.recuperaciones, 0);
        expect(proveedor.registros, 0);

        final ok = await ServicioAutenticacion.solicitarRecuperacionContrasena(
          correo: 'usuario@espoch.edu.ec',
        );
        expect(ok.exito, isTrue);
        expect(proveedor.recuperaciones, 1);
      },
    );

    test('evita truncamiento silencioso de nombreCompleto y respeta limite 5..150 runas', () async {
      final proveedor = _ProveedorAuthP05();
      ServicioAutenticacion.configurarProveedorPrueba(proveedor);

      final corto = await ServicioAutenticacion.registrarUsuario(
        nombreCompleto: 'Ana',
        correo: 'ana@espoch.edu.ec',
        contrasena: 'Password1!',
      );
      expect(corto.exito, isFalse);

      final largo = await ServicioAutenticacion.registrarUsuario(
        nombreCompleto: 'A' * 151,
        correo: 'ana@espoch.edu.ec',
        contrasena: 'Password1!',
      );
      expect(largo.exito, isFalse);
      expect(proveedor.registros, 0);

      // 150 emojis (300 UTF-16 code units, 150 runes) deben aceptarse sin truncar.
      final conEmojis150 = '🐾' * 150;
      final ok = await ServicioAutenticacion.registrarUsuario(
        nombreCompleto: conEmojis150,
        correo: 'ana@espoch.edu.ec',
        contrasena: 'Password1!',
      );
      expect(ok.exito, isTrue);
      expect(proveedor.ultimoNombre, conEmojis150);
    });

    test(
      'gobernanza valida UUIDs, normaliza NUL y mapea FormatException',
      () async {
        var llamadas = 0;
        final servicio = ServicioGobernanza(
          invocar: (_, _) async {
            llamadas++;
            return 'ok';
          },
        );

        await expectLater(
          servicio.crear(
            afectado: 'no-es-uuid',
            tipo: 'nombramiento',
            motivo: 'Motivo válido',
          ),
          throwsFormatException,
        );
        await expectLater(servicio.oponerse('123'), throwsFormatException);
        await expectLater(
          servicio.votar('123', 'a_favor'),
          throwsFormatException,
        );
        await expectLater(
          servicio.ejecutarIndividual(
            idOperacion: 'invalido',
            afectado: '11111111-1111-4111-8111-111111111111',
            tipo: 'renuncia',
            motivo: 'Motivo válido',
            contrasena: 'Password1!',
          ),
          throwsFormatException,
        );

        expect(llamadas, 0);
        expect(ServicioGobernanza.normalizarMotivo('\u0000   '), isEmpty);
        expect(
          ServicioGobernanza.mensajeError(
            const FormatException('Solicitud inválida'),
          ),
          contains('no son válidos'),
        );
      },
    );
  });

  group('P05 Etapa 1 - Animales', () {
    testWidgets(
      'PantallaEvaluarAnimal conserva estado rechazada en revision administrativa',
      (tester) async {
        ServicioAnimales.configurarProveedorPrueba(ProveedorAnimalesMemoria());
        final rechazado = _animal(revisionAdministrativa: 'rechazada');

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: TemaPatitas.colorNaranjaPrimario,
              ),
            ),
            home: PantallaEvaluarAnimal(
              animal: rechazado,
              tipo: TipoEvaluacionAnimal.revision,
            ),
          ),
        );

        expect(find.text('Rechazar registro'), findsOneWidget);
        expect(find.text('Aprobar registro'), findsNothing);
      },
    );

    testWidgets(
      'Ficha archivada oculta edicion/evaluacion y conserva desarchivar/eliminar',
      (tester) async {
        ServicioAnimales.configurarProveedorPrueba(ProveedorAnimalesMemoria());
        ServicioAvistamientos.configurarProveedorPrueba(
          ProveedorAvistamientosMemoria(),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: PantallaFichaAnimal(
              animal: _animal(activo: false),
              perfil: _perfil(RolUsuario.administrador),
              recargarAlIniciar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await abrirGestionFicha(tester);
        expect(find.text('Asignar zona habitual'), findsNothing);
        expect(find.text('Revisar registro básico'), findsNothing);
        expect(find.byKey(const ValueKey('gestion_sanitaria')), findsNothing);
        expect(find.byKey(const ValueKey('gestion_conductual')), findsNothing);
        expect(
          find.byKey(const ValueKey('boton_desarchivar_ficha')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('boton_eliminar_ficha')),
          findsOneWidget,
        );
      },
    );

    test('AnimalModelo.desdeSupabase preserva null cuando url_fotografia es null o vacia', () {
      final base = {
        'id_animal': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        'identificador': 'PAT-aaaaaaaa',
        'nombre': 'Canela',
        'especie': 'Perro',
        'activo': true,
      };

      final conNull = AnimalModelo.desdeSupabase({
        ...base,
        'url_fotografia': null,
      });
      final conVacio = AnimalModelo.desdeSupabase({
        ...base,
        'url_fotografia': '   ',
      });
      final conUrl = AnimalModelo.desdeSupabase({
        ...base,
        'url_fotografia':
            'https://res.cloudinary.com/demo/image/upload/v1/foto.jpg',
      });

      expect(conNull.urlFotografia, isNull);
      expect(conVacio.urlFotografia, isNull);
      expect(
        conUrl.urlFotografia,
        'https://res.cloudinary.com/demo/image/upload/v1/foto.jpg',
      );
    });
  });

  group('P05 Etapa 1 - Avistamientos e Incidencias', () {
    test('AvistamientoModelo.desdeMapa controla tipos invalidos con FormatException y acota precision', () {
      final base = {
        'id_avistamiento': 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'id_animal': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        'latitud': -1.6544,
        'longitud': -78.6799,
        'fecha_avistamiento': '2026-12-09T12:00:00Z',
      };

      expect(
        () => AvistamientoModelo.desdeMapa({...base, 'latitud': 'invalido'}),
        throwsFormatException,
      );
      expect(
        () => AvistamientoModelo.desdeMapa({...base, 'id_usuario': 123}),
        throwsFormatException,
      );
      expect(
        () => AvistamientoModelo.desdeMapa({...base, 'precision_gps_m': '10'}),
        throwsFormatException,
      );

      expect(
        () =>
            AvistamientoModelo.desdeMapa({...base, 'precision_gps_m': 100001}),
        throwsFormatException,
      );
      expect(
        () => AvistamientoModelo.desdeMapa({...base, 'precision_gps_m': -1}),
        throwsFormatException,
      );

      final precisionValida = AvistamientoModelo.desdeMapa({
        ...base,
        'precision_gps_m': 15.5,
      });
      expect(precisionValida.precisionMetros, 15.5);
    });

    test('SolicitudRegistroIncidencia rechaza coordenadas (0.0, 0.0) o incompletas', () {
      const base = SolicitudRegistroIncidencia(
        idIncidencia: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
        idAnimal: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        tipo: TipoIncidencia.herido,
        descripcion: 'Animal con pata lastimada.',
        latitud: 0.0,
        longitud: 0.0,
      );
      expect(base.coordenadasValidas, isFalse);

      const incompleta = SolicitudRegistroIncidencia(
        idIncidencia: 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
        idAnimal: 'aaaaaaaa-aaaa-4ccc-8ccc-aaaaaaaaaaaa',
        tipo: TipoIncidencia.herido,
        descripcion: 'Animal con pata lastimada.',
        latitud: -1.6544,
        longitud: null,
      );
      expect(incompleta.coordenadasValidas, isFalse);
    });
  });
}
