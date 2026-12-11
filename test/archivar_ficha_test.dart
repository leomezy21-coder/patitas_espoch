import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'soporte/navegacion_ficha_prueba.dart';

import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';
import 'package:patitas_espoch/pantallas/pantalla_ficha_animal.dart';
import 'package:patitas_espoch/servicios/servicio_animales.dart';
import 'package:patitas_espoch/servicios/servicio_avistamientos.dart';

import 'soporte/proveedor_animales_memoria.dart';
import 'soporte/proveedor_avistamientos_memoria.dart';

class _ProveedorAnimalesLento extends ProveedorAnimalesMemoria {
  final Completer<AnimalModelo> completer = Completer<AnimalModelo>();

  @override
  Future<AnimalModelo> archivar(String id) {
    archivos++;
    return completer.future;
  }
}

PerfilUsuarioModelo _perfil(RolUsuario rol, {bool activo = true}) =>
    PerfilUsuarioModelo(
      idUsuario: '11111111-1111-4111-8111-111111111111',
      idRol: rol.idRol,
      rol: rol,
      nombreCompleto: 'Prueba R04',
      correo: 'prueba@espoch.edu.ec',
      activo: activo,
    );

AnimalModelo _animalReal({bool activo = true, bool esDemostracion = false}) =>
    AnimalModelo(
      id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      identificador: 'PAT-aaaaaaaa',
      nombre: 'Canela',
      especie: 'Perro',
      raza: 'Mestizo',
      sexo: 'Hembra',
      caracteristicasFisicas: 'Pelaje café claro.',
      zonaHabitual: 'Facultad de Informática',
      comportamiento: '',
      recomendaciones: '',
      vacunasAplicadas: const [],
      ultimoAvistamiento: '',
      activo: activo,
      esDemostracion: esDemostracion,
    );

