import {
  LIMITE_FOTO,
  tipoFotografia,
} from "../registrar-animal/validacion.mjs";

import {
  type DatosCorreccion,
  ErrorSolicitud,
  type Especie,
  type FotografiaValidada,
  type Sexo,
  type SolicitudCorreccion,
  type SolicitudValidada,
} from "./tipos.ts";

export const LIMITE_SOLICITUD = LIMITE_FOTO + 32768;

const UUID_V4 =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const CAMPOS_SOLICITUD = [
  "id_solicitud",
  "id_animal",
  "version_esperada",
  "corregir_datos",
  "corregir_fotografia",
  "datos",
  "motivo",
];

const CAMPOS_DATOS = [
  "nombre",
  "especie",
  "raza",
  "sexo",
  "caracteristicas_fisicas",
  "observaciones",
];

function objeto(
  valor: unknown,
): Record<string, unknown> {
  if (
    valor === null ||
    typeof valor !== "object" ||
    Array.isArray(valor)
  ) {
    throw new ErrorSolicitud("Datos no validos.");
  }

  return valor as Record<string, unknown>;
}

function comprobarCampos(
  datos: Record<string, unknown>,
  permitidos: string[],
): void {
  const claves = Object.keys(datos);

  if (
    claves.length !== permitidos.length ||
    claves.some((clave) => !permitidos.includes(clave))
  ) {
    throw new ErrorSolicitud(
      "La solicitud contiene campos no permitidos.",
    );
  }
}

function uuid(
  valor: unknown,
  campo: string,
): string {
  if (
    typeof valor !== "string" ||
    !UUID_V4.test(valor)
  ) {
    throw new ErrorSolicitud(
      `Identificador no valido: ${campo}.`,
    );
  }

  return valor.toLowerCase();
}

function texto(
  valor: unknown,
  campo: string,
  maximo: number,
  obligatorio: boolean,
): string | null {
  if (valor === null && !obligatorio) {
    return null;
  }

  if (typeof valor !== "string") {
    throw new ErrorSolicitud(
      `Campo no valido: ${campo}.`,
    );
  }

  if (valor.includes("\u0000")) {
    throw new ErrorSolicitud(
      `Caracter no permitido: ${campo}.`,
    );
  }

  const limpio = valor.trim();

  if (
    [...valor].length > maximo ||
    (obligatorio && limpio.length === 0)
  ) {
    throw new ErrorSolicitud(
      `Longitud no valida: ${campo}.`,
    );
  }

  return limpio || null;
}

function validarDatos(
  entrada: unknown,
): DatosCorreccion {
  const datos = objeto(entrada);

  comprobarCampos(datos, CAMPOS_DATOS);

  if (
    datos.especie !== "Perro" &&
    datos.especie !== "Gato"
  ) {
    throw new ErrorSolicitud(
      "Especie no valida.",
    );
  }

  if (
    datos.sexo !== "Macho" &&
    datos.sexo !== "Hembra" &&
    datos.sexo !== "No identificado"
  ) {
    throw new ErrorSolicitud(
      "Sexo no valido.",
    );
  }

  return {
    nombre: texto(
      datos.nombre,
      "nombre",
      100,
      true,
    )!,
    especie: datos.especie as Especie,
    raza: texto(
      datos.raza,
      "raza",
      100,
      false,
    ),
    sexo: datos.sexo as Sexo,
    caracteristicas_fisicas: texto(
      datos.caracteristicas_fisicas,
      "caracteristicas_fisicas",
      2000,
      false,
    ),
    observaciones: texto(
      datos.observaciones,
      "observaciones",
      2000,
      false,
    ),
  };
}

export function validarSolicitud(
  entrada: unknown,
): SolicitudCorreccion {
  const datos = objeto(entrada);

  comprobarCampos(datos, CAMPOS_SOLICITUD);

  if (
    typeof datos.version_esperada !== "number" ||
    !Number.isSafeInteger(datos.version_esperada) ||
    datos.version_esperada < 1
  ) {
    throw new ErrorSolicitud(
      "Version de ficha no valida.",
    );
  }

  if (
    typeof datos.corregir_datos !== "boolean" ||
    typeof datos.corregir_fotografia !== "boolean"
  ) {
    throw new ErrorSolicitud(
      "Modalidad de correccion no valida.",
    );
  }

  if (
    !datos.corregir_datos &&
    !datos.corregir_fotografia
  ) {
    throw new ErrorSolicitud(
      "Selecciona al menos una modalidad.",
    );
  }

  if (
    !datos.corregir_datos &&
    datos.datos !== null
  ) {
    throw new ErrorSolicitud(
      "No se permiten datos en esta modalidad.",
    );
  }

  return {
    id_solicitud: uuid(
      datos.id_solicitud,
      "solicitud",
    ),
    id_animal: uuid(
      datos.id_animal,
      "animal",
    ),
    version_esperada: datos.version_esperada,
    corregir_datos: datos.corregir_datos,
    corregir_fotografia: datos.corregir_fotografia,
    datos: datos.corregir_datos ? validarDatos(datos.datos) : null,
    motivo: texto(
      datos.motivo,
      "motivo",
      2000,
      true,
    )!,
  };
}

