import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/modelos/evento_trazabilidad.dart';
import 'package:patitas_espoch/modelos/evidencia_fotografica_informe.dart';
import 'package:patitas_espoch/modelos/informe_trazabilidad.dart';
import 'package:patitas_espoch/modelos/incidencia_modelo.dart';
import 'package:patitas_espoch/servicios/servicio_seguridad_informes.dart';
import 'package:patitas_espoch/servicios/servicio_imagenes_informe.dart';
import 'package:patitas_espoch/servicios/servicio_trazabilidad.dart';
import 'package:patitas_espoch/componentes/boton_exportar_informe.dart';

PerfilUsuarioModelo perfil(RolUsuario rol, {bool activo = true, int? idRol}) {
  return PerfilUsuarioModelo(
    idUsuario: '00000000-0000-4000-8000-000000000001',
    idRol: idRol ?? rol.idRol,
    rol: rol,
    nombreCompleto: 'Usuario de prueba',
    correo: 'prueba@example.com',
    activo: activo,
  );
}

EventoTrazabilidad evento(String id, DateTime? fecha, {String? responsable}) {
  return EventoTrazabilidad(
    id: id,
    fecha: fecha,
    tipo: TipoEventoTrazabilidad.registro,
    titulo: 'Evento $id',
    descripcion: 'Registro de prueba',
    origen: 'Prueba automatizada',
    responsable: responsable,
  );
}

EvidenciaFotograficaInforme evidencia(
  String id,
  TipoEvidenciaFotografica tipo, {
  String? idEvento,
}) {
  return EvidenciaFotograficaInforme(
    id: id,
    tipo: tipo,
    titulo: 'Fotografia $id',
    url: 'https://res.cloudinary.com/prueba/image/upload/v1/foto.jpg',
    origen: 'Prueba automatizada',
    idEvento: idEvento,
  );
}

InformeTrazabilidad informe({
  List<EventoTrazabilidad> eventos = const [],
  List<EvidenciaFotograficaInforme> evidencias = const [],
}) {
  return InformeTrazabilidad(
    titulo: 'Informe de prueba',
    modulo: 'Incidencias',
    identificador: 'prueba',
    fechaGeneracion: DateTime.utc(2026, 12, 30),
    eventos: eventos,
    evidencias: evidencias,
  );
}

IncidenciaModelo incidencia(List<CambioEstadoIncidenciaModelo> historial) {
  return IncidenciaModelo.desdeMapa({
    'id_incidencia': 'incidencia-prueba',
    'id_animal': 'animal-prueba',
    'nombre_animal': 'Animal de prueba',
    'tipo': TipoIncidencia.values.first.codigoBd,
    'descripcion': 'Incidencia de prueba',
    'estado': 'resuelta',
    'fecha_registro': '2026-12-30T10:00:00Z',
    'historial': historial
        .map(
          (cambio) => {
            'id_historial': cambio.idHistorial,
            'id_incidencia': cambio.idIncidencia,
            'estado_anterior': cambio.estadoAnterior?.codigoBd,
            'estado_nuevo': cambio.estadoNuevo.codigoBd,
            'nombre_cambiado_por': cambio.nombreCambiadoPor,
            'fecha_cambio': cambio.fechaCambio.toIso8601String(),
          },
        )
        .toList(),
  });
}

