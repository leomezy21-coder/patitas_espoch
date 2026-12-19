/// Estados administrativos del ciclo de revision de una ficha.
enum EstadoRevisionFicha {
  pendiente('pendiente', 'Pendiente'),
  enRevision('en_revision', 'En revision'),
  pendienteDecision('pendiente_decision', 'Pendiente de decision'),
  devuelta('devuelta', 'Devuelta para correcciones'),
  aprobada('aprobada', 'Aprobada'),
  rechazada('rechazada', 'Rechazada'),
  desconocido('', 'Estado desconocido');

  final String valor;
  final String etiqueta;

  const EstadoRevisionFicha(this.valor, this.etiqueta);

  static EstadoRevisionFicha desdeValor(String valor) {
    for (final estado in values) {
      if (estado.valor == valor.trim()) {
        return estado;
      }
    }

    return desconocido;
  }
}

/// Modelo de datos representativo de un animal comunitario del campus matriz de la ESPOCH.
/// Diseñado para almacenar la información de fichas digitales según los RF-03, RF-04, RF-05 y RF-06.
class AnimalModelo {
  final String id;
  final String identificador;
  final String nombre;
  final String especie; // 'Perro' o 'Gato'
  final String caracteristicasFisicas;
  final String observaciones;
  final String zonaHabitual;
  final String? idZonaHabitual;
  final String? urlFotografia;
  final String comportamiento;
  final String recomendaciones;
  final List<String> vacunasAplicadas;
  final String ultimoAvistamiento;
  final bool activo;
  final String raza;
  final String sexo;
  final String revisionAdministrativa;

  final int cicloRevision;
  final int versionFicha;
  final String? revisionAsignadaA;
  final DateTime? revisionAsignadaEn;
  final DateTime? revisionIniciadaEn;
  final DateTime? revisionActualizadaEn;
  final String estadoVacunacion;
  final String estadoComportamiento;
  final String estadoGeneralServidor;
  final bool reevaluacionPendiente;
  final String observacionRevision;
  final String observacionVacunacion;
  final List<VacunacionAnimal> historialVacunaciones;

  /// Marca explícita para no presentar los ejemplos locales como fichas reales.
  final bool esDemostracion;

  const AnimalModelo({
    required this.id,
    required this.identificador,
    required this.nombre,
    required this.especie,
    required this.caracteristicasFisicas,
    this.observaciones = '',
    required this.zonaHabitual,
    this.idZonaHabitual,
    this.urlFotografia,
    required this.comportamiento,
    required this.recomendaciones,
    required this.vacunasAplicadas,
    required this.ultimoAvistamiento,
    this.activo = true,
    this.raza = '',
    this.sexo = '',
    this.revisionAdministrativa = 'pendiente',
    this.cicloRevision = 1,
    this.versionFicha = 1,
    this.revisionAsignadaA,
    this.revisionAsignadaEn,
    this.revisionIniciadaEn,
    this.revisionActualizadaEn,
    this.estadoVacunacion = 'pendiente',
    this.estadoComportamiento = 'pendiente',
    this.estadoGeneralServidor = 'pendiente',
    this.reevaluacionPendiente = false,
    this.observacionRevision = '',
    this.observacionVacunacion = '',
    this.historialVacunaciones = const [],
    this.esDemostracion = false,
  });

  /// No convierte textos de muestra o historial antiguo en una validacion.
  String get estadoGeneral {
    if (revisionAdministrativa == 'rechazada') return 'rechazado';
    if (revisionAdministrativa != 'aprobada') return 'pendiente';
    if (estadoVacunacion == 'desfavorable' ||
        estadoComportamiento == 'desfavorable') {
      return 'requiere_atencion';
    }
    if (reevaluacionPendiente) return 'precaucion';
    if (!esDemostracion &&
        estadoGeneralServidor == 'seguro' &&
        estadoVacunacion == 'favorable' &&
        estadoComportamiento == 'favorable') {
      return 'seguro';
    }
    return 'pendiente';
  }

  EstadoRevisionFicha get estadoRevision =>
      EstadoRevisionFicha.desdeValor(revisionAdministrativa);

