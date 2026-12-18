import { crearCloudinarySimulado } from "./cloudinary_simulado.ts";

import {
  obtenerPublicId,
  recuperarFotografia,
  subirORecuperarFotografia,
} from "../../functions/corregir-ficha-animal/cloudinary.ts";

import {
  calcularHuella,
} from "../../functions/corregir-ficha-animal/validacion.ts";

function afirmar(condicion: boolean, mensaje: string): void {
  if (!condicion) {
    throw new Error(mensaje);
  }
}

async function prepararFotografia() {
  const base64 =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aWZkAAAAASUVORK5CYII=";

  const bytes = Uint8Array.from(
    atob(base64),
    (caracter) => caracter.charCodeAt(0),
  );

  return {
    bytes,
    tipo_mime: "image/png",
    huella: await calcularHuella(bytes),
  };
}

Deno.test("S01: subida y descarga simuladas", async () => {
  const simulador = crearCloudinarySimulado();
  const fotografia = await prepararFotografia();

  const idAnimal = crypto.randomUUID();
  const idSolicitud = crypto.randomUUID();

  const resultado = await subirORecuperarFotografia(
    simulador.config,
    idAnimal,
    idSolicitud,
    fotografia,
    simulador.transporte,
  );

  afirmar(
    resultado.public_id === obtenerPublicId(idAnimal, idSolicitud),
    "Identificador fotografico incorrecto",
  );

  afirmar(
    simulador.cantidadRecursos() === 1,
    "Cantidad incorrecta de recursos",
  );

  const estadisticas = simulador.obtenerEstadisticas();

  afirmar(estadisticas.subidas === 1, "Subida incorrecta");
  afirmar(estadisticas.descargas === 1, "Descarga incorrecta");
  afirmar(estadisticas.rechazadas === 0, "Operacion rechazada");
});

Deno.test("S02: recuperacion de fotografia existente", async () => {
  const simulador = crearCloudinarySimulado();
  const fotografia = await prepararFotografia();

  const idAnimal = crypto.randomUUID();
  const idSolicitud = crypto.randomUUID();

  const original = await subirORecuperarFotografia(
    simulador.config,
    idAnimal,
    idSolicitud,
    fotografia,
    simulador.transporte,
  );

  const recuperada = await recuperarFotografia(
    simulador.config,
    original.public_id,
    fotografia.huella,
    simulador.transporte,
  );

  afirmar(
    original.url_fotografia === recuperada.url_fotografia,
    "Referencia recuperada incorrecta",
  );

  afirmar(
    simulador.obtenerEstadisticas().consultas === 1,
    "Consulta incorrecta",
  );
});

Deno.test("S03: conflicto sin duplicar fotografia", async () => {
  const simulador = crearCloudinarySimulado();
  const fotografia = await prepararFotografia();

  const idAnimal = crypto.randomUUID();
  const idSolicitud = crypto.randomUUID();

  const primera = await subirORecuperarFotografia(
    simulador.config,
    idAnimal,
    idSolicitud,
    fotografia,
    simulador.transporte,
  );

  const segunda = await subirORecuperarFotografia(
    simulador.config,
    idAnimal,
    idSolicitud,
    fotografia,
    simulador.transporte,
  );

  afirmar(
    primera.url_fotografia === segunda.url_fotografia,
    "La referencia fue modificada",
  );

  afirmar(
    simulador.cantidadRecursos() === 1,
    "Se duplico la fotografia",
  );

  afirmar(
    simulador.obtenerEstadisticas().conflictos === 1,
    "No se detecto el conflicto",
  );
});

Deno.test("S04: rechazo de huella diferente", async () => {
  const simulador = crearCloudinarySimulado();
  const fotografia = await prepararFotografia();

  const original = await subirORecuperarFotografia(
    simulador.config,
    crypto.randomUUID(),
    crypto.randomUUID(),
    fotografia,
    simulador.transporte,
  );

  let rechazada = false;

  try {
    await recuperarFotografia(
      simulador.config,
      original.public_id,
      "0".repeat(64),
      simulador.transporte,
    );
  } catch (error) {
    rechazada = error instanceof Error &&
      "estado" in error &&
      error.estado === 409;
  }

  afirmar(rechazada, "No se rechazo la huella incorrecta");
});

Deno.test("S05: bloqueo de conexiones desconocidas", async () => {
  const simulador = crearCloudinarySimulado();

  let rechazada = false;

  try {
    await simulador.transporte(
      "https://example.invalid/recurso",
    );
  } catch {
    rechazada = true;
  }

  afirmar(rechazada, "No se rechazo la conexion");
  afirmar(
    simulador.obtenerEstadisticas().rechazadas === 1,
    "No se registro el rechazo",
  );
});
