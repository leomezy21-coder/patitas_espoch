import 'package:flutter/material.dart';

import '../componentes/avistamientos_recientes.dart';
import '../modelos/atencion_revision_animal.dart';
import '../modelos/animal_modelo.dart';
import '../modelos/incidencia_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/catalogo_avatares.dart';
import '../servicios/servicio_animales.dart';
import '../servicios/servicio_incidencias.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_asignacion_roles.dart';
import 'pantalla_escanear_qr.dart';
import 'pantalla_gestion_incidencias.dart';
import 'pantalla_proximas_vacunas.dart';
import 'pantalla_reevaluaciones_comportamiento.dart';
import 'pantalla_registro_animal.dart';
import 'pantalla_registro_avistamiento.dart';
import 'pantalla_registro_incidencia.dart';
import 'pantalla_reportes_animales.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

/// Inicio comunitario y paneles de gestión según el rol activo.
/// Inicio: revisión y decisiones administrativas con colas independientes.
class VistaInicioComunidad extends StatelessWidget {
  final PerfilUsuarioModelo perfil;
  final int avatarId;
  final VoidCallback alAbrirCatalogo;
  final VoidCallback alAbrirMapa;
  final VoidCallback alAbrirPerfilYRol;
  final VoidCallback? alAbrirModuloRol;
  final Future<void> Function()? alRevisarPerfil;

  const VistaInicioComunidad({
    super.key,
    required this.perfil,
    this.avatarId = CatalogoAvatares.avatarPredeterminado,
    required this.alAbrirCatalogo,
    required this.alAbrirMapa,
    required this.alAbrirPerfilYRol,
    this.alAbrirModuloRol,
    this.alRevisarPerfil,
  });

