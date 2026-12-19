import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'soporte/navegacion_ficha_prueba.dart';

import 'package:patitas_espoch/componentes/placa_qr_patitas.dart';
import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_escanear_qr.dart';
import 'package:patitas_espoch/pantallas/pantalla_registro_incidencia.dart';
import 'package:patitas_espoch/pantallas/pantalla_ficha_animal.dart';
import 'package:patitas_espoch/pantallas/vista_inicio_comunidad.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_avistamientos.dart';
import 'package:patitas_espoch/servicios/servicio_qr_animales.dart';

import 'soporte/proveedor_animales_memoria.dart';
import 'soporte/proveedor_avistamientos_memoria.dart';

final Uint8List _pngPruebaValido = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

// Las pruebas del proveedor/caché usan un generador determinista; la placa
// real tiene una prueba separada de rasterización fuera del reloj simulado.
Future<Uint8List> _generarPlacaSimulada({
  required Uint8List qr,
  required String nombre,
  required String? urlFotografia,
}) async => qr;

const String _uuidAnimalPrueba = '11111111-2222-4333-8444-555555555555';

// QR reales generados fuera de la red para el UUID de prueba y otro UUID.
final _qrRealA = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAUgAAAFIAQAAAAAab1qeAAACG0lEQVR4nO2a3a4bIQyEv6ny/q88'
  'vfAPpOqRshfbwJZE2rBhJMzI4LFB5sPPr0+BB3mQB3mQ/wXyBaBoWxYQD5BHz02jPw/5AoIvBLKS'
  'Rzn+rJ5v27kZUhKAZYOEEUijZxE790Iaa3ik7B+Rd4z+CORrfkkWhQw4fu4c/XnI5NP5VEQjcsV3'
  'z02jPw8ZfOYWKWP1F6t7bhr9eUi955sK0fS3JHSXGS3gnxqLe9o4lU0d/Xl9vQ+dGVEJY534fhlZ'
  '8SipdOl4Qt+Hvx49/zHyBbTqRJFxyjK59KnnLjNagM9JHDWdimxe1LrfZUZLxHcFa0pfnaWnjn9e'
  'RUoYIi2SLWzcKXymnQvYuQEy9k+g63Ri1vNk+9t27oZU1evUOqnqoL5/9OcgRz05JbwlI7oO2inn'
  'LjNaIR6pvDGZHVl7Oem37dwM6ax2Ok86HBGJdttF7FweWfl7+uS01pNeVRl0lxktwCfKgw6c8r3o'
  'nSpNu8xoBT5jUbs3y9hLy1c5eukqUuO0SJERxRZg++ily/E9NGc0nSXlKjlRCfwuM1qAz37Bc0Mn'
  'Hl1Gvt0PgTqQ63NjN8m7zGgBPrs634zKQqPjrPdPP1mf1yTc88BoUKoF7NwTGeHclXcau47jlrJz'
  'XeTb/RCnT5qU9FEVPfrzMp8jymcY6kDUlxZ3mdECeqnvf8beqXEA7zyb+7qduyD/uB/yj0c/yIM8'
  'yIPcF/kbXirsm2aXY3oAAAAASUVORK5CYII=',
);
final _qrRealB = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAUgAAAFIAQAAAAAab1qeAAACDklEQVR4nO2aUW/DMAiE76b+/798'
  'ezhwnEqTkkhtcEZf1s6fZILAHDgUDn5+joJNNtlkk/+CfAEA/V2gKAoUAYjaVu62cxXyBcD+AgFB'
  '9q5AUNPK3XauQtqf9iUI0XEJAGJ4VwXsXJMUBBEgqHTr93Z/HklQECCCeHNoJTvLk5J9RxCR407+'
  'sVLDzvKkz88o4xDFqO4RnhzkKk9UwJ9TXo/wnMr753Z/HukgjIhExGOcnJHxXd/P6yVZyVt6pn/h'
  'CA0lusoTFYhPcHjRTVHqzuiQdL+d65EUtDnXQlTYNFMVOxcgCZAgHYuybLKut1OL2LkAGfnuJHdk'
  'juqU3lSfn4fJWWTOrs0FJbPME5UhRYDMPgkZpPmvMnbWJ+U5iAdKsGclkLFYxc5lyIhFT5I9UiYB'
  'iRDZ9ehsPUqhmZIzzs5RrO63cxVy6Eu+lSOEThJbz18gKTixmRMRAY5XdXye1/MYzZA8TZ7UPPv8'
  'vEJS0cBHdPrKg+6YCtlZmsz7uOjcd5O7mN31vO7K/HMMk7DdcG595+12rkLu7txSIjnlt76z+/fD'
  '5N/9O5CHaZ+fZ8/PcXput0bzVcfHdn8sGZoob4xyEBpd56d3fxD52v3SlOWKG6VskFZ5okr+jKGd'
  '/3o2MnJ+lScq4c+c0ymG8eNFMLb+PEXu6nveb06vhvR8/hz59hLdl3dvsskmm1yX/AVQIfCPSMWn'
  'QAAAAABJRU5ErkJggg==',
);