  bool get estaPendiente => estadoRevision == EstadoRevisionFicha.pendiente;

  bool get estaEnRevision => estadoRevision == EstadoRevisionFicha.enRevision;

  bool get estaPendienteDecision =>
      estadoRevision == EstadoRevisionFicha.pendienteDecision;

  bool get estaDevuelta => estadoRevision == EstadoRevisionFicha.devuelta;

  bool get estaAprobada => estadoRevision == EstadoRevisionFicha.aprobada;

  bool get estaRechazada => estadoRevision == EstadoRevisionFicha.rechazada;

  bool get estaArchivada => !activo && !estaRechazada;

  bool get tieneRevisionAsignada =>
      revisionAsignadaA?.trim().isNotEmpty ?? false;

  bool get disponibleParaComunidad => activo && estaAprobada && !esDemostracion;

  bool get permiteEdicionDuranteRevision =>
      activo &&
      !esDemostracion &&
      (estaPendiente || estaEnRevision || estaDevuelta);

  bool get permiteEdicionBasica =>
      activo &&
      !esDemostracion &&
      (permiteEdicionDuranteRevision || estaAprobada);

  bool get permiteVerificacionFisica =>
      activo &&
      !esDemostracion &&
      tieneRevisionAsignada &&
      (estaEnRevision || estaDevuelta);

  bool get permiteRecomendacion => permiteVerificacionFisica;

  bool get permiteDecisionAdministrativa =>
      activo && !esDemostracion && estaPendienteDecision;

  bool get permiteReapertura => !activo && !esDemostracion && estaRechazada;

  /// Indica si el estado permite archivar voluntariamente la ficha.
  bool get permiteArchivadoOrdinario =>
      !esDemostracion &&
      activo &&
      !tieneRevisionAsignada &&
      (estaPendiente || estaAprobada);

  /// Indica si el estado permite solicitar la eliminacion logica.
  bool get permiteEliminacionLogica =>
      !esDemostracion && !activo && (estaArchivada || estaRechazada);

  bool get permiteRestauracionOrdinaria => estaArchivada && !esDemostracion;

  bool revisionAsignadaAlUsuario(String idUsuario) =>
      idUsuario.trim().isNotEmpty && revisionAsignadaA == idUsuario;

  String get etiquetaRevision => estadoRevision.etiqueta;

  String get comportamientoVisible =>
      !['favorable', 'desfavorable'].contains(estadoComportamiento) ||
          comportamiento.trim().isEmpty
      ? 'Pendiente'
      : comportamiento;
  String get vacunasVisibles => switch (estadoVacunacion) {
    'favorable' => 'Vacunado',
    'desfavorable' => 'Requiere atención',
    _ => 'Pendiente',
  };
  factory AnimalModelo.desdeSupabase(Map<String, dynamic> datos) {
    String texto(String clave) =>
        datos[clave] is String ? datos[clave] as String : '';
    int enteroPositivo(String clave) {
      final valor = datos[clave];

      if (valor == null) return 1;

      final numero = valor is int ? valor : int.tryParse(valor.toString());

      if (numero == null || numero < 1) {
        throw FormatException('Valor invalido para $clave');
      }

      return numero;
    }

    String? textoOpcional(String clave) {
      final valor = texto(clave).trim();
      return valor.isEmpty ? null : valor;
    }

    DateTime? fechaOpcional(String clave) {
      final valor = textoOpcional(clave);

      if (valor == null) return null;

      return DateTime.tryParse(valor);
    }

    final historial = (datos['vacunaciones'] as List? ?? const [])
        .map(
          (v) =>
              VacunacionAnimal.desdeMapa(Map<String, dynamic>.from(v as Map)),
        )
        .toList();
    if (texto('id_animal').isEmpty || datos['activo'] is! bool) {
      throw const FormatException('Ficha sin identificacion o estado valido');
    }
    return AnimalModelo(
      id: texto('id_animal'),
      identificador: texto('identificador'),
      nombre: texto('nombre'),
      especie: texto('especie'),
      raza: texto('raza'),
      sexo: texto('sexo'),
      caracteristicasFisicas: texto('caracteristicas_fisicas'),
      observaciones: texto('observaciones'),
      zonaHabitual: texto('zona_habitual'),
      idZonaHabitual: datos['id_zona_habitual'] as String?,
      urlFotografia: texto('url_fotografia').trim().isEmpty
          ? null
          : texto('url_fotografia').trim(),
      comportamiento: texto('comportamiento'),
      recomendaciones: texto('recomendaciones'),
      vacunasAplicadas: historial
          .where((v) => v.esAplicada)
          .map((v) => v.texto)
          .toList(),
      ultimoAvistamiento: texto('ultimo_avistamiento'),
      activo: datos['activo'] as bool,
      revisionAdministrativa: texto('revision_administrativa'),
      cicloRevision: enteroPositivo('ciclo_revision'),
      versionFicha: enteroPositivo('version_ficha'),
      revisionAsignadaA: textoOpcional('revision_asignada_a'),
      revisionAsignadaEn: fechaOpcional('revision_asignada_en'),
      revisionIniciadaEn: fechaOpcional('revision_iniciada_en'),
      revisionActualizadaEn: fechaOpcional('revision_actualizada_en'),
      estadoVacunacion: texto('estado_vacunacion'),
      estadoComportamiento: texto('estado_comportamiento'),
      estadoGeneralServidor: texto('estado_general'),
      reevaluacionPendiente: datos['reevaluacion_pendiente'] == true,
      observacionRevision: texto('observacion_revision'),
      observacionVacunacion: texto('observacion_vacunacion'),
      historialVacunaciones: historial,
    );
  }

