import 'package:flutter/material.dart';

import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/usuario_administracion_modelo.dart';
import '../servicios/servicio_roles.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_gobernanza.dart';

class PantallaAsignacionRoles extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final Future<void> Function()? alRevisarPerfil;
  const PantallaAsignacionRoles({
    super.key,
    required this.perfil,
    this.alRevisarPerfil,
  });
  @override
  State<PantallaAsignacionRoles> createState() =>
      _PantallaAsignacionRolesEstado();
}

class _PantallaAsignacionRolesEstado extends State<PantallaAsignacionRoles> {
  final _busqueda = TextEditingController();
  List<UsuarioAdministracionModelo> _usuarios = [];
  String? _error;
  String? _aviso;
  // Ocultar perfiles inactivos sin eliminarlos ni modificar las paginas del servidor.
  List<UsuarioAdministracionModelo> get _usuariosVisibles =>
      _usuarios.where((usuario) => usuario.activo).toList();
  bool _cargando = false;
  bool _guardando = false;
  int _pagina = 0;
  int _solicitud = 0;
  String _consulta = '';
  bool get _autorizado =>
      widget.perfil.activo && widget.perfil.rol == RolUsuario.administrador;

  @override
  void initState() {
    super.initState();
    if (_autorizado) _cargar();
  }

  @override
  void dispose() {
    _solicitud++;
    _busqueda.dispose();
    super.dispose();
  }

  Future<void> _cargar({int? pagina}) async {
    if (!_autorizado || _guardando) return;
    final numero = ++_solicitud;
    final destino = pagina ?? _pagina;
    setState(() {
      _cargando = true;
      _error = null;
      _usuarios = [];
    });
    try {
      final usuarios = await ServicioRoles.proveedor.listar(
        busqueda: _consulta,
        pagina: destino,
      );
      if (!mounted || numero != _solicitud) return;
      setState(() {
        _usuarios = usuarios;
        _pagina = destino;
      });
    } catch (error) {
      if (!mounted || numero != _solicitud) return;
      setState(() => _error = ServicioRoles.mensajeError(error));
    } finally {
      if (mounted && numero == _solicitud) setState(() => _cargando = false);
    }
  }

  void _buscar() {
    _consulta = _busqueda.text.trim();
    _aviso = null;
    _cargar(pagina: 0);
  }

  bool _puedeEditar(UsuarioAdministracionModelo usuario) =>
      _autorizado &&
      !_guardando &&
      !_cargando &&
      usuario.activo &&
      usuario.idUsuario != widget.perfil.idUsuario &&
      usuario.tieneDatosMultirrol &&
      !usuario.rolesAsignados.contains(RolUsuario.administrador);

