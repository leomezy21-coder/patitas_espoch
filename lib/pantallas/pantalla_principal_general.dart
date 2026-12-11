import 'dart:async';

import 'package:flutter/material.dart';

import '../componentes/componentes_autenticacion_patitas.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_autenticacion.dart';
import '../tema/tema_patitas.dart';
import 'vista_catalogo_animales.dart';
import 'vista_inicio_comunidad.dart';
import 'vista_mapa_campus.dart';
import 'pantalla_reportes_animales.dart';
import 'pantalla_asignacion_roles.dart';
import 'pantalla_gestion_incidencias.dart';
import 'pantalla_gobernanza.dart';
import 'pantalla_proximas_vacunas.dart';
//notificacion push
import '../servicios/servicio_notificaciones.dart';

//fin notificacion push
import '../componentes/contadores_perfil.dart';
import '../componentes/selector_rol_perfil.dart';
import 'pantalla_mis_avistamientos.dart';
import '../modelos/catalogo_avatares.dart';
import '../servicios/servicio_avatares.dart';
import 'pantalla_seleccionar_avatar.dart';
import '../servicios/servicio_perfil_usuario.dart';

/// Pantalla principal autenticada de Patitas ESPOCH.
/// Consulta el perfil y rol del usuario desde el servidor antes de habilitar la navegacion:
/// - Mientras consulta, no muestra modulos ni barra de navegacion.
/// - Si la consulta, el perfil o el rol fallan, muestra un estado restringido con opcion
///   de reintento o cierre de sesion, sin conceder permisos provisionales.
/// - Si la cuenta esta inactiva, bloquea el acceso mostrando el aviso correspondiente.
/// - Solo cuando el perfil esta activo y el rol es valido habilita el Inicio (Bloque 2 Figma),
///   el Catalogo y las pestañas correspondientes al rol.
class PantallaPrincipalGeneral extends StatefulWidget {
  const PantallaPrincipalGeneral({super.key});

  @override
  State<PantallaPrincipalGeneral> createState() =>
      _PantallaPrincipalGeneralEstado();
}