  /// Lista representativa de animales comunitarios del campus matriz para pruebas de interfaz.
  /// Claramente etiquetada como datos de muestra para el diseño visual.
  static List<AnimalModelo> obtenerAnimalesDeMuestra() {
    return const [
      AnimalModelo(
        esDemostracion: true,
        id: '1',
        identificador: 'CAN-FIE-001',
        nombre: 'Chocolate',
        especie: 'Perro',
        caracteristicasFisicas: 'Mestizo de tamaño mediano, pelaje corto color café oscuro con manchas blancas en el pecho.',
        zonaHabitual: 'Facultad de Informática y Electrónica (FIE)',
        comportamiento: 'Muy dócil y sociable con los estudiantes. Suele descansar cerca de la entrada principal del Bloque A.',
        recomendaciones: 'Se permite el contacto amigable. No darle alimentos ultraprocesados ni molestarlo cuando duerme.',
        vacunasAplicadas: [
          'Antirrábica (15/03/2026)',
          'Quíntuple canina (10/05/2026)',
        ],
        ultimoAvistamiento:
            'Hoy, 09:30 — Pasillo central frente al laboratorio de redes',
      ),
      AnimalModelo(
        esDemostracion: true,
        id: '2',
        identificador: 'FEL-BIB-002',
        nombre: 'Manchas',
        especie: 'Gato',
        caracteristicasFisicas: 'Gato mestizo de pelaje blanco con parches negros en el lomo y cola oscura.',
        zonaHabitual: 'Biblioteca General y Rectorado',
        comportamiento: 'Tranquilo y silencioso. Prefiere la sombra de los jardines y no suele acercarse a grupos grandes.',
        recomendaciones:
            'Evitar movimientos bruscos. Es territorial con otros gatos.',
        vacunasAplicadas: [
          'Triple felina (20/04/2026)',
          'Antirrábica (20/04/2026)',
        ],
        ultimoAvistamiento:
            'Ayer, 16:15 — Jardines posteriores de la Biblioteca General',
      ),
      AnimalModelo(
        esDemostracion: true,
        id: '3',
        identificador: 'CAN-DEP-003',
        nombre: 'Oso',
        especie: 'Perro',
        caracteristicasFisicas: 'Grande, cruza de labrador, pelaje abundante color crema claro con hocico oscuro.',
        zonaHabitual: 'Complejo Polideportivo y Comedor Central',
        comportamiento: 'Enérgico y juguetón. Con frecuencia acompaña a los estudiantes durante las prácticas deportivas.',
        recomendaciones: 'Responde amistosamente a caricias. Mantener distancia si está comiendo.',
        vacunasAplicadas: [
          'Antirrábica (02/02/2026)',
          'Desparasitación interna (12/08/2026)',
        ],
        ultimoAvistamiento: 'Hoy, 11:45 — Graderíos de las canchas sintéticas del polideportivo',
      ),
      AnimalModelo(
        esDemostracion: true,
        id: '4',
        identificador: 'FEL-PEC-004',
        nombre: 'Luna',
        especie: 'Gato',
        caracteristicasFisicas: 'Hembra de tamaño pequeño, pelaje tipo carey (negro, naranja y blanco) con ojos ámbar.',
        zonaHabitual: 'Facultad de Recursos Naturales y Áreas Verdes',
        comportamiento: 'Tímida pero dócil. Permanece generalmente en zonas tranquilas con vegetación.',
        recomendaciones: 'No acorralarla. Si se acerca voluntariamente permite caricias suaves.',
        vacunasAplicadas: ['Triple felina (05/06/2026)'],
        ultimoAvistamiento:
            '21/10/2026, 14:00 — Pasaje peatonal de Recursos Naturales',
      ),
    ];
  }
}

