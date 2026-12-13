import 'package:supabase_flutter/supabase_flutter.dart';

import 'configuracion_supabase.dart';
import '../modelos/incidencia_modelo.dart';
import '../modelos/avistamiento_modelo.dart';

class EstadisticasPerfil {
  final int avistamientos;
  final int incidencias;
  final int animales;

  const EstadisticasPerfil({
    required this.avistamientos,
    required this.incidencias,
    required this.animales,
  });
}

class ResumenAvistamientoPersonal {
  final String id;
  final String? idAnimal;
  final String nombreAnimal;
  final String observaciones;
  final DateTime fecha;
  final bool? dentroCampus;
  final String? urlFotografia;
  final String? sedeDetectada;
  final String? zonaDetectada;
  final bool datosAmpliadosDisponibles;

  const ResumenAvistamientoPersonal({
    required this.id,
    required this.idAnimal,
    required this.nombreAnimal,
    required this.observaciones,
    required this.fecha,
    required this.dentroCampus,
    this.urlFotografia,
    this.sedeDetectada,
    this.zonaDetectada,
    this.datosAmpliadosDisponibles = true,
  });

  factory ResumenAvistamientoPersonal.desdeMapa(
    Map<String, dynamic> fila, {
    bool datosAmpliadosDisponibles = true,
  }) {
    final id = fila['id_avistamiento']?.toString().trim() ?? '';
    final fecha = DateTime.tryParse(
      fila['fecha_avistamiento']?.toString() ?? '',
    );
    final dentroCampus = fila['dentro_campus'];
    if (id.isEmpty ||
        fecha == null ||
        (dentroCampus != null && dentroCampus is! bool)) {
      throw const FormatException(
        'Avistamiento con identificador, fecha o geocerca inválidos.',
      );
    }
    String? nombreRelacion(Object? relacion) {
      final nombre = relacion is Map
          ? relacion['nombre']?.toString().trim()
          : null;
      return nombre == null || nombre.isEmpty ? null : nombre;
    }

    final fotos = fila['fotos'];
    final urls = <String>[];
    final listaFotos = fotos is List
        ? fotos
        : fotos is Map
        ? [fotos]
        : const [];
    if (listaFotos.isNotEmpty) {
      for (final foto in listaFotos) {
        if (foto is! Map) continue;
        final url = foto['url_fotografia'];
        if (url is! String) continue;
        final uri = Uri.tryParse(url.trim());
        if (uri != null && uri.scheme == 'https' && uri.host.isNotEmpty) {
          urls.add(uri.toString());
        }
      }
    }
    // Los reportes nuevos tienen una foto; si existen varias, elección estable.
    urls.sort();
    return ResumenAvistamientoPersonal(
      id: id,
      idAnimal: fila['id_animal']?.toString(),
      nombreAnimal: nombreRelacion(fila['animal']) ?? 'Animal comunitario',
      observaciones: fila['observaciones']?.toString() ?? '',
      fecha: fecha,
      dentroCampus: dentroCampus as bool?,
      urlFotografia: urls.isEmpty ? null : urls.first,
      sedeDetectada: nombreRelacion(fila['campus']),
      zonaDetectada: nombreRelacion(fila['sector']),
      datosAmpliadosDisponibles: datosAmpliadosDisponibles,
    );
  }

  String get fechaVisible {
    final local = fecha.toLocal();
    const meses = [
      'ene.',
      'feb.',
      'mar.',
      'abr.',
      'may.',
      'jun.',
      'jul.',
      'ago.',
      'sep.',
      'oct.',
      'nov.',
      'dic.',
    ];
    String dos(int valor) => valor.toString().padLeft(2, '0');
    return '${local.day} ${meses[local.month - 1]} ${local.year} · '
        '${dos(local.hour)}:${dos(local.minute)}';
  }
}

