import '../componentes/comparacion_edicion_animal.dart';

import 'package:flutter/material.dart';

import '../modelos/animal_modelo.dart';
import '../tema/tema_patitas.dart';
import '../componentes/componentes_listados_patitas.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../componentes/boton_exportar_informe.dart';
import '../servicios/servicio_autenticacion.dart';
import '../servicios/servicio_seguridad_informes.dart';
import '../servicios/servicio_trazabilidad_fichas.dart';
import '../servicios/constructor_informe_ficha.dart';
import '../servicios/configuracion_entorno.dart';
import '../servicios/servicio_revision_animales.dart';

enum SeccionHistorialFicha {
  revision,
  responsables,
  ediciones,
  fotografias,
  verificaciones,
  recomendaciones,
  decisiones,
  reaperturas,
}

extension InformacionSeccionHistorial on SeccionHistorialFicha {
  String get titulo {
    switch (this) {
      case SeccionHistorialFicha.revision:
        return 'Revisión';
      case SeccionHistorialFicha.responsables:
        return 'Responsables';
      case SeccionHistorialFicha.ediciones:
        return 'Ediciones';
      case SeccionHistorialFicha.fotografias:
        return 'Fotografías';
      case SeccionHistorialFicha.verificaciones:
        return 'Verificaciones';
      case SeccionHistorialFicha.recomendaciones:
        return 'Recomendaciones';
      case SeccionHistorialFicha.decisiones:
        return 'Decisiones';
      case SeccionHistorialFicha.reaperturas:
        return 'Reaperturas';
    }
  }

  IconData get icono {
    switch (this) {
      case SeccionHistorialFicha.revision:
        return Icons.timeline;
      case SeccionHistorialFicha.responsables:
        return Icons.group_outlined;
      case SeccionHistorialFicha.ediciones:
        return Icons.edit_note;
      case SeccionHistorialFicha.fotografias:
        return Icons.photo_library_outlined;
      case SeccionHistorialFicha.verificaciones:
        return Icons.fact_check_outlined;
      case SeccionHistorialFicha.recomendaciones:
        return Icons.assignment_outlined;
      case SeccionHistorialFicha.decisiones:
        return Icons.gavel;
      case SeccionHistorialFicha.reaperturas:
        return Icons.restart_alt;
    }
  }

  Color get color {
    switch (this) {
      case SeccionHistorialFicha.revision:
        return const Color(0xFF455A64);
      case SeccionHistorialFicha.responsables:
        return const Color(0xFF1565C0);
      case SeccionHistorialFicha.ediciones:
        return const Color(0xFF6A1B9A);
      case SeccionHistorialFicha.fotografias:
        return const Color(0xFF00838F);
      case SeccionHistorialFicha.verificaciones:
        return const Color(0xFF2E7D32);
      case SeccionHistorialFicha.recomendaciones:
        return const Color(0xFFEF6C00);
      case SeccionHistorialFicha.decisiones:
        return const Color(0xFF3949AB);
      case SeccionHistorialFicha.reaperturas:
        return const Color(0xFF795548);
    }
  }
}

class PantallaHistorialFichaAnimal extends StatefulWidget {
  final AnimalModelo animal;

  const PantallaHistorialFichaAnimal({super.key, required this.animal});

  @override
  State<PantallaHistorialFichaAnimal> createState() =>
      _PantallaHistorialFichaAnimalState();
}