/// Modalidades oficiales de registro de vacunas según el diseño de Figma (V01).
enum ModalidadVacunacion {
  /// Vacuna que ya fue administrada al animal comunitario.
  aplicada,

  /// Vacuna programada para aplicarse en una fecha futura.
  programada,
}

class VacunacionAnimal {
  final String id;
  final String nombre;
  final String fecha;
  final String? proximaDosis;
  final String observaciones;
  const VacunacionAnimal({
    required this.id,
    required this.nombre,
    required this.fecha,
    this.proximaDosis,
    this.observaciones = '',
  });
  factory VacunacionAnimal.desdeMapa(Map<String, dynamic> mapa) {
    final fechaCruda = mapa['fecha_aplicacion']?.toString().trim() ?? '';
    final proximaCruda = mapa['proxima_dosis']?.toString().trim();
    return VacunacionAnimal(
      id: mapa['id_vacunacion']?.toString() ?? '',
      nombre: mapa['nombre']?.toString() ?? '',
      fecha: fechaCruda,
      proximaDosis: (proximaCruda == null || proximaCruda.isEmpty)
          ? null
          : proximaCruda,
      observaciones: mapa['observaciones']?.toString() ?? '',
    );
  }

  /// Indica si la vacuna ya fue realmente administrada al animal.
  bool get esAplicada => fecha.trim().isNotEmpty;

  /// Indica si existe una fecha de próxima dosis o fecha programada.
  bool get tieneProximaDosis =>
      proximaDosis != null && proximaDosis!.trim().isNotEmpty;

  /// Indica si el registro corresponde a una vacuna programada a futuro aún no aplicada.
  bool get esProgramada => !esAplicada && tieneProximaDosis;

  ModalidadVacunacion get modalidad => esProgramada
      ? ModalidadVacunacion.programada
      : ModalidadVacunacion.aplicada;

  String get etiquetaEstado => esProgramada ? 'Programada' : 'Aplicada';

  String get fechaPrincipal =>
      esAplicada ? fecha.trim() : (proximaDosis?.trim() ?? '');

  String get texto {
    if (esProgramada) {
      return '$nombre (Programada: ${proximaDosis!.trim()})';
    }
    return tieneProximaDosis
        ? '$nombre ($fecha) · Próxima dosis: ${proximaDosis!.trim()}'
        : '$nombre ($fecha)';
  }
}

/// Categorías de clasificación temporal de una dosis pendiente de vacunación (V02).
enum EstadoProximaVacuna {
  hoy('Hoy'),
  proxima('Próxima'),
  atrasada('Atrasada');

  final String etiquetaVisible;
  const EstadoProximaVacuna(this.etiquetaVisible);
}

