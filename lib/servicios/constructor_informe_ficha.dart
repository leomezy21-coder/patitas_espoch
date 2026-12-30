import '../modelos/evento_trazabilidad.dart';
import '../modelos/evidencia_fotografica_informe.dart';
import '../modelos/informe_trazabilidad.dart';
import 'servicio_trazabilidad_fichas.dart';

abstract final class ConstructorInformeFicha {
  static const _etiquetas = <String, String>{
    'registro': 'Registro inicial',
    'migracion_inicial': 'Migración inicial',
    'asignacion': 'Asignación de responsable',
    'reasignacion': 'Reasignación de responsable',
    'liberacion': 'Liberación de responsable',
    'inicio_revision': 'Inicio de revisión',
    'edicion': 'Edición de ficha',
    'verificacion_fisica': 'Verificación presencial',
    'recomendacion': 'Recomendación',
    'aprobacion': 'Aprobación administrativa',
    'devolucion': 'Devolución para corrección',
    'rechazo': 'Rechazo administrativo',
    'reapertura': 'Reapertura de ficha',
    'reapertura_verificacion': 'Reapertura de verificación',
    'cambio_estado': 'Cambio de estado',
  };

  static const _camposDetalle = <String, String>{
    'ciclo_revision': 'Ciclo de revisión',
    'version_ficha': 'Versión de ficha',
    'motivo': 'Motivo',
    'observaciones': 'Observaciones',
    'aspectos_pendientes': 'Aspectos pendientes',
    'categoria_rechazo': 'Categoría de rechazo',
    'instrucciones_correccion': 'Instrucciones de corrección',
    'instrucciones': 'Instrucciones',
    'aspectos_revision': 'Aspectos de revisión',
    'ciclo_anterior': 'Ciclo anterior',
    'ciclo_nuevo': 'Ciclo nuevo',
    'version_anterior': 'Versión anterior',
    'version_nueva': 'Versión nueva',
    'animal_localizado': 'Animal localizado',
    'coincide_caracteristicas': 'Coinciden características',
    'coincide_fotografia': 'Coincide fotografía',
  };

  static const _camposEdicion = <String, String>{
    'nombre': 'Nombre',
    'especie': 'Especie',
    'raza': 'Raza',
    'sexo': 'Sexo',
    'descripcion': 'Descripción',
    'caracteristicas_fisicas': 'Características físicas',
    'observaciones': 'Observaciones',
    'id_fotografia': 'Identificador de fotografía',
    'id_fotografia_anterior': 'Fotografía anterior',
    'id_fotografia_nueva': 'Fotografía nueva',
  };

  static String? _texto(dynamic valor) {
    if (valor == null) return null;
    if (valor is bool) return valor ? 'Sí' : 'No';

    if (valor is List) {
      final elementos = valor.map(_texto).whereType<String>().toList();

      return elementos.isEmpty ? null : elementos.join('; ');
    }

    if (valor is! String && valor is! num) {
      return null;
    }

    final texto = valor.toString().trim();
    return texto.isEmpty ? null : texto;
  }

  static String? _primero(Map<String, dynamic> registro, List<String> claves) {
    for (final clave in claves) {
      final valor = _texto(registro[clave]);
      if (valor != null) return valor;
    }
    return null;
  }

  static DateTime? _fecha(Map<String, dynamic> registro) {
    const claves = [
      'fecha_evento',
      'fecha_edicion',
      'fecha_subida',
      'fecha_verificacion',
      'fecha_recomendacion',
      'fecha_decision',
      'fecha_reapertura',
      'fecha_creacion',
    ];

    for (final clave in claves) {
      final valor = _texto(registro[clave]);
      if (valor == null) continue;

      final fecha = DateTime.tryParse(valor);
      if (fecha != null) return fecha;
    }

    return null;
  }

  static String? _responsable(
    Map<String, dynamic> registro,
    Map<String, String> responsables,
  ) {
    final nombre = _primero(registro, [
      'nombre_responsable',
      'nombre_realizado_por',
      'nombre_usuario',
    ]);

    if (nombre != null) return nombre;

    final id = _primero(registro, ['realizado_por', 'subida_por']);

    return id == null ? null : _texto(responsables[id]);
  }

  static TipoEventoTrazabilidad _tipoRevision(String? accion) {
    switch (accion) {
      case 'registro':
      case 'migracion_inicial':
        return TipoEventoTrazabilidad.registro;

      case 'asignacion':
      case 'reasignacion':
      case 'liberacion':
        return TipoEventoTrazabilidad.asignacion;

      case 'inicio_revision':
      case 'verificacion_fisica':
        return TipoEventoTrazabilidad.verificacion;

      case 'edicion':
        return TipoEventoTrazabilidad.modificacion;

      case 'recomendacion':
        return TipoEventoTrazabilidad.recomendacion;

      case 'aprobacion':
      case 'devolucion':
      case 'rechazo':
        return TipoEventoTrazabilidad.decisionAdministrativa;

      case 'reapertura':
      case 'reapertura_verificacion':
        return TipoEventoTrazabilidad.reapertura;

      default:
        return TipoEventoTrazabilidad.cambioEstado;
    }
  }