void main() {
  group('Seguridad de informes administrativos', () {
    test('Permite administrador activo', () {
      expect(
        ServicioSeguridadInformes.puedeExportar(
          perfil(RolUsuario.administrador),
        ),
        isTrue,
      );
    });

    test('Deniega administrador inactivo', () {
      expect(
        ServicioSeguridadInformes.puedeExportar(
          perfil(RolUsuario.administrador, activo: false),
        ),
        isFalse,
      );
    });

    test('Deniega personal autorizado', () {
      expect(
        ServicioSeguridadInformes.puedeExportar(
          perfil(RolUsuario.personalAutorizado),
        ),
        isFalse,
      );
    });

    test('Deniega usuario general', () {
      expect(
        ServicioSeguridadInformes.puedeExportar(
          perfil(RolUsuario.usuarioGeneral),
        ),
        isFalse,
      );
    });

    test('Deniega perfil ausente', () {
      expect(ServicioSeguridadInformes.puedeExportar(null), isFalse);
    });

    test('Deniega identificador de rol inconsistente', () {
      expect(
        ServicioSeguridadInformes.puedeExportar(
          perfil(RolUsuario.administrador, idRol: 2),
        ),
        isFalse,
      );
    });

    test('Deniega rol activo distinto de administrador', () {
      expect(
        ServicioSeguridadInformes.puedeExportar(
          perfil(RolUsuario.personalAutorizado, idRol: 3),
        ),
        isFalse,
      );
    });
  });

  group('Eventos de trazabilidad', () {
    test('Ordena los eventos cronologicamente', () {
      final resultado = informe(
        eventos: [
          evento('c', DateTime.utc(2026, 12, 30, 12)),
          evento('a', DateTime.utc(2026, 12, 30, 10)),
          evento('b', DateTime.utc(2026, 12, 30, 11)),
        ],
      );

      expect(
        resultado.eventos.map((e) => e.id),
        orderedEquals(['a', 'b', 'c']),
      );
    });

    test('Coloca eventos sin fecha al final', () {
      final resultado = informe(
        eventos: [
          evento('sin-fecha', null),
          evento('registro', DateTime.utc(2026, 12, 30)),
        ],
      );

      expect(resultado.eventos.last.id, 'sin-fecha');
      expect(resultado.eventosSinFecha, 1);
    });

    test('Orden estable para fechas iguales', () {
      final fecha = DateTime.utc(2026, 12, 30);

      final resultado = informe(
        eventos: [evento('b', fecha), evento('a', fecha)],
      );

      expect(resultado.eventos.map((e) => e.id), orderedEquals(['a', 'b']));
    });

    test('No inventa responsable ausente', () {
      expect(evento('a', null).responsableVisible, 'Responsable no registrado');
    });

    test('Normaliza responsable vacio', () {
      expect(
        evento('a', null, responsable: '  ').responsableVisible,
        'Responsable no registrado',
      );
    });

    test('Conserva responsable registrado', () {
      expect(evento('a', null, responsable: ' Ana ').responsableVisible, 'Ana');
    });

    test('La lista de eventos es inmutable', () {
      final resultado = informe(eventos: [evento('a', null)]);

      expect(() => resultado.eventos.clear(), throwsUnsupportedError);
    });

    test('Informe sin eventos mantiene conteo correcto', () {
      final resultado = informe();

      expect(resultado.totalEventos, 0);
      expect(resultado.tieneEventos, isFalse);
    });
  });

  group('Evidencias fotograficas', () {
    test('Distingue fotografia actual de evidencia historica', () {
      final resultado = informe(
        evidencias: [
          evidencia('actual', TipoEvidenciaFotografica.fotografiaActualAnimal),
          evidencia(
            'historica',
            TipoEvidenciaFotografica.fotografiaHistorica,
            idEvento: 'evento-1',
          ),
        ],
      );

      expect(resultado.totalEvidencias, 2);
      expect(resultado.fotografiasActuales.single.id, 'actual');
      expect(resultado.evidenciasDeEvento('evento-1').single.id, 'historica');
    });

    test('Separa evidencia complementaria', () {
      final resultado = informe(
        evidencias: [
          evidencia('avistamiento', TipoEvidenciaFotografica.avistamiento),
        ],
      );

      expect(resultado.evidenciasGenerales.single.id, 'avistamiento');

      expect(resultado.evidenciasDeEvento('inexistente'), isEmpty);
    });

    test('La lista de evidencias es inmutable', () {
      final resultado = informe(
        evidencias: [evidencia('foto', TipoEvidenciaFotografica.otra)],
      );

      expect(() => resultado.evidencias.clear(), throwsUnsupportedError);
    });
  });

  group('Seguridad de URL fotograficas', () {
    test('Permite imagen HTTPS de Cloudinary', () {
      expect(
        ServicioImagenesInforme.urlPermitida(
          'https://res.cloudinary.com/prueba/image/upload/v1/foto.jpg',
        ),
        isTrue,
      );
    });

    final urlsNoPermitidas = <String>[
      '',
      'http://res.cloudinary.com/prueba/image/upload/foto.jpg',
      'https://example.com/prueba/image/upload/foto.jpg',
      'https://res.cloudinary.com.example.com/prueba/image/upload/foto.jpg',
      'https://usuario@res.cloudinary.com/prueba/image/upload/foto.jpg',
      'https://res.cloudinary.com:8443/prueba/image/upload/foto.jpg',
      'https://res.cloudinary.com/prueba/image/upload/foto.jpg?dato=1',
      'https://res.cloudinary.com/prueba/image/upload/foto.jpg#fragmento',
      'https://res.cloudinary.com/prueba/video/upload/video.mp4',
      'file:///foto.jpg',
    ];

    for (final url in urlsNoPermitidas) {
      test('Rechaza URL: $url', () {
        expect(ServicioImagenesInforme.urlPermitida(url), isFalse);
      });
    }
  });

  group('Integridad del historial de incidencias', () {
    final registro = CambioEstadoIncidenciaModelo(
      idHistorial: 'registro',
      idIncidencia: 'incidencia-prueba',
      estadoNuevo: EstadoIncidencia.reportada,
      fechaCambio: DateTime.utc(2026, 12, 30, 10),
    );

    final atencion = CambioEstadoIncidenciaModelo(
      idHistorial: 'atencion',
      idIncidencia: 'incidencia-prueba',
      estadoAnterior: EstadoIncidencia.reportada,
      estadoNuevo: EstadoIncidencia.enAtencion,
      fechaCambio: DateTime.utc(2026, 12, 30, 11),
    );

    test('No duplica eventos con el mismo identificador', () {
      final resultado = ServicioTrazabilidad.construirInformeIncidencia(
        incidencia([atencion, registro, registro]),
      );

      expect(resultado.totalEventos, 2);
      expect(
        resultado.eventos.map((e) => e.id),
        orderedEquals(['registro', 'atencion']),
      );
    });

    test('Rechaza historial de otra incidencia', () {
      final ajeno = CambioEstadoIncidenciaModelo(
        idHistorial: 'ajeno',
        idIncidencia: 'otra-incidencia',
        estadoNuevo: EstadoIncidencia.reportada,
        fechaCambio: DateTime.utc(2026, 12, 30),
      );

      expect(
        () => ServicioTrazabilidad.construirInformeIncidencia(
          incidencia([registro, ajeno]),
        ),
        throwsFormatException,
      );
    });

    test('No inventa estados historicos cuando falta historial', () {
      final resultado = ServicioTrazabilidad.construirInformeIncidencia(
        incidencia([]),
      );

      expect(resultado.totalEventos, 1);
      expect(resultado.eventos.single.estadoAnterior, isNull);
      expect(resultado.eventos.single.estadoNuevo, isNull);
      expect(resultado.eventos.single.responsable, isNull);
    });
  });

  group('Visibilidad del boton de exportacion', () {
    for (final rol in RolUsuario.values) {
      testWidgets('Visibilidad para ${rol.name}', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BotonExportarInforme(
                perfil: perfil(rol),
                nombreArchivo: 'prueba',
                obtenerInforme: () async => informe(),
              ),
            ),
          ),
        );

        expect(
          find.byKey(const ValueKey('descargar_informe_pdf')),
          rol == RolUsuario.administrador ? findsOneWidget : findsNothing,
        );
      });
    }

    testWidgets('Oculta boton para administrador inactivo', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BotonExportarInforme(
              perfil: perfil(RolUsuario.administrador, activo: false),
              nombreArchivo: 'prueba',
              obtenerInforme: () async => informe(),
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('descargar_informe_pdf')), findsNothing);
    });

    testWidgets('Deshabilita exportacion durante operaciones', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BotonExportarInforme(
              perfil: perfil(RolUsuario.administrador),
              nombreArchivo: 'prueba',
              habilitado: false,
              obtenerInforme: () async => informe(),
            ),
          ),
        ),
      );

      final boton = tester.widget<FilledButton>(
        find.byKey(const ValueKey('descargar_informe_pdf')),
      );

      expect(boton.onPressed, isNull);
    });
  });
}
