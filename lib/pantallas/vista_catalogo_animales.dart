import 'package:flutter/material.dart';

import '../componentes/componentes_animales_patitas.dart';
import '../componentes/componentes_listados_patitas.dart';
import '../componentes/acciones_revision_animal.dart';
import '../componentes/componentes_revision_animal.dart';
import '../componentes/dialogo_eliminar_ficha_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/atencion_revision_animal.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_revision_animales.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_ficha_animal.dart';

enum _FiltroRevisionUnificada { porAtender, misRevisiones, todas, porEstado }

/// Catálogo remoto. Las muestras solo se usan cuando se inyectan expresamente en pruebas.
class VistaCatalogoAnimales extends StatefulWidget {
  final List<AnimalModelo>? animales;
  final PerfilUsuarioModelo? perfil;
  final bool soloPropios;
  final bool soloActivos;
  final bool soloFichasPendientesSalud;
  final bool soloRegistrosPendientesRevision;
  final bool habilitarGestionArchivadas;
  final bool actualizarEnBarra;
  final bool revisionCompleta;
  final bool soloMisRevisiones;
  final bool iniciarPorAtender;
  final bool soloDecisionesPendientes;
  final SeccionRevisionAnimal seccionInicialRevision;
  const VistaCatalogoAnimales({
    super.key,
    this.animales,
    this.perfil,
    this.soloPropios = false,
    this.soloActivos = false,
    this.soloFichasPendientesSalud = false,
    this.soloRegistrosPendientesRevision = false,
    this.habilitarGestionArchivadas = false,
    this.actualizarEnBarra = false,
    this.revisionCompleta = false,
    this.soloMisRevisiones = false,
    this.iniciarPorAtender = false,
    this.soloDecisionesPendientes = false,
    this.seccionInicialRevision = SeccionRevisionAnimal.pendientes,
  });

  /// Criterio unico para el contador y el listado de "Fichas pendientes"
  /// de `personal_autorizado`: animales activos cuya vacunacion o comportamiento
  /// aun se encuentra en estado `'pendiente'`.
  static bool esFichaPendientePersonalAutorizado(AnimalModelo animal) =>
      animal.disponibleParaComunidad &&
      (animal.estadoVacunacion == 'pendiente' ||
          animal.estadoComportamiento == 'pendiente');

  /// Criterio para el listado de "Registros pendientes" del inicio de `administrador`:
  /// unicamente registros basicos activos con `revisionAdministrativa == 'pendiente'`,
  /// sin aplicar el filtro clinico de vacunacion/comportamiento.
  static bool esRegistroPendienteRevisionAdministrativa(AnimalModelo animal) =>
      animal.activo && animal.revisionAdministrativa == 'pendiente';

  @override
  State<VistaCatalogoAnimales> createState() => VistaCatalogoAnimalesEstado();
}

class VistaCatalogoAnimalesEstado extends State<VistaCatalogoAnimales> {
  final TextEditingController _controladorBusqueda = TextEditingController();
  final ScrollController _controladorLista = ScrollController();
  List<AnimalModelo> _todosLosAnimales = const [];
  Map<String, String> _nombresResponsables = const {};
  bool _cargando = false;
  String? _error;
  int _consulta = 0;
  @override
  void initState() {
    super.initState();
    _seccionRevision = widget.seccionInicialRevision;
    _todosLosAnimales = widget.animales ?? const [];
    if (widget.animales == null) _cargar();
    ServicioAnimales.cambios.addListener(_cambioRemoto);
  }

  void _cambioRemoto() {
    if (widget.animales == null) _cargar();
  }

  Future<void> actualizarDesdeBarra() async {
    if (!mounted || _cargando || widget.animales != null) return;
    await _cargar();
  }

  Future<void> _cargar() async {
    final consulta = ++_consulta;
    setState(() {
      _cargando = true;
      _error = null;
    });
    try {
      final datos = await ServicioAnimales.proveedor.listar(
        soloPropios: widget.soloPropios,
      );
      if (mounted && consulta == _consulta) {
        setState(() {
          _todosLosAnimales = datos;
          _nombresResponsables = const {};
        });
        if (_estiloRevision) {
          // Solo fichas asignadas a otra persona, visibles en este listado.
          final ids = datos
              .where(
                (animal) =>
                    !animal.esDemostracion &&
                    animal.tieneRevisionAsignada &&
                    !animal.revisionAsignadaAlUsuario(widget.perfil!.idUsuario),
              )
              .map((animal) => animal.id);
          try {
            final nombres =
                await ServicioRevisionAnimales.obtenerResponsablesBandeja(ids);
            if (mounted && consulta == _consulta) {
              setState(() => _nombresResponsables = nombres);
            }
          } catch (_) {
            // La consulta de nombres es auxiliar. No bloquea la revisión.
          }
        }
      }
    } catch (error) {
      if (mounted && consulta == _consulta) {
        setState(() => _error = ServicioAnimales.mensajeError(error));
      }
    } finally {
      if (mounted && consulta == _consulta) setState(() => _cargando = false);
    }
  }

  String _filtroEspecie = 'Todos';
  late SeccionRevisionAnimal _seccionRevision;
  _FiltroRevisionUnificada _filtroRevision =
      _FiltroRevisionUnificada.porAtender;
  bool get _revisionUnificada =>
      _estiloRevision && widget.iniciarPorAtender && !widget.soloMisRevisiones;

  bool get _separarDecisiones => _revisionUnificada && _esAdministradorCatalogo;