void main() {
  testWidgets(
    'R04: solo las fichas activas permiten abrir el formulario de avistamientos',
    (tester) async {
      ServicioAnimales.configurarProveedorPrueba(ProveedorAnimalesMemoria());

      for (final rol in [
        RolUsuario.usuarioGeneral,
        RolUsuario.personalAutorizado,
        RolUsuario.administrador,
      ]) {
        for (final activo in [true, false]) {
          await tester.pumpWidget(
            MaterialApp(
              home: PantallaFichaAnimal(
                key: UniqueKey(),
                animal: _animalReal(activo: activo),
                perfil: _perfil(rol),
                recargarAlIniciar: false,
              ),
            ),
          );

          await tester.pumpAndSettle();
          await abrirPestanaFicha(tester, 'ubicacion');

          expect(
            find.byKey(const ValueKey('reportar_desde_ficha')),
            activo ? findsOneWidget : findsNothing,
          );

          expect(find.text('Consultar avistamientos'), findsOneWidget);
        }
      }
    },
  );

  setUp(() {
    ServicioAvistamientos.configurarProveedorPrueba(
      ProveedorAvistamientosMemoria(),
    );
  });

  tearDown(() {
    ServicioAnimales.restaurarProveedor();
    ServicioAvistamientos.restaurarProveedor();
  });

  testWidgets(
    'Archivar ficha solo visible para Administrador activo en ficha real activa',
    (tester) async {
      final proveedor = ProveedorAnimalesMemoria();
      ServicioAnimales.configurarProveedorPrueba(proveedor);

      final casosOcultos =
          <({PerfilUsuarioModelo perfil, AnimalModelo animal})>[
            (perfil: _perfil(RolUsuario.usuarioGeneral), animal: _animalReal()),
            (
              perfil: _perfil(RolUsuario.personalAutorizado),
              animal: _animalReal(),
            ),
            (
              perfil: _perfil(RolUsuario.administrador, activo: false),
              animal: _animalReal(),
            ),
            (
              perfil: _perfil(RolUsuario.administrador),
              animal: _animalReal(activo: false),
            ),
            (
              perfil: _perfil(RolUsuario.administrador),
              animal: _animalReal(esDemostracion: true),
            ),
          ];

      for (final caso in casosOcultos) {
        await tester.pumpWidget(
          MaterialApp(
            home: PantallaFichaAnimal(
              key: UniqueKey(),
              animal: caso.animal,
              perfil: caso.perfil,
              recargarAlIniciar: false,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final gestion = find.byKey(const ValueKey('gestionar_ficha_animal'));
        final esperaGestion =
            caso.perfil.activo &&
            !caso.animal.esDemostracion &&
            caso.perfil.rol != RolUsuario.usuarioGeneral;
        if (esperaGestion) {
          await abrirGestionFicha(tester);
          expect(
            find.byKey(const ValueKey('boton_archivar_ficha')),
            findsNothing,
          );
          await cerrarGestionFicha(tester);
        } else {
          expect(gestion, findsNothing);
          expect(
            find.byKey(const ValueKey('boton_archivar_ficha')),
            findsNothing,
          );
        }
      }

      await tester.pumpWidget(
        MaterialApp(
          home: PantallaFichaAnimal(
            key: UniqueKey(),
            animal: _animalReal(),
            perfil: _perfil(RolUsuario.administrador),
            recargarAlIniciar: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await abrirGestionFicha(tester);
      expect(
        find.byKey(const ValueKey('boton_archivar_ficha')),
        findsOneWidget,
      );
    },
  );

  testWidgets('Cancelar confirmación no archiva ni notifica cambios', (
    tester,
  ) async {
    final proveedor = ProveedorAnimalesMemoria()..animales = [_animalReal()];
    ServicioAnimales.configurarProveedorPrueba(proveedor);
    final cambiosIniciales = ServicioAnimales.cambios.value;

    await tester.pumpWidget(
      MaterialApp(
        home: PantallaFichaAnimal(
          animal: _animalReal(),
          perfil: _perfil(RolUsuario.administrador),
          recargarAlIniciar: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await abrirGestionFicha(tester);
    final boton = find.byKey(const ValueKey('boton_archivar_ficha'));
    await tester.ensureVisible(boton);
    await tester.tap(boton);
    await tester.pumpAndSettle();

    expect(
      find.textContaining('se conservarán los avistamientos y las incidencias'),
      findsOneWidget,
    );

    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();

    expect(proveedor.archivos, 0);
    expect(ServicioAnimales.cambios.value, cambiosIniciales);
    expect(find.text('Ficha inactiva'), findsNothing);
    await abrirGestionFicha(tester);
    expect(boton, findsOneWidget);
  });

  testWidgets(
    'Confirmar archiva la ficha, evita envíos duplicados, muestra Ficha inactiva y notifica',
    (tester) async {
      final proveedorLento = _ProveedorAnimalesLento()
        ..animales = [_animalReal()];
      ServicioAnimales.configurarProveedorPrueba(proveedorLento);
      final cambiosIniciales = ServicioAnimales.cambios.value;

      await tester.pumpWidget(
        MaterialApp(
          home: PantallaFichaAnimal(
            animal: _animalReal(),
            perfil: _perfil(RolUsuario.administrador),
            recargarAlIniciar: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await abrirGestionFicha(tester);
      final boton = find.byKey(const ValueKey('boton_archivar_ficha'));
      await tester.ensureVisible(boton);
      await tester.tap(boton);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('confirmar_archivar_ficha')));
      await tester.pumpAndSettle();

      expect(proveedorLento.archivos, 1);
      await abrirGestionFicha(tester);
      expect(
        tester
            .widget<InkWell>(
              find.descendant(of: boton, matching: find.byType(InkWell)),
            )
            .onTap,
        isNull,
      );

      await cerrarGestionFicha(tester);
      expect(proveedorLento.archivos, 1);
      proveedorLento.completer.complete(_animalReal(activo: false));
      await tester.pumpAndSettle();

      expect(ServicioAnimales.cambios.value, cambiosIniciales + 1);
      expect(find.text('Ficha inactiva'), findsOneWidget);
      expect(find.textContaining('Ficha archivada.'), findsOneWidget);
      await abrirGestionFicha(tester);
      expect(boton, findsNothing);
      expect(
        find.byKey(const ValueKey('boton_desarchivar_ficha')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Error de RPC muestra mensaje y conserva el estado activo anterior',
    (tester) async {
      final proveedor = ProveedorAnimalesMemoria()
        ..animales = [_animalReal()]
        ..fallar = true;
      ServicioAnimales.configurarProveedorPrueba(proveedor);
      final cambiosIniciales = ServicioAnimales.cambios.value;

      await tester.pumpWidget(
        MaterialApp(
          home: PantallaFichaAnimal(
            animal: _animalReal(),
            perfil: _perfil(RolUsuario.administrador),
            recargarAlIniciar: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await abrirGestionFicha(tester);
      final boton = find.byKey(const ValueKey('boton_archivar_ficha'));
      await tester.ensureVisible(boton);
      await tester.tap(boton);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('confirmar_archivar_ficha')));
      await tester.pumpAndSettle();

      expect(proveedor.archivos, 1);
      expect(ServicioAnimales.cambios.value, cambiosIniciales);
      expect(find.text('Error de conexión de prueba'), findsOneWidget);
      expect(find.text('Ficha inactiva'), findsNothing);
      await abrirGestionFicha(tester);
      expect(boton, findsOneWidget);
    },
  );
}