class _PantallaHistorialFichaAnimalState
    extends State<PantallaHistorialFichaAnimal> {
  SeccionHistorialFicha _seccion = SeccionHistorialFicha.revision;

  final Map<SeccionHistorialFicha, List<Map<String, dynamic>>> _historiales =
      {};

  Map<String, String> _responsables = {};
  bool _responsablesCargados = false;

  bool _cargando = true;
  String? _error;
  int _consulta = 0;

  PerfilUsuarioModelo? _perfilExportacion;
  int _consultaPermisos = 0;

  static const Map<String, String> _etiquetas = {
    'pendiente': 'Pendiente',
    'en_revision': 'En revisión',
    'pendiente_decision': 'Pendiente de decisión',
    'devuelta': 'Devuelta para correcciones',
    'aprobada': 'Aprobada',
    'rechazada': 'Rechazada',
    'migracion_inicial': 'Registro histórico inicial',
    'registro': 'Registro de ficha',
    'asignacion': 'Asignación de responsable',
    'reasignacion': 'Reasignación de responsable',
    'liberacion': 'Liberación de revisión',
    'inicio_revision': 'Inicio de revisión',
    'edicion': 'Modificación de ficha',
    'verificacion_fisica': 'Verificación física',
    'recomendacion': 'Emisión de recomendación',
    'aprobacion': 'Aprobación administrativa',
    'devolucion': 'Devolución para correcciones',
    'rechazo': 'Rechazo administrativo',
    'reapertura': 'Reapertura de ficha',
    'reapertura_verificacion': 'Reapertura de verificación',
    'cambio_estado': 'Cambio de estado',
    'verificada': 'Verificada',
    'con_observaciones': 'Con observaciones',
    'no_localizada': 'Animal no localizado',
    'no_coincide': 'Identidad no coincidente',
    'favorable': 'Favorable',
    'desfavorable': 'Desfavorable',
    'animal_no_localizado': 'Animal no localizado',
    'identidad_no_confirmada': 'Identidad no confirmada',
    'datos_incorrectos': 'Datos incorrectos',
    'registro_duplicado': 'Registro duplicado',
    'fuera_del_alcance': 'Fuera del alcance',
    'evidencia_insuficiente': 'Evidencia insuficiente',
    'otro': 'Otro motivo',
  };

  @override
  void initState() {
    super.initState();
    _cargar();
    _comprobarPermisosExportacion();
  }

  String _etiqueta(dynamic valor) {
    if (valor == null) return 'No registrado';

    final texto = valor.toString().trim();

    if (texto.isEmpty) return 'No registrado';

    return _etiquetas[texto] ?? texto.replaceAll('_', ' ');
  }

  String? _texto(dynamic valor) {
    if (valor == null) return null;

    final texto = valor.toString().trim();

    return texto.isEmpty ? null : texto;
  }

  DateTime? _fechaRegistro(Map<String, dynamic> registro) {
    const campos = [
      'fecha_evento',
      'fecha_edicion',
      'fecha_subida',
      'fecha_verificacion',
      'fecha_recomendacion',
      'fecha_decision',
      'fecha_reapertura',
      'fecha_creacion',
    ];

    for (final campo in campos) {
      final valor = registro[campo];

      if (valor != null) {
        final fecha = DateTime.tryParse(valor.toString());

        if (fecha != null) return fecha;
      }
    }

    return null;
  }

  String _formatearFecha(DateTime? fecha) {
    if (fecha == null) return 'Fecha no disponible';

    final local = fecha.toLocal();

    String dos(int numero) => numero.toString().padLeft(2, '0');

    return '${dos(local.day)}/'
        '${dos(local.month)}/${local.year} · '
        '${dos(local.hour)}:${dos(local.minute)}';
  }

  Future<List<Map<String, dynamic>>> _consultar(
    SeccionHistorialFicha seccion,
  ) async {
    final id = widget.animal.id;

    switch (seccion) {
      case SeccionHistorialFicha.revision:
        return ServicioRevisionAnimales.historialRevision(id);

      case SeccionHistorialFicha.responsables:
        final historial = await ServicioRevisionAnimales.historialRevision(id);

        return historial.where((registro) {
          return const {
            'asignacion',
            'reasignacion',
            'liberacion',
            'inicio_revision',
          }.contains(registro['accion']);
        }).toList();

      case SeccionHistorialFicha.ediciones:
        return ServicioRevisionAnimales.historialEdicion(id);

      case SeccionHistorialFicha.fotografias:
        final fotografias = await ServicioRevisionAnimales.historialFotografias(
          id,
        );

        return List.generate(
          fotografias.length,
          (indice) => {...fotografias[indice], 'es_actual': indice == 0},
        );

      case SeccionHistorialFicha.verificaciones:
        return ServicioRevisionAnimales.historialVerificaciones(id);

      case SeccionHistorialFicha.recomendaciones:
        return ServicioRevisionAnimales.historialRecomendaciones(id);

      case SeccionHistorialFicha.decisiones:
        return ServicioRevisionAnimales.historialDecisiones(id);

      case SeccionHistorialFicha.reaperturas:
        return ServicioRevisionAnimales.historialReaperturas(id);
    }
  }

  Future<void> _cargar({bool forzar = false}) async {
    final seccion = _seccion;
    final consulta = ++_consulta;

    if (!forzar && _historiales.containsKey(seccion)) {
      setState(() {
        _cargando = false;
        _error = null;
      });

      return;
    }

    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      await _cargarResponsables(forzar: forzar);

      final respuesta = await _consultar(seccion);

      final registros = List<Map<String, dynamic>>.from(respuesta);

      registros.sort((a, b) {
        final fechaA = _fechaRegistro(a);
        final fechaB = _fechaRegistro(b);

        if (fechaA == null && fechaB == null) return 0;
        if (fechaA == null) return 1;
        if (fechaB == null) return -1;

        return fechaB.compareTo(fechaA);
      });

      if (!mounted || consulta != _consulta) return;

      setState(() {
        _historiales[seccion] = registros;
        _cargando = false;
      });
    } catch (_) {
      if (!mounted || consulta != _consulta) return;

      setState(() {
        _error =
            'No se pudo consultar este historial. '
            'Comprueba tus permisos y la conexión.';
        _cargando = false;
      });
    }
  }

  void _seleccionar(SeccionHistorialFicha seccion) {
    if (_seccion == seccion) return;

    setState(() => _seccion = seccion);

    _cargar();
  }

  Future<void> _comprobarPermisosExportacion() async {
    final consulta = ++_consultaPermisos;

    if (_perfilExportacion != null) {
      setState(() => _perfilExportacion = null);
    }

    if (widget.animal.esDemostracion) return;

    final usuario = ServicioAutenticacion.usuarioActual;

    if (usuario == null || !ServicioAutenticacion.tieneSesionActiva) {
      return;
    }

    try {
      final perfil = await ServicioSeguridadInformes.verificarAcceso(
        idUsuarioEsperado: usuario.id,
      ).timeout(const Duration(seconds: 20));

      if (!mounted || consulta != _consultaPermisos) {
        return;
      }

      setState(() => _perfilExportacion = perfil);
    } catch (_) {
      if (!mounted || consulta != _consultaPermisos) {
        return;
      }

      setState(() => _perfilExportacion = null);
    }
  }

  Future<void> _actualizarHistorialCompleto() async {
    await Future.wait<void>([
      _cargar(forzar: true),
      _comprobarPermisosExportacion(),
    ]);
  }

  Widget _botonExportacion(PerfilUsuarioModelo perfil) {
    return SizedBox(
      width: double.infinity,
      child: BotonExportarInforme(
        perfil: perfil,
        habilitado: !_cargando && _error == null,
        nombreArchivo: 'Patitas_Ficha_${widget.animal.id}',
        obtenerInforme: () async {
          final datos = await ServicioTrazabilidadFichas.obtenerDatos(
            idAnimal: widget.animal.id,
            idUsuarioEsperado: perfil.idUsuario,
          );

          await ServicioSeguridadInformes.verificarAcceso(
            idUsuarioEsperado: perfil.idUsuario,
          );

          return ConstructorInformeFicha.construir(datos);
        },
      ),
    );
  }

  Widget _indicadorHistorial(String etiqueta, String valor, IconData icono) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: TemaPatitas.colorCremaCampo,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: EstiloListadoPatitas.borde),
      ),
      child: Column(
        children: [
          Icon(icono, size: 19, color: TemaPatitas.colorVerdeEsmeralda),
          const SizedBox(height: 5),
          Text(
            etiqueta,
            style: const TextStyle(
              fontSize: 11,
              color: TemaPatitas.colorTextoSecundario,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            valor,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: TemaPatitas.colorMarronOscuro,
            ),
          ),
        ],
      ),
    );
  }

  Widget _encabezado() {
    final animal = widget.animal;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: TemaPatitas.colorSuperficie,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: EstiloListadoPatitas.borde),
        boxShadow: const [
          BoxShadow(
            color: TemaPatitas.colorSombraCalida,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: TemaPatitas.colorVerdeSalviaClaro,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.pets_rounded,
                  size: 30,
                  color: TemaPatitas.colorVerdeEsmeralda,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'TRAZABILIDAD ANIMAL',
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 1,
                        fontWeight: FontWeight.w700,
                        color: TemaPatitas.colorMarronMedio,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      animal.nombre,
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            color: TemaPatitas.colorMarronOscuro,
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${animal.especie}${animal.raza.trim().isEmpty ? "" : " · ${animal.raza}"}',
                      style: const TextStyle(
                        color: TemaPatitas.colorTextoSecundario,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _indicadorHistorial(
                    'Estado',
                    animal.etiquetaRevision,
                    Icons.fact_check_outlined,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _indicadorHistorial(
                    'Ciclo',
                    animal.cicloRevision.toString(),
                    Icons.loop_rounded,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _indicadorHistorial(
                    'Versi\u00f3n',
                    animal.versionFicha.toString(),
                    Icons.layers_outlined,
                  ),
                ),
              ],
            ),
          ),
          if (!animal.esDemostracion &&
              ServicioSeguridadInformes.puedeExportar(_perfilExportacion)) ...[
            const SizedBox(height: 14),
            _botonExportacion(_perfilExportacion!),
          ],
          const SizedBox(height: 12),
          const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.lock_outline,
                size: 14,
                color: TemaPatitas.colorGrisCampo,
              ),
              SizedBox(width: 6),
              Text(
                'Solo lectura',
                style: TextStyle(
                  fontSize: 12,
                  color: TemaPatitas.colorGrisCampo,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _selectorSecciones() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: SeccionHistorialFicha.values.map((seccion) {
          final seleccionada = _seccion == seccion;

          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              showCheckmark: false,
              avatar: Icon(
                seccion.icono,
                size: 18,
                color: seleccionada
                    ? Colors.white
                    : TemaPatitas.colorMarronMedio,
              ),
              label: Text(seccion.titulo),
              selected: seleccionada,
              selectedColor: TemaPatitas.colorVerdeEsmeralda,
              backgroundColor: TemaPatitas.colorCremaCampo,
              labelStyle: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: seleccionada
                    ? Colors.white
                    : TemaPatitas.colorMarronMedio,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              side: BorderSide(
                color: seleccionada
                    ? TemaPatitas.colorVerdeEsmeralda
                    : TemaPatitas.colorBordeCampo,
              ),
              onSelected: (_) => _seleccionar(seccion),
            ),
          );
        }).toList(),
      ),
    );
  }

  String _tituloRegistro(Map<String, dynamic> registro) {
    switch (_seccion) {
      case SeccionHistorialFicha.revision:
      case SeccionHistorialFicha.responsables:
        return _etiqueta(registro['accion']);

      case SeccionHistorialFicha.ediciones:
        return registro['tipo_edicion'] == 'fotografia'
            ? 'Sustitución de fotografía'
            : 'Modificación de datos';

      case SeccionHistorialFicha.fotografias:
        return registro['es_actual'] == true
            ? 'Fotografía actual'
            : 'Fotografía anterior';

      case SeccionHistorialFicha.verificaciones:
        return _etiqueta(registro['resultado']);

      case SeccionHistorialFicha.recomendaciones:
        return 'Recomendación '
            '${_etiqueta(registro['recomendacion'])}';

      case SeccionHistorialFicha.decisiones:
        return _etiqueta(registro['decision']);

      case SeccionHistorialFicha.reaperturas:
        return 'Reapertura de ficha';
    }
  }

  Color _colorRegistro(Map<String, dynamic> registro) {
    final valor =
        registro['decision'] ??
        registro['recomendacion'] ??
        registro['resultado'] ??
        registro['estado_nuevo'];

    switch (valor) {
      case 'aprobada':
      case 'favorable':
      case 'verificada':
        return const Color(0xFF2E7D32);

      case 'rechazada':
      case 'desfavorable':
      case 'no_localizada':
      case 'no_coincide':
        return const Color(0xFFC62828);

      case 'devuelta':
      case 'con_observaciones':
        return const Color(0xFFEF6C00);

      default:
        return _seccion.color;
    }
  }

  Widget _campo(String etiqueta, dynamic valor, {bool traducir = false}) {
    final texto = _texto(valor);

    if (texto == null) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            etiqueta,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: TemaPatitas.colorTextoSecundario,
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(traducir ? _etiqueta(valor) : texto),
        ],
      ),
    );
  }

  Widget _campoBooleano(String etiqueta, dynamic valor) {
    if (valor is! bool) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Icon(
            valor ? Icons.check_circle_outline : Icons.cancel_outlined,
            size: 19,
            color: valor ? Colors.green.shade800 : Colors.red.shade800,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text('$etiqueta: ${valor ? 'Sí' : 'No'}')),
        ],
      ),
    );
  }

  Widget _insigniaFotografia(Map<String, dynamic> registro) {
    final actual = registro['es_actual'] == true;

    final color = actual ? const Color(0xFF2E7D32) : const Color(0xFF546E7A);

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Chip(
        avatar: Icon(
          actual ? Icons.check_circle_outline : Icons.history,
          size: 18,
          color: color,
        ),
        label: Text(
          actual ? 'Imagen principal vigente' : 'Imagen histórica',
          style: TextStyle(color: color, fontWeight: FontWeight.w600),
        ),
        backgroundColor: color.withValues(alpha: 0.08),
      ),
    );
  }

  Widget _fotografia(Map<String, dynamic> registro) {
    final url = _texto(registro['url_fotografia']);

    if (url == null) {
      return const SizedBox.shrink();
    }

    final uri = Uri.tryParse(url);

    final disponible =
        ConfiguracionEntorno.habilitarServiciosExternos &&
        uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'res.cloudinary.com' &&
        uri.userInfo.isEmpty;

    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: AspectRatio(
          aspectRatio: 4 / 3,
          child: disponible
              ? Image.network(
                  url,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) {
                    return const Center(
                      child: Text('Fotografía no disponible'),
                    );
                  },
                )
              : Container(
                  color: const Color(0xFFF1F3F2),
                  alignment: Alignment.center,
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.image_outlined, size: 40, color: Colors.grey),
                      SizedBox(height: 10),
                      Text(
                        'Imagen externa no disponible',
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _transicion(Map<String, dynamic> registro) {
    final anterior = _texto(registro['estado_anterior']);

    final nuevo = _texto(registro['estado_nuevo']);

    if (anterior == null && nuevo == null) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (anterior != null) Chip(label: Text(_etiqueta(anterior))),
          if (anterior != null && nuevo != null)
            const Icon(Icons.arrow_forward, size: 18),
          if (nuevo != null)
            Chip(
              label: Text(_etiqueta(nuevo)),
              backgroundColor: _colorRegistro(registro).withValues(alpha: 0.10),
            ),
        ],
      ),
    );
  }

  Widget _comparacionEdicion(Map<String, dynamic> registro) {
    final anteriores = registro['datos_anteriores'];
    final nuevos = registro['datos_nuevos'];

    if (anteriores is! Map || nuevos is! Map) {
      return const Padding(
        padding: EdgeInsets.only(top: 12),
        child: Text(
          'El detalle de los cambios no está disponible.',
          style: TextStyle(color: TemaPatitas.colorTextoSecundario),
        ),
      );
    }

    return ComparacionEdicionAnimal(
      anteriores: Map<String, dynamic>.from(anteriores),
      nuevos: Map<String, dynamic>.from(nuevos),
    );
  }

  Future<void> _cargarResponsables({bool forzar = false}) async {
    if (_responsablesCargados && !forzar) return;

    try {
      final responsables =
          await ServicioRevisionAnimales.obtenerResponsablesHistorial(
            widget.animal.id,
          );

      if (!mounted) return;

      setState(() {
        _responsables = responsables;
        _responsablesCargados = true;
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _responsables = {};
        _responsablesCargados = false;
      });
    }
  }

  String _nombreResponsable(Map<String, dynamic> registro) {
    final nombre = _texto(
      registro['nombre_responsable'] ??
          registro['nombre_realizado_por'] ??
          registro['nombre_usuario'],
    );

    if (nombre != null) return nombre;

    final id = _texto(registro['realizado_por'] ?? registro['subida_por']);

    if (id == null) {
      return 'Responsable no registrado';
    }

    return _responsables[id] ?? 'Nombre del responsable no disponible';
  }

  Widget _tarjetaRegistro(Map<String, dynamic> registro) {
    final color = _colorRegistro(registro);

    final responsable = _nombreResponsable(registro);

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: EstiloListadoPatitas.borde),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: color.withValues(alpha: 0.10),
                  foregroundColor: color,
                  child: Icon(_seccion.icono),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _tituloRegistro(registro),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: color,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        _formatearFecha(_fechaRegistro(registro)),
                        style: const TextStyle(
                          fontSize: 12,
                          color: TemaPatitas.colorTextoSecundario,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 10),

            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (registro['ciclo_revision'] != null)
                  Chip(label: Text('Ciclo ${registro['ciclo_revision']}')),
                if (registro['version_ficha'] != null)
                  Chip(label: Text('Versión ${registro['version_ficha']}')),
              ],
            ),

            _transicion(registro),

            _campo('Responsable', responsable),

            _campo('Motivo', registro['motivo']),

            _campo('Observaciones', registro['observaciones']),

            _campo('Aspectos pendientes', registro['aspectos_pendientes']),

            _campo(
              'Categoría de rechazo',
              registro['categoria_rechazo'],
              traducir: true,
            ),

            _campo(
              'Instrucciones de corrección',
              registro['instrucciones_correccion'],
            ),

            _campo('Instrucciones de reapertura', registro['instrucciones']),

            _campo('Aspectos por revisar', registro['aspectos_revision']),

            _campo('Ciclo anterior', registro['ciclo_anterior']),

            _campo('Nuevo ciclo', registro['ciclo_nuevo']),

            _campo('Versión anterior', registro['version_anterior']),

            _campo('Nueva versión', registro['version_nueva']),

            _campoBooleano('Animal localizado', registro['animal_localizado']),

            _campoBooleano(
              'Coinciden las características',
              registro['coincide_caracteristicas'],
            ),

            _campoBooleano(
              'Coincide la fotografía',
              registro['coincide_fotografia'],
            ),

            if (_seccion == SeccionHistorialFicha.ediciones)
              _comparacionEdicion(registro),

            if (_seccion == SeccionHistorialFicha.fotografias) ...[
              _insigniaFotografia(registro),
              _fotografia(registro),
            ],
          ],
        ),
      ),
    );
  }

  Widget _estadoVacio() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
      child: Column(
        children: [
          Icon(_seccion.icono, size: 52, color: Colors.grey),
          const SizedBox(height: 14),
          Text(
            'Sin registros de ${_seccion.titulo.toLowerCase()}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          const Text(
            'No existen registros disponibles '
            'en esta sección.',
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _contenidoHistorial() {
    if (_cargando) {
      return const Padding(
        padding: EdgeInsets.all(50),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(Icons.error_outline, color: Colors.red.shade700, size: 42),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => _cargar(forzar: true),
              icon: const Icon(Icons.refresh),
              label: const Text('Reintentar'),
            ),
          ],
        ),
      );
    }

    final registros = _historiales[_seccion] ?? [];

    if (registros.isEmpty) {
      return _estadoVacio();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Text(
            '${registros.length} '
            '${registros.length == 1 ? 'registro' : 'registros'}',
            style: const TextStyle(
              color: TemaPatitas.colorTextoSecundario,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        ...List.generate(registros.length, (indice) {
          final registro = registros[indice];
          final color = _colorRegistro(registro);

          return Stack(
            children: [
              if (indice < registros.length - 1)
                Positioned(
                  left: 7,
                  top: 24,
                  bottom: 0,
                  child: Container(
                    width: 2,
                    color: TemaPatitas.colorVerdeSalviaClaro,
                  ),
                ),
              Positioned(
                left: 2,
                top: 20,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: TemaPatitas.colorSuperficie,
                      width: 2,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 22),
                child: _tarjetaRegistro(registro),
              ),
            ],
          );
        }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: TemaPatitas.colorMarronOscuro,
        title: const Text('Historial de la ficha'),
        actions: [
          IconButton(
            tooltip: 'Actualizar historial',
            onPressed: _cargando ? null : _actualizarHistorialCompleto,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: FondoListadoPatitas(
          child: RefreshIndicator(
            onRefresh: _actualizarHistorialCompleto,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 950),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _encabezado(),
                      const SizedBox(height: 16),
                      _selectorSecciones(),
                      const SizedBox(height: 14),
                      _contenidoHistorial(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