  /// El registro basico esta habilitado para los tres roles activos.
  void _gestionarAccesoAgregarAnimal(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PantallaRegistroAnimal(perfil: perfil),
      ),
    );
  }

  Future<void> _abrirRegistroAvistamiento(BuildContext context) async {
    final guardado = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PantallaRegistroAvistamiento(perfil: perfil),
      ),
    );
    if (guardado == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Avistamiento y fotografía guardados.')),
      );
    }
  }

  Future<void> _abrirRegistroIncidencia(BuildContext context) async {
    final incidencia = await Navigator.of(context).push<IncidenciaModelo>(
      MaterialPageRoute(
        builder: (_) => PantallaRegistroIncidencia(perfil: perfil),
      ),
    );
    if (incidencia != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Incidencia registrada con estado ${incidencia.estado.etiquetaVisible}.',
          ),
        ),
      );
    }
  }

  void _abrirEscaneoQr(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PantallaEscanearQr(perfil: perfil),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final puedeAgregarAnimal = perfil.rol.puedeRegistrarAnimal;
    final esPersonalAutorizado = perfil.rol == RolUsuario.personalAutorizado;
    final esAdministrador = perfil.rol == RolUsuario.administrador;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: esAdministrador ? 760 : 500),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Encabezado de saludo basado en el perfil real
              _construirSeccionSaludo(rol: perfil.rol),
              const SizedBox(height: 14),

              if (esAdministrador) ...[
                _PanelInicioAdministrador(
                  key: ValueKey('inicio_admin_${perfil.idUsuario}'),
                  perfil: perfil,
                  alRevisarPerfil: alRevisarPerfil,
                  alAbrirMapa: alAbrirMapa,
                  alAbrirRegistroAvistamiento: () =>
                      _abrirRegistroAvistamiento(context),
                  alAbrirRegistroIncidencia: () =>
                      _abrirRegistroIncidencia(context),
                  alAbrirEscaneoQr: () => _abrirEscaneoQr(context),
                  tarjetaAgregarAnimal: _construirTarjetaAgregarAnimal(
                    context,
                    key: const ValueKey('tarjeta_admin_agregar_animal'),
                    habilitadoPorRol: puedeAgregarAnimal,
                    compacto: true,
                  ),
                ),
                const SizedBox(height: 18),
                _construirSeccionUltimosAvistamientos(),
              ] else ...[
                if (esPersonalAutorizado) ...[
                  _PanelInicioPersonalAutorizado(
                    key: ValueKey('inicio_pa_${perfil.idUsuario}'),
                    perfil: perfil,
                  ),
                  const SizedBox(height: 18),
                ] else ...[
                  // 2. Ilustracion principal de inicio para usuario_general
                  _construirBannerIlustracionPrincipal(),
                  const SizedBox(height: 16),
                ],

                // 3. Cuatro accesos rapidos comunitarios (widgets reales)
                _construirFilaAccesosRapidos(context),
                const SizedBox(height: 14),

                // 4. Tarjeta "Agregar otro animalito" respetando permisos de rol
                _construirTarjetaAgregarAnimal(
                  context,
                  habilitadoPorRol: puedeAgregarAnimal,
                ),
                const SizedBox(height: 18),

                // 5. Seccion de Ultimos Avistamientos con estado real de datos
                _construirSeccionUltimosAvistamientos(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _construirSeccionSaludo({required RolUsuario rol}) {
    final subtituloRol = rol == RolUsuario.administrador
        ? 'ADMINISTRADOR'
        : rol == RolUsuario.personalAutorizado
        ? 'Personal autorizado'
        : 'Bienvenido a Patitas ESPOCH';

    final rutaAvatar = CatalogoAvatares.obtenerRuta(avatarId);
    if (rol == RolUsuario.usuarioGeneral) {
      return _construirSaludoComunitario(rutaAvatar);
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: TemaPatitas.colorBordeCampo),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          InkWell(
            onTap: alAbrirPerfilYRol,
            borderRadius: BorderRadius.circular(30),
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: rutaAvatar == null
                    ? const Color(0xFFD4F0E0)
                    : Colors.transparent,
                shape: BoxShape.circle,
                border: Border.all(
                  color: TemaPatitas.colorVerdeEsmeralda.withValues(
                    alpha: 0.25,
                  ),
                  width: 1.5,
                ),
              ),
              child: rutaAvatar == null
                  ? const Icon(
                      Icons.person_rounded,
                      size: 30,
                      color: TemaPatitas.colorVerdeEsmeralda,
                    )
                  : ClipOval(
                      child: Image.asset(
                        rutaAvatar,
                        width: 52,
                        height: 52,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) {
                          return const ColoredBox(
                            color: Color(0xFFD4F0E0),
                            child: Icon(
                              Icons.person_rounded,
                              size: 30,
                              color: TemaPatitas.colorVerdeEsmeralda,
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  perfil.saludoPersonalizado,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: TemaPatitas.colorMarronOscuro,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtituloRol,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: TemaPatitas.colorTextoSecundario,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: TemaPatitas.colorVerdeSalviaClaro.withValues(
                          alpha: 0.7,
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'Rol: ${perfil.rol.etiquetaVisible}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: TemaPatitas.colorVerdeEsmeralda,
                        ),
                      ),
                    ),
                    Text(
                      perfil.correo,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: TemaPatitas.colorTextoSecundario,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _construirSaludoComunitario(String? rutaAvatar) {
    const alternativa = Icon(
      Icons.person_rounded,
      color: TemaPatitas.colorVerdeEsmeralda,
      size: 36,
    );
    final avatar = Tooltip(
      message: 'Abrir perfil',
      child: InkWell(
        onTap: alAbrirPerfilYRol,
        borderRadius: BorderRadius.circular(40),
        child: Container(
          width: 72,
          height: 72,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: TemaPatitas.colorVerdeClaro,
            border: Border.all(color: const Color(0xFF9BCCB4)),
          ),
          child: ClipOval(
            child: rutaAvatar == null
                ? alternativa
                : Image.asset(
                    rutaAvatar,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => alternativa,
                  ),
          ),
        ),
      ),
    );
    final informacion = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          perfil.saludoPersonalizado,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w900,
            color: TemaPatitas.colorMarronOscuro,
          ),
        ),
        const Text(
          'Bienvenido a Patitas ESPOCH',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: TemaPatitas.colorTextoSecundario,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: TemaPatitas.colorVerdeClaro,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            'Rol: ${perfil.rol.etiquetaVisible}',
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: TemaPatitas.colorVerdeEsmeralda,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              Icons.mail_outline_rounded,
              size: 17,
              color: TemaPatitas.colorTextoSecundario,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                perfil.correo,
                style: const TextStyle(
                  fontSize: 14,
                  color: TemaPatitas.colorTextoSecundario,
                ),
              ),
            ),
          ],
        ),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFE3CDB2)),
      ),
      child: LayoutBuilder(
        builder: (context, limites) {
          final apilado =
              limites.maxWidth < 255 ||
              MediaQuery.textScalerOf(context).scale(1) > 1.4;
          if (apilado) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [avatar, const SizedBox(height: 10), informacion],
            );
          }
          return Row(
            children: [
              avatar,
              const SizedBox(width: 14),
              Expanded(child: informacion),
            ],
          );
        },
      ),
    );
  }

  Widget _construirBannerIlustracionPrincipal() {
    return Container(
      decoration: BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: TemaPatitas.colorSombraCalida,
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Image.asset(
          'assets/imagenes/ilustracion_inicio_cuidemos.png',
          semanticLabel: 'Cuidemos juntos a nuestros amigos de cuatro patas',
          fit: BoxFit.contain,
          errorBuilder: (contexto, error, traza) => Container(
            padding: const EdgeInsets.all(20),
            color: const Color(0xFFE4F7EC),
            child: const Row(
              children: [
                Icon(
                  Icons.pets_rounded,
                  size: 44,
                  color: TemaPatitas.colorVerdeEsmeralda,
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Cuidemos juntos a nuestros amigos de cuatro patas',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: TemaPatitas.colorMarronOscuro,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _construirFilaAccesosRapidos(BuildContext context) {
    final accesos = <Widget>[
      _BotonAccesoRapidoInicio(
        etiqueta: 'Reportar\navistamiento',
        icono: Icons.pets_rounded,
        colorFondoTarjeta: const Color(0xFFE4F7EC),
        colorBordeTarjeta: const Color(0xFFC2EAD2),
        colorFondoIcono: const Color(0xFFC7EED8),
        colorIcono: const Color(0xFF0A6847),
        colorTexto: const Color(0xFF094230),
        estiloComunidad: true,
        permitirCrecimientoVertical: true,
        alPresionar: () => _abrirRegistroAvistamiento(context),
      ),
      _BotonAccesoRapidoInicio(
        key: const ValueKey('boton_reportar_incidencia'),
        etiqueta: 'Reportar\nincidencia',
        icono: Icons.medical_services_rounded,
        colorFondoTarjeta: const Color(0xFFFEEBD0),
        colorBordeTarjeta: const Color(0xFFF9D5A2),
        colorFondoIcono: const Color(0xFFFDD8A4),
        colorIcono: const Color(0xFF9A410D),
        colorTexto: TemaPatitas.colorMarronOscuro,
        estiloComunidad: true,
        permitirCrecimientoVertical: true,
        alPresionar: () => _abrirRegistroIncidencia(context),
      ),
      _BotonAccesoRapidoInicio(
        etiqueta: 'Ver mapa\nde animales',
        icono: Icons.location_on_rounded,
        colorFondoTarjeta: const Color(0xFFDFF2FE),
        colorBordeTarjeta: const Color(0xFFBBE1FA),
        colorFondoIcono: const Color(0xFFC2E5FC),
        colorIcono: const Color(0xFF0277BD),
        colorTexto: const Color(0xFF0B3954),
        estiloComunidad: true,
        permitirCrecimientoVertical: true,
        alPresionar: alAbrirMapa,
      ),
      _BotonAccesoRapidoInicio(
        etiqueta: 'Escanear\nQR',
        icono: Icons.qr_code_scanner_rounded,
        colorFondoTarjeta: const Color(0xFFEDE7FE),
        colorBordeTarjeta: const Color(0xFFD6C8FD),
        colorFondoIcono: const Color(0xFFDAD0FD),
        colorIcono: const Color(0xFF6A1B9A),
        colorTexto: const Color(0xFF2E1A47),
        estiloComunidad: true,
        permitirCrecimientoVertical: true,
        alPresionar: () => _abrirEscaneoQr(context),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            Icon(Icons.pets_rounded, color: TemaPatitas.colorMarronOscuro),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Accesos rápidos',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: TemaPatitas.colorMarronOscuro,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (contexto, limites) {
            final escala = MediaQuery.textScalerOf(contexto).scale(1);
            final columnas = limites.maxWidth < 300 || escala > 1.4 ? 1 : 2;
            const espacio = 10.0;
            final ancho =
                (limites.maxWidth - espacio * (columnas - 1)) / columnas;

            return Wrap(
              spacing: espacio,
              runSpacing: espacio,
              children: [
                for (final acceso in accesos)
                  SizedBox(width: ancho, child: acceso),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _construirTarjetaAgregarAnimal(
    BuildContext context, {
    Key? key,
    required bool habilitadoPorRol,
    bool compacto = false,
  }) {
    final tamanoCirculo = compacto ? 42.0 : 48.0;
    final tamanoIcono = compacto ? 22.0 : 25.0;
    final tamanoInsigniaMas = compacto ? 18.0 : 20.0;

    return Material(
      key: key,
      color: const Color(0xFFE4F7EC),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(compacto ? 18 : 20),
        side: BorderSide(
          color: compacto ? const Color(0xFFBFE8D0) : const Color(0xFF88C6A6),
          width: 1.3,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(compacto ? 18 : 20),
        onTap: () => _gestionarAccesoAgregarAnimal(context),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compacto ? 12 : 14,
            vertical: compacto ? 12 : 13,
          ),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: tamanoCirculo,
                    height: tamanoCirculo,
                    decoration: const BoxDecoration(
                      color: Color(0xFFC2EAD2),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.pets_rounded,
                      color: const Color(0xFF0A6847),
                      size: tamanoIcono,
                    ),
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: tamanoInsigniaMas,
                      height: tamanoInsigniaMas,
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A6847),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: const Color(0xFFE4F7EC),
                          width: 1.5,
                        ),
                      ),
                      child: Icon(
                        Icons.add,
                        size: compacto ? 11 : 13,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(width: compacto ? 10 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Agregar otro animalito',
                      style: TextStyle(
                        fontSize: compacto ? 14.5 : 16,
                        fontWeight: FontWeight.w800,
                        color: TemaPatitas.colorMarronOscuro,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Registra un nuevo amigo en Patitas ESPOCH',
                      style: TextStyle(
                        fontSize: compacto ? 11.5 : 14,
                        fontWeight: FontWeight.w500,
                        color: TemaPatitas.colorTextoSecundario,
                        height: 1.25,
                      ),
                    ),
                    if (!compacto) ...[
                      const SizedBox(height: 4),
                      Text(
                        habilitadoPorRol
                            ? 'Datos básicos · Pendiente de revisión'
                            : 'Registro disponible para tu cuenta',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: habilitadoPorRol
                              ? TemaPatitas.colorVerdeEsmeralda
                              : TemaPatitas.colorMarronMedio,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                habilitadoPorRol
                    ? Icons.chevron_right_rounded
                    : Icons.lock_outline_rounded,
                color: const Color(0xFF0A6847),
                size: compacto ? 22 : 24,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _construirSeccionUltimosAvistamientos() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AvistamientosRecientes(
        perfil: perfil,
        estiloInicio: true,
        maximoVisible: 3,
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: alAbrirCatalogo,
          icon: const Icon(Icons.pets_outlined),
          label: const Text('Ver catálogo'),
        ),
      ),
    ],
  );
}

/// Panel compacto de personal autorizado, conectado al catálogo real.
class _PanelInicioPersonalAutorizado extends StatefulWidget {
  final PerfilUsuarioModelo perfil;

  const _PanelInicioPersonalAutorizado({super.key, required this.perfil});

  @override
  State<_PanelInicioPersonalAutorizado> createState() =>
      _PanelInicioPersonalAutorizadoEstado();
}

class _PanelInicioPersonalAutorizadoEstado
    extends State<_PanelInicioPersonalAutorizado> {
  int? _reevaluacionesAbiertas;
  bool _cargandoReevaluaciones = false;
  int _idConsultaReevaluaciones = 0;
  List<AnimalModelo> _animales = const [];
  bool _cargando = false;
  bool _consultaExitosa = false;
  int _idConsulta = 0;

  int? _incidenciasActivas;
  bool _cargandoIncidencias = false;
  int _idConsultaIncidencias = 0;

  @override
  void initState() {
    super.initState();

    _cargarAnimales();
    _cargarIncidenciasActivas();
    _cargarContadorReevaluaciones();

    ServicioAnimales.cambios.addListener(_alCambiarAnimales);
    ServicioIncidencias.cambios.addListener(_alCambiarIncidencias);
  }

  @override
  void dispose() {
    ServicioAnimales.cambios.removeListener(_alCambiarAnimales);
    ServicioIncidencias.cambios.removeListener(_alCambiarIncidencias);
    super.dispose();
  }

  void _alCambiarAnimales() {
    _cargarAnimales();
  }

  Future<void> _cargarContadorReevaluaciones() async {
    final consultaActual = ++_idConsultaReevaluaciones;

    setState(() {
      _cargandoReevaluaciones = true;
    });

    try {
      final totalAbiertas = await _contarReevaluacionesAbiertasReales();

      if (!mounted || consultaActual != _idConsultaReevaluaciones) {
        return;
      }

      setState(() {
        _reevaluacionesAbiertas = totalAbiertas;
        _cargandoReevaluaciones = false;
      });
    } catch (_) {
      if (!mounted || consultaActual != _idConsultaReevaluaciones) {
        return;
      }

      setState(() {
        _reevaluacionesAbiertas = null;
        _cargandoReevaluaciones = false;
      });
    }
  }

  void _alCambiarIncidencias() {
    _cargarIncidenciasActivas();
    _cargarContadorReevaluaciones();
  }

  Future<void> _cargarIncidenciasActivas() async {
    final consultaActual = ++_idConsultaIncidencias;
    setState(() {
      _cargandoIncidencias = true;
    });
    try {
      final lista = await ServicioIncidencias.proveedor.listar();
      if (!mounted || consultaActual != _idConsultaIncidencias) return;
      setState(() {
        _incidenciasActivas = lista.where((i) => i.estaActiva).length;
        _cargandoIncidencias = false;
      });
    } catch (_) {
      if (!mounted || consultaActual != _idConsultaIncidencias) return;
      setState(() {
        _incidenciasActivas = null;
        _cargandoIncidencias = false;
      });
    }
  }

  Future<void> _cargarAnimales() async {
    final consultaActual = ++_idConsulta;
    setState(() {
      _cargando = true;
    });
    try {
      final lista = await ServicioAnimales.proveedor.listar();
      if (!mounted || consultaActual != _idConsulta) return;
      setState(() {
        _animales = lista;
        _consultaExitosa = true;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted || consultaActual != _idConsulta) return;
      setState(() {
        _animales = const [];
        _consultaExitosa = false;
        _cargando = false;
      });
    }
  }

  /// Dosis pendientes de vacunación (hoy, próximas o atrasadas) asociadas a animales activos.
  List<DosisVacunaPendiente> get _dosisVacunasPendientes =>
      DosisVacunaPendiente.extraerDeAnimales(_animales);

  Future<void> _abrirSeccionRevision() async {
    if (!widget.perfil.activo) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaReportesAnimales(
          perfil: widget.perfil,
          iniciarPorAtender: true,
        ),
      ),
    );

    if (mounted) {
      _cargarAnimales();
    }
  }

  Future<void> _abrirProximasVacunas() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaProximasVacunas(perfil: widget.perfil),
      ),
    );
    if (mounted) {
      _cargarAnimales();
    }
  }

  Future<void> _abrirReevaluaciones() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaReevaluacionesComportamiento(
          perfil: widget.perfil,
          modoDemostracion: false,
          cargarReevaluaciones: _cargarListaReevaluacionesReales,
        ),
      ),
    );

    // Actualizar el contador al regresar a Inicio.
    if (mounted) {
      _cargarContadorReevaluaciones();
    }
  }

  Future<void> _abrirGestionIncidencias() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaGestionIncidencias(
          perfil: widget.perfil,
          soloActivasInicial: true,
        ),
      ),
    );
    if (mounted) {
      _cargarIncidenciasActivas();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('panel_inicio_personal_autorizado'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AccesosRevisionInicio(
          perfil: widget.perfil,
          animales: _consultaExitosa ? _animales : null,
          cargando: _cargando,
          alAbrir: _abrirSeccionRevision,
        ),
        const SizedBox(height: 10),
        _TarjetaResumenPersonalAutorizado(
          key: const ValueKey('tarjeta_pa_incidencias_activas'),
          titulo: 'Incidencias activas',
          subtitulo: 'Reportes por atender',
          icono: Icons.warning_amber_rounded,
          colorFondoIcono: const Color(0xFFBCE3F5),
          colorIcono: const Color(0xFF15588D),
          contadorReal: _incidenciasActivas,
          cargando: _cargandoIncidencias,
          habilitada: widget.perfil.activo,
          alPresionar: _abrirGestionIncidencias,
        ),
        const SizedBox(height: 12),
        _TarjetaResumenPersonalAutorizado(
          key: const ValueKey('tarjeta_pa_proximas_vacunas'),
          titulo: 'Próximas vacunas',
          subtitulo: 'Vacunaciones por realizar',
          icono: Icons.vaccines_outlined,
          colorFondoIcono: const Color(0xFFCBEBCB),
          colorIcono: TemaPatitas.colorVerdeOscuro,
          contadorReal: _consultaExitosa
              ? _dosisVacunasPendientes.length
              : null,
          cargando: _cargando,
          habilitada: widget.perfil.activo,
          alPresionar: _abrirProximasVacunas,
        ),
        const SizedBox(height: 12),
        _TarjetaResumenPersonalAutorizado(
          contadorReal: _reevaluacionesAbiertas,
          cargando: _cargandoReevaluaciones,
          key: const ValueKey('tarjeta_pa_reevaluaciones'),
          titulo: 'Reevaluaciones',
          subtitulo: 'Comportamiento por revisar',
          icono: Icons.pets_rounded,
          colorFondoIcono: const Color(0xFFFAD0A2),
          colorIcono: const Color(0xFF4E2509),
          habilitada: widget.perfil.activo,
          alPresionar: _abrirReevaluaciones,
        ),
      ],
    );
  }
}

