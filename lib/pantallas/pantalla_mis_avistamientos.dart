import 'package:flutter/material.dart';

import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_perfil_usuario.dart';
import '../tema/tema_patitas.dart';
import 'pantalla_detalle_avistamiento.dart';

class PantallaMisAvistamientos extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final Future<List<ResumenAvistamientoPersonal>> Function(String) consultar;

  const PantallaMisAvistamientos({
    super.key,
    required this.perfil,
    this.consultar = ServicioPerfilUsuario.obtenerMisAvistamientos,
  });

  @override
  State<PantallaMisAvistamientos> createState() =>
      _PantallaMisAvistamientosEstado();
}

class _PantallaMisAvistamientosEstado extends State<PantallaMisAvistamientos> {
  String? _idAvistamientoCargando;
  String _busqueda = '';
  int _filtro = 0;
  final _buscador = TextEditingController();

  static const _verde = TemaPatitas.colorVerdeEsmeralda;
  static const _marron = TemaPatitas.colorMarronOscuro;
  static const _texto = TemaPatitas.colorTextoSecundario;
  static const _naranja = Color(0xFFAB4800);
  Future<List<ResumenAvistamientoPersonal>> _consultar() =>
      Future<List<ResumenAvistamientoPersonal>>.sync(
        () => widget.consultar(widget.perfil.idUsuario),
      );

  @override
  void dispose() {
    _buscador.dispose();
    super.dispose();
  }

  late Future<List<ResumenAvistamientoPersonal>> _avistamientos;

  @override
  void initState() {
    super.initState();

    _avistamientos = _consultar();
  }

  Future<void> _recargar() async {
    setState(() {
      _avistamientos = _consultar();
    });

    try {
      await _avistamientos;
    } catch (_) {
      // FutureBuilder muestra el error.
    }
  }

  Future<void> _abrirDetalle(ResumenAvistamientoPersonal avistamiento) async {
    if (_idAvistamientoCargando != null) return;

    setState(() {
      _idAvistamientoCargando = avistamiento.id;
    });

    try {
      final detalle = await ServicioPerfilUsuario.obtenerDetalleAvistamiento(
        avistamiento.id,
        widget.perfil.idUsuario,
      );

      if (!mounted) return;

      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PantallaDetalleAvistamiento(
            avistamiento: detalle,
            perfil: widget.perfil,
          ),
        ),
      );

      if (!mounted) return;