class _ProveedorQrDiferido implements ProveedorImagenQr {
  final solicitudes = <Completer<Uint8List>>[];

  @override
  Future<Uint8List> descargarImagenQr(Uri url) {
    final respuesta = Completer<Uint8List>();
    solicitudes.add(respuesta);
    return respuesta.future;
  }
}

class _ProveedorImagenQrMemoria implements ProveedorImagenQr {
  int solicitudes = 0;
  Uri? ultimaUrl;
  ExcepcionQrAnimal? errorSimulado;
  Uint8List bytesRespuesta = _pngPruebaValido;

  @override
  Future<Uint8List> descargarImagenQr(Uri url) async {
    solicitudes++;
    ultimaUrl = url;
    if (errorSimulado != null) {
      throw errorSimulado!;
    }
    return bytesRespuesta;
  }
}

class _ControladorCamaraQrFalso implements ControladorCamaraQr {
  int inicios = 0;
  int detenciones = 0;
  bool liberado = false;
  Object? errorAlIniciar;

  @override
  bool camaraActiva = false;

  @override
  bool linternaActiva = false;

  ValueChanged<String>? _alDetectar;
  void Function(String mensaje, {required bool permisoDenegado})? _alError;

  @override
  Future<void> iniciar() async {
    inicios++;
    if (errorAlIniciar != null) {
      camaraActiva = false;
      throw errorAlIniciar!;
    }
    camaraActiva = true;
  }

  @override
  Future<void> detener() async {
    detenciones++;
    camaraActiva = false;
    linternaActiva = false;
  }

  @override
  Future<void> alternarLinterna() async {
    if (!camaraActiva) return;
    linternaActiva = !linternaActiva;
  }

  @override
  Future<void> cambiarCamara() async {}

  @override
  void dispose() {
    liberado = true;
    camaraActiva = false;
  }

  void emitirDeteccion(String codigo) {
    _alDetectar?.call(codigo);
  }

  void emitirErrorVista(String mensaje, {required bool permisoDenegado}) {
    _alError?.call(mensaje, permisoDenegado: permisoDenegado);
  }

  @override
  Widget construirVista({
    required ValueChanged<String> alDetectarCodigo,
    required void Function(String mensaje, {required bool permisoDenegado})
    alErrorCamara,
  }) {
    _alDetectar = alDetectarCodigo;
    _alError = alErrorCamara;
    return const SizedBox.expand(key: ValueKey('vista_camara_falsa_qr'));
  }
}

class _ProveedorAnimalesContador extends ProveedorAnimalesMemoria {
  int consultasObtener = 0;
  Completer<void>? esperaConsulta;

  @override
  Future<AnimalModelo> obtener(String idAnimal) async {
    consultasObtener++;
    final espera = esperaConsulta;
    if (espera != null) await espera.future;
    return super.obtener(idAnimal);
  }
}

AnimalModelo _crearAnimalConUuid({
  String id = _uuidAnimalPrueba,
  String nombre = 'Canela',
  String vacunas = 'favorable',
}) {
  return AnimalModelo.desdeSupabase(<String, dynamic>{
    'id_animal': id,
    'identificador': 'PAT-$id',
    'nombre': nombre,
    'especie': 'Perro',
    'raza': 'Mestizo',
    'sexo': 'Hembra',
    'descripcion': 'Pelaje dorado con collar verde',
    'ubicacion': 'Facultad de Informática y Electrónica',
    'activo': true,
    'revision_administrativa': 'aprobada',
    'estado_vacunacion': vacunas,
    'estado_comportamiento': 'favorable',
    'estado_general': 'seguro',
    'comportamiento': 'Sociable y tranquila',
    'recomendaciones': 'Acercarse con calma',
    'vacunaciones': <Map<String, dynamic>>[
      <String, dynamic>{
        'nombre': 'Antirrábica',
        'fecha_aplicacion': '2026-09-15',
      },
    ],
  });
}