abstract final class ServicioPerfilUsuario {
  static Future<String> actualizarMiNombre({
    required String idUsuario,
    required String nombreCompleto,
  }) async {
    if (!ConfiguracionSupabase.estaInicializado) {
      throw StateError('Supabase no está inicializado.');
    }

    final cliente = Supabase.instance.client;

    if (cliente.auth.currentSession == null ||
        cliente.auth.currentUser?.id != idUsuario) {
      throw StateError('No existe una sesión válida.');
    }

    final nombre = nombreCompleto.replaceAll(RegExp(r'\s+'), ' ').trim();

    if (nombre.runes.length < 2 || nombre.runes.length > 100) {
      throw const FormatException(
        'El nombre debe tener entre 2 y 100 caracteres.',
      );
    }

    final resultado = await cliente.rpc(
      'actualizar_mi_nombre',
      params: {'p_nombre_completo': nombre},
    );

    if (cliente.auth.currentUser?.id != idUsuario) {
      throw StateError('La sesión ha cambiado.');
    }

    if (resultado is! String || resultado.trim().isEmpty) {
      throw const FormatException('El servidor no devolvió un nombre válido.');
    }

    return resultado;
  }

  static Future<AvistamientoModelo> obtenerDetalleAvistamiento(
    String idAvistamiento,
    String idUsuario,
  ) async {
    if (!ConfiguracionSupabase.estaInicializado) {
      throw StateError('Supabase no está inicializado.');
    }

    final cliente = Supabase.instance.client;

    if (cliente.auth.currentSession == null ||
        cliente.auth.currentUser?.id != idUsuario) {
      throw StateError('No existe una sesión válida.');
    }

    // Comprobar que el avistamiento pertenece al usuario.
    final registro = await cliente
        .from('avistamientos')
        .select('id_avistamiento')
        .eq('id_avistamiento', idAvistamiento)
        .eq('id_usuario', idUsuario)
        .maybeSingle();

    if (registro == null) {
      throw StateError('El avistamiento no está disponible.');
    }

    // Recuperar el detalle mediante la función existente.
    final datos = await cliente.rpc(
      'obtener_avistamiento',
      params: {'p_id_avistamiento': idAvistamiento},
    );

    if (cliente.auth.currentUser?.id != idUsuario) {
      throw StateError('La sesión ha cambiado.');
    }

    if (datos is! Map) {
      throw const FormatException(
        'El servidor no devolvió un avistamiento válido.',
      );
    }

    final avistamiento = AvistamientoModelo.desdeMapa(
      Map<String, dynamic>.from(datos),
    );

    if (avistamiento.id != idAvistamiento ||
        (avistamiento.idUsuario != null &&
            avistamiento.idUsuario != idUsuario)) {
      throw StateError(
        'El avistamiento no corresponde al registro solicitado.',
      );
    }

    return avistamiento;
  }

  // Une las fotos autorizadas a una página de registros propios. Una respuesta
  // incompleta no se confunde con una ausencia confirmada de fotografía.
  static List<ResumenAvistamientoPersonal> interpretarPaginaAvistamientos(
    List<Map<String, dynamic>> filas,
    Object? fotos, {
    required bool datosAmpliadosDisponibles,
  }) {
    return filas
        .map((fila) {
          final id = fila['id_avistamiento']?.toString();
          final recibida = fotos is Map && fotos.containsKey(id);
          final url = fotos is Map ? fotos[id] : null;
          final uri = url is String ? Uri.tryParse(url.trim()) : null;
          final valida =
              uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
          return ResumenAvistamientoPersonal.desdeMapa(
            {
              ...fila,
              'fotos': valida
                  ? [
                      {'url_fotografia': uri.toString()},
                    ]
                  : [],
            },
            datosAmpliadosDisponibles:
                datosAmpliadosDisponibles &&
                recibida &&
                (url == null || valida),
          );
        })
        .toList(growable: false);
  }