  static Map<String, String> _detalles(Map<String, dynamic> registro) {
    final detalles = <String, String>{};

    for (final campo in _camposDetalle.entries) {
      final valor = _texto(registro[campo.key]);

      if (valor != null) {
        detalles[campo.value] = valor;
      }
    }

    return detalles;
  }

  static void _agregarComparacion(
    Map<String, dynamic> registro,
    Map<String, String> detalles,
  ) {
    final anteriores = registro['datos_anteriores'];
    final nuevos = registro['datos_nuevos'];

    if (anteriores is! Map || nuevos is! Map) return;

    for (final campo in _camposEdicion.entries) {
      if (!anteriores.containsKey(campo.key) &&
          !nuevos.containsKey(campo.key)) {
        continue;
      }

      final anterior = _texto(anteriores[campo.key]);
      final nuevo = _texto(nuevos[campo.key]);

      if (anterior == nuevo) continue;

      detalles['${campo.value} - anterior'] = anterior ?? 'Sin información';

      detalles['${campo.value} - nuevo'] = nuevo ?? 'Sin información';
    }
  }

  static void _agregarHistorial({
    required List<EventoTrazabilidad> eventos,
    required List<Map<String, dynamic>> registros,
    required Map<String, String> responsables,
    required String idAnimal,
    required String prefijo,
    required String origen,
    required String titulo,
    required TipoEventoTrazabilidad tipo,
    bool esRevision = false,
    bool esEdicion = false,
  }) {
    for (var i = 0; i < registros.length; i++) {
      final registro = registros[i];

      final animalRegistro = _texto(registro['id_animal']);

      if (animalRegistro != null && animalRegistro != idAnimal) {
        throw const FormatException(
          'El historial contiene registros de otro animal.',
        );
      }

      final accion = _primero(registro, ['tipo_evento', 'accion']);

      final detalles = _detalles(registro);

      final identificador = _idEvento(prefijo, registro, i);
      detalles['Referencia del evento'] = identificador;

      const referencias = {
        'id_verificacion': 'Verificación relacionada',
        'id_recomendacion': 'Recomendación relacionada',
        'id_decision_anterior': 'Decisión anterior relacionada',
      };

      for (final referencia in referencias.entries) {
        final valor = _texto(registro[referencia.key]);

        if (valor != null) {
          detalles[referencia.value] = valor;
        }
      }

      final recomendacion = _texto(registro['recomendacion']);
      final decision = _texto(registro['decision']);

      if (recomendacion != null) {
        detalles['Recomendación registrada'] = recomendacion;
      }

      if (decision != null) {
        detalles['Decisión registrada'] = decision;
      }

      if (esEdicion) {
        _agregarComparacion(registro, detalles);
      }

      eventos.add(
        EventoTrazabilidad(
          id: _idEvento(prefijo, registro, i),
          fecha: _fecha(registro),
          tipo: esRevision ? _tipoRevision(accion) : tipo,
          titulo: esRevision
              ? (_etiquetas[accion] ?? accion ?? titulo)
              : titulo,
          descripcion: 'Registro disponible en $origen.',
          responsable: _responsable(registro, responsables),
          estadoAnterior: _texto(registro['estado_anterior']),
          estadoNuevo: _texto(registro['estado_nuevo']),
          origen: origen,
          detalles: detalles,
        ),
      );
    }
  }

  static String _idEvento(
    String prefijo,
    Map<String, dynamic> registro,
    int indice,
  ) {
    const claves = {
      'revision': 'id_historial',
      'edicion': 'id_edicion',
      'fotografia': 'id_fotografia',
      'verificacion': 'id_verificacion',
      'recomendacion': 'id_recomendacion',
      'decision': 'id_decision',
      'reapertura': 'id_reapertura',
    };

    final id = _texto(registro[claves[prefijo]]);

    return id == null ? '${prefijo}_sin_id_$indice' : '${prefijo}_$id';
  }

