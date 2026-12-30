import '../modelos/evento_trazabilidad.dart';
import '../modelos/evidencia_fotografica_informe.dart';
import '../modelos/incidencia_modelo.dart';
import '../modelos/informe_trazabilidad.dart';
import 'servicio_animales.dart';
import 'servicio_avistamientos.dart';
import 'servicio_incidencias.dart';
import 'servicio_seguridad_informes.dart';

class ServicioTrazabilidad {
  ServicioTrazabilidad._();

  static Future<InformeTrazabilidad> obtenerInformeIncidencia({
    required String idIncidencia,
    required String idUsuarioEsperado,
  }) async {
    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    final incidencia = await ServicioIncidencias.proveedor.obtenerDetalle(
      idIncidencia,
    );

    if (incidencia.id != idIncidencia) {
      throw const FormatException(
        'La incidencia consultada no coincide con la solicitada.',
      );
    }

    final evidencias = <EvidenciaFotograficaInforme>[];
    final observacionesFotograficas = <String>[];

    await _obtenerFotografiaAnimal(
      incidencia: incidencia,
      idUsuarioEsperado: idUsuarioEsperado,
      evidencias: evidencias,
      observaciones: observacionesFotograficas,
    );

    await _obtenerFotografiaAvistamiento(
      incidencia: incidencia,
      idUsuarioEsperado: idUsuarioEsperado,
      evidencias: evidencias,
      observaciones: observacionesFotograficas,
    );

    final informe = construirInformeIncidencia(
      incidencia,
      evidencias: evidencias,
      observacionesAdicionales: observacionesFotograficas,
    );

    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    return informe;
  }

  /// Recupera la fotografía actual sin modificar la ficha.
  static Future<void> _obtenerFotografiaAnimal({
    required IncidenciaModelo incidencia,
    required String idUsuarioEsperado,
    required List<EvidenciaFotograficaInforme> evidencias,
    required List<String> observaciones,
  }) async {
    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    final idAnimal = incidencia.idAnimal;

    try {
      final animal = await ServicioAnimales.proveedor
          .obtener(idAnimal)
          .timeout(const Duration(seconds: 15));

      if (animal.id != idAnimal) {
        observaciones.add(
          'No se pudo confirmar la correspondencia '
          'de la fotografía con el animal.',
        );
        return;
      }

      final url = animal.urlFotografia?.trim();

      if (url == null || url.isEmpty) {
        observaciones.add(
          'La ficha consultada no contiene una '
          'fotografía actual disponible.',
        );
        return;
      }

      evidencias.add(
        EvidenciaFotograficaInforme(
          id: 'animal_actual_$idAnimal',
          tipo: TipoEvidenciaFotografica.fotografiaActualAnimal,
          titulo: 'Fotografía actual del animal',
          url: url,
          origen: 'Ficha actual del animal',
          descripcion: 'Imagen de referencia de ${incidencia.nombreAnimal}.',
        ),
      );
    } on AccesoInformeDenegado {
      rethrow;
    } catch (_) {
      observaciones.add(
        'No se pudo consultar la fotografía actual del animal.',
      );
    }
  }

  /// Recupera únicamente el avistamiento asociado a la incidencia.
  static Future<void> _obtenerFotografiaAvistamiento({
    required IncidenciaModelo incidencia,
    required String idUsuarioEsperado,
    required List<EvidenciaFotograficaInforme> evidencias,
    required List<String> observaciones,
  }) async {
    final idAvistamiento = incidencia.idAvistamiento;

    if (idAvistamiento == null || idAvistamiento.trim().isEmpty) {
      return;
    }

    await ServicioSeguridadInformes.verificarAcceso(
      idUsuarioEsperado: idUsuarioEsperado,
    );

    try {
      final avistamiento = await ServicioAvistamientos.proveedor
          .obtenerPorId(idAvistamiento)
          .timeout(const Duration(seconds: 15));

      if (avistamiento.id != idAvistamiento ||
          avistamiento.idAnimal != incidencia.idAnimal) {
        observaciones.add(
          'No se pudo confirmar la correspondencia '
          'del avistamiento asociado.',
        );
        return;
      }

      final url = avistamiento.urlFotografia?.trim();

      if (url == null || url.isEmpty) {
        observaciones.add(
          'El avistamiento asociado no contiene '
          'una fotografía disponible.',
        );
        return;
      }

      evidencias.add(
        EvidenciaFotograficaInforme(
          id: 'avistamiento_$idAvistamiento',
          tipo: TipoEvidenciaFotografica.avistamiento,
          titulo: 'Fotografía del avistamiento asociado',
          url: url,
          origen: 'Registro de avistamiento',
          fecha: avistamiento.fecha,
          descripcion: avistamiento.observaciones.trim().isEmpty
              ? null
              : avistamiento.observaciones,
        ),
      );
    } on AccesoInformeDenegado {
      rethrow;
    } catch (_) {
      observaciones.add(
        'No se pudo consultar la fotografía '
        'del avistamiento asociado.',
      );
    }
  }

