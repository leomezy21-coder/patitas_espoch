import test from 'node:test';
import assert from 'node:assert/strict';

import {
  validarSolicitudFotografia,
  construirPublicId,
  validarUrlFotografia,
  tipoFotografia,
  LIMITE_FOTO,
} from './validacion.mjs';

const idAnimal =
  'a2000000-0000-4000-8000-000000000001';

const idFotografia =
  'a3000000-0000-4000-8000-000000000001';

const solicitud = {
  id_animal: idAnimal,
  id_fotografia: idFotografia,
  version_esperada: 1,
  motivo: 'Actualizar fotografía del animal.',
};

test('01 - Acepta una solicitud válida', () => {
  assert.deepEqual(
    validarSolicitudFotografia(solicitud),
    solicitud,
  );
});

test('02 - Rechaza campos adicionales', () => {
  assert.throws(() =>
    validarSolicitudFotografia({
      ...solicitud,
      p_usuario: idAnimal,
    }),
  );
});

test('03 - Rechaza identificador de animal inválido', () => {
  assert.throws(() =>
    validarSolicitudFotografia({
      ...solicitud,
      id_animal: 'incorrecto',
    }),
  );
});

test('04 - Rechaza identificador de fotografía inválido', () => {
  assert.throws(() =>
    validarSolicitudFotografia({
      ...solicitud,
      id_fotografia: 'incorrecto',
    }),
  );
});

test('05 - Rechaza versión cero', () => {
  assert.throws(() =>
    validarSolicitudFotografia({
      ...solicitud,
      version_esperada: 0,
    }),
  );
});

test('06 - Rechaza versión decimal', () => {
  assert.throws(() =>
    validarSolicitudFotografia({
      ...solicitud,
      version_esperada: 1.5,
    }),
  );
});

test('07 - Rechaza versión enviada como texto', () => {
  assert.throws(() =>
    validarSolicitudFotografia({
      ...solicitud,
      version_esperada: '1',
    }),
  );
});

test('08 - Rechaza motivo vacío', () => {
  assert.throws(() =>
    validarSolicitudFotografia({
      ...solicitud,
      motivo: '   ',
    }),
  );
});

test('09 - Rechaza motivo demasiado largo', () => {
  assert.throws(() =>
    validarSolicitudFotografia({
      ...solicitud,
      motivo: 'a'.repeat(501),
    }),
  );
});

test('10 - Normaliza espacios del motivo', () => {
  const resultado = validarSolicitudFotografia({
    ...solicitud,
    motivo: '  Nueva fotografía  ',
  });

  assert.equal(
    resultado.motivo,
    'Nueva fotografía',
  );
});

test('11 - Construye ruta independiente por fotografía', () => {
  assert.equal(
    construirPublicId(idAnimal, idFotografia),
    `patitas_espoch/animales/${idAnimal}/${idFotografia}`,
  );
});

test('12 - Rechaza manipulación de rutas', () => {
  assert.throws(() =>
    construirPublicId(idAnimal, '../otra-fotografia'),
  );
});

const publicId = construirPublicId(
  idAnimal,
  idFotografia,
);

const nube = 'prueba';

const urlCorrecta =
  `https://res.cloudinary.com/${nube}/image/upload/` +
  `v123456789/${publicId}.jpg`;

const respuestaFoto = {
  public_id: publicId,
  format: 'jpg',
  bytes: 150000,
  width: 1200,
  height: 900,
  secure_url: urlCorrecta,
};

test('13 - Acepta URL válida de Cloudinary', () => {
  assert.equal(
    validarUrlFotografia(
      respuestaFoto,
      publicId,
      nube,
    ),
    urlCorrecta,
  );
});

test('14 - Rechaza fotografía de otro animal', () => {
  assert.throws(() =>
    validarUrlFotografia(
      {
        ...respuestaFoto,
        secure_url:
          'https://res.cloudinary.com/prueba/image/upload/' +
          'v123456789/otro-animal.jpg',
      },
      publicId,
      nube,
    ),
  );
});

test('15 - Rechaza URL sin versión', () => {
  assert.throws(() =>
    validarUrlFotografia(
      {
        ...respuestaFoto,
        secure_url:
          `https://res.cloudinary.com/${nube}/image/upload/` +
          `${publicId}.jpg`,
      },
      publicId,
      nube,
    ),
  );
});

test('16 - Rechaza servidor externo', () => {
  assert.throws(() =>
    validarUrlFotografia(
      {
        ...respuestaFoto,
        secure_url:
          'https://ejemplo.invalid/fotografia.jpg',
      },
      publicId,
      nube,
    ),
  );
});

test('17 - Rechaza fotografía superior a 5 MB', () => {
  assert.throws(() =>
    tipoFotografia(
      new Uint8Array(LIMITE_FOTO + 1),
    ),
  );
});

test('18 - Rechaza formato desconocido', () => {
  assert.throws(() =>
    tipoFotografia(new Uint8Array(20)),
  );
});

test('19 - Reconoce encabezado JPEG', () => {
  const bytes = new Uint8Array(20);

  bytes.set([255, 216, 255]);

  assert.equal(
    tipoFotografia(bytes),
    'image/jpeg',
  );
});

test('20 - Rechaza parámetros adicionales en URL', () => {
  assert.throws(() =>
    validarUrlFotografia(
      {
        ...respuestaFoto,
        secure_url: `${urlCorrecta}?otra=imagen`,
      },
      publicId,
      nube,
    ),
  );
});