  bool _coincideRevision(AnimalModelo animal) {
    if (widget.soloDecisionesPendientes) {
      return _esAdministradorCatalogo && animal.permiteDecisionAdministrativa;
    }
    if (_separarDecisiones && animal.estaPendienteDecision) return false;
    if (!_estiloRevision || widget.soloMisRevisiones) return true;
    if (!_revisionUnificada) return _seccionRevision.contiene(animal);
    final perfil = widget.perfil!;
    switch (_filtroRevision) {
      case _FiltroRevisionUnificada.porAtender:
        return requiereAtencionRevision(animal, perfil);
      case _FiltroRevisionUnificada.misRevisiones:
        return esRevisionAsignadaPendiente(animal, perfil.idUsuario);
      case _FiltroRevisionUnificada.todas:
        return SeccionRevisionAnimal.desdeAnimal(animal) != null;
      case _FiltroRevisionUnificada.porEstado:
        return _seccionRevision.contiene(animal);
    }
  }

  bool get _estiloRevision =>
      widget.revisionCompleta &&
      !widget.soloPropios &&
      !widget.soloActivos &&
      !widget.soloFichasPendientesSalud &&
      !widget.soloRegistrosPendientesRevision &&
      !widget.habilitarGestionArchivadas &&
      widget.perfil?.activo == true &&
      (widget.perfil?.rolActivo == RolUsuario.administrador ||
          widget.perfil?.rolActivo == RolUsuario.personalAutorizado);
  String _terminoBusqueda = '';
  bool _mostrarArchivadas = false;
  String? _idArchivando;
  String? _idDesarchivando;

  String? _idEliminando;
  bool get _gestionEnCurso =>
      _idArchivando != null ||
      _idDesarchivando != null ||
      _idEliminando != null;
  bool get _estiloPersonal =>
      widget.soloPropios &&
      !widget.soloRegistrosPendientesRevision &&
      !widget.soloFichasPendientesSalud &&
      !widget.habilitarGestionArchivadas;
  static const _azulPersonal = Color(0xFF285E8D);
  static const _fondoAzulPersonal = Color(0xFFE2EFF9);

  /// Comprueba que el catálogo permite la gestión administrativa
  /// y que el usuario está utilizando el rol de administrador.
  bool get _puedeGestionarArchivadas =>
      widget.habilitarGestionArchivadas &&
      widget.perfil?.activo == true &&
      widget.perfil?.rolActivo == RolUsuario.administrador;

  /// Evita mostrar archivadas cuando se cambia a otro rol.
  bool get _consultandoArchivadas =>
      _puedeGestionarArchivadas && _mostrarArchivadas;
  bool get _esAdministradorCatalogo =>
      widget.perfil?.activo == true &&
      widget.perfil?.rolActivo == RolUsuario.administrador;

  bool get _gestionAdministrativaCatalogo =>
      widget.animales == null &&
      _esAdministradorCatalogo &&
      (_estiloRevision || _puedeGestionarArchivadas);

  bool _puedeArchivarDesdeCatalogo(AnimalModelo animal) {
    return _gestionAdministrativaCatalogo &&
        _estiloRevision &&
        animal.permiteArchivadoOrdinario;
  }

  bool _puedeEliminarDesdeCatalogo(AnimalModelo animal) {
    return _gestionAdministrativaCatalogo &&
        (_estiloRevision || _consultandoArchivadas) &&
        animal.permiteEliminacionLogica;
  }

  bool _puedeDesarchivarDesdeCatalogo(AnimalModelo animal) {
    return _gestionAdministrativaCatalogo &&
        (_estiloRevision || _consultandoArchivadas) &&
        animal.permiteRestauracionOrdinaria &&
        !animal.esDemostracion;
  }

  String _normalizarTexto(String valor) {
    return valor
        .trim()
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u');
  }

  List<AnimalModelo> get _animalesBase {
    if (widget.soloDecisionesPendientes) {
      if (!_esAdministradorCatalogo || !_estiloRevision) {
        return const <AnimalModelo>[];
      }
      return fichasUnicasPorDecidir(_todosLosAnimales, widget.perfil!);
    }
    if (widget.soloMisRevisiones) {
      if (!_estiloRevision) {
        return const <AnimalModelo>[];
      }

      final idUsuario = widget.perfil!.idUsuario;

      return _todosLosAnimales
          .where((animal) => esRevisionAsignadaPendiente(animal, idUsuario))
          .toList();
    }

    if (widget.soloRegistrosPendientesRevision) {
      return _todosLosAnimales
          .where(
            VistaCatalogoAnimales.esRegistroPendienteRevisionAdministrativa,
          )
          .toList();
    }

    if (widget.soloFichasPendientesSalud) {
      return _todosLosAnimales
          .where(VistaCatalogoAnimales.esFichaPendientePersonalAutorizado)
          .toList();
    }

    if (_revisionUnificada) {
      if (_filtroRevision == _FiltroRevisionUnificada.porAtender) {
        return _separarDecisiones
            ? fichasUnicasPorRevisar(_todosLosAnimales, widget.perfil!)
            : fichasUnicasPorAtender(_todosLosAnimales, widget.perfil!);
      }
      return <String, AnimalModelo>{
        for (final animal in _todosLosAnimales)
          if (!animal.esDemostracion &&
              (!_separarDecisiones || !animal.estaPendienteDecision) &&
              SeccionRevisionAnimal.desdeAnimal(animal) != null)
            animal.id: animal,
      }.values.toList();
    }

    if (_estiloRevision || widget.soloPropios) {
      return _todosLosAnimales;
    }

    if (_puedeGestionarArchivadas) {
      return _todosLosAnimales.where((animal) {
        if (animal.esDemostracion) {
          return false;
        }

        if (_consultandoArchivadas) {
          return animal.estaArchivada;
        }

        return animal.activo && !animal.estaRechazada;
      }).toList();
    }

    if (widget.soloActivos) {
      return _todosLosAnimales
          .where((animal) => animal.disponibleParaComunidad)
          .toList();
    }

    return _todosLosAnimales;
  }