  static List<EvidenciaFotograficaInforme> _evidencias(
    DatosTrazabilidadFicha datos,
    List<String> observaciones,
  ) {
    final evidencias = <EvidenciaFotograficaInforme>[];
    final fotosPorId = <String, Map<String, dynamic>>{};
    final actual = _texto(datos.animal.urlFotografia);

    if (actual != null) {
      evidencias.add(
        EvidenciaFotograficaInforme(
          id: 'foto_actual',
          tipo: TipoEvidenciaFotografica.fotografiaActualAnimal,
          titulo: 'Fotografía actual del animal',
          url: actual,
          origen: 'Ficha actual del animal',
          descripcion: 'Imagen vigente al momento de generar el informe.',
        ),
      );
    }

    for (var i = 0; i < datos.fotografias.length; i++) {
      final foto = datos.fotografias[i];
      final id = _texto(foto['id_fotografia']);
      final url = _texto(foto['url_fotografia']);

      if (id != null) {
        final anterior = fotosPorId[id];

        if (anterior != null && _texto(anterior['url_fotografia']) != url) {
          throw const FormatException(
            'Se encontraron fotografías con identificadores '
            'iguales y direcciones diferentes.',
          );
        }

        fotosPorId[id] = foto;
      }

      if (url == null) {
        observaciones.add(
          'Existe un registro fotográfico sin imagen disponible.',
        );
        continue;
      }

      if (url == actual) continue;

      final idEvento = _idEvento('fotografia', foto, i);

      evidencias.add(
        EvidenciaFotograficaInforme(
          id: 'historica_$i',
          tipo: TipoEvidenciaFotografica.fotografiaHistorica,
          titulo: 'Fotografía histórica',
          url: url,
          fecha: _fecha(foto),
          origen: 'Historial de fotografías',
          descripcion: 'La fecha corresponde a la subida de la imagen.',
          idEvento: idEvento,
        ),
      );
    }

    for (var i = 0; i < datos.ediciones.length; i++) {
      final edicion = datos.ediciones[i];
      final anteriores = edicion['datos_anteriores'];
      final nuevos = edicion['datos_nuevos'];

      if (anteriores is! Map || nuevos is! Map) continue;

      final idAnterior = _texto(anteriores['id_fotografia']);
      final idNuevo = _texto(nuevos['id_fotografia']);

      if (idAnterior == idNuevo) continue;

      final idEvento = _idEvento('edicion', edicion, i);

      void asociar({required String? idFoto, required bool esAnterior}) {
        if (idFoto == null) return;

        final foto = fotosPorId[idFoto];
        final url = foto == null ? null : _texto(foto['url_fotografia']);

        if (url == null) {
          observaciones.add(
            'No se encontró la fotografía '
            '${esAnterior ? 'anterior' : 'posterior'} '
            'de la edición $idEvento.',
          );
          return;
        }

        evidencias.add(
          EvidenciaFotograficaInforme(
            id: 'edicion_${i}_${esAnterior ? 'antes' : 'despues'}',
            tipo: esAnterior
                ? TipoEvidenciaFotografica.fotografiaAnterior
                : TipoEvidenciaFotografica.fotografiaPosterior,
            titulo: esAnterior
                ? 'Fotografía anterior a la edición'
                : 'Fotografía posterior a la edición',
            url: url,
            fecha: foto == null ? null : _fecha(foto),
            origen: 'Historial de ediciones y fotografías',
            descripcion:
                'Asociación mediante el identificador original '
                'de la fotografía. Fecha de subida, no de captura.',
            idEvento: idEvento,
          ),
        );
      }

      asociar(idFoto: idAnterior, esAnterior: true);
      asociar(idFoto: idNuevo, esAnterior: false);
    }

    return evidencias;
  }

  static Map<String, String> _datosVacunacion(DatosTrazabilidadFicha datos) {
    final resultado = <String, String>{};
    final vacunas = datos.animal.historialVacunaciones;

    var aplicadas = 0;
    var programadas = 0;
    var sinFecha = 0;

    for (final vacuna in vacunas) {
      final nombre = _texto(vacuna.nombre) ?? 'Vacuna sin nombre registrado';

      final fecha = _texto(vacuna.fecha);
      final proxima = _texto(vacuna.proximaDosis);
      final observacion = _texto(vacuna.observaciones);

      if (vacuna.esAplicada) {
        aplicadas++;

        resultado['Vacuna aplicada $aplicadas'] = [
          nombre,
          'Fecha de aplicación: $fecha',
          if (observacion != null) 'Observaciones: $observacion',
        ].join('\n');
      }

      if (vacuna.tieneProximaDosis) {
        programadas++;

        resultado['Dosis programada $programadas'] = [
          nombre,
          'Fecha programada: $proxima',
          if (!vacuna.esAplicada && observacion != null)
            'Observaciones: $observacion',
        ].join('\n');
      }

      if (!vacuna.esAplicada && !vacuna.tieneProximaDosis) {
        sinFecha++;

        resultado['Vacunación sin fecha $sinFecha'] = [
          nombre,
          'Sin fecha de aplicación ni programación.',
          if (observacion != null) 'Observaciones: $observacion',
        ].join('\n');
      }
    }

    return {
      'Vacunas aplicadas registradas': aplicadas.toString(),
      'Dosis programadas registradas': programadas.toString(),
      'Vacunaciones sin fecha': sinFecha.toString(),
      ...resultado,
      if (vacunas.isEmpty)
        'Historial de vacunación': 'No hay registros disponibles.',
    };
  }