  /// Transforma los datos existentes sin realizar escrituras.
  static InformeTrazabilidad construirInformeIncidencia(
    IncidenciaModelo incidencia, {
    List<EvidenciaFotograficaInforme> evidencias = const [],
    List<String> observacionesAdicionales = const [],
  }) {
    final eventos = <EventoTrazabilidad>[];
    final observaciones = <String>[];
    final identificadores = <String>{};

    final tieneRegistroInicial = incidencia.historial.any(
      (cambio) => cambio.estadoAnterior == null,
    );

    if (!tieneRegistroInicial) {
      eventos.add(
        EventoTrazabilidad(
          id: 'registro_${incidencia.id}',
          fecha: incidencia.fechaRegistro,
          tipo: TipoEventoTrazabilidad.registro,
          titulo: 'Registro de incidencia',
          descripcion: incidencia.descripcion,
          origen: 'Datos generales de la incidencia',
          detalles: {'Origen': incidencia.origenVisible},
        ),
      );

      observaciones.add(
        'El registro inicial se obtuvo de los datos '
        'generales de la incidencia, sin atribuir un '
        'responsable ni un estado histórico que no '
        'consten en el historial.',
      );
    }

    for (final cambio in incidencia.historial) {
      if (cambio.idIncidencia != incidencia.id) {
        throw const FormatException(
          'El historial contiene registros de otra incidencia.',
        );
      }

      if (!identificadores.add(cambio.idHistorial)) {
        continue;
      }

      eventos.add(
        EventoTrazabilidad(
          id: cambio.idHistorial,
          fecha: cambio.fechaCambio,
          tipo: cambio.estadoAnterior == null
              ? TipoEventoTrazabilidad.registro
              : TipoEventoTrazabilidad.cambioEstado,
          titulo: _tituloCambio(cambio),
          descripcion: cambio.estadoAnterior == null
              ? 'Registro inicial de la incidencia.'
              : 'Cambio de estado registrado en el sistema.',
          responsable: cambio.nombreCambiadoPor,
          estadoAnterior: cambio.estadoAnterior?.etiquetaVisible,
          estadoNuevo: cambio.estadoNuevo.etiquetaVisible,
          origen: 'Historial de estados de incidencias',
        ),
      );
    }

    if (incidencia.historial.isEmpty) {
      observaciones.add(
        'No existen cambios de estado disponibles '
        'en el historial consultado.',
      );
    }

    observaciones.add(
      'El estado actual y los datos generales '
      'corresponden al momento de la consulta.',
    );

    observaciones.addAll(observacionesAdicionales);

    observaciones.add(
      'Las evidencias fotográficas corresponden a los '
      'registros disponibles y accesibles durante '
      'la generación del informe.',
    );

    return InformeTrazabilidad(
      titulo: 'Informe de seguimiento de incidencia',
      modulo: 'Gestión de incidencias',
      identificador: incidencia.id,
      fechaGeneracion: DateTime.now(),
      eventos: eventos,
      evidencias: evidencias,
      datosGenerales: {
        'Animal': incidencia.nombreAnimal,
        'Identificador del animal':
            incidencia.identificadorAnimal ?? 'No registrado',
        'Especie': incidencia.especieAnimal ?? 'No registrada',
        'Tipo de incidencia': incidencia.tipo.etiquetaVisible,
        'Origen': incidencia.origenVisible,
        'Descripción': incidencia.descripcion,
        'Estado actual': incidencia.estado.etiquetaVisible,
        'Sector': incidencia.zona ?? 'No registrado',
        'Coordenadas': incidencia.coordenadasVisibles ?? 'No registradas',
        'Responsable actual':
            incidencia.nombreUsuarioResponsable ?? 'No registrado',
        'Fecha de registro': incidencia.fechaRegistroVisible,
        'Última actualización':
            incidencia.fechaActualizacionVisible ?? 'No registrada',
        'Fecha de resolución':
            incidencia.fechaResolucionVisible ?? 'No registrada',
        'Avistamiento asociado': incidencia.tieneAvistamientoAsociado
            ? 'Sí'
            : 'No',
      },
      observaciones: observaciones,
    );
  }

  static String _tituloCambio(CambioEstadoIncidenciaModelo cambio) {
    if (cambio.estadoAnterior == null) {
      return 'Registro de incidencia';
    }

    switch (cambio.estadoNuevo) {
      case EstadoIncidencia.reportada:
        return 'Cambio a estado reportada';
      case EstadoIncidencia.enAtencion:
        return 'Inicio de atención';
      case EstadoIncidencia.resuelta:
        return 'Resolución de incidencia';
    }
  }
}
