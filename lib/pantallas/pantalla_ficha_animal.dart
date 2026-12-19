import 'pantalla_historial_ficha_animal.dart';

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import '../componentes/componentes_animales_patitas.dart';
import '../componentes/componentes_gestion_animal.dart';
import '../componentes/placa_qr_patitas.dart';
import '../componentes/avistamientos_recientes.dart';
import '../componentes/dialogo_eliminar_ficha_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_qr_animales.dart';
import 'pantalla_evaluar_animal.dart';
import 'pantalla_zona_habitual.dart';
import 'pantalla_registro_avistamiento.dart';

//openrouter
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../modelos/avistamiento_modelo.dart';
import '../servicios/servicio_avistamientos.dart';
import '../servicios/servicio_ubicacion_campus.dart';
import '../servicios/servicio_rutas.dart';
import 'vista_mapa_campus.dart';

//fin del open router
/// Ficha remota con revision administrativa y evaluaciones separadas por rol.
Future<bool?> confirmarDesarchivadoFichaAnimal(
  BuildContext context,
  String nombre,
) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (contexto) => AlertDialog(
      backgroundColor: ColoresAnimalesPatitas.crema,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      icon: const Icon(
        Icons.unarchive_outlined,
        color: ColoresAnimalesPatitas.verde,
        size: 42,
      ),
      title: const Text(
        'Desarchivar ficha',
        style: TextStyle(
          color: ColoresAnimalesPatitas.cafe,
          fontWeight: FontWeight.w800,
        ),
      ),
      content: Text(
        '¿Deseas desarchivar la ficha de $nombre?\n\n'
        'Volverá a aparecer en el catálogo de fichas activas '
        'y conservará toda su información registrada.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(contexto).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          key: const ValueKey('confirmar_desarchivar_ficha'),
          onPressed: () => Navigator.of(contexto).pop(true),
          style: FilledButton.styleFrom(
            backgroundColor: ColoresAnimalesPatitas.verde,
            foregroundColor: Colors.white,
          ),
          icon: const Icon(Icons.unarchive_outlined),
          label: const Text('Desarchivar'),
        ),
      ],
    ),
  );
}

class PantallaFichaAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo? perfil;
  // Contexto de solicitud activa; nulo para evaluaciones normales.
  final String? idReevaluacion;
  final bool recargarAlIniciar;
  final TileProvider? proveedorTeselasMapa;
  final GeneradorPlacaQr? generarPlacaQr;
  final GuardadorPlacaQr? guardarPlacaQr;
  const PantallaFichaAnimal({
    super.key,
    required this.animal,
    this.perfil,
    this.idReevaluacion,
    this.recargarAlIniciar = true,
    this.proveedorTeselasMapa,
    this.generarPlacaQr,
    this.guardarPlacaQr,
  });
  @override
  State<PantallaFichaAnimal> createState() => _EstadoFichaAnimal();
}