      await _recargar();
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo cargar el detalle del avistamiento.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _idAvistamientoCargando = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: TemaPatitas.colorCremaFondo,
      appBar: AppBar(
        backgroundColor: TemaPatitas.colorCremaFondo,
        foregroundColor: _marron,
        toolbarHeight: MediaQuery.textScalerOf(context).scale(18) > 25
            ? 76
            : 56,
        title: const Text(
          'Mis avistamientos',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            onPressed: _recargar,
            tooltip: 'Actualizar avistamientos',
            icon: const Icon(Icons.refresh_rounded, color: _verde),
          ),
        ],
      ),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          image: DecorationImage(
            image: AssetImage('assets/imagenes/fondo_autenticacion.png'),
            fit: BoxFit.cover,
          ),
        ),
        child: SafeArea(
          top: false,
          child: FutureBuilder<List<ResumenAvistamientoPersonal>>(
            future: _avistamientos,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(
                  child: CircularProgressIndicator(color: _verde),
                );
              }
              if (snapshot.hasError || !snapshot.hasData) {
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _mensaje(
                      'No se pudieron cargar tus avistamientos.',
                      'Comprueba tu conexión e inténtalo nuevamente.',
                      Icons.error_outline,
                      accion: OutlinedButton(
                        onPressed: _recargar,
                        child: const Text('Reintentar'),
                      ),
                    ),
                  ],
                );
              }
              final datos = snapshot.data!;
              final visibles = datos
                  .where(
                    (a) =>
                        a.nombreAnimal.toLowerCase().contains(
                          _busqueda.trim().toLowerCase(),
                        ) &&
                        (_filtro == 0 ||
                            (_filtro == 1 && a.dentroCampus == true) ||
                            (_filtro == 2 && a.dentroCampus == false)),
                  )
                  .toList();
              return RefreshIndicator(
                onRefresh: _recargar,
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  itemCount: 1 + (visibles.isEmpty ? 1 : visibles.length),
                  itemBuilder: (context, indice) {
                    if (indice == 0) return _encabezado(datos, visibles.length);
                    if (visibles.isEmpty) {
                      return datos.isEmpty
                          ? _mensaje(
                              'Todavía no tienes avistamientos',
                              'Cuando reportes un avistamiento, aparecerá en este historial.',
                              Icons.location_off_outlined,
                              ilustrar: true,
                            )
                          : _mensaje(
                              'No hay coincidencias',
                              'Prueba otro nombre o filtro.',
                              Icons.search_off,
                              accion: OutlinedButton(
                                onPressed: _limpiar,
                                child: const Text('Ver todos'),
                              ),
                            );
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _construirTarjeta(visibles[indice - 1]),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _limpiar() {
    _buscador.clear();
    setState(() {
      _busqueda = '';
      _filtro = 0;
    });
  }

  Widget _encabezado(List<ResumenAvistamientoPersonal> datos, int visibles) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFFD4F0E0),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              const Icon(Icons.location_on_rounded, size: 36, color: _verde),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${datos.length} ${datos.length == 1 ? 'avistamiento' : 'avistamientos'}',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: _verde,
                      ),
                    ),
                    const Text(
                      'Tus contribuciones a la comunidad.',
                      style: TextStyle(fontSize: 14, color: _verde),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (datos.any((a) => !a.datosAmpliadosDisponibles)) ...[
          const SizedBox(height: 12),
          _mensaje(
            'Información complementaria no disponible',
            'Puedes consultar tus registros. Algunas fotos o ubicaciones no se pudieron recuperar. Actualiza para reintentar.',
            Icons.info_outline,
          ),
        ],
        if (datos.isNotEmpty) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _buscador,
            key: const ValueKey('mac_avistamientos_buscar'),
            onChanged: (valor) => setState(() {
              _busqueda = valor;
            }),
            decoration: InputDecoration(
              labelText: 'Buscar por nombre del animal',
              prefixIcon: const Icon(Icons.search, color: _verde),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              suffixIcon: _busqueda.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Limpiar búsqueda',
                      onPressed: () {
                        _buscador.clear();
                        setState(() {
                          _busqueda = '';
                        });
                      },
                      icon: const Icon(Icons.close),
                    ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              _chip(0, 'Todos'),
              _chip(1, 'Dentro del campus'),
              _chip(2, 'Fuera del campus'),
            ],
          ),
        ],
        const SizedBox(height: 12),
        Text(
          'Historial de avistamientos ($visibles)',
          style: const TextStyle(
            fontSize: 18,
            color: _marron,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  Widget _chip(int valor, String etiqueta) {
    final seleccionado = _filtro == valor;
    return ChoiceChip(
      key: ValueKey('mac_avistamientos_filtro_$valor'),
      label: Text(etiqueta),
      selected: seleccionado,
      onSelected: (_) => setState(() {
        _filtro = valor;
      }),
      selectedColor: _verde,
      backgroundColor: Colors.white,
      checkmarkColor: Colors.white,
      labelStyle: TextStyle(
        color: seleccionado ? Colors.white : _verde,
        fontWeight: FontWeight.w600,
      ),
      materialTapTargetSize: MaterialTapTargetSize.padded,
    );
  }

  Widget _foto(ResumenAvistamientoPersonal a) {
    const icono = ColoredBox(
      color: TemaPatitas.colorVerdeClaro,
      child: Center(child: Icon(Icons.pets_rounded, color: _verde, size: 32)),
    );
    return Semantics(
      image: true,
      label: a.urlFotografia == null
          ? 'Sin fotografía disponible'
          : 'Fotografía del avistamiento',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 86,
          height: 86,
          child: a.urlFotografia == null
              ? icono
              : Image.network(
                  a.urlFotografia!,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) => icono,
                ),
        ),
      ),
    );
  }

  Widget _linea(IconData icono, String texto, {Color color = _texto}) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icono, size: 19, color: color),
      const SizedBox(width: 7),
      Expanded(
        child: Text(texto, style: TextStyle(fontSize: 14, color: color)),
      ),
    ],
  );

  Widget _construirTarjeta(ResumenAvistamientoPersonal a) {
    final estado = switch (a.dentroCampus) {
      true => 'Dentro del campus',
      false => 'Fuera del campus',
      null => 'Ubicación no verificada',
    };
    final color = a.dentroCampus == true
        ? _verde
        : a.dentroCampus == false
        ? _naranja
        : _texto;
    final fondo = a.dentroCampus == true
        ? TemaPatitas.colorVerdeClaro
        : a.dentroCampus == false
        ? const Color(0xFFFFEAD3)
        : const Color(0xFFF0F1F2);
    final lugares = [
      a.sedeDetectada,
      a.zonaDetectada,
    ].whereType<String>().where((v) => v.trim().isNotEmpty).toSet().join(' · ');
    final cargando = _idAvistamientoCargando == a.id;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _decoracionTarjeta(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, restricciones) {
              final datos = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    a.nombreAnimal,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: _marron,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _linea(Icons.calendar_today_outlined, a.fechaVisible),
                  const SizedBox(height: 5),
                  _linea(
                    Icons.place_outlined,
                    lugares.isEmpty ? 'Sin sector registrado' : lugares,
                  ),
                ],
              );
              if (restricciones.maxWidth < 285 ||
                  MediaQuery.textScalerOf(context).scale(14) > 20) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [_foto(a), const SizedBox(height: 10), datos],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _foto(a),
                  const SizedBox(width: 12),
                  Expanded(child: datos),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: fondo,
              borderRadius: BorderRadius.circular(12),
            ),
            child: _linea(
              a.dentroCampus == true
                  ? Icons.check_circle_outline
                  : Icons.info_outline,
              estado,
              color: color,
            ),
          ),
          if (a.observaciones.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              a.observaciones,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                color: TemaPatitas.colorTextoPrincipal,
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _idAvistamientoCargando != null
                  ? null
                  : () => _abrirDetalle(a),
              icon: cargando
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.visibility_outlined),
              label: Text(
                cargando ? 'Cargando...' : 'Ver detalle',
                textAlign: TextAlign.center,
              ),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 48),
                foregroundColor: _verde,
                backgroundColor: TemaPatitas.colorVerdeClaro,
                side: const BorderSide(color: _verde),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  BoxDecoration _decoracionTarjeta() => BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(18),
    border: Border.all(color: TemaPatitas.colorBordeCampo),
  );

  Widget _mensaje(
    String titulo,
    String texto,
    IconData icono, {
    bool ilustrar = false,
    Widget? accion,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: _decoracionTarjeta(),
      child: Column(
        children: [
          if (ilustrar)
            Image.asset(
              'assets/imagenes/ilustracion_perro_gato.png',
              height: 112,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => Icon(icono, size: 44, color: _verde),
            )
          else
            Icon(icono, size: 34, color: _verde),
          const SizedBox(height: 10),
          Text(
            titulo,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 17,
              color: _marron,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            texto,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, color: _texto),
          ),
          if (accion != null) ...[const SizedBox(height: 12), accion],
        ],
      ),
    );
  }
}
