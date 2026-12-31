import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../modelos/informe_trazabilidad.dart';
import '../modelos/perfil_usuario_modelo.dart';
import '../servicios/servicio_informes_pdf.dart';
import '../servicios/servicio_seguridad_informes.dart';

/// Botón reutilizable de descarga administrativa de informes.
class BotonExportarInforme extends StatefulWidget {
  final PerfilUsuarioModelo perfil;
  final bool habilitado;
  final String nombreArchivo;
  final Future<InformeTrazabilidad> Function() obtenerInforme;

  const BotonExportarInforme({
    super.key,
    required this.perfil,
    required this.nombreArchivo,
    required this.obtenerInforme,
    this.habilitado = true,
  });

  @override
  State<BotonExportarInforme> createState() => _BotonExportarInformeEstado();
}

class _BotonExportarInformeEstado extends State<BotonExportarInforme> {
  bool _exportando = false;

  Future<void> _exportar() async {
    if (_exportando ||
        !widget.habilitado ||
        !ServicioSeguridadInformes.puedeExportar(widget.perfil)) {
      return;
    }

    final idUsuario = widget.perfil.idUsuario;

    setState(() => _exportando = true);

    try {
      await ServicioSeguridadInformes.verificarAcceso(
        idUsuarioEsperado: idUsuario,
      );

      final informe = await widget.obtenerInforme();

      if (!mounted) return;

      final bytes = await ServicioInformesPdf.generar(
        informe: informe,
        idUsuarioEsperado: idUsuario,
      );

      if (!mounted) return;

      await ServicioSeguridadInformes.verificarAcceso(
        idUsuarioEsperado: idUsuario,
      );

      if (!mounted) return;

      if (!ServicioSeguridadInformes.puedeExportar(widget.perfil) ||
          widget.perfil.idUsuario != idUsuario ||
          !widget.habilitado) {
        return;
      }

      final nombreSeguro = widget.nombreArchivo.replaceAll(
        RegExp(r'[^a-zA-Z0-9_-]'),
        '_',
      );

      final resultado = await FilePicker.saveFile(
        dialogTitle: 'Guardar informe de trazabilidad',
        fileName: '$nombreSeguro.pdf',
        bytes: bytes,
      );

      if (!mounted) return;

      if (resultado != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Informe PDF guardado correctamente.')),
        );
      }
    } on AccesoInformeDenegado catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.mensaje)));
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo exportar el informe. '
            'Comprueba tu conexión e inténtalo nuevamente.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _exportando = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ServicioSeguridadInformes.puedeExportar(widget.perfil)) {
      return const SizedBox.shrink();
    }

    return FilledButton.icon(
      key: const ValueKey('descargar_informe_pdf'),
      onPressed: _exportando || !widget.habilitado ? null : _exportar,
      icon: _exportando
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.picture_as_pdf_rounded),
      label: Text(
        _exportando ? 'Generando informe...' : 'Descargar informe PDF',
      ),
      style: FilledButton.styleFrom(
        backgroundColor: const Color(0xFF174B3A),
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 48),
      ),
    );
  }
}