class _EstadoFichaAnimal extends State<PantallaFichaAnimal>
    with SingleTickerProviderStateMixin {
  late final TabController _controlPestanas;
  late AnimalModelo animal = widget.animal;
  bool _cargando = false;
  bool _archivando = false;
  bool _desarchivando = false;
  bool _eliminando = false;
  bool _eliminada = false;

  bool get _esAdministradorActivo =>
      widget.perfil?.activo == true &&
      widget.perfil?.rolActivo == RolUsuario.administrador;

  bool get _puedeArchivarFicha =>
      _esAdministradorActivo && !_eliminada && animal.permiteArchivadoOrdinario;

  bool get _puedeRestaurarFicha =>
      _esAdministradorActivo &&
      !animal.esDemostracion &&
      !_eliminada &&
      animal.permiteRestauracionOrdinaria;

  bool get _puedeEliminarFicha =>
      _esAdministradorActivo && !_eliminada && animal.permiteEliminacionLogica;
  String? _error;
  //openrouter
  bool _probandoRuta = false;
  AvistamientoModelo? _ultimoAvistamientoReporte;
  bool _cargandoUltimoAvistamiento = false;
  bool _errorUltimoAvistamiento = false;

  //fin del open router
  @override
  void initState() {
    super.initState();
    _controlPestanas = TabController(length: 4, vsync: this);
    if (widget.perfil != null && !animal.esDemostracion) {
      if (widget.recargarAlIniciar) {
        _recargar();
      } else {
        _cargarUltimoAvistamiento();
      }
    }
  }

  @override
  void dispose() {
    _controlPestanas.dispose();
    super.dispose();
  }

  //openrouter

  Future<void> _cargarUltimoAvistamiento() async {
    setState(() {
      _cargandoUltimoAvistamiento = true;
      _errorUltimoAvistamiento = false;
    });
    try {
      final reportes = await ServicioAvistamientos.proveedor.listar(
        idAnimal: animal.id,
        limite: 1,
      );
      if (!mounted) return;
      setState(() {
        _ultimoAvistamientoReporte = reportes.isNotEmpty
            ? reportes.first
            : null;
      });
    } catch (_) {
      if (mounted) setState(() => _errorUltimoAvistamiento = true);
    } finally {
      if (mounted) setState(() => _cargandoUltimoAvistamiento = false);
    }
  }

  Future<void> _trazarRutaUltimoAvistamiento() async {
    if (_probandoRuta) return;

    if (animal.esDemostracion || widget.perfil == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'La ruta solo está disponible para animales registrados.',
          ),
        ),
      );
      return;
    }

    setState(() => _probandoRuta = true);

    try {
      // 1. Consultar el último avistamiento del animal.
      final reportes = await ServicioAvistamientos.proveedor.listar(
        idAnimal: animal.id,
        limite: 1,
      );

      if (reportes.isEmpty) {
        throw const ErrorRutas(
          'Este animal todavía no tiene avistamientos registrados.',
        );
      }

      final ultimo = reportes.first;
      if (!ultimo.tieneCoordenadasValidas) {
        throw const ErrorRutas(
          'El último avistamiento registrado no cuenta con coordenadas válidas.',
        );
      }
      final destino = LatLng(ultimo.latitud, ultimo.longitud);

      // 2. Obtener la ubicación actual del teléfono.
      final resultado =
          await ServicioUbicacionCampus.solicitarUbicacionActual();

      if (!resultado.exito || resultado.ubicacion == null) {
        throw ErrorRutas(
          resultado.mensajeError ?? 'No se pudo obtener tu ubicación.',
        );
      }

      final origen = resultado.ubicacion!.coordenadas;

      // 3. Solicitar la ruta a OpenRouteService.
      final ruta = await ServicioRutas.calcular(
        origen: origen,
        destino: destino,
      );

      if (!mounted) return;

      setState(() {
        _probandoRuta = false;
        _ultimoAvistamientoReporte = ultimo;
      });

      // 4. Abrir el mapa con la ruta calculada.
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: ColoresAnimalesPatitas.crema,
            appBar: AppBar(
              backgroundColor: ColoresAnimalesPatitas.crema,
              foregroundColor: ColoresAnimalesPatitas.cafe,
              surfaceTintColor: Colors.transparent,
              title: Text('Ruta hacia ${animal.nombre}'),
            ),
            body: VistaMapaCampus(
              perfil: widget.perfil!,
              proveedorTeselas: widget.proveedorTeselasMapa,
              rutaInicial: ruta,
              nombreAnimalRuta: animal.nombre,
              detalleAvistamientoRuta:
                  '${ultimo.fechaVisible} (${ultimo.coordenadas})',
              avistamientoRuta: ultimo,
            ),
          ),
        ),
      );
    } catch (error) {
      debugPrint('Error al trazar ruta: $error');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No se pudo trazar la ruta: ${ServicioRutas.mensajeError(error)}',
          ),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted && _probandoRuta) {
        setState(() => _probandoRuta = false);
      }
    }
  }

  //fin del open router
  Future<void> _recargar() async {
    if (_cargando ||
        _archivando ||
        _desarchivando ||
        _eliminando ||
        _eliminada) {
      return;
    }
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final actual = await ServicioAnimales.proveedor.obtener(animal.id);
      if (!mounted) return;
      setState(() => animal = actual);
      await _cargarUltimoAvistamiento();
    } catch (error) {
      if (mounted) {
        setState(() => _error = ServicioAnimales.mensajeError(error));
      }
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  Future<void> _reportarAvistamiento() async {
    if (_cargando ||
        _archivando ||
        _desarchivando ||
        _eliminando ||
        _eliminada) {
      return;
    }
    final perfil = widget.perfil;

    if (!animal.activo ||
        perfil == null ||
        !perfil.activo ||
        animal.esDemostracion) {
      _mostrarAvisoPendiente(
        context,
        'Reporte de avistamiento',
        'Solo los usuarios activos pueden reportar '
            'avistamientos de animales registrados.',
      );
      return;
    }

    final guardado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PantallaRegistroAvistamiento(
          perfil: perfil,
          idAnimalInicial: animal.id,
        ),
      ),
    );

    if (!mounted || guardado != true) return;

    await _recargar();

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Avistamiento y fotografía guardados.')),
    );
  }

  Future<void> _evaluar(TipoEvaluacionAnimal tipo) async {
    final perfil = widget.perfil;
    if (perfil == null ||
        !perfil.activo ||
        !animal.activo ||
        animal.esDemostracion ||
        _cargando ||
        _archivando ||
        _desarchivando ||
        _eliminando ||
        _eliminada) {
      return;
    }
    if (tipo == TipoEvaluacionAnimal.revision
        ? !perfil.rol.puedeRevisarRegistros
        : !perfil.rol.puedeValidarSalud) {
      return;
    }
    final actualizado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => tipo == TipoEvaluacionAnimal.vacunacion
            ? PantallaGestionSanitaria(animal: animal)
            : PantallaEvaluarAnimal(
                animal: animal,
                tipo: tipo,
                idReevaluacion: tipo == TipoEvaluacionAnimal.comportamiento
                    ? widget.idReevaluacion
                    : null,
              ),
      ),
    );
    if (actualizado == true && mounted) {
      ServicioAnimales.notificarCambio();
      await _recargar();
    }
  }

  bool get _puedeAsignarZona {
    final perfilActual = widget.perfil;
    if (perfilActual == null ||
        !perfilActual.activo ||
        !animal.activo ||
        animal.esDemostracion) {
      return false;
    }
    if (perfilActual.rolActivo == RolUsuario.administrador) return true;
    return perfilActual.rolActivo == RolUsuario.personalAutorizado &&
        animal.permiteVerificacionFisica &&
        animal.revisionAsignadaAlUsuario(perfilActual.idUsuario);
  }

  Future<void> _asignarZonaHabitual() async {
    if (!_puedeAsignarZona ||
        _cargando ||
        _archivando ||
        _desarchivando ||
        _eliminando ||
        _eliminada) {
      return;
    }
    final actualizado = await Navigator.of(context).push<AnimalModelo>(
      MaterialPageRoute(builder: (_) => PantallaZonaHabitual(animal: animal)),
    );
    if (actualizado != null && mounted) {
      setState(() => animal = actualizado);
      ServicioAnimales.notificarCambio();
    }
  }

  Future<void> _archivarFicha() async {
    if (!_puedeArchivarFicha) return;

    final perfilActual = widget.perfil;
    if (_archivando ||
        _desarchivando ||
        _eliminando ||
        _eliminada ||
        _cargando ||
        perfilActual == null ||
        !perfilActual.activo ||
        perfilActual.rol != RolUsuario.administrador ||
        !animal.activo ||
        animal.esDemostracion) {
      return;
    }

    final confirmar = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: const Text('Archivar ficha'),
        content: Text(
          '¿Archivar la ficha de ${animal.nombre}?\n\n'
          'Dejará de aparecer como ficha activa para la comunidad, pero se conservarán los avistamientos y las incidencias registradas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(contexto).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const ValueKey('confirmar_archivar_ficha'),
            onPressed: () => Navigator.of(contexto).pop(true),
            child: const Text('Archivar'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmar != true ||
        _archivando ||
        _desarchivando ||
        _eliminando ||
        _eliminada ||
        _cargando ||
        !animal.activo ||
        widget.perfil?.activo != true ||
        widget.perfil?.rol != RolUsuario.administrador) {
      return;
    }

    setState(() => _archivando = true);
    try {
      if (!mounted || !_puedeArchivarFicha) {
        if (mounted) setState(() => _archivando = false);
        return;
      }
      final actualizada = await ServicioAnimales.proveedor.archivar(animal.id);
      if (!mounted) return;
      setState(() {
        animal = actualizada;
        _archivando = false;
      });
      ServicioAnimales.notificarCambio();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Ficha archivada. Se conservan los avistamientos y las incidencias.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _archivando = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    }
  }

  Future<void> _desarchivarFicha() async {
    if (!_puedeRestaurarFicha) return;

    final perfilActual = widget.perfil;

    // Validar los permisos y el estado de la ficha.
    if (_desarchivando ||
        _eliminando ||
        _eliminada ||
        _archivando ||
        _cargando ||
        perfilActual == null ||
        !perfilActual.activo ||
        perfilActual.rolActivo != RolUsuario.administrador ||
        animal.activo ||
        animal.esDemostracion) {
      return;
    }

    setState(() => _desarchivando = true);

    try {
      // Solicitar confirmación al administrador.

      final confirmar = await confirmarDesarchivadoFichaAnimal(
        context,
        animal.nombre,
      );

      if (!mounted || confirmar != true) return;

      // Volver a comprobar los permisos después del diálogo.
      if (!_puedeRestaurarFicha) {
        return;
      }

      // Restaurar mediante Supabase.
      final actualizada = await ServicioAnimales.proveedor.desarchivar(
        animal.id,
      );

      if (!mounted) return;

      setState(() {
        animal = actualizada;
      });

      // Notificar al catálogo que la ficha cambió.
      ServicioAnimales.notificarCambio();

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ficha desarchivada correctamente.'),
          backgroundColor: ColoresAnimalesPatitas.verde,
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    } finally {
      if (mounted) {
        setState(() => _desarchivando = false);
      }
    }
  }

  Future<void> _eliminarFicha() async {
    if (!_puedeEliminarFicha ||
        _eliminando ||
        _archivando ||
        _desarchivando ||
        _cargando ||
        _error != null) {
      return;
    }
    final id = animal.id;
    final idUsuario = widget.perfil?.idUsuario;
    setState(() => _eliminando = true);
    try {
      final motivo = await confirmarEliminacionFichaAnimal(
        context,
        animal.nombre,
      );
      if (!mounted || motivo == null) return;
      if (!_puedeEliminarFicha ||
          animal.id != id ||
          widget.perfil?.idUsuario != idUsuario ||
          _error != null) {
        return;
      }
      await ServicioAnimales.eliminarFicha(
        id,
        motivo: motivo,
        confirmacion: 'ELIMINAR',
      );
      if (!mounted) return;
      setState(() => _eliminada = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ficha eliminada correctamente.')),
      );
      if (ModalRoute.of(context)?.isCurrent == true &&
          Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    } finally {
      if (mounted) setState(() => _eliminando = false);
    }
  }

  void _mostrarAvisoPendiente(
    BuildContext contexto,
    String titulo,
    String mensaje,
  ) {
    showDialog<void>(
      context: contexto,
      builder: (contextoDialogo) => AlertDialog(
        backgroundColor: ColoresAnimalesPatitas.crema,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          titulo,
          style: const TextStyle(color: ColoresAnimalesPatitas.cafe),
        ),
        scrollable: true,
        content: Text(mensaje),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(contextoDialogo).pop(),
            style: TextButton.styleFrom(
              foregroundColor: ColoresAnimalesPatitas.verde,
            ),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_eliminada) {
      return Scaffold(
        backgroundColor: ColoresAnimalesPatitas.crema,
        appBar: AppBar(
          backgroundColor: ColoresAnimalesPatitas.crema,
          foregroundColor: ColoresAnimalesPatitas.cafe,
          surfaceTintColor: Colors.transparent,
          title: const Text('Ficha eliminada'),
        ),
        body: const Center(child: Text('La ficha ya no está disponible.')),
      );
    }
    return Scaffold(
      backgroundColor: ColoresAnimalesPatitas.crema,
      appBar: AppBar(
        backgroundColor: ColoresAnimalesPatitas.crema,
        foregroundColor: ColoresAnimalesPatitas.cafe,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: 'Volver al catálogo',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        actions: [
          if (widget.perfil != null)
            IconButton(
              tooltip: 'Actualizar ficha',
              onPressed:
                  _cargando || _archivando || _desarchivando || _eliminando
                  ? null
                  : _recargar,
              icon: const Icon(Icons.refresh),
            ),
        ],
        title: const Text(
          'Ficha del animal',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: _eliminando
          ? const Center(child: CircularProgressIndicator())
          : _cargando
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    FilledButton(
                      onPressed: _recargar,
                      child: const Text('Reintentar consulta'),
                    ),
                  ],
                ),
              ),
            )
          : Stack(
              children: [
                Positioned.fill(
                  child: ExcludeSemantics(
                    child: Image.asset(
                      'assets/imagenes/fondo_autenticacion.png',
                      fit: BoxFit.cover,
                      errorBuilder: (contexto, error, traza) =>
                          const SizedBox.shrink(),
                    ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: NestedScrollView(
                    key: const ValueKey('contenido_ficha_animal'),
                    headerSliverBuilder: (contexto, desplazado) => [
                      SliverToBoxAdapter(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (animal.esDemostracion) ...[
                                    const AvisoDemostracionAnimales(),
                                    const SizedBox(height: 12),
                                  ],
                                  _construirEncabezado(),
                                  if (_accionesGestionFicha().isNotEmpty) ...[
                                    const SizedBox(height: 10),
                                    OutlinedButton.icon(
                                      key: const ValueKey(
                                        'gestionar_ficha_animal',
                                      ),
                                      onPressed: _mostrarGestionFicha,
                                      icon: const Icon(Icons.settings_outlined),
                                      label: const Text('Gestionar ficha'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor:
                                            ColoresAnimalesPatitas.verde,
                                        backgroundColor: Colors.white,
                                        minimumSize: const Size(48, 48),
                                        side: const BorderSide(
                                          color: ColoresAnimalesPatitas.verde,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                        ),
                                        textStyle: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      SliverOverlapAbsorber(
                        handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                          contexto,
                        ),
                        sliver: SliverPersistentHeader(
                          pinned: true,
                          delegate: _CabeceraPestanasFicha(
                            TabBar(
                              controller: _controlPestanas,
                              isScrollable:
                                  MediaQuery.textScalerOf(contexto).scale(12) >
                                  16,
                              labelColor: ColoresAnimalesPatitas.verde,
                              unselectedLabelColor:
                                  ColoresAnimalesPatitas.texto,
                              indicatorColor: ColoresAnimalesPatitas.verde,
                              indicatorWeight: 3,
                              indicatorSize: TabBarIndicatorSize.tab,
                              labelPadding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              labelStyle: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                              unselectedLabelStyle: const TextStyle(
                                fontSize: 12,
                              ),
                              tabs: [
                                Tab(
                                  height:
                                      72.0 +
                                      (MediaQuery.textScalerOf(contexto)
                                                  .scale(12) -
                                              12)
                                          .clamp(0.0, 48.0)
                                          .toDouble(),
                                  key: const ValueKey('pestana_informacion'),
                                  icon: const Icon(Icons.info_outline),
                                  text: 'Información',
                                ),
                                Tab(
                                  height:
                                      72.0 +
                                      (MediaQuery.textScalerOf(contexto)
                                                  .scale(12) -
                                              12)
                                          .clamp(0.0, 48.0)
                                          .toDouble(),
                                  key: const ValueKey('pestana_ubicacion'),
                                  icon: const Icon(Icons.location_on_outlined),
                                  text: 'Ubicación',
                                ),
                                Tab(
                                  height:
                                      72.0 +
                                      (MediaQuery.textScalerOf(contexto)
                                                  .scale(12) -
                                              12)
                                          .clamp(0.0, 48.0)
                                          .toDouble(),
                                  key: const ValueKey('pestana_salud'),
                                  icon: const Icon(
                                    Icons.medical_services_outlined,
                                  ),
                                  text: 'Salud',
                                ),
                                Tab(
                                  height:
                                      72.0 +
                                      (MediaQuery.textScalerOf(contexto)
                                                  .scale(12) -
                                              12)
                                          .clamp(0.0, 48.0)
                                          .toDouble(),
                                  key: const ValueKey('pestana_qr'),
                                  icon: const Icon(Icons.qr_code_2_rounded),
                                  text: 'QR',
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                    body: TabBarView(
                      controller: _controlPestanas,
                      children: [
                        _paginaPestana('informacion', _contenidoInformacion()),
                        _paginaPestana('ubicacion', _contenidoUbicacion()),
                        _paginaPestana('salud', [_construirVacunasYCuidados()]),
                        _paginaPestana('qr', [
                          TarjetaQrAnimalPatitas(
                            key: ValueKey(animal.id),
                            animal: animal,
                            perfil: widget.perfil,
                            generarPlacaQr: widget.generarPlacaQr,
                            guardarPlacaQr: widget.guardarPlacaQr,
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _paginaPestana(String nombre, List<Widget> contenido) {
    return Builder(
      builder: (contexto) => CustomScrollView(
        key: PageStorageKey<String>('ficha_${animal.id}_$nombre'),
        slivers: [
          SliverOverlapInjector(
            handle: NestedScrollView.sliverOverlapAbsorberHandleFor(contexto),
          ),
          SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...contenido,
                      const SizedBox(height: 14),
                      TextButton.icon(
                        key: ValueKey(
                          nombre == 'informacion'
                              ? 'volver_catalogo_desde_ficha'
                              : 'volver_catalogo_desde_ficha_$nombre',
                        ),
                        onPressed: () => Navigator.of(context).maybePop(),
                        style: TextButton.styleFrom(
                          foregroundColor: ColoresAnimalesPatitas.verde,
                          minimumSize: const Size(48, 48),
                        ),
                        icon: const Icon(Icons.arrow_back_rounded),
                        label: const Text('Volver al catálogo'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _contenidoInformacion() => [
    if (animal.reevaluacionPendiente) ...[
      const AvisoReevaluacionAnimal(),
      const SizedBox(height: 10),
    ],
    _TarjetaInformacionAnimal(
      titulo: 'Información general',
      icono: Icons.info_outline,
      detalle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _FilaDatoFicha(
            icono: Icons.pets_rounded,
            etiqueta: 'Especie',
            valor: textoAnimalVisible(animal.especie),
          ),
          const Divider(height: 1, color: ColoresAnimalesPatitas.borde),
          _FilaDatoFicha(
            icono: Icons.wc_rounded,
            etiqueta: 'Sexo',
            valor: textoAnimalVisible(animal.sexo),
          ),
          const Divider(height: 1, color: ColoresAnimalesPatitas.borde),
          _FilaDatoFicha(
            icono: Icons.badge_outlined,
            etiqueta: 'Raza',
            valor: animal.raza.trim().isEmpty
                ? 'Sin registrar'
                : animal.raza.trim(),
          ),
        ],
      ),
    ),
    const SizedBox(height: 10),
    _TarjetaInformacionAnimal(
      titulo: 'Características físicas',
      icono: Icons.badge_outlined,
      contenido: textoAnimalVisible(animal.caracteristicasFisicas),
    ),
    const SizedBox(height: 10),
    _TarjetaInformacionAnimal(
      titulo: 'Comportamiento',
      icono: Icons.pets_rounded,
      detalle: animal.comportamientoVisible == 'Pendiente'
          ? const _AvisoComportamientoPendiente()
          : null,
      contenido: animal.comportamientoVisible,
    ),
    const SizedBox(height: 10),
    _TarjetaInformacionAnimal(
      titulo: 'Recomendaciones de interacción',
      icono: Icons.favorite_border_rounded,
      contenido: textoAnimalVisible(animal.recomendaciones),
    ),
  ];

  List<Widget> _contenidoUbicacion() => [
    _construirAvisoMapa(),
    const SizedBox(height: 10),
    _TarjetaInformacionAnimal(
      titulo: 'Zona habitual',
      icono: Icons.location_on_outlined,
      contenido: animal.zonaHabitual.trim().isEmpty
          ? 'Sin asignar'
          : textoAnimalVisible(animal.zonaHabitual),
      fondoIcono: ColoresAnimalesPatitas.durazno,
      colorIcono: ColoresAnimalesPatitas.naranja,
    ),
    if (!animal.esDemostracion && widget.perfil != null) ...[
      const SizedBox(height: 10),
      _construirConsultaAvistamientos(),
    ],
    const SizedBox(height: 10),
    const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 18, color: ColoresAnimalesPatitas.verde),
        SizedBox(width: 8),
        Expanded(
          child: Text(
            'Ubicación basada en reportes de la comunidad, no en rastreo GPS en tiempo real.',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: ColoresAnimalesPatitas.texto,
            ),
          ),
        ),
      ],
    ),
  ];

  List<Widget> _accionesGestionFicha({
    BuildContext? contextoMenu,
    bool? soloEstadoFicha,
  }) {
    final perfilActual = widget.perfil;
    if (perfilActual == null || !perfilActual.activo || animal.esDemostracion) {
      return const [];
    }
    final accionesRol = <Widget>[
      if (perfilActual.activo &&
          !animal.esDemostracion &&
          (perfilActual.rolActivo == RolUsuario.administrador ||
              perfilActual.rolActivo == RolUsuario.personalAutorizado))
        OutlinedButton.icon(
          key: ValueKey('historial_directo_ficha_${animal.id}'),
          icon: const Icon(Icons.history_rounded),
          label: const Text('Historial de la ficha'),
          onPressed: () {
            Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => PantallaHistorialFichaAnimal(animal: animal),
              ),
            );
          },
        ),

      if (_puedeAsignarZona)
        _construirBotonAccionSecundaria(
          contextoMenu: contextoMenu,
          etiqueta: 'Asignar zona habitual',
          subtitulo: 'Definir el sector de referencia del animal en el campus',
          icono: Icons.place_outlined,
          colorFondoIcono: const Color(0xFFDFF2FE),
          colorIcono: const Color(0xFF0369A1),
          alPresionar: _asignarZonaHabitual,
        ),
      if (perfilActual.rol.puedeValidarSalud && animal.activo) ...[
        _construirBotonAccionSecundaria(
          contextoMenu: contextoMenu,
          key: const ValueKey('gestion_sanitaria'),
          etiqueta: 'Gestión sanitaria',
          subtitulo:
              '${animal.historialVacunaciones.where((v) => v.esAplicada).length} aplicadas · '
              '${animal.historialVacunaciones.where((v) => v.esProgramada).length} programadas',
          estado: EstadoEvaluacionGestion(
            estado: animal.estadoVacunacion,
            prefijo: 'Validación',
          ),
          fondoTarjeta: const Color(0xFFF1FAF4),
          icono: Icons.vaccines_rounded,
          colorFondoIcono: const Color(0xFFD8F3DC),
          colorIcono: const Color(0xFF1B4332),
          alPresionar: () => _evaluar(TipoEvaluacionAnimal.vacunacion),
        ),
        _construirBotonAccionSecundaria(
          contextoMenu: contextoMenu,
          key: const ValueKey('gestion_conductual'),
          etiqueta: 'Evaluación conductual',
          subtitulo: 'Comportamiento y recomendaciones',
          estado: EstadoEvaluacionGestion(
            estado: animal.estadoComportamiento,
            prefijo: 'Evaluación',
          ),
          fondoTarjeta: const Color(0xFFFFF6E9),
          icono: Icons.pets_rounded,
          colorFondoIcono: const Color(0xFFFDE2B8),
          colorIcono: ColoresAnimalesPatitas.cafe,
          alPresionar: () => _evaluar(TipoEvaluacionAnimal.comportamiento),
        ),
      ],
      if (perfilActual.rol.puedeAdministrarQr)
        _construirBotonAccionSecundaria(
          contextoMenu: contextoMenu,
          etiqueta: 'Administrar código QR',
          subtitulo: 'Consultar y actualizar la imagen de identificación',
          icono: Icons.qr_code_2_rounded,
          colorFondoIcono: ColoresAnimalesPatitas.menta,
          colorIcono: ColoresAnimalesPatitas.verde,
          alPresionar: () => _controlPestanas.animateTo(3),
        ),
    ];
    final accionesEstado = <Widget>[
      if (_puedeArchivarFicha)
        _construirBotonAccionSecundaria(
          contextoMenu: contextoMenu,
          key: const ValueKey('boton_archivar_ficha'),
          etiqueta: 'Archivar ficha',
          destructiva: true,
          subtitulo: _archivando ? 'Archivando ficha...' : 'Ocultar a la comunidad conservando avistamientos e incidencias',
          icono: Icons.archive_outlined,
          colorFondoIcono: const Color(0xFFFEE2E2),
          colorIcono: const Color(0xFF991B1B),
          alPresionar: _archivando || _desarchivando || _eliminando || _cargando
              ? null
              : _archivarFicha,
        ),
      if (_puedeRestaurarFicha)
        _construirBotonAccionSecundaria(
          contextoMenu: contextoMenu,
          key: const ValueKey('boton_desarchivar_ficha'),
          etiqueta: 'Desarchivar ficha',
          subtitulo: _desarchivando
              ? 'Restaurando ficha...'
              : 'Restaurar la ficha al catálogo de animales activos',
          icono: Icons.unarchive_outlined,
          colorFondoIcono: const Color(0xFFD8F3DC),
          colorIcono: ColoresAnimalesPatitas.verde,
          alPresionar: _desarchivando || _archivando || _eliminando || _cargando
              ? null
              : _desarchivarFicha,
        ),
      if (_puedeEliminarFicha)
        _construirBotonAccionSecundaria(
          contextoMenu: contextoMenu,
          key: const ValueKey('boton_eliminar_ficha'),
          etiqueta: 'Eliminar ficha',
          destructiva: true,
          subtitulo: _eliminando
              ? 'Eliminando ficha...'
              : 'Retirar definitivamente la ficha conservando el historial',
          icono: Icons.delete_forever_outlined,
          colorFondoIcono: const Color(0xFFFEE2E2),
          colorIcono: const Color(0xFF991B1B),
          alPresionar: _eliminando || _desarchivando || _archivando || _cargando
              ? null
              : _eliminarFicha,
        ),
    ];
    if (soloEstadoFicha == true) return accionesEstado;
    if (soloEstadoFicha == false) return accionesRol;
    return [...accionesRol, ...accionesEstado];
  }

  Future<void> _mostrarGestionFicha() async {
    final accion = await showModalBottomSheet<VoidCallback>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: ColoresAnimalesPatitas.crema,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (contextoMenu) {
        final acciones = _accionesGestionFicha(
          contextoMenu: contextoMenu,
          soloEstadoFicha: false,
        );
        final accionesEstado = _accionesGestionFicha(
          contextoMenu: contextoMenu,
          soloEstadoFicha: true,
        );
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(contextoMenu).height * .75,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.settings_rounded,
                        color: ColoresAnimalesPatitas.verde,
                        size: 24,
                      ),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Gestionar ficha',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            color: ColoresAnimalesPatitas.cafe,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  IdentidadGestionAnimal(animal: animal),
                  const SizedBox(height: 14),
                  for (final opcion in acciones) ...[
                    opcion,
                    const SizedBox(height: 8),
                  ],
                  if (accionesEstado.isNotEmpty) ...[
                    if (acciones.isNotEmpty) ...[
                      const Divider(color: ColoresAnimalesPatitas.borde),
                      const SizedBox(height: 4),
                    ],
                    const Text(
                      'Estado de la ficha',
                      style: TextStyle(
                        color: ColoresAnimalesPatitas.texto,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final opcion in accionesEstado) ...[
                      opcion,
                      const SizedBox(height: 8),
                    ],
                  ],
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(contextoMenu).pop(),
                    icon: const Icon(Icons.close_rounded),
                    label: const Text('Cerrar'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ColoresAnimalesPatitas.verde,
                      backgroundColor: Colors.white,
                      minimumSize: const Size(48, 48),
                      side: const BorderSide(
                        color: ColoresAnimalesPatitas.verde,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (mounted && accion != null) accion();
  }

  Widget _construirConsultaAvistamientos() {
    final perfilActual = widget.perfil!;
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: ColoresAnimalesPatitas.verde.withValues(alpha: 0.45),
          width: 1.4,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              backgroundColor: ColoresAnimalesPatitas.crema,
              appBar: AppBar(
                backgroundColor: ColoresAnimalesPatitas.crema,
                foregroundColor: ColoresAnimalesPatitas.cafe,
                surfaceTintColor: Colors.transparent,
                title: Text('Avistamientos de ${animal.nombre}'),
              ),
              body: SafeArea(
                child: ListView(
                  children: [
                    AvistamientosRecientes(
                      perfil: perfilActual,
                      idAnimal: animal.id,
                      limite: 100,
                      maximoVisible: 100,
                    ),
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Se muestran hasta 100 reportes recientes disponibles de este animal.',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                    color: ColoresAnimalesPatitas.menta,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.location_searching_rounded,
                    size: 21,
                    color: ColoresAnimalesPatitas.verde,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Consultar avistamientos',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: ColoresAnimalesPatitas.cafe,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Ver historial de ubicaciones reportadas en el campus',
                        style: TextStyle(
                          fontSize: 12,
                          color: ColoresAnimalesPatitas.texto,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: ColoresAnimalesPatitas.verde,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _construirBotonAccionSecundaria({
    BuildContext? contextoMenu,
    Key? key,
    bool destructiva = false,
    Widget? estado,
    Color? fondoTarjeta,
    required String etiqueta,
    required String subtitulo,
    required IconData icono,
    required Color colorFondoIcono,
    required Color colorIcono,
    required VoidCallback? alPresionar,
  }) {
    final colorTitulo = destructiva
        ? const Color(0xFF991B1B)
        : ColoresAnimalesPatitas.cafe;
    final colorBorde = destructiva
        ? const Color(0xFFF4CACA)
        : ColoresAnimalesPatitas.borde;
    return Material(
      key: key,
      color: destructiva
          ? const Color(0xFFFFF1F1)
          : (fondoTarjeta ?? Colors.white),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorBorde),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: alPresionar == null || contextoMenu == null
            ? alPresionar
            : () => Navigator.of(contextoMenu).pop(alPresionar),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colorFondoIcono,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(icono, size: 22, color: colorIcono),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        etiqueta,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: colorTitulo,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitulo,
                        style: const TextStyle(
                          fontSize: 12,
                          color: ColoresAnimalesPatitas.texto,
                          height: 1.25,
                        ),
                      ),
                      if (estado != null) ...[
                        const SizedBox(height: 6),
                        estado,
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.chevron_right_rounded, color: colorTitulo, size: 22),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _construirEncabezado() {
    return LayoutBuilder(
      builder: (contexto, limites) {
        final alturaFoto = (limites.maxWidth * 0.52)
            .clamp(150.0, 280.0)
            .toDouble();

        return Container(
          decoration: BoxDecoration(
            color: ColoresAnimalesPatitas.crema,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: ColoresAnimalesPatitas.borde),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipPath(
                clipper: const _RecorteOnduladoFotoFicha(),
                child: SizedBox(
                  width: double.infinity,
                  height: alturaFoto,
                  child: FotografiaAnimalPatitas(animal: animal),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            textoAnimalVisible(animal.nombre),
                            style: const TextStyle(
                              color: ColoresAnimalesPatitas.cafe,
                              fontSize: 30,
                              fontWeight: FontWeight.w900,
                              height: 1.15,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        const ExcludeSemantics(
                          child: Icon(
                            Icons.pets_rounded,
                            color: Color(0xFFC5D5BD),
                            size: 38,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    EtiquetaAnimalPatitas(
                      texto: textoAnimalVisible(animal.especie),
                      icono: Icons.pets_rounded,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        EtiquetaAnimalPatitas(
                          texto: 'Sexo: ${textoAnimalVisible(animal.sexo)}',
                        ),
                        InsigniaEstadoAnimal(animal: animal),
                        if (!animal.activo)
                          const EtiquetaAnimalPatitas(texto: 'Ficha inactiva'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Revisión administrativa: ${animal.revisionAdministrativa}',
                      style: const TextStyle(
                        color: ColoresAnimalesPatitas.texto,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (animal.observacionRevision.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(animal.observacionRevision),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _construirVacunasYCuidados() {
    final historial = animal.historialVacunaciones;
    final aplicadas = historial.where((v) => v.esAplicada).toList();
    final programadas = historial.where((v) => v.esProgramada).toList();
    final sinFecha = historial
        .where((v) => !v.esAplicada && !v.esProgramada)
        .toList();
    final anteriores = historial.isEmpty
        ? animal.vacunasAplicadas
              .map((registro) => registro.trim())
              .where((registro) => registro.isNotEmpty)
              .toList()
        : <String>[];
    final perfil = widget.perfil;
    final puedeEvaluar =
        perfil != null &&
        perfil.activo &&
        perfil.rol.puedeValidarSalud &&
        animal.activo &&
        !animal.esDemostracion;
    final pendiente = ![
      'favorable',
      'desfavorable',
    ].contains(animal.estadoVacunacion);
    final favorable = animal.estadoVacunacion == 'favorable';
    final colorEstado = pendiente
        ? const Color(0xFF805400)
        : favorable
        ? ColoresAnimalesPatitas.verde
        : const Color(0xFF991B1B);
    final fondoEstado = pendiente
        ? const Color(0xFFFFF3CD)
        : favorable
        ? ColoresAnimalesPatitas.menta
        : const Color(0xFFFEE2E2);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TarjetaInformacionAnimal(
          titulo: 'Vacunas y cuidados',
          icono: Icons.medical_services_outlined,
          detalle: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: fondoEstado,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Estado de vacunación',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: ColoresAnimalesPatitas.cafe,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          pendiente
                              ? Icons.schedule
                              : favorable
                              ? Icons.verified_outlined
                              : Icons.warning_amber_rounded,
                          color: colorEstado,
                          size: 21,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            pendiente
                                ? 'Pendiente de evaluación'
                                : animal.vacunasVisibles,
                            style: TextStyle(
                              color: colorEstado,
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _tituloSeccionSalud(
                'Historial de vacunación',
                Icons.vaccines_rounded,
              ),
              const SizedBox(height: 8),
              if (pendiente &&
                  (historial.isNotEmpty || anteriores.isNotEmpty)) ...[
                const Text(
                  'Registros disponibles sin validación vigente.',
                  style: TextStyle(
                    color: ColoresAnimalesPatitas.texto,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (aplicadas.isEmpty && anteriores.isEmpty)
                _avisoSinVacunas('No hay vacunas aplicadas registradas.')
              else ...[
                for (final vacuna in aplicadas) ...[
                  _registroVacunaFicha(vacuna),
                  const SizedBox(height: 8),
                ],
                for (final registro in anteriores) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(registro, style: const TextStyle(fontSize: 14)),
                  ),
                ],
              ],
              const SizedBox(height: 12),
              _tituloSeccionSalud(
                'Vacunas programadas',
                Icons.event_available_outlined,
              ),
              const SizedBox(height: 8),
              if (programadas.isEmpty)
                _avisoSinVacunas(
                  'No hay registros de vacunas aún no aplicadas.',
                )
              else
                for (final vacuna in programadas) ...[
                  _registroVacunaFicha(vacuna),
                  const SizedBox(height: 8),
                ],
              if (sinFecha.isNotEmpty) ...[
                const SizedBox(height: 12),
                _tituloSeccionSalud('Registros sin fecha', Icons.info_outline),
                const SizedBox(height: 8),
                for (final vacuna in sinFecha) ...[
                  _registroVacunaFicha(vacuna),
                  const SizedBox(height: 8),
                ],
              ],
              if (puedeEvaluar) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('evaluar_vacunacion_desde_salud'),
                  onPressed:
                      _cargando || _archivando || _desarchivando || _eliminando
                      ? null
                      : () => _evaluar(TipoEvaluacionAnimal.vacunacion),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ColoresAnimalesPatitas.verde,
                    side: const BorderSide(color: ColoresAnimalesPatitas.verde),
                    minimumSize: const Size(48, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.add_rounded),
                  label: const Text(
                    'Evaluar vacunación',
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        _TarjetaInformacionAnimal(
          titulo: 'Observaciones de vacunación',
          icono: Icons.assignment_outlined,
          contenido: textoAnimalVisible(animal.observacionVacunacion),
        ),
      ],
    );
  }

  Widget _tituloSeccionSalud(String titulo, IconData icono) => Row(
    children: [
      Icon(icono, size: 20, color: ColoresAnimalesPatitas.verde),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          titulo,
          style: const TextStyle(
            color: ColoresAnimalesPatitas.cafe,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ],
  );

  Widget _avisoSinVacunas(String mensaje) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFF1F3F2),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      children: [
        const Icon(
          Icons.pets_rounded,
          size: 23,
          color: ColoresAnimalesPatitas.texto,
        ),
        const SizedBox(height: 6),
        Text(
          mensaje,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: ColoresAnimalesPatitas.texto,
            fontSize: 13,
          ),
        ),
      ],
    ),
  );

  String _fechaVacunaVisible(String valor) {
    final limpio = valor.trim();
    // Una fecha de vacunación es una fecha de calendario, no un instante UTC.
    final partes = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(limpio);
    if (partes == null) return textoAnimalVisible(limpio);
    return '${partes.group(3)}/${partes.group(2)}/${partes.group(1)}';
  }

  Widget _registroVacunaFicha(VacunacionAnimal vacuna) {
    final aplicada = vacuna.esAplicada;
    final programada = vacuna.esProgramada;
    final estado = aplicada
        ? 'Aplicada'
        : programada
        ? 'Programada'
        : 'Sin fecha';
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: ColoresAnimalesPatitas.crema,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ColoresAnimalesPatitas.borde),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                aplicada ? Icons.check_circle_outline : Icons.schedule,
                color: aplicada
                    ? ColoresAnimalesPatitas.verde
                    : const Color(0xFF805400),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  textoAnimalVisible(vacuna.nombre),
                  style: const TextStyle(
                    color: ColoresAnimalesPatitas.cafe,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: aplicada
                    ? ColoresAnimalesPatitas.menta
                    : const Color(0xFFFFF3CD),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                estado,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: aplicada
                      ? ColoresAnimalesPatitas.verde
                      : const Color(0xFF805400),
                ),
              ),
            ),
          ),
          if (aplicada)
            _FilaDatoFicha(
              icono: Icons.calendar_today_outlined,
              etiqueta: 'Aplicación',
              valor: _fechaVacunaVisible(vacuna.fecha),
            ),
          if (aplicada || vacuna.tieneProximaDosis)
            _FilaDatoFicha(
              icono: Icons.event_outlined,
              etiqueta: programada ? 'Fecha prevista' : 'Próxima dosis',
              valor: vacuna.tieneProximaDosis
                  ? _fechaVacunaVisible(vacuna.proximaDosis!)
                  : 'Sin programar',
            ),
          if (vacuna.observaciones.trim().isNotEmpty) ...[
            const Divider(height: 12, color: ColoresAnimalesPatitas.borde),
            Text(
              vacuna.observaciones.trim(),
              style: const TextStyle(
                color: ColoresAnimalesPatitas.texto,
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }

  bool get _rutaDisponible =>
      !_cargandoUltimoAvistamiento &&
      !_errorUltimoAvistamiento &&
      widget.perfil?.activo == true &&
      !animal.esDemostracion &&
      _ultimoAvistamientoReporte?.tieneCoordenadasValidas == true;

  String _fechaUltimoRegistroVisible(String valor) {
    final limpio = valor.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}').hasMatch(limpio)) {
      return textoAnimalVisible(limpio);
    }
    final fecha = DateTime.tryParse(limpio)?.toLocal();
    if (fecha == null) return textoAnimalVisible(limpio);
    String dos(int numero) => numero.toString().padLeft(2, '0');
    return '${dos(fecha.day)}/${dos(fecha.month)}/${fecha.year} · '
        '${dos(fecha.hour)}:${dos(fecha.minute)}';
  }

  Widget _mapaUltimoAvistamiento(AvistamientoModelo reporte) {
    final punto = LatLng(reporte.latitud, reporte.longitud);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 168,
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: FlutterMap(
                key: ValueKey(
                  'mapa_ficha_${reporte.latitud}_${reporte.longitud}',
                ),
                options: MapOptions(
                  initialCenter: punto,
                  initialZoom: 17,
                  interactionOptions: const InteractionOptions(
                    flags: InteractiveFlag.none,
                  ),
                  backgroundColor: ColoresAnimalesPatitas.menta,
                ),
                children: [
                  TileLayer(
                    urlTemplate: ServicioUbicacionCampus.urlPlantillaTeselasOsm,
                    userAgentPackageName:
                        ServicioUbicacionCampus.identificadorAplicacionOsm,
                    tileProvider: widget.proveedorTeselasMapa,
                  ),
                  MarkerLayer(
                    markers: [
                      Marker(
                        point: punto,
                        width: 44,
                        height: 44,
                        child: const Icon(
                          Icons.location_on,
                          size: 42,
                          color: ColoresAnimalesPatitas.naranja,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Positioned(
              right: 0,
              bottom: 0,
              child: ColoredBox(
                color: Color(0xEEFFFFFF),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                  child: Text(
                    '© OpenStreetMap contributors',
                    style: TextStyle(fontSize: 10, color: Colors.black87),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _construirAvisoMapa() {
    final reporte = _ultimoAvistamientoReporte;
    final detalle = <Widget>[];
    if (_cargandoUltimoAvistamiento) {
      detalle.add(
        const Center(
          child: Padding(
            padding: EdgeInsets.all(12),
            child: CircularProgressIndicator(),
          ),
        ),
      );
      detalle.add(const Text('Consultando el último avistamiento…'));
    } else if (_errorUltimoAvistamiento) {
      detalle.add(
        const Text(
          'No se pudo consultar la ubicación. Pulsa actualizar para reintentar.',
        ),
      );
    } else if (reporte != null) {
      if (reporte.tieneCoordenadasValidas) {
        detalle.add(_mapaUltimoAvistamiento(reporte));
        detalle.add(
          const Padding(
            padding: EdgeInsets.only(top: 3),
            child: SelectableText(
              'openstreetmap.org/copyright',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 10,
                color: ColoresAnimalesPatitas.texto,
              ),
            ),
          ),
        );
      }
      detalle.add(
        _FilaDatoFicha(
          icono: Icons.calendar_today_outlined,
          etiqueta: 'Fecha',
          valor: _fechaUltimoRegistroVisible(reporte.fechaVisible),
        ),
      );
      detalle.add(
        _FilaDatoFicha(
          icono: Icons.location_on_outlined,
          etiqueta: 'Coordenadas',
          valor: reporte.tieneCoordenadasValidas
              ? reporte.coordenadas
              : 'No disponibles',
        ),
      );
      if (reporte.zonaDetectada != null &&
          reporte.zonaDetectada!.trim().isNotEmpty) {
        detalle.add(
          _FilaDatoFicha(
            icono: Icons.place_outlined,
            etiqueta: 'Sector',
            valor: reporte.zonaDetectada!.trim(),
          ),
        );
      }
      if (reporte.observaciones.trim().isNotEmpty) {
        detalle.add(
          _FilaDatoFicha(
            icono: Icons.notes_rounded,
            etiqueta: 'Observación',
            valor: reporte.observaciones.trim(),
          ),
        );
      }
    } else if (animal.ultimoAvistamiento.trim().isNotEmpty) {
      detalle.add(
        _FilaDatoFicha(
          icono: Icons.calendar_today_outlined,
          etiqueta: 'Último registro',
          valor: _fechaUltimoRegistroVisible(animal.ultimoAvistamiento),
        ),
      );
      detalle.add(
        const Text('No hay coordenadas disponibles para trazar una ruta.'),
      );
    } else {
      detalle.add(
        const Text(
          'Todavía no existen avistamientos con ubicación registrados para este animal.',
        ),
      );
    }
    return KeyedSubtree(
      key: const ValueKey('tarjeta_ubicacion_ultimo_avistamiento'),
      child: _TarjetaInformacionAnimal(
        titulo: 'Último avistamiento',
        icono: Icons.location_on_outlined,
        detalle: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...detalle,
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('trazar_ruta_ultimo_avistamiento'),
              onPressed: _rutaDisponible && !_probandoRuta
                  ? _trazarRutaUltimoAvistamiento
                  : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: ColoresAnimalesPatitas.verde,
                backgroundColor: Colors.white,
                minimumSize: const Size(48, 50),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
                side: const BorderSide(
                  color: ColoresAnimalesPatitas.verde,
                  width: 1.5,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              icon: _probandoRuta
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.directions_walk_rounded, size: 20),
              label: const Text('Cómo llegar', textAlign: TextAlign.center),
            ),
            if (animal.activo) const SizedBox(height: 8),
            if (animal.activo)
              FilledButton.icon(
                key: const ValueKey('reportar_desde_ficha'),
                onPressed: _reportarAvistamiento,
                style: FilledButton.styleFrom(
                  backgroundColor: ColoresAnimalesPatitas.naranja,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(48, 50),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                icon: const Icon(Icons.add_location_alt_outlined, size: 20),
                label: const Text(
                  'Reportar avistamiento',
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CabeceraPestanasFicha extends SliverPersistentHeaderDelegate {
  final TabBar pestanas;
  const _CabeceraPestanasFicha(this.pestanas);

  @override
  double get minExtent => pestanas.preferredSize.height;

  @override
  double get maxExtent => pestanas.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Material(
      color: ColoresAnimalesPatitas.crema,
      elevation: overlapsContent ? 2 : 0,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: pestanas,
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _CabeceraPestanasFicha oldDelegate) =>
      oldDelegate.pestanas != pestanas;
}

/// Recorta únicamente la fotografía; no modifica el archivo de imagen.
class _RecorteOnduladoFotoFicha extends CustomClipper<ui.Path> {
  const _RecorteOnduladoFotoFicha();

  @override
  ui.Path getClip(Size size) {
    final w = size.width;
    final h = size.height;

    return ui.Path()
      ..moveTo(0, 0)
      ..lineTo(w, 0)
      ..lineTo(w, h - 12)
      ..cubicTo(w * 0.78, h - 44, w * 0.68, h, w * 0.52, h)
      ..cubicTo(w * 0.30, h, w * 0.22, h - 42, 0, h - 12)
      ..close();
  }

  @override
  bool shouldReclip(covariant _RecorteOnduladoFotoFicha oldClipper) => false;
}

class _TarjetaInformacionAnimal extends StatelessWidget {
  final String titulo;
  final IconData icono;
  final String contenido;
  final Widget? detalle;
  final Color fondoIcono;
  final Color colorIcono;

  const _TarjetaInformacionAnimal({
    required this.titulo,
    required this.icono,
    this.contenido = '',
    this.detalle,
    this.fondoIcono = ColoresAnimalesPatitas.menta,
    this.colorIcono = ColoresAnimalesPatitas.verde,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ColoresAnimalesPatitas.borde),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: fondoIcono,
                  shape: BoxShape.circle,
                ),
                child: Icon(icono, color: colorIcono, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  titulo,
                  style: const TextStyle(
                    color: ColoresAnimalesPatitas.cafe,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    height: 1.25,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          detalle ??
              Text(
                contenido,
                style: const TextStyle(
                  color: ColoresAnimalesPatitas.texto,
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
        ],
      ),
    );
  }
}

class _FilaDatoFicha extends StatelessWidget {
  final IconData icono;
  final String etiqueta;
  final String valor;

  const _FilaDatoFicha({
    required this.icono,
    required this.etiqueta,
    required this.valor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icono, size: 18, color: ColoresAnimalesPatitas.cafe),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Text(
              etiqueta,
              style: const TextStyle(
                color: ColoresAnimalesPatitas.cafe,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Text(
              valor,
              style: const TextStyle(
                color: ColoresAnimalesPatitas.texto,
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AvisoComportamientoPendiente extends StatelessWidget {
  const _AvisoComportamientoPendiente();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF3CD),
        borderRadius: BorderRadius.circular(12),
      ),
      child: const Row(
        children: [
          Icon(Icons.schedule, size: 18, color: Color(0xFF805400)),
          SizedBox(width: 7),
          Expanded(
            child: Text(
              'Pendiente de evaluación',
              style: TextStyle(
                color: Color(0xFF805400),
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tarjeta de visualizacion y administracion diferenciada por rol del codigo QR
/// identificativo del animal mediante QuickChart QR Code API (RF-07).
typedef GeneradorPlacaQr = Future<Uint8List> Function({
  required Uint8List qr,
  required String nombre,
  required String? urlFotografia,
});
typedef GuardadorPlacaQr = Future<String?> Function(
  String nombre,
  Uint8List bytes,
);

class TarjetaQrAnimalPatitas extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo? perfil;

  final GeneradorPlacaQr? generarPlacaQr;
  final GuardadorPlacaQr? guardarPlacaQr;

  const TarjetaQrAnimalPatitas({
    super.key,
    required this.animal,
    this.perfil,
    this.generarPlacaQr,
    this.guardarPlacaQr,
  });

  @override
  State<TarjetaQrAnimalPatitas> createState() =>
      _EstadoTarjetaQrAnimalPatitas();
}

class _EstadoTarjetaQrAnimalPatitas extends State<TarjetaQrAnimalPatitas> {
  Uint8List? _bytesImagenQr;
  bool _cargandoQr = false;
  bool _descargandoQr = false;
  String? _errorQr;

  bool get _tieneUuidOficial =>
      !widget.animal.esDemostracion &&
      ServicioQrAnimales.esUuidAnimalValido(widget.animal.id);

  bool get _puedeAdministrarQr =>
      widget.perfil?.activo == true &&
      widget.perfil?.rol.puedeAdministrarQr == true;
  int _generacionQr = 0;

  @override
  void initState() {
    super.initState();
    _inicializarQr();
  }

  @override
  void didUpdateWidget(covariant TarjetaQrAnimalPatitas oldWidget) {
    super.didUpdateWidget(oldWidget);
    final idAnterior = oldWidget.animal.id.trim().toLowerCase();
    final idActual = widget.animal.id.trim().toLowerCase();
    if (idAnterior != idActual ||
        oldWidget.animal.esDemostracion != widget.animal.esDemostracion) {
      _inicializarQr();
    }
  }

  void _inicializarQr() {
    // Una respuesta anterior no puede reemplazar el QR de otra ficha.
    _generacionQr++;
    _bytesImagenQr = null;
    _cargandoQr = false;
    _errorQr = null;
    _clavePlacaQr = null;
    _futuroPlacaQr = null;
    if (!_tieneUuidOficial) {
      _bytesImagenQr = null;
      _cargandoQr = false;
      _errorQr = null;
      return;
    }

    final enCache = ServicioQrAnimales.obtenerImagenEnCache(widget.animal.id);
    if (enCache != null) {
      _bytesImagenQr = enCache;
      _cargandoQr = false;
      _errorQr = null;
      return;
    }

    _cargarImagenQr(forzarRecarga: false);
  }

  Future<void> _cargarImagenQr({required bool forzarRecarga}) async {
    if (!_tieneUuidOficial || _cargandoQr) return;

    final generacion = ++_generacionQr;
    setState(() {
      _cargandoQr = true;
      _errorQr = null;
    });

    try {
      final bytes = await ServicioQrAnimales.obtenerImagenQr(
        widget.animal.id,
        forzarRecarga: forzarRecarga,
      );
      if (!mounted || generacion != _generacionQr) return;
      setState(() {
        _bytesImagenQr = bytes;
        _cargandoQr = false;
        _errorQr = null;
      });
    } catch (error) {
      if (!mounted || generacion != _generacionQr) return;
      final mensaje = error is ExcepcionQrAnimal
          ? error.mensaje
          : 'No fue posible cargar el código QR identificativo en este momento.';
      setState(() {
        _cargandoQr = false;
        _errorQr = mensaje;
      });
    }
  }

  Object? _clavePlacaQr;
  Future<Uint8List>? _futuroPlacaQr;

  Future<Uint8List> _obtenerPlacaQr(Uint8List bytes) {
    final animal = widget.animal;
    final clave = (animal.id, animal.nombre, animal.urlFotografia, bytes);
    if (_clavePlacaQr != clave || _futuroPlacaQr == null) {
      _clavePlacaQr = clave;
      _futuroPlacaQr = (widget.generarPlacaQr ?? PlacaQrPatitas.generar)(
        qr: bytes,
        nombre: textoAnimalVisible(animal.nombre),
        urlFotografia: animal.urlFotografia,
      );
    }
    return _futuroPlacaQr!;
  }

  Widget _vistaPlacaQr(Uint8List bytes) {
    return FutureBuilder<Uint8List>(
      future: _obtenerPlacaQr(bytes),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return Column(
            children: [
              Container(
                key: const ValueKey('contenedor_imagen_qr_animal'),
                color: Colors.white,
                padding: const EdgeInsets.all(16),
                child: Image.memory(
                  bytes,
                  key: const ValueKey('imagen_qr_animal'),
                  width: 200,
                  height: 200,
                  filterQuality: FilterQuality.none,
                  errorBuilder: (context, error, stackTrace) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('La imagen QR recibida no se puede leer.'),
                      TextButton(
                        onPressed: _cargandoQr || _descargandoQr
                            ? null
                            : () => _cargarImagenQr(forzarRecarga: true),
                        child: const Text('Volver a obtener QR'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'No se pudo preparar la placa con fotografía. El QR sigue disponible.',
                textAlign: TextAlign.center,
              ),
              TextButton.icon(
                onPressed: _descargandoQr
                    ? null
                    : () => setState(() {
                        _clavePlacaQr = null;
                        _futuroPlacaQr = null;
                      }),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Reintentar placa'),
              ),
            ],
          );
        }
        return Center(
          child: ConstrainedBox(
            key: const ValueKey('contenedor_imagen_qr_animal'),
            constraints: const BoxConstraints(maxWidth: 360),
            child: Image.memory(
              snapshot.data!,
              key: const ValueKey('imagen_qr_animal'),
              width: double.infinity,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.none,
              semanticLabel:
                  'Placa con código QR identificativo de ${textoAnimalVisible(widget.animal.nombre)}',
            ),
          ),
        );
      },
    );
  }

  Future<void> _descargarImagenQr() async {
    if (!_puedeAdministrarQr ||
        !_tieneUuidOficial ||
        _cargandoQr ||
        _descargandoQr ||
        _errorQr != null) {
      return;
    }
    final bytes = _bytesImagenQr;
    // Comprueba que la imagen corresponde al UUID de la ficha actual.
    if (bytes == null ||
        !ServicioQrAnimales.esImagenPngValida(bytes) ||
        !identical(
          bytes,
          ServicioQrAnimales.obtenerImagenEnCache(widget.animal.id),
        )) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Actualiza la imagen QR antes de descargarla.'),
        ),
      );
      return;
    }

    final nombreLimpio = widget.animal.nombre
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final nombre = nombreLimpio.isEmpty ? 'animal' : nombreLimpio;
    final nombreCorto = nombre.length > 60 ? nombre.substring(0, 60) : nombre;
    final idCorto = widget.animal.id.trim().substring(0, 8).toLowerCase();
    final archivo = 'Patitas_ESPOCH_${nombreCorto}_${idCorto}_Placa_QR.png';

    setState(() => _descargandoQr = true);
    try {
      final animal = widget.animal;
      final placa = await _obtenerPlacaQr(bytes);
      if (!mounted) return;
      if (!_puedeAdministrarQr ||
          widget.animal.id != animal.id ||
          widget.animal.nombre != animal.nombre ||
          widget.animal.urlFotografia != animal.urlFotografia ||
          !identical(_bytesImagenQr, bytes) ||
          _cargandoQr ||
          _errorQr != null) {
        throw StateError('La ficha o el QR cambio durante la generacion.');
      }
      final guardar = widget.guardarPlacaQr;
      final resultado = guardar != null
          ? await guardar(archivo, placa)
          : await FilePicker.saveFile(
              fileName: archivo,
              bytes: placa,
              mimeType: 'image/png',
              dialogTitle: 'Guardar placa QR',
            );
      if (!mounted || resultado == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Placa QR exportada en formato PNG.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo preparar o guardar la placa QR. Reintenta la placa.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _descargandoQr = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contenidoCanonico = _tieneUuidOficial
        ? ServicioQrAnimales.construirContenidoQrAnimal(widget.animal.id)
        : null;

    return Container(
      key: const ValueKey('tarjeta_qr_animal'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ColoresAnimalesPatitas.borde),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  color: ColoresAnimalesPatitas.menta,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.qr_code_2_rounded,
                  color: ColoresAnimalesPatitas.verde,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Identificación digital',
                  style: TextStyle(
                    color: ColoresAnimalesPatitas.cafe,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (!_tieneUuidOficial)
            Container(
              key: const ValueKey('qr_no_disponible_demostracion'),
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ColoresAnimalesPatitas.crema,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: ColoresAnimalesPatitas.borde),
              ),
              child: const Text(
                'El código QR identificativo se genera automáticamente para las '
                'fichas registradas en el servidor con un identificador UUID oficial.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: ColoresAnimalesPatitas.texto,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
            )
          else if (_cargandoQr && _bytesImagenQr == null)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    CircularProgressIndicator(
                      key: ValueKey('indicador_carga_qr_animal'),
                    ),
                    SizedBox(height: 12),
                    Text(
                      'Generando código QR identificativo...',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: ColoresAnimalesPatitas.texto,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (_errorQr != null)
            Container(
              key: const ValueKey('estado_error_qr_animal'),
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ColoresAnimalesPatitas.durazno,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  const Icon(
                    Icons.wifi_off_rounded,
                    color: ColoresAnimalesPatitas.naranja,
                    size: 28,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _errorQr!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: ColoresAnimalesPatitas.cafe,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('reintentar_qr_animal'),
                    onPressed: _cargandoQr
                        ? null
                        : () => _cargarImagenQr(forzarRecarga: true),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ColoresAnimalesPatitas.verde,
                      backgroundColor: Colors.white,
                      side: const BorderSide(
                        color: ColoresAnimalesPatitas.verde,
                      ),
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Reintentar carga de QR'),
                  ),
                ],
              ),
            )
          else if (_bytesImagenQr != null)
            _vistaPlacaQr(_bytesImagenQr!),
          const SizedBox(height: 12),
          const SizedBox(height: 8),
          const Text(
            'Identificador único',
            textAlign: TextAlign.center,
            style: TextStyle(color: ColoresAnimalesPatitas.texto, fontSize: 12),
          ),
          const SizedBox(height: 4),
          SelectableText(
            textoAnimalVisible(widget.animal.identificador),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: ColoresAnimalesPatitas.cafe,
              fontWeight: FontWeight.w700,
              fontSize: 12,
              height: 1.4,
            ),
          ),
          if (_tieneUuidOficial &&
              _puedeAdministrarQr &&
              contenidoCanonico != null) ...[
            const SizedBox(height: 14),
            Container(
              key: const ValueKey('panel_administracion_qr'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ColoresAnimalesPatitas.crema,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: ColoresAnimalesPatitas.borde),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Administración del código QR',
                    style: TextStyle(
                      color: ColoresAnimalesPatitas.verde,
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    key: const ValueKey('descargar_qr_admin'),
                    onPressed:
                        _cargandoQr ||
                            _descargandoQr ||
                            _errorQr != null ||
                            _bytesImagenQr == null
                        ? null
                        : _descargarImagenQr,
                    style: _estiloAccionQr(ColoresAnimalesPatitas.verde),
                    icon: _descargandoQr
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_rounded, size: 18),
                    label: Text(
                      _descargandoQr
                          ? 'Guardando placa...'
                          : 'Descargar placa QR',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('regenerar_qr_admin'),
                    onPressed: _cargandoQr
                        ? null
                        : () => _cargarImagenQr(forzarRecarga: true),
                    style: _estiloAccionQr(ColoresAnimalesPatitas.cafe),
                    icon: _cargandoQr
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text(
                      'Actualizar imagen QR',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Contenido codificado inmutable',
                    style: TextStyle(
                      color: ColoresAnimalesPatitas.texto,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    contenidoCanonico,
                    key: const ValueKey('contenido_canonico_qr_admin'),
                    style: const TextStyle(
                      color: ColoresAnimalesPatitas.cafe,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'No cambia al actualizar el nombre o las evaluaciones.',
                    style: TextStyle(
                      color: ColoresAnimalesPatitas.texto,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ColoresAnimalesPatitas.menta,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline,
                  size: 20,
                  color: ColoresAnimalesPatitas.verde,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Este código QR identifica al animal y abre su ficha digital en '
                    'Patitas ESPOCH. Los animales no portan dispositivos de rastreo GPS.',
                    style: TextStyle(
                      color: ColoresAnimalesPatitas.texto,
                      fontSize: 12.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  ButtonStyle _estiloAccionQr(Color color) {
    return OutlinedButton.styleFrom(
      foregroundColor: color,
      backgroundColor: Colors.white,
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      side: BorderSide(color: color),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
    );
  }
}
