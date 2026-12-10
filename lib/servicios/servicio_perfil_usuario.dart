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

  const ResumenAvistamientoPersonal({
    required this.id,
    required this.idAnimal,
    required this.nombreAnimal,
    required this.observaciones,
    required this.fecha,
    required this.dentroCampus,
  });

  String get fechaVisible {
    final local = fecha.toLocal();

    String dos(int valor) => valor.toString().padLeft(2, '0');

    return '${dos(local.day)}/${dos(local.month)}/'
        '${local.year} · '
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

  static Future<List<ResumenAvistamientoPersonal>> obtenerMisAvistamientos(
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

    final avistamientos = <ResumenAvistamientoPersonal>[];

    const tamanioPagina = 100;
    int inicio = 0;

    while (true) {
      final datos = await cliente
          .from('avistamientos')
          .select('''
          id_avistamiento,
          id_animal,
          fecha_avistamiento,
          observaciones,
          dentro_campus,
          animal:animales(nombre)
        ''')
          .eq('id_usuario', idUsuario)
          .order('fecha_avistamiento', ascending: false)
          .order('id_avistamiento', ascending: false)
          .range(inicio, inicio + tamanioPagina - 1);

      for (final fila in datos) {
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

        final animal = fila['animal'];

        final nombre = animal is Map
            ? animal['nombre']?.toString().trim()
            : null;

        avistamientos.add(
          ResumenAvistamientoPersonal(
            id: id,
            idAnimal: fila['id_animal']?.toString(),
            nombreAnimal: nombre == null || nombre.isEmpty
                ? 'Animal comunitario'
                : nombre,
            observaciones: fila['observaciones']?.toString() ?? '',
            fecha: fecha,
            dentroCampus: dentroCampus as bool?,
          ),
        );
      }

      if (datos.length < tamanioPagina) {
        break;
      }

      inicio += tamanioPagina;
    }

    return List<ResumenAvistamientoPersonal>.unmodifiable(avistamientos);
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