export async function calcularHuella(
  bytes: Uint8Array<ArrayBuffer>,
): Promise<string> {
  const hash = await crypto.subtle.digest(
    "SHA-256",
    bytes,
  );

  return Array.from(new Uint8Array(hash))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

export async function validarFotografia(
  archivo: File,
): Promise<FotografiaValidada> {
  if (archivo.size > LIMITE_FOTO) {
    throw new ErrorSolicitud(
      "La fotografia supera los 5 MB.",
      413,
    );
  }

  const bytes = new Uint8Array(
    await archivo.arrayBuffer(),
  );

  let tipoMime: string;

  try {
    tipoMime = tipoFotografia(bytes);
  } catch {
    throw new ErrorSolicitud(
      "Selecciona una fotografia JPG, PNG o WebP valida.",
    );
  }

  return {
    bytes,
    tipo_mime: tipoMime,
    huella: await calcularHuella(bytes),
  };
}

export async function leerFormulario(
  peticion: Request,
): Promise<FormData> {
  const longitud = peticion.headers.get("content-length");

  if (
    longitud !== null &&
    Number(longitud) > LIMITE_SOLICITUD
  ) {
    throw new ErrorSolicitud(
      "Solicitud demasiado grande.",
      413,
    );
  }

  const tipo = peticion.headers.get("content-type") ?? "";

  if (
    !tipo.toLowerCase().startsWith(
      "multipart/form-data;",
    )
  ) {
    throw new ErrorSolicitud(
      "Formato de solicitud no permitido.",
      415,
    );
  }

  const lector = peticion.body?.getReader();

  if (!lector) {
    throw new ErrorSolicitud(
      "Solicitud vacia.",
    );
  }

  const partes: Uint8Array[] = [];
  let total = 0;

  try {
    while (true) {
      const { done, value } = await lector.read();

      if (done) break;

      total += value.byteLength;

      if (total > LIMITE_SOLICITUD) {
        await lector.cancel();

        throw new ErrorSolicitud(
          "Solicitud demasiado grande.",
          413,
        );
      }

      partes.push(value);
    }
  } finally {
    lector.releaseLock();
  }

  const contenido = new Uint8Array(total);
  let posicion = 0;

  for (const parte of partes) {
    contenido.set(parte, posicion);
    posicion += parte.byteLength;
  }

  try {
    return await new Response(contenido, {
      headers: {
        "Content-Type": tipo,
      },
    }).formData();
  } catch {
    throw new ErrorSolicitud(
      "No se pudo interpretar el formulario.",
    );
  }
}

export async function validarFormulario(
  formulario: FormData,
): Promise<SolicitudValidada> {
  const claves = [...formulario.keys()];

  if (
    claves.some(
      (clave) => !["datos", "fotografia"].includes(clave),
    ) ||
    formulario.getAll("datos").length !== 1 ||
    formulario.getAll("fotografia").length > 1
  ) {
    throw new ErrorSolicitud(
      "Campos del formulario no permitidos.",
    );
  }

  const entrada = formulario.get("datos");

  if (typeof entrada !== "string") {
    throw new ErrorSolicitud(
      "No se recibieron los datos.",
    );
  }

  let json: unknown;

  try {
    json = JSON.parse(entrada);
  } catch {
    throw new ErrorSolicitud(
      "JSON no valido.",
    );
  }

  const solicitud = validarSolicitud(json);

  const archivo = formulario.get("fotografia");

  if (
    solicitud.corregir_fotografia &&
    !(archivo instanceof File)
  ) {
    throw new ErrorSolicitud(
      "Selecciona una fotografia.",
    );
  }

  if (
    !solicitud.corregir_fotografia &&
    archivo !== null
  ) {
    throw new ErrorSolicitud(
      "Esta modalidad no admite fotografias.",
    );
  }

  return {
    solicitud,
    fotografia: archivo instanceof File
      ? await validarFotografia(archivo)
      : null,
  };
}