  Future<void> _editar(UsuarioAdministracionModelo usuario) async {
    if (!_puedeEditar(usuario)) return;
    final agregar = !usuario.rolesAsignados.contains(
      RolUsuario.personalAutorizado,
    );
    final confirmar = await showDialog<bool>(
      context: context,
      builder: (contexto) => AlertDialog(
        title: Text(
          agregar
              ? 'Agregar Personal Autorizado'
              : 'Retirar Personal Autorizado',
        ),
        content: Text(
          agregar
              ? '¿Agregar Personal Autorizado a ${usuario.correo}?\n\nConservará Usuario General y podrá seleccionar su nuevo rol desde su perfil.'
              : '¿Retirar Personal Autorizado de ${usuario.correo}?\n\nConservará Usuario General. Si estaba utilizando Personal Autorizado, el servidor restablecerá su rol activo a Usuario General.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(contexto, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            key: const ValueKey('confirmar_cambio_rol'),
            onPressed: () => Navigator.pop(contexto, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    if (!mounted || confirmar != true || !_puedeEditar(usuario)) return;
    setState(() {
      _guardando = true;
      _aviso = null;
    });
    String mensaje;
    try {
      final proveedor = ServicioRoles.proveedorMultirrol;
      if (agregar) {
        await proveedor.agregarRol(
          idUsuario: usuario.idUsuario,
          rol: RolUsuario.personalAutorizado,
        );
        mensaje = 'Personal Autorizado agregado. La persona puede actualizar su perfil para seleccionar el rol.';
      } else {
        await proveedor.retirarRol(
          idUsuario: usuario.idUsuario,
          rol: RolUsuario.personalAutorizado,
        );
        mensaje =
            'Personal Autorizado retirado. El rol Usuario General se conserva.';
      }
    } catch (error) {
      // No afirmar éxito si el servidor no confirmó el resultado.
      mensaje = ServicioRoles.mensajeError(error);
    }
    if (!mounted) return;
    setState(() {
      _guardando = false;
      _aviso = mensaje;
    });
    await _cargar();
  }

  Future<void> _abrirGobernanza({UsuarioAdministracionModelo? objetivo}) async {
    if (!_autorizado || _guardando || _cargando) return;
    final revisarPerfil = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PantallaGobernanza(
          objetivo: objetivo,
          idAdministrador: widget.perfil.idUsuario,
          alRevisarPerfil: widget.alRevisarPerfil,
        ),
      ),
    );
    if (!mounted) return;
    if (revisarPerfil == true) {
      Navigator.of(context).pop(true);
      return;
    }
    await _cargar();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_guardando,
      child: Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        appBar: AppBar(
          title: const Text('Asignación de roles'),
          backgroundColor: TemaPatitas.colorCremaFondo,
          foregroundColor: TemaPatitas.colorMarronOscuro,
        ),
        body: !_autorizado
            ? const Center(
                child: Text(
                  'Solo un administrador activo puede gestionar roles.',
                ),
              )
            : SafeArea(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.asset(
                      'assets/imagenes/fondo_autenticacion.png',
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (_, error, traza) =>
                          const SizedBox.shrink(),
                    ),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 600),
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(2, 2, 2, 4),
                              child: Row(
                                children: [
                                  Container(
                                    width: 46,
                                    height: 46,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFDFB8),
                                      borderRadius: BorderRadius.circular(15),
                                    ),
                                    child: const Icon(
                                      Icons.manage_accounts_outlined,
                                      color: Color(0xFFB64D0C),
                                      size: 26,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  const Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          'Usuarios institucionales',
                                          style: TextStyle(
                                            fontSize: 20,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF342C26),
                                          ),
                                        ),
                                        SizedBox(height: 3),
                                        Text(
                                          'Administra los roles asignados.',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: Color(0xFF615A50),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _busqueda,
                              enabled: !_guardando,
                              key: const ValueKey('buscar_usuario_rol'),
                              maxLength: 150,
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => _buscar(),
                              decoration: InputDecoration(
                                labelText: 'Buscar por correo institucional',
                                counterText: '',
                                filled: true,
                                fillColor: const Color(0xFFFFFAF1),
                                isDense: true,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                suffixIcon: IconButton(
                                  tooltip: 'Buscar usuarios',
                                  onPressed: _guardando ? null : _buscar,
                                  icon: const Icon(Icons.search),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                FilledButton.icon(
                                  key: const ValueKey(
                                    'abrir_solicitudes_administrativas',
                                  ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor:
                                        TemaPatitas.colorVerdeEsmeralda,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    minimumSize: const Size(0, 44),
                                    textStyle: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  onPressed: _guardando || _cargando
                                      ? null
                                      : () => _abrirGobernanza(),
                                  icon: const Icon(
                                    Icons.fact_check_outlined,
                                    size: 19,
                                  ),
                                  label: const Text(
                                    'Solicitudes administrativas',
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: _guardando || _cargando
                                      ? null
                                      : () => _cargar(),
                                  icon: const Icon(Icons.refresh, size: 18),
                                  label: const Text('Actualizar lista'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            if (_aviso != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Text(
                                  _aviso!,
                                  key: const ValueKey('aviso_roles'),
                                ),
                              ),
                            if (_guardando)
                              const Padding(
                                padding: EdgeInsets.all(12),
                                child: LinearProgressIndicator(),
                              ),
                            if (_cargando)
                              const Center(child: CircularProgressIndicator())
                            else if (_error != null) ...[
                              Text(_error!, key: const ValueKey('error_roles')),
                              TextButton(
                                onPressed: () => _cargar(),
                                child: const Text('Reintentar'),
                              ),
                            ] else ...[
                              if (_usuariosVisibles.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 24),
                                  child: Text(
                                    'No se encontraron usuarios para esta búsqueda.',
                                  ),
                                ),
                              for (final usuario in _usuariosVisibles)
                                _tarjeta(usuario),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 16,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  TextButton(
                                    onPressed: _guardando || _pagina == 0
                                        ? null
                                        : () => _cargar(pagina: _pagina - 1),
                                    child: const Text('Anterior'),
                                  ),
                                  Text('Página ${_pagina + 1}'),
                                  TextButton(
                                    onPressed:
                                        _guardando ||
                                            _usuarios.length <
                                                ServicioRoles.tamanoPagina
                                        ? null
                                        : () => _cargar(pagina: _pagina + 1),
                                    child: const Text('Siguiente'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _tarjeta(UsuarioAdministracionModelo usuario) {
    final propio = usuario.idUsuario == widget.perfil.idUsuario;
    final habilitado = _puedeEditar(usuario);
    final esAdmin = usuario.rolesAsignados.contains(RolUsuario.administrador);
    final tienePersonal = usuario.rolesAsignados.contains(
      RolUsuario.personalAutorizado,
    );
    final colorRol = usuario.rol == RolUsuario.administrador
        ? TemaPatitas.colorAzulPolitecnico
        : usuario.rol == RolUsuario.personalAutorizado
        ? TemaPatitas.colorVerdeEsmeralda
        : TemaPatitas.colorMarronOscuro;
    // El color representa los permisos asignados, no solo el rol en uso.
    final fondoTarjeta = esAdmin
        ? const Color(0xFFF1F5F9)
        : tienePersonal
        ? const Color(0xFFF0F7EC)
        : const Color(0xFFFFF6E8);
    final bordeTarjeta = esAdmin
        ? const Color(0xFFB7CADC)
        : tienePersonal
        ? const Color(0xFFB6D2B8)
        : const Color(0xFFF0C49C);
    final fondoIcono = esAdmin
        ? const Color(0xFFD9E8F3)
        : tienePersonal
        ? const Color(0xFFD8EAD6)
        : const Color(0xFFFFDFB8);
    final tintaCategoria = esAdmin
        ? const Color(0xFF315B80)
        : tienePersonal
        ? const Color(0xFF256449)
        : const Color(0xFF85461F);
    final fondoRolActivo = usuario.rol == RolUsuario.administrador
        ? const Color(0xFFD9E8F3)
        : usuario.rol == RolUsuario.personalAutorizado
        ? const Color(0xFFD8EAD6)
        : const Color(0xFFF8E6CE);
    return Card(
      color: usuario.activo ? fondoTarjeta : const Color(0xFFEEEAE4),
      elevation: 1,
      shadowColor: const Color(0x185A4028),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: bordeTarjeta),
      ),
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 19,
                  backgroundColor: fondoIcono,
                  foregroundColor: tintaCategoria,
                  child: Icon(
                    esAdmin
                        ? Icons.admin_panel_settings_outlined
                        : tienePersonal
                        ? Icons.badge_outlined
                        : Icons.person_outline,
                    size: 21,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        usuario.nombreVisible,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: TemaPatitas.colorMarronOscuro,
                        ),
                      ),
                      Text(
                        usuario.correo,
                        softWrap: true,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF655D55),
                        ),
                      ),
                      if (propio)
                        const Text('Tu cuenta', style: TextStyle(fontSize: 12))
                      else if (!usuario.activo)
                        const Text(
                          'Cuenta inactiva',
                          style: TextStyle(fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Wrap conserva textos completos al ampliar la fuente: nunca fuerza dos columnas.
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: fondoRolActivo,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Rol activo: ${usuario.rol.etiquetaVisible}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colorRol,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (usuario.tieneDatosMultirrol) ...[
              const Text(
                'Roles asignados:',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                  color: Color(0xFF655D55),
                ),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final rol in usuario.rolesAsignados)
                    Chip(
                      key: ValueKey(
                        'rol_asignado_${usuario.idUsuario}_${rol.idRol}',
                      ),
                      avatar: Icon(
                        rol == RolUsuario.usuarioGeneral
                            ? Icons.lock_outline
                            : Icons.badge_outlined,
                        size: 16,
                      ),
                      label: Text(
                        rol == RolUsuario.usuarioGeneral
                            ? 'Usuario General (obligatorio)'
                            : rol.etiquetaVisible,
                      ),
                      labelStyle: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      side: BorderSide.none,
                      backgroundColor: rol == RolUsuario.administrador
                          ? const Color(0xFFE1EAF3)
                          : rol == RolUsuario.personalAutorizado
                          ? const Color(0xFFDBEDDD)
                          : const Color(0xFFF5E8D5),
                    ),
                ],
              ),
            ] else
              const Text(
                'Roles asignados no verificados. Actualiza el servidor antes de modificar permisos.',
              ),
            if (esAdmin)
              const Text(
                'Cuenta administrativa protegida. Los cambios requieren gobernanza administrativa.',
              ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                final tieneAccion =
                    !propio && usuario.activo && usuario.tieneDatosMultirrol;
                final dosColumnas =
                    tieneAccion &&
                    constraints.maxWidth >= 260 &&
                    MediaQuery.textScalerOf(context).scale(12) <= 15;
                final ancho = dosColumnas
                    ? (constraints.maxWidth - 8) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    SizedBox(
                      width: ancho,
                      child: OutlinedButton(
                        key: ValueKey('cambiar_rol_${usuario.idUsuario}'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: tienePersonal
                              ? const Color(0xFFFFF5E7)
                              : const Color(0xFFFFDFB8),
                          foregroundColor: const Color(0xFF71350E),
                          disabledBackgroundColor: const Color(0xFFE9E1D7),
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          side: const BorderSide(color: Color(0xFFE9B17C)),
                        ),
                        onPressed: habilitado ? () => _editar(usuario) : null,
                        child: Text(
                          tienePersonal
                              ? 'Retirar Personal Autorizado'
                              : 'Agregar Personal Autorizado',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                    if (tieneAccion)
                      SizedBox(
                        width: ancho,
                        child: OutlinedButton(
                          key: ValueKey('gobernanza_${usuario.idUsuario}'),
                          onPressed: _autorizado && !_guardando && !_cargando
                              ? () => _abrirGobernanza(objetivo: usuario)
                              : null,
                          style: OutlinedButton.styleFrom(
                            backgroundColor: esAdmin
                                ? const Color(0xFFFBE2D9)
                                : const Color(0xFFE5F0E8),
                            foregroundColor: esAdmin
                                ? const Color(0xFF8E302B)
                                : const Color(0xFF195D46),
                            disabledBackgroundColor: const Color(0xFFE9E1D7),
                            minimumSize: const Size(0, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            side: BorderSide(
                              color: esAdmin
                                  ? const Color(0xFFD8AAAA)
                                  : const Color(0xFFA6C8B2),
                            ),
                          ),
                          child: Text(
                            esAdmin
                                ? 'Solicitar destitución'
                                : 'Solicitar nombramiento',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
