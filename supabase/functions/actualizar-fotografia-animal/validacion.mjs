import {
  LIMITE_FOTO,
  tipoFotografia,
  firmaCloudinary,
  validarRespuestaFoto,
} from '../registrar-animal/validacion.mjs';

export {
  LIMITE_FOTO,
  tipoFotografia,
  firmaCloudinary,
  validarRespuestaFoto,
};

const UUID_V4 =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export const CAMPOS = [
  'id_animal',
  'id_fotografia',
  'version_esperada',
  'motivo',
];

export function validarSolicitudFotografia(datos) {
  if (
    !datos ||
    typeof datos !== 'object' ||
    Array.isArray(datos)
  ) {
    throw new Error('Solicitud no válida.');
  }

  const claves = Object.keys(datos);

  if (
    claves.length !== CAMPOS.length ||
    claves.some((clave) => !CAMPOS.includes(clave))
  ) {
    throw new Error('Datos no permitidos.');
  }

  if (
    typeof datos.id_animal !== 'string' ||
    !UUID_V4.test(datos.id_animal)
  ) {
    throw new Error('Identificador del animal no válido.');
  }

  if (
    typeof datos.id_fotografia !== 'string' ||
    !UUID_V4.test(datos.id_fotografia)
  ) {
    throw new Error('Identificador de fotografía no válido.');
  }

  if (
    !Number.isSafeInteger(datos.version_esperada) ||
    datos.version_esperada < 1
  ) {
    throw new Error('Versión de ficha no válida.');
  }

  if (typeof datos.motivo !== 'string') {
    throw new Error('Ingresa el motivo de la sustitución.');
  }

  const motivo = datos.motivo.trim();

  if (!motivo || [...motivo].length > 500) {
    throw new Error(
      'El motivo debe contener entre 1 y 500 caracteres.',
    );
  }

  return {
    id_animal: datos.id_animal.toLowerCase(),
    id_fotografia: datos.id_fotografia.toLowerCase(),
    version_esperada: datos.version_esperada,
    motivo,
  };
}

export function construirPublicId(
  idAnimal,
  idFotografia,
) {
  if (
    typeof idAnimal !== 'string' ||
    typeof idFotografia !== 'string' ||
    !UUID_V4.test(idAnimal) ||
    !UUID_V4.test(idFotografia)
  ) {
    throw new Error('Identificadores de fotografía no válidos.');
  }

  return (
    'patitas_espoch/animales/' +
    idAnimal.toLowerCase() +
    '/' +
    idFotografia.toLowerCase()
  );
}

export function validarUrlFotografia(
  datos,
  publicId,
  nube,
) {
  const urlValidada = validarRespuestaFoto(
    datos,
    publicId,
    nube,
  );

  const url = new URL(urlValidada);

  const rutaBase = `/${nube}/image/upload/`;

  const ruta = url.pathname.slice(rutaBase.length);

  const partes = ruta.split('/');

  const version = partes.shift();

  if (!version || !/^v[0-9]+$/.test(version)) {
    throw new Error('La fotografía no es válida.');
  }

  const archivo = partes.join('/');

  const extensiones = ['jpg', 'jpeg', 'png', 'webp'];

  const coincide = extensiones.some(
    (extension) =>
      archivo === `${publicId}.${extension}`,
  );

  if (
    !coincide ||
    url.username ||
    url.password ||
    url.port ||
    url.search ||
    url.hash
  ) {
    throw new Error('La fotografía no es válida.');
  }

  return urlValidada;
}