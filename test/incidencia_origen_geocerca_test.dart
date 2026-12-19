import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:patitas_espoch/componentes/tarjeta_avistamiento_incidencia.dart';
import 'package:patitas_espoch/modelos/incidencia_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';

import 'incidencias_test.dart' show crearIncidenciaMuestra, crearPerfil;

void main() {
  testWidgets('Alerta de geocerca originada por incidencia', (tester) async {
    final incidencia = crearIncidenciaMuestra(
      generadaAutomaticamente: true,
      tipo: TipoIncidencia.fueraZona,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TarjetaAvistamientoIncidencia(
            incidencia: incidencia,
            perfil: crearPerfil(RolUsuario.administrador),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Incidencia de origen'), findsOneWidget);
    expect(find.text('Reintentar'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