PerfilUsuarioModelo _crearPerfil(RolUsuario rol) {
  return PerfilUsuarioModelo(
    idUsuario: '99999999-9999-4999-8999-999999999999',
    idRol: rol.idRol,
    rol: rol,
    nombreCompleto: 'Integrante Prueba',
    correo: 'integrante@espoch.edu.ec',
    activo: true,
  );
}

void main() {
  late _ProveedorImagenQrMemoria proveedorQr;
  late _ProveedorAnimalesContador proveedorAnimales;

  setUp(() {
    proveedorQr = _ProveedorImagenQrMemoria();
    proveedorAnimales = _ProveedorAnimalesContador();
    ServicioQrAnimales.configurarProveedorPrueba(proveedorQr);
    ServicioAnimales.configurarProveedorPrueba(proveedorAnimales);
    ServicioAvistamientos.configurarProveedorPrueba(
      ProveedorAvistamientosMemoria(),
    );
    PantallaEscanearQr.configurarControladorCamaraPrueba(
      _ControladorCamaraQrFalso.new,
    );
  });

  tearDown(() {
    PantallaEscanearQr.restaurarControladorCamara();
    ServicioQrAnimales.restaurarProveedor();
    ServicioAnimales.restaurarProveedor();
    ServicioAvistamientos.restaurarProveedor();
  });

  group('Generación y validación estricta de códigos QR (RF-07)', () {
    test('Genera contenido inequívoco desde el UUID inmutable sin datos sensibles ni sanitarios', () {
      final animalOriginal = _crearAnimalConUuid(nombre: 'Canela');
      final animalRenombrado = _crearAnimalConUuid(
        nombre: 'Canela Rebautizada',
        vacunas: 'desfavorable',
      );

      final contenidoOriginal = ServicioQrAnimales.construirContenidoQrAnimal(
        animalOriginal.id,
      );
      final contenidoRenombrado = ServicioQrAnimales.construirContenidoQrAnimal(
        animalRenombrado.id,
      );

      expect(contenidoOriginal, 'patitas-espoch://animal/$_uuidAnimalPrueba');
      expect(contenidoRenombrado, contenidoOriginal);
      expect(contenidoOriginal.contains('Canela'), isFalse);
      expect(contenidoOriginal.contains('@'), isFalse);
      expect(contenidoOriginal.contains('token'), isFalse);
      expect(contenidoOriginal.contains('Antirrábica'), isFalse);

      final urlQuickChart = ServicioQrAnimales.construirUrlQuickChartQr(
        animalOriginal.id,
      );
      expect(urlQuickChart.scheme, 'https');
      expect(urlQuickChart.host, 'quickchart.io');
      expect(urlQuickChart.path, '/qr');
      expect(urlQuickChart.queryParameters['text'], contenidoOriginal);
      expect(urlQuickChart.queryParameters['dark'], '000000');
      expect(urlQuickChart.queryParameters['light'], 'ffffff');
      expect(urlQuickChart.queryParameters['format'], 'png');
      expect(urlQuickChart.queryParameters['margin'], '2');
    });

    test('Valida estrictamente códigos QR válidos y rechaza enlaces web, recuperación y formatos ajenos', () {
      final valido = ServicioQrAnimales.validarCodigoQrAnimal(
        '  PATITAS-ESPOCH://ANIMAL/${_uuidAnimalPrueba.toUpperCase()}  ',
      );
      expect(valido.esValido, isTrue);
      expect(valido.idAnimal, _uuidAnimalPrueba);
      expect(
        valido.contenidoCanonico,
        'patitas-espoch://animal/$_uuidAnimalPrueba',
      );

      final vacio = ServicioQrAnimales.validarCodigoQrAnimal('   ');
      expect(vacio.esValido, isFalse);
      expect(vacio.motivoRechazo, MotivoRechazoQr.vacio);

      final enlaceWeb = ServicioQrAnimales.validarCodigoQrAnimal(
        'https://espoch.edu.ec/animal/$_uuidAnimalPrueba',
      );
      expect(enlaceWeb.esValido, isFalse);
      expect(enlaceWeb.motivoRechazo, MotivoRechazoQr.enlaceExternoNoPermitido);

      final enlaceRecuperacion = ServicioQrAnimales.validarCodigoQrAnimal(
        'patitasespoch://restablecer?code=abc123',
      );
      expect(enlaceRecuperacion.esValido, isFalse);
      expect(
        enlaceRecuperacion.motivoRechazo,
        MotivoRechazoQr.enlaceRecuperacionNoValido,
      );

      final esquemaAjeno = ServicioQrAnimales.validarCodigoQrAnimal(
        'otro-sistema://animal/$_uuidAnimalPrueba',
      );
      expect(esquemaAjeno.esValido, isFalse);
      expect(esquemaAjeno.motivoRechazo, MotivoRechazoQr.formatoAjeno);

      final uuidMalformado = ServicioQrAnimales.validarCodigoQrAnimal(
        'patitas-espoch://animal/no-es-un-uuid',
      );
      expect(uuidMalformado.esValido, isFalse);
      expect(uuidMalformado.motivoRechazo, MotivoRechazoQr.uuidInvalido);

      final conParametrosExtra = ServicioQrAnimales.validarCodigoQrAnimal(
        'patitas-espoch://animal/$_uuidAnimalPrueba?token=secreto',
      );
      expect(conParametrosExtra.esValido, isFalse);
      expect(conParametrosExtra.motivoRechazo, MotivoRechazoQr.uuidInvalido);
    });

    test('Valida la entrada manual de prueba admitiendo QR canónico, PAT-<UUID> o UUID sin abrir enlaces web', () {
      expect(
        ServicioQrAnimales.validarEntradaManualPrueba('PAT-$_uuidAnimalPrueba')
            .idAnimal,
        _uuidAnimalPrueba,
      );
      expect(
        ServicioQrAnimales.validarEntradaManualPrueba(_uuidAnimalPrueba)
            .idAnimal,
        _uuidAnimalPrueba,
      );
      expect(
        ServicioQrAnimales.validarEntradaManualPrueba(
          'https://sitio-externo.ejemplo/qr',
        ).esValido,
        isFalse,
      );
    });
  });

  group('Visualización, caché y administración del QR en la ficha', () {
    testWidgets(
      'Reutiliza la imagen QR en caché al reconstruir y distingue visualización general de administración por rol',
      (WidgetTester tester) async {
        final animal = _crearAnimalConUuid(nombre: 'Canela');
        proveedorAnimales.animales = <AnimalModelo>[animal];

        // 1. Usuario General: visualiza el QR pero NO el panel de administración
        await tester.pumpWidget(
          MaterialApp(
            home: PantallaFichaAnimal(
              animal: animal,
              generarPlacaQr: _generarPlacaSimulada,
              perfil: _crearPerfil(RolUsuario.usuarioGeneral),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await abrirPestanaFicha(tester, 'qr');

        expect(
          find.byKey(const ValueKey('contenedor_imagen_qr_animal')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('panel_administracion_qr')),
          findsNothing,
        );
        expect(proveedorQr.solicitudes, 1);

        // 2. Personal Autorizado: visualiza el QR pero NO el panel de administración, reutilizando la caché
        proveedorAnimales.animales = [
          _crearAnimalConUuid(nombre: 'Canela Actualizada'),
        ];
        await tester.pumpWidget(
          MaterialApp(
            home: PantallaFichaAnimal(
              key: const ValueKey('ficha_qr_personal'),
              animal: proveedorAnimales.animales.first,
              generarPlacaQr: _generarPlacaSimulada,
              perfil: _crearPerfil(RolUsuario.personalAutorizado),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await abrirPestanaFicha(tester, 'qr');

        expect(
          find.byKey(const ValueKey('contenedor_imagen_qr_animal')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('panel_administracion_qr')),
          findsNothing,
        );
        expect(proveedorQr.solicitudes, 1);

        // 3. Administrador: visualiza el QR y también el panel de administración del código QR
        proveedorAnimales.animales = [animal];
        await tester.pumpWidget(
          MaterialApp(
            home: PantallaFichaAnimal(
              animal: animal,
              generarPlacaQr: _generarPlacaSimulada,
              perfil: _crearPerfil(RolUsuario.administrador),
              key: const ValueKey('ficha_qr_admin'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await abrirPestanaFicha(tester, 'qr');

        expect(
          find.byKey(const ValueKey('panel_administracion_qr')),
          findsOneWidget,
        );
        expect(
          find.text('patitas-espoch://animal/$_uuidAnimalPrueba'),
          findsOneWidget,
        );
        expect(proveedorQr.solicitudes, 1);
      },
    );

    testWidgets(
      'Muestra error ante límite o desconexión de QuickChart y permite reintento controlado',
      (WidgetTester tester) async {
        final animal = _crearAnimalConUuid();
        proveedorAnimales.animales = <AnimalModelo>[animal];
        proveedorQr.errorSimulado = const ExcepcionQrAnimal(
          'El servicio QuickChart alcanzó temporalmente su límite de solicitudes.',
          esLimiteProveedor: true,
        );

        await tester.pumpWidget(
          MaterialApp(
            home: PantallaFichaAnimal(
              animal: animal,
              generarPlacaQr: _generarPlacaSimulada,
              perfil: _crearPerfil(RolUsuario.usuarioGeneral),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await abrirPestanaFicha(tester, 'qr');

        expect(
          find.byKey(const ValueKey('estado_error_qr_animal')),
          findsOneWidget,
        );
        expect(find.textContaining('límite de solicitudes'), findsOneWidget);
        expect(proveedorQr.solicitudes, 1);

        // Al restablecer el proveedor y pulsar Reintentar, obtiene y muestra el QR
        proveedorQr.errorSimulado = null;
        final botonReintentar = find.byKey(
          const ValueKey('reintentar_qr_animal'),
        );
        await tester.ensureVisible(botonReintentar);
        await tester.tap(botonReintentar);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('contenedor_imagen_qr_animal')),
          findsOneWidget,
        );
        expect(proveedorQr.solicitudes, 2);
      },
    );
  });

  group('Regresiones del QR y de la placa personalizada', () {
    test('No almacena un PNG truncado con firma válida', () async {
      proveedorQr.bytesRespuesta = Uint8List.fromList(
        _qrRealA.take(32).toList(),
      );
      await expectLater(
        ServicioQrAnimales.obtenerImagenQr(_uuidAnimalPrueba),
        throwsA(isA<ExcepcionQrAnimal>()),
      );
      expect(
        ServicioQrAnimales.obtenerImagenEnCache(_uuidAnimalPrueba),
        isNull,
      );
      proveedorQr.bytesRespuesta = _qrRealA;
      expect(
        await ServicioQrAnimales.obtenerImagenQr(_uuidAnimalPrueba),
        same(_qrRealA),
      );
    });

    test('Recargas simultáneas comparten una solicitud y limpiar caché invalida respuestas antiguas', () async {
      final diferido = _ProveedorQrDiferido();
      ServicioQrAnimales.configurarProveedorPrueba(diferido);
      final antigua = ServicioQrAnimales.obtenerImagenQr(_uuidAnimalPrueba);
      final duplicada = ServicioQrAnimales.obtenerImagenQr(
        _uuidAnimalPrueba,
        forzarRecarga: true,
      );
      expect(identical(antigua, duplicada), isTrue);
      expect(diferido.solicitudes, hasLength(1));
      ServicioQrAnimales.limpiarCache();
      final nueva = ServicioQrAnimales.obtenerImagenQr(_uuidAnimalPrueba);
      expect(diferido.solicitudes, hasLength(2));
      diferido.solicitudes[1].complete(_qrRealA);
      await nueva;
      diferido.solicitudes[0].complete(_pngPruebaValido);
      await antigua;
      expect(
        ServicioQrAnimales.obtenerImagenEnCache(_uuidAnimalPrueba),
        same(_qrRealA),
      );
    });

    testWidgets(
      'Una respuesta QR anterior no reemplaza la imagen de otro animal',
      (tester) async {
        final diferido = _ProveedorQrDiferido();
        ServicioQrAnimales.configurarProveedorPrueba(diferido);
        Widget tarjeta(AnimalModelo animal) => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TarjetaQrAnimalPatitas(
                animal: animal,
                generarPlacaQr: _generarPlacaSimulada,
              ),
            ),
          ),
        );
        await tester.pumpWidget(tarjeta(_crearAnimalConUuid()));
        await tester.pump();
        await tester.pumpWidget(
          tarjeta(
            _crearAnimalConUuid(
              id: 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee',
              nombre: 'Luna',
            ),
          ),
        );
        await tester.pump();
        expect(diferido.solicitudes, hasLength(2));
        diferido.solicitudes[1].complete(_qrRealB);
        await tester.pumpAndSettle();
        diferido.solicitudes[0].complete(_qrRealA);
        await tester.pumpAndSettle();
        final imagen = tester.widget<Image>(
          find.byKey(const ValueKey('imagen_qr_animal')),
        );
        expect((imagen.image as MemoryImage).bytes, same(_qrRealB));
      },
    );

    testWidgets(
      'La placa real genera PNG de 1080 por 1600 con logo y sin foto',
      (tester) async {
        final placa = await tester.runAsync(
          () => PlacaQrPatitas.generar(
            qr: _qrRealA,
            nombre: 'Canela',
            urlFotografia: null,
          ),
        );
        expect(placa, isNotNull);
        final bytes = placa!;
        expect(ServicioQrAnimales.esImagenPngValida(bytes), isTrue);
        final cabecera = ByteData.sublistView(bytes);
        expect(cabecera.getUint32(16), 1080);
        expect(cabecera.getUint32(20), 1600);
      },
    );

    testWidgets(
      'Descarga la misma imagen que la vista previa y exige administrador activo',
      (tester) async {
        proveedorQr.bytesRespuesta = _qrRealA;
        final animal = _crearAnimalConUuid();
        final guardados = <Uint8List>[];
        final nombres = <String>[];
        var generaciones = 0;
        Future<Uint8List> generar({
          required Uint8List qr,
          required String nombre,
          required String? urlFotografia,
        }) async {
          generaciones++;
          expect(qr, same(_qrRealA));
          expect(nombre, animal.nombre);
          return Uint8List.fromList(
            qr,
          ); // Doble de la composición, con identidad propia.
        }

        Future<String?> guardar(String nombre, Uint8List bytes) async {
          nombres.add(nombre);
          guardados.add(bytes);
          return nombre;
        }

        Future<void> montar(RolUsuario rol, {bool activo = true}) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: TarjetaQrAnimalPatitas(
                    animal: animal,
                    perfil: PerfilUsuarioModelo(
                      idUsuario: '11111111-1111-4111-8111-111111111111',
                      idRol: rol.idRol,
                      rol: rol,
                      nombreCompleto: 'Prueba QR',
                      correo: 'prueba@espoch.edu.ec',
                      activo: activo,
                    ),
                    generarPlacaQr: generar,
                    guardarPlacaQr: guardar,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        final descarga = find.byKey(const ValueKey('descargar_qr_admin'));
        for (final rol in [
          RolUsuario.usuarioGeneral,
          RolUsuario.personalAutorizado,
        ]) {
          await montar(rol);
          expect(descarga, findsNothing);
        }
        await montar(RolUsuario.administrador, activo: false);
        expect(descarga, findsNothing);
        await montar(RolUsuario.administrador);
        expect(descarga, findsOneWidget);
        final imagen = tester.widget<Image>(
          find.byKey(const ValueKey('imagen_qr_animal')),
        );
        final bytesVista = (imagen.image as MemoryImage).bytes;
        await tester.ensureVisible(descarga);
        await tester.tap(descarga);
        await tester.pumpAndSettle();
        expect(guardados, hasLength(1));
        expect(guardados.single, same(bytesVista));
        expect(nombres.single, 'Patitas_ESPOCH_Canela_11111111_Placa_QR.png');
        expect(generaciones, 1);
        expect(proveedorQr.solicitudes, 1);
      },
    );
  });

  testWidgets(
    'El QR devuelve la ficha al mismo formulario sin abrir el detalle ni capturar GPS',
    (tester) async {
      final animal = _crearAnimalConUuid(nombre: 'Max');
      proveedorAnimales.animales = [animal];
      final camara = _ControladorCamaraQrFalso();
      PantallaEscanearQr.configurarControladorCamaraPrueba(() => camara);
      await tester.pumpWidget(
        MaterialApp(
          home: PantallaRegistroIncidencia(
            perfil: _crearPerfil(RolUsuario.usuarioGeneral),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final boton = find.byKey(const Key('incidencia_qr'));
      await tester.ensureVisible(boton);
      await tester.tap(boton);
      await tester.pumpAndSettle();
      final codigo = ServicioQrAnimales.construirContenidoQrAnimal(animal.id);
      camara.emitirDeteccion(codigo);
      camara.emitirDeteccion(codigo);
      await tester.pumpAndSettle();
      expect(find.byType(PantallaFichaAnimal), findsNothing);
      expect(find.byType(PantallaRegistroIncidencia), findsOneWidget);
      expect(find.text('Max · PAT-${animal.id}'), findsOneWidget);
      expect(find.text('Ubicación no adjuntada.'), findsOneWidget);
      expect(proveedorAnimales.consultasObtener, 1);
      expect(tester.takeException(), isNull);
    },
  );

  group('Escaneo de QR, bloqueo de duplicados y resolución de ficha', () {
    testWidgets(
      'QR: confirma formato válido durante la consulta y conserva navegación automática',
      (tester) async {
        final animal = _crearAnimalConUuid(nombre: 'Max');
        proveedorAnimales.animales = [animal];
        final espera = Completer<void>();
        proveedorAnimales.esperaConsulta = espera;
        final camara = _ControladorCamaraQrFalso();
        await tester.pumpWidget(
          MaterialApp(
            home: PantallaEscanearQr(
              perfil: _crearPerfil(RolUsuario.usuarioGeneral),
              creadorControladorCamara: () => camara,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('instruccion_escaneo_qr')),
          findsOneWidget,
        );
        final linterna = find.byKey(const ValueKey('boton_linterna_qr'));
        await tester.ensureVisible(linterna);
        await tester.tap(linterna);
        await tester.pumpAndSettle();
        expect(camara.linternaActiva, isTrue);
        final codigo = ServicioQrAnimales.construirContenidoQrAnimal(animal.id);
        camara.emitirDeteccion(codigo);
        camara.emitirDeteccion(codigo);
        await tester.pump();
        await tester.pump();
        expect(find.text('Código válido'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('estado_consultando_animal_qr')),
          findsOneWidget,
        );
        expect(proveedorAnimales.consultasObtener, 1);
        expect(camara.camaraActiva, isFalse);
        expect(tester.widget<InkWell>(linterna).onTap, isNull);
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey('boton_leer_qr_desde_imagen')),
              )
              .onPressed,
          isNull,
        );
        espera.complete();
        await tester.pumpAndSettle();
        expect(find.byType(PantallaFichaAnimal), findsOneWidget);
        expect(find.text('Max'), findsOneWidget);
      },
    );

    testWidgets(
      'QR: error de imagen permite reintentar a 320x568 con texto ampliado',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final camara = _ControladorCamaraQrFalso();
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: PantallaEscanearQr(
              perfil: _crearPerfil(RolUsuario.usuarioGeneral),
              creadorControladorCamara: () => camara,
              seleccionarCodigosDesdeImagen: () async => <String>[],
            ),
          ),
        );
        await tester.pumpAndSettle();
        final imagen = find.byKey(const ValueKey('boton_leer_qr_desde_imagen'));
        await tester.ensureVisible(imagen);
        await tester.pumpAndSettle();
        expect(imagen.hitTestable(), findsOneWidget);
        await tester.tap(imagen);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('estado_error_escaneo_qr')),
          findsOneWidget,
        );
        expect(
          find.textContaining('No se encontró un código QR legible'),
          findsOneWidget,
        );
        expect(proveedorAnimales.consultasObtener, 0);
        final reintentar = find.byKey(
          const ValueKey('boton_volver_a_escanear_qr'),
        );
        await tester.ensureVisible(reintentar);
        await tester.pumpAndSettle();
        expect(reintentar.hitTestable(), findsOneWidget);
        await tester.tap(reintentar);
        await tester.pumpAndSettle();
        expect(camara.camaraActiva, isTrue);
        expect(
          find.byKey(const ValueKey('estado_error_escaneo_qr')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'Bloquea detecciones repetidas, detiene la cámara y abre la ficha real mediante ServicioAnimales',
      (WidgetTester tester) async {
        final animal = _crearAnimalConUuid(nombre: 'Max');
        proveedorAnimales.animales = <AnimalModelo>[animal];
        late _ControladorCamaraQrFalso camaraFalsa;

        await tester.pumpWidget(
          MaterialApp(
            home: PantallaEscanearQr(
              perfil: _crearPerfil(RolUsuario.usuarioGeneral),
              creadorControladorCamara: () {
                camaraFalsa = _ControladorCamaraQrFalso();
                return camaraFalsa;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(camaraFalsa.inicios, 1);
        expect(camaraFalsa.camaraActiva, isTrue);

        // Emitimos 3 detecciones seguidas del mismo QR antes de que finalice la navegación
        final contenidoValido = ServicioQrAnimales.construirContenidoQrAnimal(
          animal.id,
        );
        camaraFalsa.emitirDeteccion(contenidoValido);
        camaraFalsa.emitirDeteccion(contenidoValido);
        camaraFalsa.emitirDeteccion(contenidoValido);
        await tester.pumpAndSettle();

        // Solo debe haberse realizado 1 consulta a ServicioAnimales y detenido la cámara
        expect(proveedorAnimales.consultasObtener, 1);
        expect(camaraFalsa.camaraActiva, isFalse);
        expect(find.byType(PantallaFichaAnimal), findsOneWidget);
        expect(find.text('Max'), findsOneWidget);
      },
    );

    testWidgets(
      'Rechaza códigos QR ajenos o enlaces web sin consultar ServicioAnimales y permite volver a escanear',
      (WidgetTester tester) async {
        late _ControladorCamaraQrFalso camaraFalsa;

        await tester.pumpWidget(
          MaterialApp(
            home: PantallaEscanearQr(
              perfil: _crearPerfil(RolUsuario.usuarioGeneral),
              creadorControladorCamara: () {
                camaraFalsa = _ControladorCamaraQrFalso();
                return camaraFalsa;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        camaraFalsa.emitirDeteccion('https://sitio-malicioso.ejemplo/phishing');
        await tester.pumpAndSettle();

        expect(proveedorAnimales.consultasObtener, 0);
        expect(
          find.byKey(const ValueKey('estado_error_escaneo_qr')),
          findsOneWidget,
        );
        expect(
          find.textContaining('no abre enlaces arbitrarios'),
          findsOneWidget,
        );

        final botonVolverEscanear = find.byKey(
          const ValueKey('boton_volver_a_escanear_qr'),
        );
        await tester.ensureVisible(botonVolverEscanear);
        await tester.tap(botonVolverEscanear);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('estado_error_escaneo_qr')),
          findsNothing,
        );
        expect(camaraFalsa.camaraActiva, isTrue);
      },
    );

    testWidgets(
      'Muestra error claro cuando el animal del QR no existe en el servidor y gestiona permiso de cámara denegado',
      (WidgetTester tester) async {
        proveedorAnimales.animales = <AnimalModelo>[];
        late _ControladorCamaraQrFalso camaraFalsa;

        await tester.pumpWidget(
          MaterialApp(
            home: PantallaEscanearQr(
              perfil: _crearPerfil(RolUsuario.usuarioGeneral),
              creadorControladorCamara: () {
                camaraFalsa = _ControladorCamaraQrFalso()
                  ..errorAlIniciar = Exception('Permiso de cámara denegado');
                return camaraFalsa;
              },
              mostrarIngresoManualInicialmente: true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('estado_error_camara_qr')),
          findsOneWidget,
        );
        expect(find.text('Permiso de cámara requerido'), findsOneWidget);

        // Probamos la consulta manual de prueba con un UUID que no existe en el servidor
        await tester.enterText(
          find.byKey(const ValueKey('campo_ingreso_manual_qr')),
          'PAT-$_uuidAnimalPrueba',
        );
        final botonConsultar = find.byKey(
          const ValueKey('boton_consultar_manual_qr'),
        );
        await tester.ensureVisible(botonConsultar);
        await tester.tap(botonConsultar);
        await tester.pumpAndSettle();

        expect(proveedorAnimales.consultasObtener, 1);
        expect(
          find.byKey(const ValueKey('estado_error_escaneo_qr')),
          findsOneWidget,
        );
        expect(find.textContaining('No se encontró la ficha'), findsOneWidget);
      },
    );

    testWidgets(
      'El acceso Escanear QR de VistaInicioComunidad abre PantallaEscanearQr',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: VistaInicioComunidad(
                perfil: _crearPerfil(RolUsuario.usuarioGeneral),
                alAbrirCatalogo: () {},
                alAbrirMapa: () {},
                alAbrirPerfilYRol: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Escanear\nQR'));
        await tester.pumpAndSettle();

        expect(find.byType(PantallaEscanearQr), findsOneWidget);
        expect(find.text('Escanea el collar'), findsOneWidget);
      },
    );
  });
}
