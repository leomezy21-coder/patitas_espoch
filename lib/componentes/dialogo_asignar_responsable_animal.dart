import 'package:flutter/material.dart';

import '../modelos/animal_modelo.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../modelos/usuario_administracion_modelo.dart';
import '../servicios/servicio_roles.dart';

class ResultadoAsignacionResponsable {
  final String idResponsable;
  final String nombreResponsable;
  final String motivo;

  const ResultadoAsignacionResponsable({
    required this.idResponsable,
    required this.nombreResponsable,
    required this.motivo,
  });
}

class DialogoAsignarResponsableAnimal extends StatefulWidget {
  final AnimalModelo animal;
  final PerfilUsuarioModelo perfil;

  const DialogoAsignarResponsableAnimal({
    super.key,
    required this.animal,
    required this.perfil,
  });

  @override
  State<DialogoAsignarResponsableAnimal> createState() =>
      _DialogoAsignarResponsableAnimalEstado();
}

class _DialogoAsignarResponsableAnimalEstado
    extends State<DialogoAsignarResponsableAnimal> {
  final _formulario = GlobalKey<FormState>();
  final _busqueda = TextEditingController();
  final _motivo = TextEditingController();

  final List<UsuarioAdministracionModelo> _usuarios = [];

  UsuarioAdministracionModelo? _seleccionado;

  bool _cargando = true;
  String? _error;

  int _consulta = 0;

  static const _cafe = Color(0xFF594434);
  static const _verde = Color(0xFF14563C);
  static const _borde = Color(0xFFEBD2B0);

  bool get _esReasignacion => widget.animal.tieneRevisionAsignada;

  bool get _puedeAsignar =>
      widget.perfil.activo &&
      widget.perfil.rolActivo == RolUsuario.administrador &&
      !widget.animal.esDemostracion &&
      widget.animal.permiteEdicionDuranteRevision;

  @override
  void initState() {
    super.initState();

    if (_puedeAsignar) {
      _cargarUsuarios();
    } else {
      _cargando = false;
    }
  }

  @override
  void dispose() {
    _consulta++;

    _busqueda.dispose();
    _motivo.dispose();

    super.dispose();
  }

  bool _esElegible(UsuarioAdministracionModelo usuario) {
    return usuario.activo &&
        (usuario.rolActivo == RolUsuario.administrador ||
            usuario.rolActivo == RolUsuario.personalAutorizado);
  }

  Future<void> _cargarUsuarios() async {
    if (!mounted || !_puedeAsignar) return;

    final consulta = ++_consulta;
    final encontrados = <String, UsuarioAdministracionModelo>{};

    setState(() {
      _cargando = true;
      _error = null;
      _usuarios.clear();
      _seleccionado = null;
    });

    try {
      var pagina = 0;

      while (true) {
        final usuarios = await ServicioRoles.proveedor.listar(pagina: pagina);

        if (!mounted || consulta != _consulta) return;

        for (final usuario in usuarios) {
          if (_esElegible(usuario)) {
            encontrados[usuario.idUsuario] = usuario;
          }
        }

        if (usuarios.length < ServicioRoles.tamanoPagina) {
          break;
        }

        pagina++;
      }

      final ordenados = encontrados.values.toList();

      ordenados.sort((a, b) {
        final aEsActual = a.idUsuario == widget.animal.revisionAsignadaA;

        final bEsActual = b.idUsuario == widget.animal.revisionAsignadaA;

        if (aEsActual != bEsActual) {
          return aEsActual ? -1 : 1;
        }

        final aSoyYo = a.idUsuario == widget.perfil.idUsuario;

        final bSoyYo = b.idUsuario == widget.perfil.idUsuario;

        if (aSoyYo != bSoyYo) {
          return aSoyYo ? -1 : 1;
        }

        return a.nombreVisible.toLowerCase().compareTo(
          b.nombreVisible.toLowerCase(),
        );
      });

      if (!mounted || consulta != _consulta) return;

      setState(() {
        _usuarios.addAll(ordenados);
      });
    } catch (error) {
      if (!mounted || consulta != _consulta) return;

      setState(() {
        _error = ServicioRoles.mensajeError(error);
      });
    } finally {
      if (mounted && consulta == _consulta) {
        setState(() {
          _cargando = false;
        });
      }
    }
  }

  String _normalizar(String texto) {
    return texto
        .trim()
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u');
  }

  List<UsuarioAdministracionModelo> get _filtrados {
    final texto = _normalizar(_busqueda.text);

    if (texto.isEmpty) {
      return _usuarios;
    }

    return _usuarios.where((usuario) {
      final contenido = _normalizar(
        '${usuario.nombreVisible} '
        '${usuario.correo} '
        '${usuario.rolActivo.etiquetaVisible}',
      );

      return contenido.contains(texto);
    }).toList();
  }

  String get _responsableActual {
    final id = widget.animal.revisionAsignadaA;

    if (id == null) {
      return 'Sin asignar';
    }

    if (id == widget.perfil.idUsuario) {
      return '${widget.perfil.nombreCompletoVisible} (Tú)';
    }

    for (final usuario in _usuarios) {
      if (usuario.idUsuario == id) {
        return usuario.nombreVisible;
      }
    }

    return 'Responsable asignado no disponible';
  }

  Widget _etiqueta({
    required String texto,
    required Color color,
    required Color fondo,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: fondo,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        texto,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _tarjetaUsuario(UsuarioAdministracionModelo usuario) {
    final soyYo = usuario.idUsuario == widget.perfil.idUsuario;

    final responsableActual =
        usuario.idUsuario == widget.animal.revisionAsignadaA;

    final seleccionado = usuario.idUsuario == _seleccionado?.idUsuario;

    final administrador = usuario.rolActivo == RolUsuario.administrador;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: seleccionado ? const Color(0xFFE6F4EC) : const Color(0xFFF9F7F3),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: responsableActual
              ? null
              : () {
                  setState(() {
                    _seleccionado = usuario;
                  });
                },
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: seleccionado ? _verde : _borde,
                width: seleccionado ? 2 : 1,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: administrador
                      ? const Color(0xFFEDE9FE)
                      : const Color(0xFFE6F4EC),
                  foregroundColor: administrador
                      ? const Color(0xFF6B21A8)
                      : _verde,
                  child: Icon(
                    administrador
                        ? Icons.admin_panel_settings_outlined
                        : Icons.badge_outlined,
                  ),
                ),

                const SizedBox(width: 12),

                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        usuario.nombreVisible,
                        style: const TextStyle(
                          color: _cafe,
                          fontWeight: FontWeight.w800,
                        ),
                      ),

                      const SizedBox(height: 4),

                      Text(
                        usuario.correo,
                        style: const TextStyle(fontSize: 12),
                      ),

                      const SizedBox(height: 8),

                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _etiqueta(
                            texto: usuario.rolActivo.etiquetaVisible,
                            color: administrador
                                ? const Color(0xFF6B21A8)
                                : _verde,
                            fondo: administrador
                                ? const Color(0xFFEDE9FE)
                                : const Color(0xFFE6F4EC),
                          ),

                          if (soyYo)
                            _etiqueta(
                              texto: 'Tú',
                              color: const Color(0xFF1D4ED8),
                              fondo: const Color(0xFFE8F0FE),
                            ),

                          if (responsableActual)
                            _etiqueta(
                              texto: 'Responsable actual',
                              color: const Color(0xFF805000),
                              fondo: const Color(0xFFFFEDC2),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(width: 8),

                Icon(
                  responsableActual
                      ? Icons.lock_outline
                      : seleccionado
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: seleccionado ? _verde : Colors.grey,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _listado() {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline,
                color: Color(0xFF991B1B),
                size: 32,
              ),

              const SizedBox(height: 8),

              Text(_error!, textAlign: TextAlign.center),

              const SizedBox(height: 8),

              OutlinedButton.icon(
                onPressed: _cargarUsuarios,
                icon: const Icon(Icons.refresh),
                label: const Text('Reintentar'),
              ),
            ],
          ),
        ),
      );
    }

    final usuarios = _filtrados;

    if (usuarios.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(12),
          child: Text(
            'No se encontraron responsables disponibles.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    return ListView.builder(
      itemCount: usuarios.length,
      itemBuilder: (context, indice) => _tarjetaUsuario(usuarios[indice]),
    );
  }

  void _confirmar() {
    if (!_puedeAsignar || _cargando || _error != null) {
      return;
    }

    final seleccionado = _seleccionado;

    if (seleccionado == null ||
        !_esElegible(seleccionado) ||
        seleccionado.idUsuario == widget.animal.revisionAsignadaA) {
      return;
    }

    if (_formulario.currentState?.validate() != true) {
      return;
    }

    Navigator.of(context).pop(
      ResultadoAsignacionResponsable(
        idResponsable: seleccionado.idUsuario,
        nombreResponsable: seleccionado.nombreVisible,
        motivo: _motivo.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_puedeAsignar) {
      return AlertDialog(
        title: const Text('Asignación no disponible'),
        content: const Text('No tienes permisos para asignar esta ficha.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      );
    }

    final altura = MediaQuery.sizeOf(context).height;

    return AlertDialog(
      backgroundColor: const Color(0xFFFFFCF7),
      title: Text(
        _esReasignacion ? 'Reasignar responsable' : 'Asignar responsable',
        style: const TextStyle(color: _cafe, fontWeight: FontWeight.w800),
      ),
      content: SizedBox(
        width: 520,
        height: altura * 0.62,
        child: Form(
          key: _formulario,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Animal: ${widget.animal.nombre}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),

              const SizedBox(height: 5),

              Text(
                'Responsable actual: $_responsableActual',
                style: const TextStyle(color: _cafe, fontSize: 13),
              ),

              const SizedBox(height: 14),

              TextField(
                controller: _busqueda,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Buscar responsable',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _busqueda.text.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _busqueda.clear();
                            setState(() {});
                          },
                          icon: const Icon(Icons.clear),
                        ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),

              const SizedBox(height: 10),

              if (!_cargando && _error == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    '${_filtrados.length} responsables',
                    style: const TextStyle(color: _cafe, fontSize: 12),
                  ),
                ),

              Expanded(child: _listado()),

              const SizedBox(height: 10),

              if (_seleccionado != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Seleccionado: '
                    '${_seleccionado!.nombreVisible}',
                    style: const TextStyle(
                      color: _verde,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),

              TextFormField(
                controller: _motivo,
                minLines: 2,
                maxLines: 3,
                maxLength: 500,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: _esReasignacion
                      ? 'Motivo de reasignación'
                      : 'Motivo de asignación',
                  alignLabelWithHint: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                validator: (valor) {
                  if (valor == null || valor.trim().isEmpty) {
                    return 'Ingresa el motivo.';
                  }

                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),

        FilledButton.icon(
          onPressed: _seleccionado == null || _cargando || _error != null
              ? null
              : _confirmar,
          style: FilledButton.styleFrom(
            backgroundColor: _verde,
            foregroundColor: Colors.white,
          ),
          icon: const Icon(Icons.person_add_alt_1),
          label: Text(_esReasignacion ? 'Reasignar' : 'Asignar'),
        ),
      ],
    );
  }
}