  static InformeTrazabilidad construir(DatosTrazabilidadFicha datos) {
    final animal = datos.animal;
    final eventos = <EventoTrazabilidad>[];

    void agregar(
      List<Map<String, dynamic>> registros,
      String prefijo,
      String origen,
      String titulo,
      TipoEventoTrazabilidad tipo, {
      bool esRevision = false,
      bool esEdicion = false,
    }) {
      _agregarHistorial(
        eventos: eventos,
        registros: registros,
        responsables: datos.responsables,
        idAnimal: animal.id,
        prefijo: prefijo,
        origen: origen,
        titulo: titulo,
        tipo: tipo,
        esRevision: esRevision,
        esEdicion: esEdicion,
      );
    }

    agregar(
      datos.revision,
      'revision',
      'Historial general de revisión',
      'Evento de revisión',
      TipoEventoTrazabilidad.cambioEstado,
      esRevision: true,
    );

    agregar(
      datos.ediciones,
      'edicion',
      'Historial de ediciones',
      'Modificación de información',
      TipoEventoTrazabilidad.modificacion,
      esEdicion: true,
    );

    agregar(
      datos.fotografias,
      'fotografia',
      'Historial de fotografías',
      'Registro fotográfico',
      TipoEventoTrazabilidad.modificacion,
    );

    agregar(
      datos.verificaciones,
      'verificacion',
      'Historial de verificaciones',
      'Verificación presencial',
      TipoEventoTrazabilidad.verificacion,
    );

    agregar(
      datos.recomendaciones,
      'recomendacion',
      'Historial de recomendaciones',
      'Recomendación del personal autorizado',
      TipoEventoTrazabilidad.recomendacion,
    );

    agregar(
      datos.decisiones,
      'decision',
      'Historial de decisiones',
      'Decisión administrativa',
      TipoEventoTrazabilidad.decisionAdministrativa,
    );

    agregar(
      datos.reaperturas,
      'reapertura',
      'Historial de reaperturas',
      'Reapertura de ficha',
      TipoEventoTrazabilidad.reapertura,
    );

    final observacionesEvidencias = <String>[];

    final evidencias = _evidencias(datos, observacionesEvidencias);

    return InformeTrazabilidad(
      titulo: 'Informe de trazabilidad de ficha animal',
      modulo: 'Gestión de fichas de animales',
      identificador: animal.id,
      fechaGeneracion: DateTime.now(),
      eventos: eventos,
      evidencias: evidencias,
      datosGenerales: {
        'Animal': animal.nombre,
        'Identificador': animal.identificador,
        'Especie': animal.especie,
        'Raza': animal.raza,
        'Sexo': animal.sexo,
        'Características físicas': animal.caracteristicasFisicas,
        'Observaciones actuales': animal.observaciones,
        'Sector habitual actual': animal.zonaHabitual,
        'Estado de revisión': animal.revisionAdministrativa,
        'Ciclo de revisión': animal.cicloRevision.toString(),
        'Versión de ficha': animal.versionFicha.toString(),
        'Estado de vacunación': animal.estadoVacunacion,
        ..._datosVacunacion(datos),
        'Estado de comportamiento': animal.estadoComportamiento,
        'Comportamiento actual': animal.comportamiento,
        'Estado general': animal.estadoGeneralServidor,
        'Ficha activa': animal.activo ? 'Sí' : 'No',
        'Reevaluación pendiente': animal.reevaluacionPendiente ? 'Sí' : 'No',
        'Registros consultados': datos.totalRegistrosConsultados.toString(),
      },
      observaciones: [
        ...observacionesEvidencias.toSet(),
        'Las fotografías históricas se relacionan mediante '
            'sus identificadores originales.',
        'Los datos generales corresponden a la ficha actual.',
        'Las vacunaciones corresponden a los registros disponibles '
            'en la ficha consultada.',
        'Las fechas de vacunación se presentan sin inventar '
            'horas ni responsables.',
        'Una dosis programada no acredita su aplicación.',
        'Los registros se ordenan según las fechas disponibles.',
        'Cada registro conserva su historial de procedencia.',
        'Los historiales pueden contener registros relacionados '
            'con un mismo acontecimiento.',
        if (eventos.isEmpty)
          'No se encontraron registros históricos disponibles.',
      ],
    );
  }
}