/// Panel administrativo: conserva la gestión de roles y los accesos comunitarios.
class _PanelInicioAdministrador extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final Future<void> Function()? alRevisarPerfil;
  final VoidCallback alAbrirMapa;
  final VoidCallback alAbrirRegistroAvistamiento;
  final VoidCallback alAbrirRegistroIncidencia;
  final VoidCallback alAbrirEscaneoQr;
  final Widget tarjetaAgregarAnimal;

  const _PanelInicioAdministrador({
    super.key,
    required this.perfil,
    this.alRevisarPerfil,
    required this.alAbrirMapa,
    required this.alAbrirRegistroAvistamiento,
    required this.alAbrirRegistroIncidencia,
    required this.alAbrirEscaneoQr,
    required this.tarjetaAgregarAnimal,
  });

  @override
  State<_PanelInicioAdministrador> createState() =>
      _PanelInicioAdministradorEstado();
}

class _PanelInicioAdministradorEstado extends State<_PanelInicioAdministrador> {
  int? _incidenciasActivas;
  bool _cargandoIncidencias = false;
  int _idConsultaIncidencias = 0;

  List<AnimalModelo>? _animalesRevision;
  int? _proximasVacunas;
  bool _cargandoAnimales = false;
  int _idConsultaAnimales = 0;