/// Representa una dosis de vacuna pendiente de aplicación asociada a un animal comunitario (V02).
/// Se construye tanto para vacunas aplicadas con próxima dosis programada como para
/// vacunas programadas sin fecha de aplicación previa.
class DosisVacunaPendiente {
  final AnimalModelo animal;
  final VacunacionAnimal vacunacion;
  final DateTime fechaProgramada;
  final EstadoProximaVacuna estado;

  const DosisVacunaPendiente({
    required this.animal,
    required this.vacunacion,
    required this.fechaProgramada,
    required this.estado,
  });

  /// Texto de la fecha programada en formato `AAAA-MM-DD`, sin inventar horas.
  String get fechaProgramadaTexto => vacunacion.proximaDosis?.trim() ?? '';

  /// Convierte una cadena `AAAA-MM-DD` válida en una fecha de calendario pura (`DateTime(y, m, d)`).
  /// Devuelve `null` si el texto es nulo, vacío, no tiene formato `AAAA-MM-DD` o la fecha no existe.
  static DateTime? parsearFechaCalendario(String? valor) {
    final limpio = valor?.trim();
    if (limpio == null || limpio.isEmpty) return null;
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(limpio)) return null;
    final partes = limpio.split('-');
    final anio = int.tryParse(partes[0]);
    final mes = int.tryParse(partes[1]);
    final dia = int.tryParse(partes[2]);
    if (anio == null || mes == null || dia == null) return null;
    final fecha = DateTime(anio, mes, dia);
    if (fecha.year != anio || fecha.month != mes || fecha.day != dia) {
      return null;
    }
    return fecha;
  }

  /// Normaliza cualquier `DateTime` a una fecha de calendario pura sin horas (`DateTime(y, m, d)`).
  static DateTime normalizarFechaCalendario(DateTime fecha) =>
      DateTime(fecha.year, fecha.month, fecha.day);

  /// Clasifica una fecha programada respecto a la fecha actual de calendario.
  static EstadoProximaVacuna clasificarFecha({
    required DateTime fechaProgramada,
    required DateTime fechaActual,
  }) {
    final programada = normalizarFechaCalendario(fechaProgramada);
    final hoy = normalizarFechaCalendario(fechaActual);
    if (programada.isBefore(hoy)) {
      return EstadoProximaVacuna.atrasada;
    }
    if (programada.isAfter(hoy)) {
      return EstadoProximaVacuna.proxima;
    }
    return EstadoProximaVacuna.hoy;
  }

  /// Extrae y clasifica todas las dosis pendientes de vacunación de una lista de animales activos.
  /// - Incluye vacunas aplicadas con `proximaDosis` válida y vacunas programadas con `proximaDosis` válida.
  /// - Excluye vacunas sin `proximaDosis` o con fecha inválida.
  /// - Excluye animales inactivos o rechazados administrativamente.
  static List<DosisVacunaPendiente> extraerDeAnimales(
    Iterable<AnimalModelo> animales, {
    DateTime? fechaReferencia,
  }) {
    final hoy = normalizarFechaCalendario(fechaReferencia ?? DateTime.now());
    final resultado = <DosisVacunaPendiente>[];

    for (final animal in animales) {
      if (!animal.activo || animal.revisionAdministrativa == 'rechazada') {
        continue;
      }
      for (final vacuna in animal.historialVacunaciones) {
        if (!vacuna.tieneProximaDosis) continue;
        final fechaProgramada = parsearFechaCalendario(vacuna.proximaDosis);
        if (fechaProgramada == null) continue;
        final estado = clasificarFecha(
          fechaProgramada: fechaProgramada,
          fechaActual: hoy,
        );
        resultado.add(
          DosisVacunaPendiente(
            animal: animal,
            vacunacion: vacuna,
            fechaProgramada: fechaProgramada,
            estado: estado,
          ),
        );
      }
    }

    resultado.sort((a, b) {
      final compFecha = a.fechaProgramada.compareTo(b.fechaProgramada);
      if (compFecha != 0) return compFecha;
      final compAnimal = a.animal.nombre.toLowerCase().compareTo(
        b.animal.nombre.toLowerCase(),
      );
      if (compAnimal != 0) return compAnimal;
      return a.vacunacion.id.compareTo(b.vacunacion.id);
    });

    return resultado;
  }
}
