import 'package:flutter_test/flutter_test.dart';

import 'package:patitas_espoch/modelos/animal_modelo.dart';
import 'package:patitas_espoch/modelos/atencion_revision_animal.dart';
import 'package:patitas_espoch/modelos/perfil_usuario_modelo.dart';

PerfilUsuarioModelo perfil(RolUsuario rol, {bool activo = true}) =>
    PerfilUsuarioModelo(
      idUsuario: 'yo',
      idRol: rol.idRol,
      rol: rol,
      nombreCompleto: 'Persona de prueba',
      correo: 'prueba@espoch.edu.ec',
      activo: activo,
    );

AnimalModelo ficha(
  String id,
  String estado, {
  String? responsable,
  bool activo = true,
  bool demostracion = false,
}) => AnimalModelo(
  id: id,
  identificador: id,
  nombre: id,
  especie: 'Perro',
  caracteristicasFisicas: '',
  zonaHabitual: '',
  comportamiento: '',
  recomendaciones: '',
  vacunasAplicadas: const [],
  ultimoAvistamiento: '',
  revisionAdministrativa: estado,
  revisionAsignadaA: responsable,
  activo: activo,
  esDemostracion: demostracion,
);

void main() {
  final animales = [
    ficha('nueva', 'pendiente'),
    ficha('propia', 'en_revision', responsable: 'yo'),
    ficha('ajena', 'en_revision', responsable: 'otra'),
    ficha('devuelta', 'devuelta', responsable: 'yo'),
    ficha('devuelta-ajena', 'devuelta', responsable: 'otra'),
    ficha('libre', 'devuelta'),
    ficha('decision', 'pendiente_decision', responsable: 'otra'),
    ficha('aprobada', 'aprobada'),
    ficha('rechazada', 'rechazada', activo: false),
    ficha('archivada', 'pendiente', activo: false),
    ficha('demo', 'pendiente', demostracion: true),
    ficha('desconocida', 'invalido'),
    ficha('nueva', 'pendiente'),
  ];

  test('Personal autorizado: pendientes y propias, sin duplicados', () {
    final resultado = fichasUnicasPorAtender(
      animales,
      perfil(RolUsuario.personalAutorizado),
    );
    expect(
      resultado.map((a) => a.id),
      unorderedEquals(['nueva', 'propia', 'devuelta', 'libre']),
    );
  });

  test('Administrador: incluye decisión sin contar revisión ajena', () {
    final resultado = fichasUnicasPorAtender(
      animales,
      perfil(RolUsuario.administrador),
    );
    expect(
      resultado.map((a) => a.id),
      unorderedEquals(['nueva', 'propia', 'devuelta', 'libre', 'decision']),
    );
  });

  test('Usuario general y cuenta inactiva no tienen fichas por atender', () {
    expect(
      fichasUnicasPorAtender(animales, perfil(RolUsuario.usuarioGeneral)),
      isEmpty,
    );
    expect(
      fichasUnicasPorAtender(
        animales,
        perfil(RolUsuario.administrador, activo: false),
      ),
      isEmpty,
    );
  });

  test('Una ficha aprobada no cuenta aunque tenga salud pendiente', () {
    expect(
      requiereAtencionRevision(
        ficha('a', 'aprobada'),
        perfil(RolUsuario.personalAutorizado),
      ),
      isFalse,
    );
  });

  test(
    'Si llega el mismo identificador dos veces se usa el último registro',
    () {
      expect(
        fichasUnicasPorAtender([
          ficha('a', 'pendiente'),
          ficha('a', 'aprobada'),
        ], perfil(RolUsuario.administrador)),
        isEmpty,
      );
    },
  );
}