  int? _reevaluacionesAbiertas;
  bool _cargandoReevaluaciones = false;
  int _idConsultaReevaluaciones = 0;

  @override
  void initState() {
    super.initState();
    _cargarIncidenciasActivas();
    _cargarAnimales();
    _cargarContadorReevaluaciones();
    ServicioIncidencias.cambios.addListener(_alCambiarIncidencias);
    ServicioAnimales.cambios.addListener(_alCambiarAnimales);
  }

  @override
  void dispose() {
    ServicioIncidencias.cambios.removeListener(_alCambiarIncidencias);
    ServicioAnimales.cambios.removeListener(_alCambiarAnimales);
    super.dispose();
  }

  void _alCambiarIncidencias() {
    _cargarIncidenciasActivas();
    _cargarContadorReevaluaciones();
  }

  void _alCambiarAnimales() {
    _cargarAnimales();
  }

  Future<void> _cargarContadorReevaluaciones() async {
    final consultaActual = ++_idConsultaReevaluaciones;
    setState(() {
      _cargandoReevaluaciones = true;
    });
    try {
      final totalAbiertas = await _contarReevaluacionesAbiertasReales();
      if (!mounted || consultaActual != _idConsultaReevaluaciones) return;
      setState(() {
        _reevaluacionesAbiertas = totalAbiertas;
        _cargandoReevaluaciones = false;
      });
    } catch (_) {
      if (!mounted || consultaActual != _idConsultaReevaluaciones) return;
      setState(() {
        _reevaluacionesAbiertas = null;
        _cargandoReevaluaciones = false;
      });
    }
  }