class _PantallaPrincipalGeneralEstado extends State<PantallaPrincipalGeneral>
    with WidgetsBindingObserver {
  int _indicePestana = 0;
  bool _cerrandoSesion = false;
  bool _editandoNombre = false;
  Completer<void>? _finVerificacionPerfil;
  bool _cargandoPerfil = true;
  bool _verificandoPerfil = false;
  bool _moduloIncidenciasAbiertoPorNotificacion = false;
  ResultadoConsultaPerfil? _resultadoPerfil;
  // Estado del avatar personalizado.
  int _avatarId = CatalogoAvatares.avatarPredeterminado;
  bool _cargandoAvatar = true;
  bool _errorAvatar = false;
  bool _abriendoSelectorAvatar = false;
  int _versionCargaAvatar = 0;
  StreamSubscription<AvisoPushIncidencia>? _suscripcionPrimerPlano;
  StreamSubscription<AvisoPushIncidencia>? _suscripcionApertura;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _suscripcionPrimerPlano = ServicioNotificaciones.avisosPrimerPlano.listen(
      _alRecibirAvisoPrimerPlano,
    );
    _suscripcionApertura = ServicioNotificaciones.avisosAbiertos.listen(
      _alTocarNotificacionPush,
    );
    _cargarPerfilUsuario();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _suscripcionPrimerPlano?.cancel();
    _suscripcionApertura?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        ServicioAutenticacion.tieneSesionActiva) {
      unawaited(_cargarPerfilUsuario());
    }
  }

  void _alRecibirAvisoPrimerPlano(AvisoPushIncidencia aviso) {
    final perfil = _resultadoPerfil?.perfil;
    if (!mounted ||
        _cargandoPerfil ||
        _cerrandoSesion ||
        perfil == null ||
        !perfil.activo) {
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const ValueKey('snackbar_notificacion_fcm_primer_plano'),
          duration: const Duration(seconds: 5),
          content: Text('${aviso.titulo}: ${aviso.cuerpo}'),
          action: SnackBarAction(
            label: 'Ver',
            textColor: TemaPatitas.colorDuraznoClaro,
            onPressed: () => _abrirIncidenciasDesdeNotificacion(aviso),
          ),
        ),
      );
  }

  void _alTocarNotificacionPush(AvisoPushIncidencia aviso) {
    _abrirIncidenciasDesdeNotificacion(aviso);
  }

  Future<void> _abrirIncidenciasDesdeNotificacion(
    AvisoPushIncidencia aviso,
  ) async {
    if (!mounted ||
        _cargandoPerfil ||
        _cerrandoSesion ||
        _moduloIncidenciasAbiertoPorNotificacion) {
      return;
    }
    final perfil = _resultadoPerfil?.perfil;
    if (perfil == null ||
        !perfil.activo ||
        !ServicioAutenticacion.tieneSesionActiva) {
      return;
    }

    _moduloIncidenciasAbiertoPorNotificacion = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => aviso.evento == 'gobernanza'
              ? PantallaGobernanza(
                  idAdministrador: perfil.idUsuario,
                  alRevisarPerfil: _volverDeGobernanza,
                )
              : PantallaGestionIncidencias(perfil: perfil),
        ),
      );
    } finally {
      _moduloIncidenciasAbiertoPorNotificacion = false;
    }
  }

  /// Consulta el servidor sin mantener permisos provisionales mientras se verifica.
  Future<void> _cargarPerfilUsuario() => _verificarPerfil();

  Future<void> _volverDeGobernanza() async {
    if (!mounted || _cerrandoSesion) return;
    // Una consulta anterior puede contener el rol previo a la renuncia.
    final pendiente = _finVerificacionPerfil;
    if (pendiente != null) await pendiente.future;
    if (!mounted || _cerrandoSesion) return;
    final rutaPrincipal = ModalRoute.of(context);
    setState(() => _indicePestana = 0);
    await _verificarPerfil();
    if (!mounted || _cerrandoSesion) return;
    // La verificacion ya cierra rutas si cambian los permisos. Si el rol
    // no cambio, regresar igualmente a Inicio con el perfil verificado.
    if (rutaPrincipal != null &&
        rutaPrincipal.isActive &&
        !rutaPrincipal.isCurrent) {
      Navigator.of(context)
          .popUntil((ruta) => ruta == rutaPrincipal || ruta.isFirst);
    }
  }

  Future<void> _seleccionarRol(
    PerfilUsuarioModelo perfil,
    RolUsuario rol,
  ) async {
    if (!mounted ||
        _verificandoPerfil ||
        _cerrandoSesion ||
        _resultadoPerfil?.perfil?.idUsuario != perfil.idUsuario ||
        !perfil.tieneDatosMultirrol ||
        !perfil.rolesAsignados.contains(rol) ||
        perfil.rol == rol ||
        !ServicioAutenticacion.tieneSesionActiva) {
      return;
    }
    await _verificarPerfil(
      rolSolicitado: rol,
      idUsuarioEsperado: perfil.idUsuario,
    );
  }

  Future<void> _verificarPerfil({
    RolUsuario? rolSolicitado,
    String? idUsuarioEsperado,
  }) async {
    if (!mounted || _verificandoPerfil || _cerrandoSesion) return;
    final anterior = _resultadoPerfil?.perfil;
    final rutaPrincipal = anterior == null ? null : ModalRoute.of(context);
    _verificandoPerfil = true;
    final finVerificacion = Completer<void>();
    _finVerificacionPerfil = finVerificacion;
    setState(() {
      _cargandoPerfil = true;
      _avatarId = CatalogoAvatares.avatarPredeterminado;
      _cargandoAvatar = true;
      _errorAvatar = false;
      _versionCargaAvatar++;
    });

    ResultadoConsultaPerfil resultado;
    try {
      resultado = rolSolicitado == null
          ? await ServicioAutenticacion.obtenerPerfilUsuarioActual()
          : await ServicioAutenticacion.seleccionarRolActivo(
              idUsuarioEsperado: idUsuarioEsperado!,
              rol: rolSolicitado,
            );
    } catch (_) {
      resultado = const ResultadoConsultaPerfil.fallido(
        'No se pudo verificar el perfil y rol. Reintenta la verificación.',
      );
    } finally {
      _verificandoPerfil = false;
      _finVerificacionPerfil = null;
      finVerificacion.complete();
    }
    if (!mounted || _cerrandoSesion) return;

    final perfil = resultado.perfil;
    final cambioPermisos =
        anterior != null &&
        (perfil == null ||
            !resultado.exito ||
            !perfil.activo ||
            anterior.idUsuario != perfil.idUsuario ||
            anterior.rol != perfil.rol);
    // Al perder permisos, descarta rutas abiertas con el perfil anterior.
    if (cambioPermisos &&
        rutaPrincipal != null &&
        rutaPrincipal.isActive &&
        !rutaPrincipal.isCurrent) {
      Navigator.of(context)
          .popUntil((ruta) => ruta == rutaPrincipal || ruta.isFirst);
    }
    final rolNuevo = perfil?.rol;
    final totalPestanasRol =
        (rolNuevo == RolUsuario.personalAutorizado ||
            rolNuevo == RolUsuario.administrador)
        ? 5
        : 4;

    setState(() {
      _resultadoPerfil = resultado;
      _cargandoPerfil = false;
      if (rolSolicitado != null && resultado.exito) {
        _indicePestana = 3;
      } else if (perfil == null ||
          anterior?.idUsuario != perfil.idUsuario ||
          _indicePestana >= totalPestanasRol) {
        _indicePestana = 0;
      }
    });

    if (resultado.exito && perfil != null && perfil.activo) {
      unawaited(ServicioNotificaciones.vincularDispositivoConPerfil(perfil));
      unawaited(_cargarAvatarUsuario(perfil.idUsuario));
      if (rolSolicitado != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Rol activo: ${perfil.rol.etiquetaVisible}')),
        );
      }
    }
  }

  /// Recupera el avatar personalizado del usuario.
  Future<void> _cargarAvatarUsuario(String idUsuario) async {
    if (!mounted) return;

    final version = ++_versionCargaAvatar;

    setState(() {
      _cargandoAvatar = true;
      _errorAvatar = false;
    });

    try {
      final avatar = await ServicioAvatares.obtenerMiAvatar();

      if (!mounted ||
          version != _versionCargaAvatar ||
          _resultadoPerfil?.perfil?.idUsuario != idUsuario) {
        return;
      }

      setState(() {
        _avatarId = avatar;
        _cargandoAvatar = false;
        _errorAvatar = false;
      });
    } catch (error) {
      if (!mounted ||
          version != _versionCargaAvatar ||
          _resultadoPerfil?.perfil?.idUsuario != idUsuario) {
        return;
      }

      setState(() {
        _cargandoAvatar = false;
        _errorAvatar = true;
      });

      debugPrint('Error al cargar el avatar: $error');
    }
  }

  /// Permite editar el nombre del usuario autenticado.
  Future<void> _editarNombreUsuario(PerfilUsuarioModelo perfil) async {
    if (!mounted ||
        _editandoNombre ||
        _cerrandoSesion ||
        _cargandoPerfil ||
        !perfil.activo ||
        _resultadoPerfil?.perfil?.idUsuario != perfil.idUsuario ||
        !ServicioAutenticacion.tieneSesionActiva) {
      return;
    }

    setState(() {
      _editandoNombre = true;
    });

    final formulario = GlobalKey<FormState>();
    String nombre = perfil.nombreCompleto ?? '';

    try {
      final nuevoNombre = await showDialog<String>(
        context: context,
        builder: (contextoDialogo) {
          return AlertDialog(
            backgroundColor: TemaPatitas.colorSuperficie,
            title: const Text(
              'Editar nombre',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: TemaPatitas.colorMarronOscuro,
              ),
            ),
            content: SingleChildScrollView(
              child: Form(
                key: formulario,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Ingresa el nombre que deseas mostrar '
                      'en tu perfil de Patitas ESPOCH.',
                    ),
                    const SizedBox(height: 16),

                    TextFormField(
                      key: const ValueKey('campo_editar_nombre'),
                      initialValue: nombre,
                      autofocus: true,
                      maxLength: 100,
                      textCapitalization: TextCapitalization.words,
                      keyboardType: TextInputType.name,
                      decoration: const InputDecoration(
                        labelText: 'Nombre completo',
                        hintText: 'Ingresa tu nombre',
                        prefixIcon: Icon(Icons.person_outline),
                        border: OutlineInputBorder(),
                      ),
                      validator: (valor) {
                        final texto = (valor ?? '')
                            .replaceAll(RegExp(r'\s+'), ' ')
                            .trim();

                        if (texto.isEmpty) {
                          return 'Ingresa tu nombre.';
                        }

                        if (texto.runes.length < 2 ||
                            texto.runes.length > 100) {
                          return 'Debe tener entre 2 y 100 caracteres.';
                        }

                        return null;
                      },
                      onSaved: (valor) {
                        nombre = (valor ?? '')
                            .replaceAll(RegExp(r'\s+'), ' ')
                            .trim();
                      },
                    ),

                    const Text(
                      'Tu correo institucional y tus roles '
                      'no serán modificados.',
                      style: TextStyle(
                        fontSize: 12,
                        color: TemaPatitas.colorTextoSecundario,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.of(contextoDialogo).pop();
                },
                child: const Text('Cancelar'),
              ),
              FilledButton(
                style: estiloBotonPrimarioNaranja(),
                onPressed: () {
                  if (formulario.currentState?.validate() != true) {
                    return;
                  }

                  formulario.currentState!.save();

                  Navigator.of(contextoDialogo).pop(nombre);
                },
                child: const Text('Guardar'),
              ),
            ],
          );
        },
      );

      if (nuevoNombre == null) return;

      final verificacionAnterior = _finVerificacionPerfil;
      if (verificacionAnterior != null) {
        await verificacionAnterior.future;
      }

      if (!mounted ||
          _cerrandoSesion ||
          _resultadoPerfil?.perfil?.idUsuario != perfil.idUsuario ||
          !ServicioAutenticacion.tieneSesionActiva) {
        return;
      }

      if (nuevoNombre == _resultadoPerfil?.perfil?.nombreCompleto) {
        return;
      }

      // Guardar el nombre en Supabase.
      final nombreGuardado = await ServicioPerfilUsuario.actualizarMiNombre(
        idUsuario: perfil.idUsuario,
        nombreCompleto: nuevoNombre,
      );

      final verificacionPendiente = _finVerificacionPerfil;
      if (verificacionPendiente != null) {
        await verificacionPendiente.future;
      }

      if (!mounted ||
          _cerrandoSesion ||
          _resultadoPerfil?.perfil?.idUsuario != perfil.idUsuario) {
        return;
      }

      // Recuperar el perfil actualizado desde el servidor.
      await _cargarPerfilUsuario();

      if (!mounted ||
          _cerrandoSesion ||
          _resultadoPerfil?.perfil?.idUsuario != perfil.idUsuario) {
        return;
      }

      final nombreActualizado =
          _resultadoPerfil?.perfil?.nombreCompleto == nombreGuardado;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nombreActualizado
                ? 'Nombre actualizado correctamente.'
                : 'Nombre guardado. Actualiza el perfil para verlo.',
          ),
          backgroundColor: nombreActualizado
              ? TemaPatitas.colorVerdeEsmeralda
              : TemaPatitas.colorNaranjaPrimario,
        ),
      );
    } catch (error) {
      debugPrint('Error al actualizar el nombre: $error');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo confirmar la actualización del nombre. '
            'Actualiza tu perfil e inténtalo nuevamente.',
          ),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _editandoNombre = false;
        });
      }
    }
  }

  /// Abre la pantalla de selección de avatares.
  Future<void> _abrirSelectorAvatar() async {
    if (!mounted ||
        _cargandoAvatar ||
        _errorAvatar ||
        _abriendoSelectorAvatar ||
        _cerrandoSesion ||
        _cargandoPerfil ||
        !ServicioAutenticacion.tieneSesionActiva) {
      return;
    }

    final perfil = _resultadoPerfil?.perfil;

    if (perfil == null || !perfil.activo) return;

    _abriendoSelectorAvatar = true;

    try {
      final avatarGuardado = await Navigator.of(context).push<int>(
        MaterialPageRoute<int>(
          builder: (_) => PantallaSeleccionarAvatar(avatarActual: _avatarId),
        ),
      );

      if (!mounted ||
          avatarGuardado == null ||
          _cerrandoSesion ||
          _cargandoPerfil ||
          _resultadoPerfil?.perfil?.idUsuario != perfil.idUsuario ||
          !ServicioAutenticacion.tieneSesionActiva) {
        return;
      }

      if (!CatalogoAvatares.esValido(avatarGuardado)) {
        return;
      }

      setState(() {
        _avatarId = avatarGuardado;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Avatar actualizado correctamente.'),
          backgroundColor: TemaPatitas.colorVerdeEsmeralda,
        ),
      );
    } finally {
      _abriendoSelectorAvatar = false;
    }
  }

  /// Confirma y ejecuta el cierre de sesion institucional.
  Future<void> _confirmarCierreSesion() async {
    if (_cerrandoSesion || _verificandoPerfil) return;

    final confirmar = await showDialog<bool>(
      context: context,
      builder: (BuildContext contextoDialogo) {
        return AlertDialog(
          backgroundColor: TemaPatitas.colorSuperficie,
          title: const Text(
            'Cerrar Sesión',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
          content: const Text(
            '¿Deseas cerrar tu sesión institucional en Patitas ESPOCH?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(contextoDialogo).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: estiloBotonPrimarioNaranja(),
              onPressed: () => Navigator.of(contextoDialogo).pop(true),
              child: const Text('Cerrar Sesión'),
            ),
          ],
        );
      },
    );

    if (confirmar == true && mounted) {
      await _ejecutarCierreSesionDirecto();
    }
  }

  /// Ejecuta el cierre de sesion directamente (utilizado tambien en estado restringido o cuenta inactiva).
  Future<void> _ejecutarCierreSesionDirecto() async {
    if (_cerrandoSesion) return;

    setState(() {
      _cerrandoSesion = true;
    });

    await ServicioAutenticacion.cerrarSesion();
    if (!mounted) return;

    setState(() {
      _cerrandoSesion = false;
    });

    if (Navigator.of(context).canPop()) {
      Navigator.of(context).popUntil((ruta) => ruta.isFirst);
    }
  }

  /// Muestra un cuadro informativo con el estado actual del centro de notificaciones.

  void _mostrarAvisoNotificaciones() {
    final flujo = ServicioNotificaciones.escucharNotificacionesPropias();

    showDialog<void>(
      context: context,
      builder: (contextoDialogo) {
        return AlertDialog(
          backgroundColor: TemaPatitas.colorSuperficie,
          title: const Row(
            children: [
              Icon(
                Icons.notifications_outlined,
                color: TemaPatitas.colorNaranjaPrimario,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Notificaciones',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: double.maxFinite,
            height: 350,
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: flujo,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  debugPrint('ERROR_NOTIFICACIONES: ${snapshot.error}');

                  return const Center(
                    child: Text(
                      'No se pudieron cargar las notificaciones.',
                      textAlign: TextAlign.center,
                    ),
                  );
                }

                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final notificaciones = snapshot.data!;

                if (notificaciones.isEmpty) {
                  return const Center(
                    child: Text(
                      'No tienes notificaciones por el momento.',
                      textAlign: TextAlign.center,
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: notificaciones.length,
                  separatorBuilder: (_, _) => const Divider(height: 16),
                  itemBuilder: (context, index) {
                    final aviso = notificaciones[index];
                    final leida = aviso['leida'] == true;

                    return ListTile(
                      //notificacio

                      onTap: leida
                          ? null
                          : () async {
                              try {
                                final actualizado =
                                    await ServicioNotificaciones.marcarComoLeida(
                                      aviso['id_notificacion'].toString(),
                                    );

                                if (!actualizado && contextoDialogo.mounted) {
                                  ScaffoldMessenger.of(contextoDialogo)
                                      .showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'No se pudo marcar la notificación como leída.',
                                          ),
                                        ),
                                      );
                                }
                              } catch (error) {
                                debugPrint(
                                  'Error al marcar notificación: $error',
                                );

                                if (contextoDialogo.mounted) {
                                  ScaffoldMessenger.of(contextoDialogo)
                                      .showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Ocurrió un error al actualizar la notificación.',
                                          ),
                                        ),
                                      );
                                }
                              }
                            },

                      //fin de notificacion
                      leading: Icon(
                        leida
                            ? Icons.notifications_none
                            : Icons.notifications_active,
                        color: TemaPatitas.colorNaranjaPrimario,
                      ),
                      title: Text(
                        aviso['titulo']?.toString() ?? 'Notificación',
                      ),
                      subtitle: Text(aviso['mensaje']?.toString() ?? ''),
                      trailing: leida
                          ? null
                          : const Icon(
                              Icons.circle,
                              size: 9,
                              color: TemaPatitas.colorNaranjaPrimario,
                            ),
                    );
                  },
                );
              },
            ),
          ),

          actions: [
            // Boton para marcar todas las notificaciones como leidas.
            TextButton(
              onPressed: () async {
                try {
                  await ServicioNotificaciones.marcarTodasComoLeidas();
                } catch (error) {
                  debugPrint('Error al marcar todas como leídas: $error');

                  if (contextoDialogo.mounted) {
                    ScaffoldMessenger.of(contextoDialogo).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'No se pudieron actualizar las notificaciones.',
                        ),
                      ),
                    );
                  }
                }
              },
              child: const Text(
                'Marcar todas como leídas',
                style: TextStyle(
                  color: TemaPatitas.colorVerdeEsmeralda,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),

            // Boton original para cerrar la ventana.
            FilledButton(
              style: estiloBotonPrimarioNaranja(),
              onPressed: () => Navigator.of(contextoDialogo).pop(),
              child: const Text('Cerrar'),
            ),
          ],
        );
      },
    );
  }

  /// Muestra un cuadro informativo con el detalle del perfil institucional verificado y los permisos del rol.
  Future<void> _mostrarDialogoPerfilYRol(PerfilUsuarioModelo perfil) async {
    final rolActual = perfil.rol;

    await showDialog<void>(
      context: context,
      builder: (BuildContext contextoDialogo) {
        return AlertDialog(
          backgroundColor: TemaPatitas.colorSuperficie,
          title: const Text(
            'Perfil Institucional y Rol',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _construirFilaDetallePerfil(
                  'Nombre completo:',
                  perfil.nombreCompletoVisible,
                ),
                const SizedBox(height: 8),
                _construirFilaDetallePerfil(
                  'Correo institucional:',
                  perfil.correo,
                ),
                const SizedBox(height: 8),
                _construirFilaDetallePerfil(
                  perfil.tieneDatosMultirrol ? 'Rol activo:' : 'Rol asignado:',
                  rolActual.etiquetaVisible,
                ),
                if (perfil.tieneDatosMultirrol &&
                    perfil.rolesAsignados.length > 1) ...[
                  const SizedBox(height: 12),
                  SelectorRolPerfil(
                    perfil: perfil,
                    alSeleccionar: (rol) {
                      Navigator.of(contextoDialogo).pop();
                      unawaited(_seleccionarRol(perfil, rol));
                    },
                  ),
                ],
                const SizedBox(height: 8),
                _construirFilaDetallePerfil(
                  'Estado de cuenta:',
                  perfil.activo ? 'Activa y verificada' : 'Inactiva',
                ),
                const Divider(height: 24),
                const Text(
                  'Alcance de permisos en la aplicación:',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  rolActual.resumenPermisos,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: TemaPatitas.colorTextoSecundario,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                Navigator.of(contextoDialogo).pop();
                await _cargarPerfilUsuario();
              },
              child: const Text(
                'Recargar rol',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: TemaPatitas.colorVerdeEsmeralda,
                ),
              ),
            ),
            FilledButton(
              style: estiloBotonPrimarioNaranja(),
              onPressed: () => Navigator.of(contextoDialogo).pop(),
              child: const Text('Cerrar'),
            ),
          ],
        );
      },
    );
  }

  Widget _construirFilaDetallePerfil(String etiqueta, String valor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          etiqueta,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: TemaPatitas.colorTextoSecundario,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          valor,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: TemaPatitas.colorTextoPrincipal,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final perfil = _resultadoPerfil?.perfil;
    final correoSesion =
        perfil?.correo ??
        _resultadoPerfil?.correoCuentaInactiva ??
        ServicioAutenticacion.correoUsuarioActual ??
        'Sesión institucional activa';

    // 1. Mientras se consulta el perfil y rol en el servidor, no se habilita navegacion ni permisos provisionales.
    if (_cargandoPerfil) {
      return Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        body: _construirFondoConEncabezado(
          perfilVerificado: null,
          hijo: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(
                    color: TemaPatitas.colorNaranjaPrimario,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Verificando perfil institucional y rol...',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: TemaPatitas.colorMarronOscuro,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    correoSesion,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: TemaPatitas.colorTextoSecundario,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // 2. Si el perfil propio fue identificado como inactivo, se bloquea el acceso
    //    mostrando Cuenta Institucional Inactiva sin asignar ningun rol provisional.
    if (_resultadoPerfil != null &&
        (_resultadoPerfil!.cuentaInactiva ||
            (perfil != null && !perfil.activo))) {
      return Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        body: _construirFondoConEncabezado(
          perfilVerificado: null,
          hijo: _construirVistaCuentaInactiva(correoSesion: correoSesion),
        ),
      );
    }

    // 3. Si el perfil, el rol o la consulta fallan, se muestra un estado restringido con reintento o cierre de sesion.
    if (_resultadoPerfil == null ||
        !_resultadoPerfil!.exito ||
        perfil == null) {
      final detalleError =
          _resultadoPerfil?.mensajeError ??
          'No se pudo verificar tu perfil y rol institucional.';

      return Scaffold(
        backgroundColor: TemaPatitas.colorCremaFondo,
        body: _construirFondoConEncabezado(
          perfilVerificado: null,
          hijo: _construirVistaEstadoRestringido(
            correoSesion: correoSesion,
            mensajeError: detalleError,
          ),
        ),
      );
    }

    // 4. Perfil activo y rol verificado: se habilitan Inicio, Catalogo, Mapa, Perfil y pestaña de rol.
    final rolActual = perfil.rol;
    final vistasNavegacion = _construirVistasPorRol(perfil);
    final destinosNavegacion = _construirDestinosPorRol(rolActual);
    final indiceSeguro = _indicePestana < vistasNavegacion.length
        ? _indicePestana
        : 0;

    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      body: _construirFondoConEncabezado(
        perfilVerificado: perfil,
        hijo: IndexedStack(
          key: ValueKey('${perfil.idUsuario}:${perfil.idRol}'),
          index: indiceSeguro,
          children: vistasNavegacion,
        ),
      ),
      bottomNavigationBar: _construirBarraNavegacionInferior(
        indiceSeleccionado: indiceSeguro,
        destinos: destinosNavegacion,
      ),
    );
  }

  /// Envuelve el contenido autenticado con el fondo calido de Figma y el encabezado superior de marca.
  Widget _construirFondoConEncabezado({
    required PerfilUsuarioModelo? perfilVerificado,
    required Widget hijo,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: Image.asset(
            'assets/imagenes/fondo_autenticacion.png',
            fit: BoxFit.cover,
            errorBuilder: (contexto, error, traza) =>
                const ColoredBox(color: TemaPatitas.colorCremaFondo),
          ),
        ),
        SafeArea(
          bottom: false,
          child: Column(
            children: [
              _construirEncabezadoSuperiorMarca(
                perfilVerificado: perfilVerificado,
              ),
              Expanded(child: hijo),
            ],
          ),
        ),
      ],
    );
  }

  /// Construye el encabezado superior con el isotipo y nombre "Patitas ESPOCH"
  /// junto con los controles de notificaciones, perfil/rol y cierre de sesion.
  Widget _construirEncabezadoSuperiorMarca({
    required PerfilUsuarioModelo? perfilVerificado,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
      decoration: const BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        border: Border(bottom: BorderSide(color: TemaPatitas.colorBordeCampo)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Image.asset(
                      'assets/imagenes/logo_patitas.png',
                      height: 40,
                      fit: BoxFit.contain,
                      errorBuilder: (contexto, error, traza) => const Icon(
                        Icons.pets_rounded,
                        size: 32,
                        color: TemaPatitas.colorVerdeEsmeralda,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Patitas',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: TemaPatitas.colorMarronOscuro,
                            height: 1.05,
                          ),
                        ),
                        Text(
                          'ESPOCH',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFC24D0B),
                            height: 1.1,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),

          // Controles de accion en la esquina superior derecha
          if (perfilVerificado != null && perfilVerificado.activo) ...[
            // Boton de campana de notificaciones del boceto Figma
            IconButton(
              onPressed: _mostrarAvisoNotificaciones,
              tooltip: 'Notificaciones',
              style: IconButton.styleFrom(
                minimumSize: const Size(48, 48),
                backgroundColor: TemaPatitas.colorCremaCampo,
                foregroundColor: TemaPatitas.colorMarronOscuro,
              ),

              icon: StreamBuilder<int>(
                stream: ServicioNotificaciones.escucharCantidadNoLeidas(),
                builder: (context, snapshot) {
                  final pendientes = snapshot.data ?? 0;

                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      const Icon(Icons.notifications_none_rounded, size: 22),
                      if (pendientes > 0)
                        Positioned(
                          right: -7,
                          top: -8,
                          child: Container(
                            constraints: const BoxConstraints(
                              minWidth: 18,
                              minHeight: 18,
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: const Color(0xFFC24D0B),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              pendientes > 9 ? '9+' : '$pendientes',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),

            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Icons.badge_outlined, size: 21),
              tooltip: 'Perfil y rol',
              style: IconButton.styleFrom(
                minimumSize: const Size(48, 48),
                backgroundColor: TemaPatitas.colorCremaCampo,
                foregroundColor: TemaPatitas.colorVerdeEsmeralda,
              ),
              onPressed: () => _mostrarDialogoPerfilYRol(perfilVerificado),
            ),
            const SizedBox(width: 4),
          ],
          IconButton(
            icon: const Icon(Icons.logout_outlined, size: 21),
            tooltip: 'Cerrar sesión',
            style: IconButton.styleFrom(
              minimumSize: const Size(48, 48),
              backgroundColor: TemaPatitas.colorCremaCampo,
              foregroundColor: TemaPatitas.colorMarronOscuro,
            ),
            onPressed: _cerrandoSesion || _verificandoPerfil
                ? null
                : _confirmarCierreSesion,
          ),
        ],
      ),
    );
  }

  /// Construye la barra de navegacion inferior redondeada con borde calido estilo Figma.
  Widget _construirBarraNavegacionInferior({
    required int indiceSeleccionado,
    required List<NavigationDestination> destinos,
  }) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Container(
          decoration: BoxDecoration(
            color: TemaPatitas.colorSuperficie,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: TemaPatitas.colorBordeCampo, width: 1),
            boxShadow: const [
              BoxShadow(
                color: TemaPatitas.colorSombraCalida,
                blurRadius: 10,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(23),
            child: NavigationBarTheme(
              data: NavigationBarThemeData(
                backgroundColor: TemaPatitas.colorSuperficie,
                indicatorColor: TemaPatitas.colorVerdeClaro,
                height: 70,
                labelTextStyle: WidgetStateProperty.resolveWith((estados) {
                  final seleccionado = estados.contains(WidgetState.selected);
                  return TextStyle(
                    fontSize: 12,
                    fontWeight: seleccionado
                        ? FontWeight.w800
                        : FontWeight.w600,
                    color: seleccionado
                        ? TemaPatitas.colorVerdeEsmeralda
                        : TemaPatitas.colorTextoSecundario,
                  );
                }),
                iconTheme: WidgetStateProperty.resolveWith((estados) {
                  final seleccionado = estados.contains(WidgetState.selected);
                  return IconThemeData(
                    size: 24,
                    color: seleccionado
                        ? TemaPatitas.colorVerdeEsmeralda
                        : TemaPatitas.colorTextoSecundario,
                  );
                }),
              ),
              child: NavigationBar(
                selectedIndex: indiceSeleccionado,
                onDestinationSelected: (nuevoIndice) {
                  setState(() {
                    _indicePestana = nuevoIndice;
                  });
                },
                destinations: destinos,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Construye la lista de vistas segun el rol verificado del usuario.
  List<Widget> _construirVistasPorRol(PerfilUsuarioModelo perfil) {
    final rol = perfil.rol;
    final tienePestanaRol =
        rol == RolUsuario.personalAutorizado || rol == RolUsuario.administrador;

    final vistas = <Widget>[
      VistaInicioComunidad(
        perfil: perfil,
        avatarId: _avatarId,
        alAbrirCatalogo: () {
          setState(() {
            _indicePestana = 1;
          });
        },
        alAbrirMapa: () {
          setState(() {
            _indicePestana = 2;
          });
        },
        alAbrirPerfilYRol: () => _mostrarDialogoPerfilYRol(perfil),
        alRevisarPerfil: _volverDeGobernanza,
        alAbrirModuloRol: tienePestanaRol
            ? () {
                setState(() {
                  _indicePestana = 4;
                });
              }
            : null,
      ),
      VistaCatalogoAnimales(
        perfil: perfil,
        soloActivos: true,
        habilitarGestionArchivadas: true,
      ),
      VistaMapaCampus(perfil: perfil),
      _construirVistaPerfilUsuario(perfil),
    ];

    if (rol == RolUsuario.personalAutorizado) {
      vistas.add(_construirVistaGestionPersonalAutorizado());
    } else if (rol == RolUsuario.administrador) {
      vistas.add(_construirVistaPanelAdministrador());
    }

    return vistas;
  }

  /// Construye los destinos de la barra de navegacion inferior segun el rol.
  List<NavigationDestination> _construirDestinosPorRol(RolUsuario rol) {
    final destinos = <NavigationDestination>[
      const NavigationDestination(
        icon: Icon(Icons.home_outlined),
        selectedIcon: Icon(Icons.home_rounded),
        label: 'Inicio',
      ),
      const NavigationDestination(
        icon: Icon(Icons.pets_outlined),
        selectedIcon: Icon(Icons.pets_rounded),
        label: 'Catálogo',
      ),
      const NavigationDestination(
        icon: Icon(Icons.map_outlined),
        selectedIcon: Icon(Icons.map_rounded),
        label: 'Mapa',
      ),
      const NavigationDestination(
        icon: Icon(Icons.person_outline_rounded),
        selectedIcon: Icon(Icons.person_rounded),
        label: 'Perfil',
      ),
    ];

    if (rol == RolUsuario.personalAutorizado) {
      destinos.add(
        const NavigationDestination(
          icon: Icon(Icons.medical_services_outlined),
          selectedIcon: Icon(Icons.medical_services_rounded),
          label: 'Gestión',
        ),
      );
    } else if (rol == RolUsuario.administrador) {
      destinos.add(
        const NavigationDestination(
          icon: Icon(Icons.admin_panel_settings_outlined),
          selectedIcon: Icon(Icons.admin_panel_settings_rounded),
          label: 'Admin',
        ),
      );
    }

    return destinos;
  }

  /// Construye el avatar del usuario con su botón de edición.
  Widget _construirAvatarPerfil(PerfilUsuarioModelo perfil) {
    final ruta = CatalogoAvatares.obtenerRuta(_avatarId);

    const avatarPredeterminado = CircleAvatar(
      radius: 50,
      backgroundColor: Color(0xFFD4F0E0),
      child: Icon(
        Icons.person_rounded,
        size: 60,
        color: TemaPatitas.colorVerdeEsmeralda,
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 116,
          height: 116,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Avatar del usuario.
              ruta == null
                  ? avatarPredeterminado
                  : ClipOval(
                      child: Image.asset(
                        ruta,
                        width: 100,
                        height: 100,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) {
                          return avatarPredeterminado;
                        },
                      ),
                    ),

              // Botón para cambiar el avatar.
              Positioned(
                right: 0,
                bottom: 0,
                child: Material(
                  color: const Color(0xFFF89028),
                  shape: CircleBorder(
                    side: BorderSide(
                      color: TemaPatitas.colorSuperficie,
                      width: 3,
                    ),
                  ),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: IconButton(
                      tooltip: _errorAvatar
                          ? 'Reintentar cargar avatar'
                          : 'Cambiar avatar',
                      padding: EdgeInsets.zero,
                      onPressed: _cargandoAvatar
                          ? null
                          : _errorAvatar
                          ? () => _cargarAvatarUsuario(perfil.idUsuario)
                          : _abrirSelectorAvatar,
                      icon: _cargandoAvatar
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              _errorAvatar
                                  ? Icons.refresh_rounded
                                  : Icons.edit_rounded,
                              size: 21,
                              color: Colors.white,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        if (_errorAvatar) ...[
          const SizedBox(height: 6),
          const Text(
            'No se pudo cargar el avatar. Reintenta.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Color(0xFFE14B4B)),
          ),
        ],
      ],
    );
  }

  /// Vista dedicada de Perfil dentro de la barra de navegacion inferior.
  /// Vista dedicada del perfil institucional del usuario.
  Widget _construirVistaPerfilUsuario(PerfilUsuarioModelo perfil) {
    final fechaRegistro = perfil.fechaRegistro?.toLocal();

    const meses = [
      'enero',
      'febrero',
      'marzo',
      'abril',
      'mayo',
      'junio',
      'julio',
      'agosto',
      'septiembre',
      'octubre',
      'noviembre',
      'diciembre',
    ];

    final fechaRegistroVisible = fechaRegistro == null
        ? 'No disponible'
        : '${fechaRegistro.day} de '
              '${meses[fechaRegistro.month - 1]} de '
              '${fechaRegistro.year}';

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        const Text(
          'Mi perfil',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: TemaPatitas.colorMarronOscuro,
          ),
        ),

        const SizedBox(height: 16),

        // TARJETA PRINCIPAL DEL USUARIO
        TarjetaFormularioPatitas(
          mostrarHojasDecorativas: false,
          hijo: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: _construirAvatarPerfil(perfil)),

              const SizedBox(height: 16),

              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      perfil.nombreCompletoVisible,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: TemaPatitas.colorMarronOscuro,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    key: const ValueKey('boton_editar_nombre'),
                    tooltip: 'Editar nombre',
                    onPressed: _editandoNombre || _cargandoPerfil
                        ? null
                        : () => _editarNombreUsuario(perfil),
                    icon: _editandoNombre
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: TemaPatitas.colorNaranjaPrimario,
                            ),
                          )
                        : const Icon(
                            Icons.edit_outlined,
                            size: 21,
                            color: TemaPatitas.colorNaranjaPrimario,
                          ),
                  ),
                ],
              ),

              const SizedBox(height: 6),

              Text(
                perfil.correo,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  color: TemaPatitas.colorTextoSecundario,
                ),
              ),

              const SizedBox(height: 14),

              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD4F0E0),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Text(
                    perfil.rol.etiquetaVisible,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: TemaPatitas.colorVerdeEsmeralda,
                    ),
                  ),
                ),
              ),

              if (perfil.tieneDatosMultirrol &&
                  perfil.rolesAsignados.length > 1) ...[
                const SizedBox(height: 16),
                SelectorRolPerfil(
                  perfil: perfil,
                  alSeleccionar: (rol) =>
                      unawaited(_seleccionarRol(perfil, rol)),
                ),
              ],
              const SizedBox(height: 14),

              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    perfil.activo
                        ? Icons.verified_user_outlined
                        : Icons.block_outlined,
                    size: 18,
                    color: perfil.activo
                        ? TemaPatitas.colorVerdeEsmeralda
                        : Colors.red,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    perfil.activo ? 'Cuenta activa' : 'Cuenta inactiva',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: perfil.activo
                          ? TemaPatitas.colorVerdeEsmeralda
                          : Colors.red,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        if (_indicePestana == 3) ...[
          ContadoresPerfil(
            key: ValueKey(perfil.idUsuario),
            idUsuario: perfil.idUsuario,
          ),

          const SizedBox(height: 16),
        ],

        // INFORMACION INSTITUCIONAL
        TarjetaFormularioPatitas(
          mostrarHojasDecorativas: false,
          hijo: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Información institucional',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: TemaPatitas.colorMarronOscuro,
                ),
              ),

              const SizedBox(height: 18),

              _construirFilaDetallePerfil(
                'Miembro desde:',
                fechaRegistroVisible,
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // ACTIVIDAD DEL USUARIO
        TarjetaFormularioPatitas(
          mostrarHojasDecorativas: false,
          hijo: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Mi actividad',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: TemaPatitas.colorMarronOscuro,
                ),
              ),

              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PantallaMisAvistamientos(perfil: perfil),
                  ),
                ),
                icon: const Icon(Icons.location_on_outlined),
                label: const Text('Mis avistamientos'),
              ),

              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PantallaReportesAnimales(
                      perfil: perfil,
                      soloPropios: true,
                    ),
                  ),
                ),
                icon: const Icon(Icons.pets_rounded),
                label: const Text('Mis animales registrados'),
              ),

              const SizedBox(height: 10),

              OutlinedButton.icon(
                key: const ValueKey('boton_perfil_incidencias'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => PantallaGestionIncidencias(
                      perfil: perfil,
                      soloPropias: true,
                    ),
                  ),
                ),
                icon: const Icon(Icons.medical_services_outlined),
                label: const Text('Mis incidencias'),
              ),
            ],
          ),
        ),

        const SizedBox(height: 20),

        // ACTUALIZACION DEL PERFIL Y ROL
        OutlinedButton.icon(
          style: estiloBotonSecundarioVerde(),
          onPressed: _cargandoPerfil ? null : _cargarPerfilUsuario,
          icon: const Icon(Icons.refresh_rounded, size: 20),
          label: const Text('Actualizar perfil y rol'),
        ),

        const SizedBox(height: 10),

        // CIERRE DE SESION
        FilledButton.icon(
          style: estiloBotonPrimarioNaranja(),
          onPressed: _cerrandoSesion ? null : _confirmarCierreSesion,
          icon: const Icon(Icons.logout_rounded, size: 20),
          label: const Text('Cerrar sesión'),
        ),
      ],
    );
  }

  /// Vista de estado restringido cuando falla la consulta o la validacion de perfil/rol.
  /// No concede permisos provisionales ni habilita la barra de navegacion.
  Widget _construirVistaEstadoRestringido({
    required String correoSesion,
    required String mensajeError,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: TarjetaFormularioPatitas(
            mostrarHojasDecorativas: false,
            hijo: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.gpp_maybe_outlined,
                  size: 48,
                  color: TemaPatitas.colorNaranjaPrimario,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Acceso Restringido — Perfil No Verificado',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  mensajeError,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: TemaPatitas.colorTextoPrincipal,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Por seguridad no se conceden permisos provisionales para la sesión de $correoSesion hasta verificar tu perfil activo y rol en el servidor.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: TemaPatitas.colorTextoSecundario,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  style: estiloBotonPrimarioNaranja(),
                  onPressed: _cargandoPerfil ? null : _cargarPerfilUsuario,
                  icon: const Icon(Icons.refresh_outlined),
                  label: const Text('Reintentar verificación'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: estiloBotonSecundarioVerde(),
                  onPressed: _cerrandoSesion
                      ? null
                      : _ejecutarCierreSesionDirecto,
                  icon: const Icon(Icons.logout_outlined),
                  label: const Text('Cerrar Sesión'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Vista de bloqueo cuando la cuenta institucional se encuentra inactiva.
  Widget _construirVistaCuentaInactiva({required String correoSesion}) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: TarjetaFormularioPatitas(
            mostrarHojasDecorativas: false,
            hijo: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.block_outlined,
                  size: 48,
                  color: Colors.redAccent,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Cuenta Institucional Inactiva',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'El perfil asociado a $correoSesion se encuentra desactivado temporalmente. '
                  'Si consideras que se trata de un error, comunícate con la administración de Patitas ESPOCH.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13.5,
                    color: TemaPatitas.colorTextoSecundario,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
                OutlinedButton.icon(
                  style: estiloBotonSecundarioVerde(),
                  onPressed: _cargandoPerfil ? null : _cargarPerfilUsuario,
                  icon: const Icon(Icons.refresh_outlined),
                  label: const Text('Reintentar verificación'),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  style: estiloBotonPrimarioNaranja(),
                  onPressed: _cerrandoSesion
                      ? null
                      : _ejecutarCierreSesionDirecto,
                  icon: const Icon(Icons.logout_outlined),
                  label: const Text('Cerrar Sesión'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Panel especifico habilitado para el rol `personal_autorizado`.
  Widget _construirVistaGestionPersonalAutorizado() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _construirEncabezadoModuloRol(
          icono: Icons.medical_services_outlined,
          etiquetaRol: 'Rol: ${RolUsuario.personalAutorizado.etiquetaVisible}',
          titulo: 'Módulo de Personal Autorizado',
          subtitulo: 'Permite gestionar la información sanitaria, conductual y de atención de incidencias de los animales comunitarios del campus matriz.',
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  PantallaReportesAnimales(perfil: _resultadoPerfil!.perfil!),
            ),
          ),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Evaluar fichas de animales'),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('boton_gestion_proximas_vacunas'),
          style: estiloBotonSecundarioVerde(),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  PantallaProximasVacunas(perfil: _resultadoPerfil!.perfil!),
            ),
          ),
          icon: const Icon(Icons.vaccines_outlined),
          label: const Text('Próximas vacunas'),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('boton_gestion_incidencias'),
          style: estiloBotonPrimarioNaranja(),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  PantallaGestionIncidencias(perfil: _resultadoPerfil!.perfil!),
            ),
          ),
          icon: const Icon(Icons.warning_amber_rounded),
          label: const Text('Gestionar incidencias'),
        ),
        const SizedBox(height: 16),
        _construirTarjetaPermisoRol(
          categoria: 'Fichas y Salud Animal',
          titulo:
              'Registro y Actualización de Fichas, Comportamiento y Vacunas',
          descripcion: 'Habilita el alta y edición de animales comunitarios, validación de comportamiento e historial básico de vacunación.',
        ),
        const SizedBox(height: 12),
        _construirTarjetaPermisoRol(
          categoria: 'Seguimiento de Incidencias',
          titulo: 'Atención de Incidencias y Alertas en Telegram',
          descripcion: 'Permite actualizar el estado de las incidencias entre reportada, en atención y resuelta para coordinar el cuidado oportuno.',
        ),
      ],
    );
  }

  /// Panel especifico habilitado para el rol `administrador`.
  Widget _construirVistaPanelAdministrador() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _construirEncabezadoModuloRol(
          icono: Icons.admin_panel_settings_outlined,
          etiquetaRol: 'Rol: ${RolUsuario.administrador.etiquetaVisible}',
          titulo: 'Panel Administrativo del Sistema',
          subtitulo: 'Revisión administrativa de registros y funciones de administración de usuarios, roles, zonas, incidencias y servicios conectados.',
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  PantallaReportesAnimales(perfil: _resultadoPerfil!.perfil!),
            ),
          ),
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Revisar registros de animales'),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () async {
            final revisarPerfil = await Navigator.of(context).push<bool>(
              MaterialPageRoute<bool>(
                builder: (_) => PantallaAsignacionRoles(
                  perfil: _resultadoPerfil!.perfil!,
                  alRevisarPerfil: _volverDeGobernanza,
                ),
              ),
            );
            if (mounted && revisarPerfil == true) {
              await _volverDeGobernanza();
            }
          },
          icon: const Icon(Icons.manage_accounts_outlined),
          label: const Text('Asignación de roles'),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          key: const ValueKey('boton_admin_incidencias'),
          style: estiloBotonPrimarioNaranja(),
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) =>
                  PantallaGestionIncidencias(perfil: _resultadoPerfil!.perfil!),
            ),
          ),
          icon: const Icon(Icons.warning_amber_rounded),
          label: const Text('Supervisar incidencias'),
        ),
        const SizedBox(height: 12),
        _construirTarjetaPermisoRol(
          categoria: 'Comunidad y Accesos',
          titulo: 'Gestión de Usuarios y Roles Institucionales',
          descripcion: 'Administración de perfiles institucionales y asignación de personal autorizado. Los cambios administrativos requieren gobernanza.',
        ),
        const SizedBox(height: 12),
        _construirTarjetaPermisoRol(
          categoria: 'Catálogo y Territorio',
          titulo: 'Revisión de Animales, Códigos QR y Zonas',
          descripcion: 'Revisión de los datos básicos y fotografías de animales, administración del contenido QR identificativo en cada ficha y gestión planificada de zonas del campus. La vacunación y el comportamiento los valida el personal autorizado.',
        ),
        const SizedBox(height: 12),
        _construirTarjetaPermisoRol(
          categoria: 'Servicios e Incidencias',
          titulo: 'Supervisión de Incidencias y Servicios Integrados',
          descripcion: 'Seguimiento de incidencias sincronizadas con notificaciones móviles, Telegram y reportes institucionales.',
        ),
      ],
    );
  }

  Widget _construirEncabezadoModuloRol({
    required IconData icono,
    required String etiquetaRol,
    required String titulo,
    required String subtitulo,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFE4F7EC),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: TemaPatitas.colorVerdeEsmeralda.withValues(alpha: 0.25),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icono, size: 28, color: TemaPatitas.colorVerdeEsmeralda),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  etiquetaRol,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorVerdeEsmeralda,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  titulo,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: TemaPatitas.colorMarronOscuro,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitulo,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: TemaPatitas.colorTextoSecundario,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _construirTarjetaPermisoRol({
    required String categoria,
    required String titulo,
    required String descripcion,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: TemaPatitas.colorBordeCampo.withValues(alpha: 0.8),
        ),
        boxShadow: const [
          BoxShadow(
            color: TemaPatitas.colorSombraCalida,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: TemaPatitas.colorDuraznoClaro,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              categoria,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: TemaPatitas.colorMarronOscuro,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            titulo,
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            descripcion,
            style: const TextStyle(
              fontSize: 12.5,
              color: TemaPatitas.colorTextoSecundario,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