  List<AnimalModelo> get _animalesFiltrados {
    final termino = _normalizarTexto(_terminoBusqueda);
    return _animalesBase.where((animal) {
      final especie = _normalizarTexto(animal.especie);
      final coincideEspecie =
          _filtroEspecie == 'Todos' ||
          (_filtroEspecie == 'Perros' && especie == 'perro') ||
          (_filtroEspecie == 'Gatos' && especie == 'gato');
      final coincideTexto =
          termino.isEmpty ||
          [
            animal.nombre,
            animal.zonaHabitual,
            animal.caracteristicasFisicas,
            if (_estiloRevision) animal.identificador,
          ].any((valor) => _normalizarTexto(valor).contains(termino));
      final coincideRevision = _coincideRevision(animal);
      return coincideEspecie && coincideTexto && coincideRevision;
    }).toList();
  }

  @override
  void didUpdateWidget(covariant VistaCatalogoAnimales oldWidget) {
    super.didUpdateWidget(oldWidget);

    final cambioPerfil =
        oldWidget.perfil?.idUsuario != widget.perfil?.idUsuario ||
        oldWidget.perfil?.rolActivo != widget.perfil?.rolActivo ||
        oldWidget.perfil?.activo != widget.perfil?.activo;

    final cambioModo =
        oldWidget.habilitarGestionArchivadas !=
            widget.habilitarGestionArchivadas ||
        oldWidget.soloPropios != widget.soloPropios ||
        oldWidget.revisionCompleta != widget.revisionCompleta ||
        oldWidget.seccionInicialRevision != widget.seccionInicialRevision ||
        oldWidget.soloMisRevisiones != widget.soloMisRevisiones ||
        oldWidget.iniciarPorAtender != widget.iniciarPorAtender ||
        oldWidget.soloDecisionesPendientes != widget.soloDecisionesPendientes;

    if (cambioPerfil || cambioModo) {
      _consulta++;
      _nombresResponsables = const {};
      _mostrarArchivadas = false;
      _seccionRevision = widget.seccionInicialRevision;
      _filtroRevision = _FiltroRevisionUnificada.porAtender;
      _todosLosAnimales = widget.animales ?? const [];
      _error = null;
      _cargando = false;

      if (widget.animales == null) {
        _cargar();
      }
    } else if (oldWidget.animales != widget.animales) {
      _consulta++;
      _nombresResponsables = const {};
      _todosLosAnimales = widget.animales ?? const [];
      _cargando = false;
      _error = null;

      if (widget.animales == null) {
        _cargar();
      }
    }
  }

  @override
  void dispose() {
    ServicioAnimales.cambios.removeListener(_cambioRemoto);
    _controladorBusqueda.dispose();
    _controladorLista.dispose();
    super.dispose();
  }

  void _limpiarBusqueda() {
    _controladorBusqueda.clear();
    setState(() => _terminoBusqueda = '');
  }

  void _restablecerFiltros() {
    _controladorBusqueda.clear();
    setState(() {
      _terminoBusqueda = '';
      _filtroEspecie = 'Todos';
      _filtroRevision = _FiltroRevisionUnificada.porAtender;
      _seccionRevision = widget.seccionInicialRevision;
    });
  }