  Future<void> _cargarAnimales() async {
    final consultaActual = ++_idConsultaAnimales;
    setState(() {
      _cargandoAnimales = true;
    });
    try {
      final lista = await ServicioAnimales.proveedor.listar();
      if (!mounted || consultaActual != _idConsultaAnimales) return;
      setState(() {
        _animalesRevision = lista;
        _proximasVacunas = DosisVacunaPendiente.extraerDeAnimales(lista).length;
        _cargandoAnimales = false;
      });
    } catch (_) {
      if (!mounted || consultaActual != _idConsultaAnimales) return;
      setState(() {
        _animalesRevision = null;
        _proximasVacunas = null;
        _cargandoAnimales = false;
      });
    }
  }

  Future<void> _cargarIncidenciasActivas() async {
    final consultaActual = ++_idConsultaIncidencias;
    setState(() {
      _cargandoIncidencias = true;
    });
    try {
      final lista = await ServicioIncidencias.proveedor.listar();
      if (!mounted || consultaActual != _idConsultaIncidencias) return;
      setState(() {
        _incidenciasActivas = lista.where((i) => i.estaActiva).length;
        _cargandoIncidencias = false;
      });
    } catch (_) {
      if (!mounted || consultaActual != _idConsultaIncidencias) return;
      setState(() {
        _incidenciasActivas = null;
        _cargandoIncidencias = false;
      });
    }
  }