  static Future<List<ResumenAvistamientoPersonal>> obtenerMisAvistamientos(
    String idUsuario,
  ) async {
    if (!ConfiguracionSupabase.estaInicializado) {
      throw StateError('Supabase no está inicializado.');
    }
    final cliente = Supabase.instance.client;
    void validarSesion() {
      if (cliente.auth.currentSession == null ||
          cliente.auth.currentUser?.id != idUsuario) {
        throw StateError('No existe una sesión válida.');
      }
    }

    const camposBase =
        'id_avistamiento,id_animal,fecha_avistamiento,observaciones,dentro_campus,animal:animales(nombre)';
    const camposAmpliados =
        '$camposBase,'
        'campus:zonas!avistamientos_id_campus_detectado_fkey(nombre),'
        'sector:zonas!avistamientos_id_zona_detectada_fkey(nombre)';
    const tamanioPagina = 100;
    Future<List<ResumenAvistamientoPersonal>> consultar(bool ampliado) async {
      final avistamientos = <ResumenAvistamientoPersonal>[];
      var inicio = 0;
      while (true) {
        validarSesion();
        final datos = await cliente
            .from('avistamientos')
            .select(ampliado ? camposAmpliados : camposBase)
            .eq('id_usuario', idUsuario)
            .order('fecha_avistamiento', ascending: false)
            .order('id_avistamiento', ascending: false)
            .range(inicio, inicio + tamanioPagina - 1);
        validarSesion();
        if (datos.isNotEmpty) {
          Object? fotos;
          try {
            fotos = await cliente.rpc(
              'patitas_fotos_mis_avistamientos',
              params: {
                'p_ids': datos.map((fila) => fila['id_avistamiento']).toList(),
              },
            );
          } on Exception {
            // La evidencia complementaria no debe bloquear el historial básico.
            // El modelo indica que faltan datos; el usuario puede reintentar.
          }
          validarSesion();
          avistamientos.addAll(
            interpretarPaginaAvistamientos(
              datos,
              fotos,
              datosAmpliadosDisponibles: ampliado,
            ),
          );
        }
        if (datos.length < tamanioPagina) break;
        inicio += tamanioPagina;
      }
      validarSesion();
      return List<ResumenAvistamientoPersonal>.unmodifiable(avistamientos);
    }

    validarSesion();
    try {
      return await consultar(true);
    } on PostgrestException catch (error) {
      // No ampliar permisos. Si una relación no está expuesta, recuperar
      // desde cero el historial básico con la consulta anterior y avisar.
      // Fallos de red y errores ajenos a relaciones/permisos se propagan.
      if (![
        '42501',
        'PGRST200',
        'PGRST201',
        'PGRST204',
        '42703',
        '42P01',
      ].contains(error.code)) {
        rethrow;
      }
      return consultar(false);
    }
  }

  static Future<EstadisticasPerfil> obtenerEstadisticas(
    String idUsuario,
  ) async {
    if (!ConfiguracionSupabase.estaInicializado) {
      throw StateError('Supabase no está inicializado.');
    }

    final cliente = Supabase.instance.client;

    if (cliente.auth.currentSession == null ||
        cliente.auth.currentUser?.id != idUsuario) {
      throw StateError('No existe una sesión válida.');
    }

    final estadisticas = Map<String, dynamic>.from(
      await cliente.rpc('obtener_estadisticas_perfil_seguras') as Map,
    );

    return EstadisticasPerfil(
      avistamientos: (estadisticas['avistamientos'] as num).toInt(),
      incidencias: (estadisticas['incidencias'] as num).toInt(),
      animales: (estadisticas['animales'] as num).toInt(),
    );
  }

  static Future<List<IncidenciaModelo>> obtenerMisIncidencias(
    String idUsuario,
  ) async {
    if (!ConfiguracionSupabase.estaInicializado) {
      throw StateError('Supabase no está inicializado.');
    }

    final cliente = Supabase.instance.client;

    if (cliente.auth.currentSession == null ||
        cliente.auth.currentUser?.id != idUsuario) {
      throw StateError('No existe una sesión válida.');
    }

    final incidencias = <IncidenciaModelo>[];
    const tamanioPagina = 100;
    int inicio = 0;

    while (true) {
      final datos = await cliente.rpc(
        'listar_mis_incidencias_seguras',
        params: {'p_limite': tamanioPagina, 'p_desplazamiento': inicio},
      ) as List;

      for (final fila in datos) {
        final mapa = Map<String, dynamic>.from(fila);
        final animal = mapa['animal'];

        if (animal is Map) {
          mapa['nombre_animal'] = animal['nombre'];
          mapa['identificador_animal'] = animal['identificador'];
          mapa['especie_animal'] = animal['especie'];
        }

        incidencias.add(IncidenciaModelo.desdeMapa(mapa));
      }

      if (datos.length < tamanioPagina) {
        break;
      }

      inicio += tamanioPagina;
    }

    return List<IncidenciaModelo>.unmodifiable(incidencias);
  }
}