  Future<void> _archivarDesdeCatalogo(AnimalModelo animal) async {
    if (!_puedeArchivarDesdeCatalogo(animal) ||
        _gestionEnCurso ||
        _cargando ||
        _error != null) {
      return;
    }

    final idUsuario = widget.perfil?.idUsuario;

    FocusManager.instance.primaryFocus?.unfocus();

    setState(() => _idArchivando = animal.id);

    try {
      final confirmar = await showDialog<bool>(
        context: context,
        builder: (contextoDialogo) => AlertDialog(
          title: const Text('Archivar ficha'),
          content: Text(
            '¿Deseas archivar la ficha de ${animal.nombre}?\n\n'
            'Dejará de estar disponible para la comunidad. '
            'Su información e historial se conservarán y '
            'podrá restaurarse posteriormente.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(contextoDialogo).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(contextoDialogo).pop(true),
              icon: const Icon(Icons.archive_outlined),
              label: const Text('Archivar ficha'),
            ),
          ],
        ),
      );

      if (!mounted || confirmar != true) return;

      if (widget.perfil?.idUsuario != idUsuario ||
          !_puedeArchivarDesdeCatalogo(animal) ||
          _cargando ||
          _error != null ||
          !_todosLosAnimales.any(
            (a) =>
                a.id == animal.id &&
                a.permiteArchivadoOrdinario &&
                a.versionFicha == animal.versionFicha &&
                a.revisionAdministrativa == animal.revisionAdministrativa,
          )) {
        return;
      }

      await ServicioAnimales.proveedor.archivar(animal.id);

      ServicioAnimales.notificarCambio();

      if (!mounted ||
          widget.perfil?.idUsuario != idUsuario ||
          !_gestionAdministrativaCatalogo) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ficha archivada correctamente.')),
      );
    } catch (error) {
      if (!mounted ||
          widget.perfil?.idUsuario != idUsuario ||
          !_gestionAdministrativaCatalogo) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ServicioAnimales.mensajeError(error)),
          backgroundColor: Colors.red.shade700,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _idArchivando = null);
      }
    }
  }

  Future<void> _desarchivarDesdeCatalogo(AnimalModelo animal) async {
    if (!_puedeDesarchivarDesdeCatalogo(animal) ||
        _gestionEnCurso ||
        _cargando) {
      return;
    }

    final idUsuario = widget.perfil?.idUsuario;

    FocusManager.instance.primaryFocus?.unfocus();

    setState(() {
      _idDesarchivando = animal.id;
    });

    try {
      // Reutilizar el diálogo de confirmación.
      final confirmar = await confirmarDesarchivadoFichaAnimal(
        context,
        animal.nombre,
      );

      if (!mounted || confirmar != true) return;

      // Comprobar nuevamente los permisos.
      if (!_puedeDesarchivarDesdeCatalogo(animal) ||
          widget.perfil?.idUsuario != idUsuario ||
          _cargando ||
          _error != null) {
        return;
      }

      // Verificar que la ficha continúa archivada.
      final sigueArchivada = _todosLosAnimales.any(
        (a) => a.id == animal.id && a.permiteRestauracionOrdinaria,
      );

      if (!sigueArchivada) {
        return;
      }

      // Ejecutar la restauración en Supabase.
      await ServicioAnimales.proveedor.desarchivar(animal.id);

      // Actualizar las pantallas que consultan animales.
      ServicioAnimales.notificarCambio();

      if (!mounted) return;

      if (widget.perfil?.idUsuario != idUsuario ||
          !_gestionAdministrativaCatalogo) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Ficha desarchivada correctamente.'),
          backgroundColor: ColoresAnimalesPatitas.verde,
        ),
      );
    } catch (error) {
      if (!mounted) return;

      if (widget.perfil?.idUsuario != idUsuario ||
          !_gestionAdministrativaCatalogo) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    } finally {
      if (mounted) {
        setState(() {
          _idDesarchivando = null;
        });
      }
    }
  }

  Future<void> _eliminarDesdeCatalogo(AnimalModelo animal) async {
    if (!_puedeEliminarDesdeCatalogo(animal) || _gestionEnCurso || _cargando) {
      return;
    }
    final idUsuario = widget.perfil?.idUsuario;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _idEliminando = animal.id);
    try {
      final motivo = await confirmarEliminacionFichaAnimal(
        context,
        animal.nombre,
      );
      if (!mounted || motivo == null) return;
      if (!_puedeEliminarDesdeCatalogo(animal) ||
          widget.perfil?.idUsuario != idUsuario ||
          _cargando ||
          _error != null ||
          !_todosLosAnimales.any(
            (a) => a.id == animal.id && a.permiteEliminacionLogica,
          )) {
        return;
      }
      await ServicioAnimales.eliminarFicha(
        animal.id,
        motivo: motivo,
        confirmacion: 'ELIMINAR',
      );
      if (!mounted) return;
      setState(() {
        _todosLosAnimales = _todosLosAnimales
            .where((a) => a.id != animal.id)
            .toList();
      });
      if (widget.perfil?.idUsuario != idUsuario ||
          !_gestionAdministrativaCatalogo) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ficha eliminada correctamente.')),
      );
    } catch (error) {
      if (!mounted ||
          widget.perfil?.idUsuario != idUsuario ||
          !_gestionAdministrativaCatalogo) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ServicioAnimales.mensajeError(error))),
      );
    } finally {
      if (mounted) setState(() => _idEliminando = null);
    }
  }

  Future<void> _abrirFicha(AnimalModelo animal) async {
    if (_gestionEnCurso) return;
    FocusManager.instance.primaryFocus?.unfocus();
    // Se conserva este State al volver: texto, especie y posición de la lista.
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (contexto) =>
            PantallaFichaAnimal(animal: animal, perfil: widget.perfil),
      ),
    );
    if (mounted && widget.animales == null) {
      await _cargar();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.soloRegistrosPendientesRevision) {
      return FondoListadoPatitas(child: _construirRegistrosPendientes(context));
    }
    if (_estiloPersonal || _estiloRevision) {
      return FondoListadoPatitas(child: _construirCatalogo(context));
    }
    return _construirCatalogo(context);
  }

  Widget _construirCatalogo(BuildContext context) {
    final animales = _animalesFiltrados;
    final hayDemostracion = _todosLosAnimales.any(
      (animal) => animal.esDemostracion,
    );

    if (_cargando && _todosLosAnimales.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_outlined),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _cargar,
                child: const Text('Reintentar consulta'),
              ),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _cargar,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        controller: _controladorLista,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_estiloPersonal)
                    _resumenPersonal()
                  else if (_estiloRevision)
                    _resumenRevision()
                  else
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            widget.soloPropios
                                ? 'Animales que registraste'
                                : 'Nuestros amigos del campus',
                            style: const TextStyle(
                              color: ColoresAnimalesPatitas.cafe,
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              height: 1.2,
                            ),
                          ),
                        ),
                        if (widget.animales == null) ...[
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: 'Actualizar catálogo',
                            onPressed: _cargando ? null : _cargar,
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: TemaPatitas.colorVerdeEsmeralda,
                              minimumSize: const Size(48, 48),
                            ),
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ],
                    ),
                  if (!_estiloPersonal && !_estiloRevision) ...[
                    const SizedBox(height: 6),
                    const Text(
                      'Conoce sus historias y sus zonas habituales.',
                      style: TextStyle(
                        color: TemaPatitas.colorTextoSecundario,
                        fontSize: 14,
                        height: 1.4,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey('busqueda_catalogo'),
                    controller: _controladorBusqueda,
                    onChanged: (valor) =>
                        setState(() => _terminoBusqueda = valor),
                    style: const TextStyle(
                      fontSize: 15,
                      color: TemaPatitas.colorTextoPrincipal,
                    ),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => FocusScope.of(context).unfocus(),
                    decoration: InputDecoration(
                      hintText: _estiloRevision
                          ? 'Buscar por nombre, código, zona o rasgo'
                          : 'Buscar por nombre, zona o rasgo',
                      hintStyle: const TextStyle(
                        color: TemaPatitas.colorTextoSecundario,
                        fontSize: 14,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        color: _estiloPersonal
                            ? _azulPersonal
                            : TemaPatitas.colorVerdeEsmeralda,
                      ),
                      suffixIcon: _controladorBusqueda.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Borrar búsqueda',
                              onPressed: _limpiarBusqueda,
                              icon: const Icon(Icons.close_rounded),
                            ),
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 15,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: TemaPatitas.colorBordeCampo,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: const BorderSide(
                          color: TemaPatitas.colorBordeCampo,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide(
                          color: _estiloPersonal
                              ? _azulPersonal
                              : TemaPatitas.colorVerdeEsmeralda,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  if (_puedeGestionarArchivadas) ...[
                    _construirSelectorArchivadas(),
                    const SizedBox(height: 12),
                  ],

                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _construirFiltro('Todos', Icons.pets_rounded),
                      _construirFiltro('Perros', Icons.pets_outlined),
                      _construirFiltro('Gatos', Icons.pets_outlined),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (hayDemostracion) ...[
                    const AvisoDemostracionAnimales(),
                    const SizedBox(height: 12),
                  ],
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _consultandoArchivadas
                          ? '${animales.length} '
                                '${animales.length == 1 ? 'ficha archivada' : 'fichas archivadas'}'
                          : _estiloRevision
                          ? '${animales.length} ${animales.length == 1 ? 'ficha encontrada' : 'fichas encontradas'}'
                          : _estiloPersonal
                          ? '${animales.length} ${animales.length == 1 ? 'animal encontrado' : 'animales encontrados'}'
                          : '${animales.length} '
                                '${animales.length == 1 ? 'amigo encontrado' : 'amigos encontrados'}',
                      style: TextStyle(
                        color: _estiloPersonal
                            ? _azulPersonal
                            : ColoresAnimalesPatitas.verde,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (animales.isEmpty)
            SliverToBoxAdapter(child: _construirEstadoVacio())
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (contexto, indice) => _construirTarjeta(animales[indice]),
                  childCount: animales.length,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _resumenRevision() {
    if (widget.soloDecisionesPendientes) {
      return const Text(
        'Consulta la verificación y la recomendación antes de tomar una decisión.',
        style: TextStyle(color: TemaPatitas.colorTextoSecundario),
      );
    }
    if (_revisionUnificada) return _resumenRevisionUnificada();
    final base = _animalesBase
        .where((animal) => SeccionRevisionAnimal.desdeAnimal(animal) != null)
        .toList();

    return Column(
      key: const ValueKey('revision_animales_resumen'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.soloMisRevisiones
              ? 'Mis revisiones asignadas'
              : 'Gestión de fichas',
          style: TextStyle(
            color: TemaPatitas.colorMarronOscuro,
            fontSize: 22,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Consulta y gestiona el ciclo de revisión de los animales.',
          style: TextStyle(
            color: TemaPatitas.colorTextoSecundario,
            fontSize: 14,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF6E6),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFEBD2B0)),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.folder_copy_outlined,
                color: TemaPatitas.colorMarronOscuro,
                size: 28,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '${base.length} fichas disponibles',
                  style: const TextStyle(
                    color: TemaPatitas.colorMarronOscuro,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (!widget.soloMisRevisiones)
          SelectorSeccionesRevision(
            animales: base,
            seleccionada: _seccionRevision,
            alSeleccionar: (seccion) {
              if (_gestionEnCurso) return;

              FocusManager.instance.primaryFocus?.unfocus();

              setState(() {
                _seccionRevision = seccion;
              });
            },
          ),
        const SizedBox(height: 8),
        Text(
          widget.soloMisRevisiones
              ? 'Fichas que requieren mi intervención'
              : _seccionRevision.etiqueta,
          style: TextStyle(
            color: _seccionRevision.color,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }

  Widget _resumenRevisionUnificada() {
    final base = _todosLosAnimales
        .where(
          (animal) =>
              !animal.esDemostracion &&
              (!_separarDecisiones || !animal.estaPendienteDecision) &&
              SeccionRevisionAnimal.desdeAnimal(animal) != null,
        )
        .toList();
    const filtros = <_FiltroRevisionUnificada, String>{
      _FiltroRevisionUnificada.porAtender: 'Por atender',
      _FiltroRevisionUnificada.misRevisiones: 'Mis revisiones',
      _FiltroRevisionUnificada.todas: 'Todas',
      _FiltroRevisionUnificada.porEstado: 'Por estado',
    };
    return Column(
      key: const ValueKey('revision_animales_resumen'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Selecciona una ficha para continuar con su revisión.',
          style: TextStyle(color: TemaPatitas.colorTextoSecundario),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final filtro in filtros.entries)
              ChoiceChip(
                label: Text(filtro.value),
                selected: _filtroRevision == filtro.key,
                selectedColor: TemaPatitas.colorVerdeSalviaClaro,
                onSelected: _gestionEnCurso
                    ? null
                    : (_) {
                        FocusManager.instance.primaryFocus?.unfocus();
                        setState(() => _filtroRevision = filtro.key);
                      },
              ),
          ],
        ),
        if (_filtroRevision == _FiltroRevisionUnificada.porEstado) ...[
          const SizedBox(height: 8),
          SelectorSeccionesRevision(
            animales: base,
            seleccionada: _seccionRevision,
            secciones: _separarDecisiones
                ? SeccionRevisionAnimal.values
                      .where(
                        (seccion) =>
                            seccion != SeccionRevisionAnimal.pendientesDecision,
                      )
                      .toList()
                : SeccionRevisionAnimal.values,
            alSeleccionar: (seccion) {
              if (_gestionEnCurso) return;
              setState(() => _seccionRevision = seccion);
            },
          ),
        ],
      ],
    );
  }

  Widget _insigniaRevision(AnimalModelo animal) {
    return InsigniaRevisionAnimal(animal: animal);
  }

  Widget _resumenPersonal() {
    final total = _animalesBase.length;
    return Container(
      key: const ValueKey('mis_animales_resumen'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _fondoAzulPersonal,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFB5D2E8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.pets_rounded, color: _azulPersonal, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$total ${total == 1 ? 'animal registrado' : 'animales registrados'}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: _azulPersonal,
                  ),
                ),
                const SizedBox(height: 5),
                const Text(
                  'Animales que registraste para la comunidad.',
                  style: TextStyle(color: _azulPersonal),
                ),
                if (_animalesBase.any((animal) => !animal.activo)) ...[
                  const SizedBox(height: 6),
                  const Text(
                    'Incluye fichas inactivas. El contador del perfil solo incluye animales activos.',
                    style: TextStyle(
                      color: TemaPatitas.colorTextoSecundario,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _construirRegistrosPendientes(BuildContext context) {
    final animales = _animalesFiltrados;
    if (_cargando && _todosLosAnimales.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_outlined),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _cargar,
                child: const Text('Reintentar consulta'),
              ),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _cargar,
      child: CustomScrollView(
        controller: _controladorLista,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('busqueda_catalogo'),
                          controller: _controladorBusqueda,
                          onChanged: (valor) =>
                              setState(() => _terminoBusqueda = valor),
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => FocusScope.of(context).unfocus(),
                          decoration:
                              EstiloListadoPatitas.buscador(
                                accionLimpiar: _controladorBusqueda.text.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: 'Borrar búsqueda',
                                        onPressed: _limpiarBusqueda,
                                        icon: const Icon(Icons.close_rounded),
                                      ),
                              ).copyWith(
                                hintText: 'Buscar por nombre, zona o rasgo',
                              ),
                        ),
                      ),
                      if (widget.animales == null &&
                          !widget.actualizarEnBarra) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Actualizar catálogo',
                          onPressed: _cargando ? null : _cargar,
                          color: TemaPatitas.colorMarronOscuro,
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final (especie, etiqueta)
                          in EstiloListadoPatitas.opcionesEspecie)
                        FiltroEspecieListadoPatitas(
                          key: ValueKey('filtro_$etiqueta'),
                          especie: especie,
                          etiqueta: etiqueta,
                          seleccionado: _filtroEspecie == etiqueta,
                          alSeleccionar: (_) =>
                              setState(() => _filtroEspecie = etiqueta),
                        ),
                    ],
                  ),
                  if (_todosLosAnimales.any(
                    (animal) => animal.esDemostracion,
                  )) ...[
                    const SizedBox(height: 8),
                    const AvisoDemostracionAnimales(),
                  ],
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      '${animales.length} ${animales.length == 1 ? 'registro pendiente' : 'registros pendientes'}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (animales.isEmpty)
            SliverToBoxAdapter(child: _construirEstadoVacio())
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (_, indice) => _tarjetaRegistroPendiente(animales[indice]),
                  childCount: animales.length,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tarjetaRegistroPendiente(AnimalModelo animal) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _abrirFicha(animal),
        child: TarjetaListadoPatitas(
          key: ValueKey('tarjeta_animal_${animal.id}'),
          fotografia: FotografiaAnimalPatitas(animal: animal),
          nombre: textoAnimalVisible(animal.nombre),
          estado: const InsigniaListadoPatitas(
            etiqueta: 'Pendiente',
            icono: Icons.schedule_rounded,
            fondo: Color(0xFFFFE6C5),
            borde: Color(0xFFF0BC85),
            texto: Color(0xFF8A4305),
          ),
          datos: [
            DatoListadoPatitas(
              icono: Icons.pets_rounded,
              colorIcono: TemaPatitas.colorMarronOscuro,
              texto: textoAnimalVisible(animal.especie),
              destacado: true,
            ),
            DatoListadoPatitas(
              icono: Icons.location_on_outlined,
              colorIcono: EstiloListadoPatitas.naranja,
              texto: textoAnimalVisible(animal.zonaHabitual),
            ),
          ],
          accion: BotonDetalleListadoPatitas(
            claveBoton: ValueKey('detalle_registro_pendiente_${animal.id}'),
            alPresionar: () => _abrirFicha(animal),
          ),
        ),
      ),
    );
  }

  Widget _construirSelectorArchivadas() {
    return LayoutBuilder(
      builder: (contexto, limites) {
        final activas = _construirBotonEstadoArchivo(
          etiqueta: 'Activas',
          icono: Icons.folder_open_rounded,
          archivadas: false,
        );
        final archivadas = _construirBotonEstadoArchivo(
          etiqueta: 'Archivadas',
          icono: Icons.archive_outlined,
          archivadas: true,
        );
        if (limites.maxWidth < 290 ||
            MediaQuery.textScalerOf(contexto).scale(14) > 19) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [activas, const SizedBox(height: 8), archivadas],
          );
        }
        return Row(
          children: [
            Expanded(child: activas),
            const SizedBox(width: 8),
            Expanded(child: archivadas),
          ],
        );
      },
    );
  }

  Widget _construirBotonEstadoArchivo({
    required String etiqueta,
    required IconData icono,
    required bool archivadas,
  }) {
    final seleccionado = _consultandoArchivadas == archivadas;

    return OutlinedButton.icon(
      key: ValueKey(archivadas ? 'filtro_archivadas' : 'filtro_activas'),
      onPressed: () {
        if (!_puedeGestionarArchivadas || _gestionEnCurso) return;

        FocusManager.instance.primaryFocus?.unfocus();

        setState(() {
          _mostrarArchivadas = archivadas;
        });
      },
      icon: Icon(icono, size: 18),
      label: Text(etiqueta),
      style: OutlinedButton.styleFrom(
        backgroundColor: seleccionado
            ? TemaPatitas.colorVerdeEsmeralda
            : Colors.white,
        foregroundColor: seleccionado
            ? Colors.white
            : TemaPatitas.colorMarronOscuro,
        side: BorderSide(
          color: seleccionado
              ? TemaPatitas.colorVerdeEsmeralda
              : TemaPatitas.colorBordeCampo,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _construirFiltro(String etiqueta, IconData icono) {
    final seleccionado = _filtroEspecie == etiqueta;

    final texto = switch (etiqueta) {
      'Perros' => '🐶 Perros',
      'Gatos' => '🐱 Gatos',
      _ => '🐾 Todos',
    };

    return ChoiceChip(
      key: ValueKey('filtro_$etiqueta'),
      label: Text(texto),
      selected: seleccionado,
      onSelected: (_) {
        setState(() => _filtroEspecie = etiqueta);
      },
      selectedColor: _estiloPersonal
          ? _azulPersonal
          : TemaPatitas.colorVerdeEsmeralda,
      backgroundColor: Colors.white,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: seleccionado ? Colors.white : TemaPatitas.colorMarronOscuro,
      ),
      checkmarkColor: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      side: BorderSide(
        color: seleccionado
            ? (_estiloPersonal
                  ? _azulPersonal
                  : TemaPatitas.colorVerdeEsmeralda)
            : TemaPatitas.colorBordeCampo,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
    );
  }

  Widget _construirAccionDesarchivar(AnimalModelo animal) {
    final desarchivando = _idDesarchivando == animal.id;

    return Padding(
      padding: const EdgeInsets.fromLTRB(11, 0, 11, 11),
      child: Column(
        children: [
          const Divider(color: Color(0xFFF2E0CC), height: 12),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: ValueKey('boton_desarchivar_catalogo_${animal.id}'),
              onPressed: _gestionEnCurso || _cargando
                  ? null
                  : () => _desarchivarDesdeCatalogo(animal),
              icon: desarchivando
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.unarchive_outlined, size: 18),
              label: Text(
                desarchivando ? 'Desarchivando...' : 'Desarchivar ficha',
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: const Color(0xFFE6F4EC),
                foregroundColor: ColoresAnimalesPatitas.verde,
                side: const BorderSide(color: Color(0xFF91C69B)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _construirAccionEliminar(AnimalModelo animal) {
    final eliminando = _idEliminando == animal.id;
    return Padding(
      padding: const EdgeInsets.fromLTRB(11, 0, 11, 11),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          key: ValueKey('boton_eliminar_catalogo_${animal.id}'),
          onPressed: _gestionEnCurso || _cargando
              ? null
              : () => _eliminarDesdeCatalogo(animal),
          icon: eliminando
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_outline, size: 18),
          label: Text(eliminando ? 'Eliminando...' : 'Eliminar ficha'),
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFF991B1B),
            backgroundColor: const Color(0xFFFFF1F1),
            side: const BorderSide(color: Color(0xFFDCA5A5)),
            minimumSize: const Size(0, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ),
    );
  }

  Widget _construirTarjeta(AnimalModelo animal) {
    if (_estiloRevision) {
      if (widget.perfil != null && !_gestionEnCurso) {
        return AccionesRevisionAnimal(
          key: ValueKey(
            'acciones_revision_${animal.id}_${widget.perfil!.idUsuario}_${widget.perfil!.rolActivo}',
          ),
          animal: animal,
          perfil: widget.perfil!,
          modoTarjeta: true,
          nombreResponsable: _nombresResponsables[animal.revisionAsignadaA],
          alConsultarTarjeta: () => _abrirFicha(animal),
          opcionesAdministrativas: [
            if (_puedeArchivarDesdeCatalogo(animal))
              PopupMenuItem<VoidCallback>(
                key: ValueKey('archivar_revision_${animal.id}'),
                enabled: !_cargando,
                value: () => _archivarDesdeCatalogo(animal),
                child: const Text('Archivar ficha'),
              ),
            if (_puedeDesarchivarDesdeCatalogo(animal))
              PopupMenuItem<VoidCallback>(
                key: ValueKey('restaurar_revision_${animal.id}'),
                enabled: !_cargando,
                value: () => _desarchivarDesdeCatalogo(animal),
                child: const Text('Restaurar ficha'),
              ),
            if (_puedeEliminarDesdeCatalogo(animal))
              PopupMenuItem<VoidCallback>(
                key: ValueKey('eliminar_revision_${animal.id}'),
                enabled: !_cargando,
                value: () => _eliminarDesdeCatalogo(animal),
                child: const Text('Eliminar ficha'),
              ),
          ],
        );
      }
      return TarjetaRevisionAnimal(
        animal: animal,
        idUsuarioActual: widget.perfil?.idUsuario,
        nombreResponsable: _nombresResponsables[animal.revisionAsignadaA],
        procesando: _gestionEnCurso,
        alConsultar: _gestionEnCurso ? null : () => _abrirFicha(animal),
      );
    }

    return Card(
      key: ValueKey('tarjeta_animal_${animal.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: TemaPatitas.colorBordeCampo),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _gestionEnCurso ? null : () => _abrirFicha(animal),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: LayoutBuilder(
                builder: (contexto, limites) {
                  final apilado =
                      limites.maxWidth < 260 ||
                      MediaQuery.textScalerOf(contexto).scale(14) > 19;
                  final datos = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        textoAnimalVisible(animal.nombre),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: TemaPatitas.colorMarronOscuro,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        textoAnimalVisible(animal.especie),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: TemaPatitas.colorTextoSecundario,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (_estiloRevision) ...[
                        const Text(
                          'Revisión administrativa',
                          style: TextStyle(
                            fontSize: 12,
                            color: TemaPatitas.colorTextoSecundario,
                          ),
                        ),
                        const SizedBox(height: 3),
                        _insigniaRevision(animal),
                        const SizedBox(height: 6),
                        const Text(
                          'Estado general',
                          style: TextStyle(
                            fontSize: 12,
                            color: TemaPatitas.colorTextoSecundario,
                          ),
                        ),
                        const SizedBox(height: 3),
                      ],
                      InsigniaEstadoAnimal(animal: animal),
                      if (animal.reevaluacionPendiente) ...[
                        const SizedBox(height: 6),
                        const AvisoReevaluacionAnimal(),
                      ],
                      if (!animal.activo) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFECE8E3),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.archive_outlined,
                                size: 16,
                                color: Color(0xFF68615B),
                              ),
                              SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  'Ficha inactiva',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF68615B),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.location_on_outlined,
                            size: 17,
                            color: TemaPatitas.colorVerdeEsmeralda,
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              textoAnimalVisible(animal.zonaHabitual),
                              style: const TextStyle(
                                fontSize: 13,
                                height: 1.3,
                                color: TemaPatitas.colorTextoSecundario,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                  final fotografia = SizedBox(
                    width: apilado ? 112 : 96,
                    height: apilado ? 112 : 96,
                    child: FotografiaAnimalPatitas(animal: animal),
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (apilado)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            fotografia,
                            const SizedBox(height: 12),
                            datos,
                          ],
                        )
                      else
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            fotografia,
                            const SizedBox(width: 12),
                            Expanded(child: datos),
                          ],
                        ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _gestionEnCurso
                            ? null
                            : () => _abrirFicha(animal),
                        icon: const Icon(Icons.find_in_page_outlined, size: 18),
                        label: Text(
                          _estiloPersonal
                              ? 'Ver ficha del animal'
                              : _estiloRevision
                              ? 'Revisar ficha'
                              : 'Conocer su ficha',
                          textAlign: TextAlign.center,
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: _estiloPersonal
                              ? _fondoAzulPersonal
                              : const Color(0xFFE6F4EC),
                          foregroundColor: _estiloPersonal
                              ? _azulPersonal
                              : TemaPatitas.colorVerdeEsmeralda,
                          side: BorderSide(
                            color: _estiloPersonal
                                ? _azulPersonal
                                : TemaPatitas.colorVerdeEsmeralda,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
          if (_puedeDesarchivarDesdeCatalogo(animal))
            _construirAccionDesarchivar(animal),
          if (_puedeEliminarDesdeCatalogo(animal))
            _construirAccionEliminar(animal),
        ],
      ),
    );
  }

  Widget _construirEstadoVacio() {
    if (widget.soloDecisionesPendientes &&
        _terminoBusqueda.trim().isEmpty &&
        _filtroEspecie == 'Todos') {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('No hay fichas pendientes de decisión.')),
      );
    }
    if (_revisionUnificada &&
        _terminoBusqueda.trim().isEmpty &&
        _filtroEspecie == 'Todos' &&
        _filtroRevision != _FiltroRevisionUnificada.porEstado) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Text(
            _filtroRevision == _FiltroRevisionUnificada.porAtender
                ? 'No tienes fichas por atender.'
                : _filtroRevision == _FiltroRevisionUnificada.misRevisiones
                ? 'No tienes revisiones asignadas pendientes.'
                : 'No hay fichas disponibles.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (widget.soloMisRevisiones &&
        _terminoBusqueda.trim().isEmpty &&
        _filtroEspecie == 'Todos') {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(
          child: Text(
            'No tienes revisiones asignadas pendientes.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (_estiloRevision &&
        _terminoBusqueda.trim().isEmpty &&
        _filtroEspecie == 'Todos') {
      return EstadoVacioRevision(seccion: _seccionRevision);
    }

    final sinPendientesSalud = widget.soloFichasPendientesSalud;
    final sinPendientesRevision = widget.soloRegistrosPendientesRevision;
    final sinPendientes = sinPendientesSalud || sinPendientesRevision;
    final hayFiltrosActivos =
        _terminoBusqueda.trim().isNotEmpty || _filtroEspecie != 'Todos';
    final sinRevision = _estiloRevision && _animalesBase.isEmpty;
    final sinPropios = _estiloPersonal && _animalesBase.isEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: ColoresAnimalesPatitas.borde),
        ),
        child: Column(
          children: [
            if (sinPropios)
              Image.asset(
                'assets/imagenes/ilustracion_perro_gato.png',
                height: 108,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const Icon(
                  Icons.pets_rounded,
                  size: 42,
                  color: _azulPersonal,
                ),
              )
            else
              Icon(
                sinPendientes && !hayFiltrosActivos
                    ? Icons.assignment_turned_in_outlined
                    : Icons.search_off_rounded,
                size: 42,
                color: ColoresAnimalesPatitas.naranja,
              ),
            const SizedBox(height: 12),
            Text(
              sinPropios
                  ? 'Aún no has registrado animales.'
                  : sinRevision
                  ? 'No hay fichas disponibles'
                  : _consultandoArchivadas && !hayFiltrosActivos
                  ? 'No hay fichas archivadas'
                  : sinPendientesRevision && !hayFiltrosActivos
                  ? 'No hay registros pendientes de revisión'
                  : sinPendientesSalud && !hayFiltrosActivos
                  ? 'No hay fichas pendientes por completar'
                  : 'No encontramos coincidencias',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: ColoresAnimalesPatitas.cafe,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              sinPropios
                  ? 'Los animales que registres aparecerán aquí.'
                  : sinRevision
                  ? 'Las fichas disponibles para revisión aparecerán aquí.'
                  : _estiloRevision
                  ? 'Prueba con otra búsqueda o cambia los filtros.'
                  : _consultandoArchivadas && !hayFiltrosActivos
                  ? 'Las fichas que archives aparecerán en esta sección.'
                  : sinPendientesRevision && !hayFiltrosActivos
                  ? 'Todos los registros básicos de animales ya fueron revisados.'
                  : sinPendientesSalud && !hayFiltrosActivos
                  ? 'Todas las fichas activas ya cuentan con vacunación y comportamiento registrados.'
                  : 'Prueba con otro nombre, zona o característica.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: TemaPatitas.colorTextoSecundario,
                fontSize: 14,
                height: 1.4,
              ),
            ),
            if (!sinPropios &&
                !sinRevision &&
                (!sinPendientes || hayFiltrosActivos)) ...[
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: _restablecerFiltros,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Restablecer filtros'),
                style: TextButton.styleFrom(
                  foregroundColor: ColoresAnimalesPatitas.verde,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