  Future<void> _abrirDecisionesPendientes() async {
    if (!widget.perfil.activo ||
        widget.perfil.rolActivo != RolUsuario.administrador) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaReportesAnimales(
          perfil: widget.perfil,
          soloDecisionesPendientes: true,
        ),
      ),
    );
    if (mounted) {
      _cargarAnimales();
    }
  }

  Future<void> _abrirRevisionAnimales() async {
    if (!widget.perfil.activo) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaReportesAnimales(
          perfil: widget.perfil,
          iniciarPorAtender: true,
        ),
      ),
    );
    if (mounted) {
      _cargarAnimales();
    }
  }

  Future<void> _abrirGestionIncidencias(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaGestionIncidencias(
          perfil: widget.perfil,
          soloActivasInicial: true,
        ),
      ),
    );
    if (mounted) {
      _cargarIncidenciasActivas();
    }
  }

  Future<void> _abrirProximasVacunas(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaProximasVacunas(perfil: widget.perfil),
      ),
    );
    if (mounted) {
      _cargarAnimales();
    }
  }

  Future<void> _abrirReevaluaciones(BuildContext context) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaReevaluacionesComportamiento(
          perfil: widget.perfil,
          modoDemostracion: false,
          cargarReevaluaciones: _cargarListaReevaluacionesReales,
        ),
      ),
    );
    if (mounted) {
      _cargarContadorReevaluaciones();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('panel_inicio_administrador'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _construirBloqueAdministrador(context),
        const SizedBox(height: 18),
        _construirBloquePersonalAutorizado(context),
        const SizedBox(height: 18),
        _construirBloqueUsuario(),
      ],
    );
  }

  Widget _construirBloqueAdministrador(BuildContext context) {
    return Container(
      key: const ValueKey('seccion_admin_administrador'),
      padding: const EdgeInsets.only(top: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Administrador',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w900,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
          const SizedBox(height: 6),
          Semantics(
            label: 'Asignación de roles. Gestiona y asigna roles de usuario',
            button: true,
            enabled: widget.perfil.activo,
            child: Material(
              color: const Color(0xFFFFFBF5),
              elevation: 1,
              shadowColor: TemaPatitas.colorSombraCalida,
              clipBehavior: Clip.antiAlias,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: Color(0xFFEBD2B0), width: 1),
              ),
              child: InkWell(
                key: const ValueKey('tarjeta_admin_asignacion_roles'),
                borderRadius: BorderRadius.circular(20),
                onTap: !widget.perfil.activo
                    ? null
                    : () async {
                        await Navigator.of(context).push<bool>(
                          MaterialPageRoute<bool>(
                            builder: (_) => PantallaAsignacionRoles(
                              perfil: widget.perfil,
                              alRevisarPerfil: widget.alRevisarPerfil,
                            ),
                          ),
                        );
                      },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 68),
                  child: ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8D6CF),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.manage_accounts_outlined,
                              size: 27,
                              color: Color(0xFF6B0909),
                            ),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Asignación de roles',
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    color: TemaPatitas.colorMarronOscuro,
                                  ),
                                ),
                                SizedBox(height: 3),
                                Text(
                                  'Gestiona y asigna roles de usuario',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.25,
                                    color: TemaPatitas.colorTextoSecundario,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(
                            Icons.chevron_right_rounded,
                            size: 22,
                            color: TemaPatitas.colorVerdeOscuro,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _TarjetaResumenPersonalAutorizado(
            key: const ValueKey('tarjeta_admin_decisiones_pendientes'),
            titulo: 'Decisiones pendientes',
            subtitulo: 'Fichas con recomendación por resolver',
            icono: Icons.gavel_rounded,
            colorFondoIcono: const Color(0xFFF3E8FF),
            colorIcono: const Color(0xFF6B21A8),
            contadorReal: _animalesRevision == null
                ? null
                : fichasUnicasPorDecidir(
                    _animalesRevision!,
                    widget.perfil,
                  ).length,
            cargando: _cargandoAnimales,
            habilitada:
                widget.perfil.activo &&
                widget.perfil.rolActivo == RolUsuario.administrador,
            alPresionar: _abrirDecisionesPendientes,
          ),
        ],
      ),
    );
  }

  Widget _construirBloquePersonalAutorizado(BuildContext context) {
    return Column(
      key: const ValueKey('seccion_admin_personal_autorizado'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _AccesosRevisionInicio(
          perfil: widget.perfil,
          animales: _animalesRevision,
          cargando: _cargandoAnimales,
          alAbrir: _abrirRevisionAnimales,
        ),
        const SizedBox(height: 10),
        _TarjetaResumenPersonalAutorizado(
          key: const ValueKey('tarjeta_admin_incidencias_activas'),
          titulo: 'Incidencias activas',
          subtitulo: 'Reportes por atender',
          icono: Icons.warning_amber_rounded,
          colorFondoIcono: const Color(0xFFBCE3F5),
          colorIcono: const Color(0xFF15588D),
          contadorReal: _incidenciasActivas,
          cargando: _cargandoIncidencias,
          habilitada: widget.perfil.activo,
          permitirCrecimientoVertical: true,
          alPresionar: () => _abrirGestionIncidencias(context),
        ),
        const SizedBox(height: 10),
        _TarjetaResumenPersonalAutorizado(
          key: const ValueKey('tarjeta_admin_proximas_vacunas'),
          titulo: 'Próximas vacunas',
          subtitulo: 'Vacunaciones por realizar',
          icono: Icons.vaccines_outlined,
          colorFondoIcono: const Color(0xFFCBEBCB),
          colorIcono: TemaPatitas.colorVerdeOscuro,
          contadorReal: _proximasVacunas,
          cargando: _cargandoAnimales,
          habilitada: widget.perfil.activo,
          permitirCrecimientoVertical: true,
          alPresionar: () => _abrirProximasVacunas(context),
        ),
        const SizedBox(height: 10),
        _TarjetaResumenPersonalAutorizado(
          key: const ValueKey('tarjeta_admin_reevaluaciones'),
          titulo: 'Reevaluaciones',
          subtitulo: 'Comportamiento por revisar',
          icono: Icons.pets_rounded,
          colorFondoIcono: const Color(0xFFFAD0A2),
          colorIcono: const Color(0xFF4E2509),
          contadorReal: _reevaluacionesAbiertas,
          cargando: _cargandoReevaluaciones,
          habilitada: widget.perfil.activo,
          permitirCrecimientoVertical: true,
          alPresionar: () => _abrirReevaluaciones(context),
        ),
      ],
    );
  }

  Widget _construirBloqueUsuario() {
    final accesos = <Widget>[
      _BotonAccesoRapidoInicio(
        key: const ValueKey('boton_admin_reportar_avistamiento'),
        etiqueta: 'Reportar\navistamiento',
        icono: Icons.pets_rounded,
        colorFondoTarjeta: const Color(0xFFE4F7EC),
        colorBordeTarjeta: const Color(0xFFC2EAD2),
        colorFondoIcono: const Color(0xFFC7EED8),
        colorIcono: const Color(0xFF0A6847),
        colorTexto: const Color(0xFF094230),
        estiloComunidad: true,
        permitirCrecimientoVertical: true,
        alPresionar: widget.alAbrirRegistroAvistamiento,
      ),
      _BotonAccesoRapidoInicio(
        key: const ValueKey('boton_admin_reportar_incidencia'),
        etiqueta: 'Reportar\nincidencia',
        icono: Icons.medical_services_rounded,
        colorFondoTarjeta: const Color(0xFFFEEBD0),
        colorBordeTarjeta: const Color(0xFFF9D5A2),
        colorFondoIcono: const Color(0xFFFDD8A4),
        colorIcono: TemaPatitas.colorNaranjaPrimario,
        colorTexto: TemaPatitas.colorMarronOscuro,
        estiloComunidad: true,
        permitirCrecimientoVertical: true,
        alPresionar: widget.alAbrirRegistroIncidencia,
      ),
      _BotonAccesoRapidoInicio(
        key: const ValueKey('boton_admin_ver_mapa'),
        etiqueta: 'Ver mapa\nde animales',
        icono: Icons.location_on_rounded,
        colorFondoTarjeta: const Color(0xFFDFF2FE),
        colorBordeTarjeta: const Color(0xFFBBE1FA),
        colorFondoIcono: const Color(0xFFC2E5FC),
        colorIcono: const Color(0xFF0277BD),
        colorTexto: const Color(0xFF0B3954),
        estiloComunidad: true,
        permitirCrecimientoVertical: true,
        alPresionar: widget.alAbrirMapa,
      ),
      _BotonAccesoRapidoInicio(
        key: const ValueKey('boton_admin_escanear_qr'),
        etiqueta: 'Escanear\nQR',
        icono: Icons.qr_code_scanner_rounded,
        colorFondoTarjeta: const Color(0xFFEDE7FE),
        colorBordeTarjeta: const Color(0xFFD6C8FD),
        colorFondoIcono: const Color(0xFFDAD0FD),
        colorIcono: const Color(0xFF6A1B9A),
        colorTexto: const Color(0xFF2E1A47),
        estiloComunidad: true,
        permitirCrecimientoVertical: true,
        alPresionar: widget.alAbrirEscaneoQr,
      ),
    ];
    return Column(
      key: const ValueKey('seccion_admin_usuario'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            Icon(Icons.pets_rounded, color: TemaPatitas.colorMarronOscuro),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Accesos rápidos',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: TemaPatitas.colorMarronOscuro,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, limites) {
            final escala = MediaQuery.textScalerOf(context).scale(1);
            final columnas = limites.maxWidth < 300 || escala > 1.4 ? 1 : 2;
            const espacio = 10.0;
            final ancho =
                (limites.maxWidth - espacio * (columnas - 1)) / columnas;
            return Wrap(
              spacing: espacio,
              runSpacing: espacio,
              children: [
                for (final acceso in accesos)
                  SizedBox(width: ancho, child: acceso),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        widget.tarjetaAgregarAnimal,
      ],
    );
  }
}

/// Acceso único a la revisión de fichas, sin contadores por actividad.
class _AccesosRevisionInicio extends StatelessWidget {
  final PerfilUsuarioModelo perfil;
  final List<AnimalModelo>? animales;
  final bool cargando;
  final VoidCallback alAbrir;

  const _AccesosRevisionInicio({
    required this.perfil,
    required this.animales,
    required this.cargando,
    required this.alAbrir,
  });

  @override
  Widget build(BuildContext context) {
    final esAdministrador = perfil.rolActivo == RolUsuario.administrador;
    final habilitado =
        perfil.activo &&
        (esAdministrador || perfil.rolActivo == RolUsuario.personalAutorizado);
    if (!habilitado) return const SizedBox.shrink();
    final lista = animales;
    return _TarjetaResumenPersonalAutorizado(
      key: ValueKey(
        esAdministrador
            ? 'tarjeta_admin_revision_fichas'
            : 'tarjeta_pa_revision_fichas',
      ),
      titulo: 'Revisión de fichas',
      subtitulo: 'Fichas por verificar, corregir o recomendar',
      icono: Icons.assignment_turned_in_outlined,
      colorFondoIcono: TemaPatitas.colorVerdeSalviaClaro,
      colorIcono: TemaPatitas.colorVerdeOscuro,
      contadorReal: lista == null
          ? null
          : fichasUnicasPorRevisar(lista, perfil).length,
      cargando: cargando,
      habilitada: true,
      alPresionar: alAbrir,
    );
  }
}

class _TarjetaResumenPersonalAutorizado extends StatelessWidget {
  final String titulo;
  final String subtitulo;
  final IconData icono;
  final Color colorFondoIcono;
  final Color colorIcono;
  final Color colorBorde = const Color(0xFFEBD2B0);
  final Color colorFondoTarjeta = const Color(0xFFFFFBF5);
  final int? contadorReal;
  final bool cargando;
  final bool habilitada;
  final bool permitirCrecimientoVertical;
  final VoidCallback? alPresionar;

  const _TarjetaResumenPersonalAutorizado({
    super.key,
    required this.titulo,
    required this.subtitulo,
    required this.icono,
    required this.colorFondoIcono,
    required this.colorIcono,
    this.contadorReal,
    this.cargando = false,
    required this.habilitada,
    this.permitirCrecimientoVertical = false,
    this.alPresionar,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: habilitada ? 1.0 : 0.78,
      child: Material(
        color: colorFondoTarjeta,
        elevation: 1,
        shadowColor: TemaPatitas.colorSombraCalida,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colorBorde, width: 1.0),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: habilitada ? alPresionar : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 48.0,
                  height: 48.0,
                  decoration: BoxDecoration(
                    color: colorFondoIcono,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icono, color: colorIcono, size: 26.0),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        titulo,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w900,
                          color: TemaPatitas.colorMarronOscuro,
                          height: 1.18,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitulo,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: TemaPatitas.colorTextoSecundario,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (cargando)
                  const Padding(
                    padding: EdgeInsets.only(right: 10),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  Tooltip(
                    message: contadorReal == null
                        ? 'Contador no disponible. Abre el listado para actualizar.'
                        : '$contadorReal elementos',
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 32),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: contadorReal == null
                            ? TemaPatitas.colorCremaCampo
                            : TemaPatitas.colorVerdeEsmeralda,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        contadorReal?.toString() ?? '—',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: contadorReal == null
                              ? TemaPatitas.colorTextoSecundario
                              : Colors.white,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 22,
                  color: TemaPatitas.colorVerdeOscuro,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tarjeta individual cuadrada para cada uno de los cuatro accesos rapidos
/// del inicio (Reportar avistamiento, Reportar incidencia, Ver mapa, Escanear QR).
class _BotonAccesoRapidoInicio extends StatelessWidget {
  final String etiqueta;
  final IconData icono;
  final Color colorFondoTarjeta;
  final Color colorBordeTarjeta;
  final Color colorFondoIcono;
  final Color colorIcono;
  final Color colorTexto;
  final bool permitirCrecimientoVertical;
  final bool estiloComunidad;
  final VoidCallback? alPresionar;

  const _BotonAccesoRapidoInicio({
    super.key,
    required this.etiqueta,
    required this.icono,
    required this.colorFondoTarjeta,
    required this.colorBordeTarjeta,
    required this.colorFondoIcono,
    required this.colorIcono,
    required this.colorTexto,
    this.permitirCrecimientoVertical = false,
    this.estiloComunidad = false,
    this.alPresionar,
  });

  @override
  Widget build(BuildContext context) {
    if (estiloComunidad) {
      return Material(
        color: colorFondoTarjeta,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colorBordeTarjeta),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: alPresionar,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 76),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colorFondoIcono,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(icono, color: colorIcono, size: 23),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      etiqueta,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                        color: colorTexto,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      color: colorFondoTarjeta,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colorBordeTarjeta, width: 1.2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: alPresionar,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: permitirCrecimientoVertical ? 10 : 6,
            vertical: permitirCrecimientoVertical ? 12 : 10,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colorFondoIcono,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icono, color: colorIcono, size: 24),
              ),
              const SizedBox(height: 7),
              Text(
                etiqueta,
                textAlign: TextAlign.center,
                maxLines: permitirCrecimientoVertical ? null : 2,
                overflow: permitirCrecimientoVertical
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: permitirCrecimientoVertical ? 12 : 11.5,
                  fontWeight: FontWeight.w800,
                  color: colorTexto,
                  height: 1.18,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cuenta las reevaluaciones de comportamiento en estado pendiente o en revisión.
Future<int> _contarReevaluacionesAbiertasReales() async {
  final registros = await Supabase.instance.client
      .from('reevaluaciones_comportamiento')
      .select('id_reevaluacion')
      .inFilter('estado', ['pendiente', 'en_revision']);
  return registros.length;
}

/// Carga desde Supabase las reevaluaciones de comportamiento enriquecidas con datos del animal.
Future<List<ResumenReevaluacion>> _cargarListaReevaluacionesReales() async {
  final registros = await Supabase.instance.client
      .from('reevaluaciones_comportamiento')
      .select(
        'id_reevaluacion, id_animal, estado, '
        'fecha_registro, observaciones',
      )
      .order('fecha_registro', ascending: false);

  if (registros.isEmpty) {
    return [];
  }

  final animales = await ServicioAnimales.proveedor.listar();
  final animalesPorId = {for (final animal in animales) animal.id: animal};

  return registros.map((registro) {
    final idAnimal = registro['id_animal'].toString();
    final animal = animalesPorId[idAnimal];

    final estado = switch (registro['estado']) {
      'pendiente' => EstadoReevaluacion.pendiente,
      'en_revision' => EstadoReevaluacion.enRevision,
      'resuelto' => EstadoReevaluacion.resuelto,
      _ => throw const FormatException('Estado de reevaluación desconocido.'),
    };

    final fecha = DateTime.parse(registro['fecha_registro'].toString());
    final observacion = registro['observaciones']?.toString().trim() ?? '';

    return ResumenReevaluacion(
      id: registro['id_reevaluacion'].toString(),
      idAnimal: idAnimal,
      nombreAnimal: animal?.nombre ?? 'Animal comunitario',
      especie: animal?.especie ?? 'Otros',
      zona: (animal?.zonaHabitual.trim().isNotEmpty ?? false)
          ? animal!.zonaHabitual
          : 'Sin sector registrado',
      fecha: fecha,
      estado: estado,
      motivo: observacion.isNotEmpty
          ? observacion
          : 'Solicitud originada por una incidencia de comportamiento.',
      urlFotografia: animal?.urlFotografia,
    );
  }).toList();
}
