import {
  firmaCloudinary,
  LIMITE_FOTO,
} from "../registrar-animal/validacion.mjs";

import {
  construirPublicId,
  validarUrlFotografia,
} from "../actualizar-fotografia-animal/validacion.mjs";

import { calcularHuella } from "./validacion.ts";

import type { FotografiaValidada, ReferenciaFotografia } from "./tipos.ts";

export interface ConfiguracionCloudinary {
  habilitado: boolean;
  supabaseUrl: string;
  nube: string;
  clave: string;
  secreto: string;
}

export type TransporteHttp = (
  entrada: string | URL | Request,
  opciones?: RequestInit,
) => Promise<Response>;

export class ErrorCloudinary extends Error {
  constructor(
    mensaje: string,
    public readonly estado: number = 502,
  ) {
    super(mensaje);
    this.name = "ErrorCloudinary";
  }
}

export function comprobarConfiguracion(
  config: ConfiguracionCloudinary,
): void {
  let url: URL;

  try {
    url = new URL(config.supabaseUrl);
  } catch {
    throw new ErrorCloudinary(
      "Configuracion de Supabase invalida.",
      503,
    );
  }

  if (
    !config.habilitado ||
    url.protocol !== "https:" ||
    !url.hostname.endsWith(".supabase.co")
  ) {
    throw new ErrorCloudinary(
      "Cloudinary no esta habilitado en este entorno.",
      503,
    );
  }

  if (
    !/^[a-zA-Z0-9_-]+$/.test(config.nube) ||
    !config.clave ||
    !config.secreto
  ) {
    throw new ErrorCloudinary(
      "Configuracion fotografica incompleta.",
      503,
    );
  }
}

export function obtenerPublicId(
  idAnimal: string,
  idSolicitud: string,
): string {
  return construirPublicId(
    idAnimal,
    idSolicitud,
  );
}

async function leerRespuesta(
  respuesta: Response,
): Promise<Record<string, unknown>> {
  let datos: unknown;

  try {
    datos = await respuesta.json();
  } catch {
    throw new ErrorCloudinary(
      "Respuesta fotografica invalida.",
    );
  }

  if (
    !datos ||
    typeof datos !== "object" ||
    Array.isArray(datos)
  ) {
    throw new ErrorCloudinary(
      "Respuesta fotografica invalida.",
    );
  }

  return datos as Record<string, unknown>;
}

export function validarReferencia(
  datos: Record<string, unknown>,
  publicId: string,
  nube: string,
): ReferenciaFotografia {
  let url: string;

  try {
    url = validarUrlFotografia(
      datos,
      publicId,
      nube,
    );
  } catch {
    throw new ErrorCloudinary(
      "Referencia fotografica invalida.",
    );
  }

  return {
    public_id: publicId,
    url_fotografia: url,
  };
}

async function leerImagenLimitada(
  respuesta: Response,
): Promise<Uint8Array<ArrayBuffer>> {
  if (
    Number(
      respuesta.headers.get("content-length") ?? 0,
    ) > LIMITE_FOTO
  ) {
    throw new ErrorCloudinary(
      "El recurso recuperado supera el limite.",
    );
  }

  const lector = respuesta.body?.getReader();

  if (!lector) {
    throw new ErrorCloudinary(
      "No se pudo recuperar la imagen.",
    );
  }

  const partes: Uint8Array[] = [];
  let total = 0;

  try {
    while (true) {
      const { done, value } = await lector.read();

      if (done) break;

      total += value.byteLength;

      if (total > LIMITE_FOTO) {
        await lector.cancel();

        throw new ErrorCloudinary(
          "El recurso recuperado supera el limite.",
        );
      }

      partes.push(value);
    }
  } finally {
    lector.releaseLock();
  }

  const bytes = new Uint8Array(total);
  let posicion = 0;

  for (const parte of partes) {
    bytes.set(parte, posicion);
    posicion += parte.byteLength;
  }

  return bytes;
}

export async function comprobarContenidoRemoto(
  referencia: ReferenciaFotografia,
  huellaEsperada: string,
  transporte: TransporteHttp = fetch,
): Promise<void> {
  if (!/^[0-9a-f]{64}$/.test(huellaEsperada)) {
    throw new ErrorCloudinary(
      "Huella fotografica invalida.",
    );
  }

  const url = new URL(
    referencia.url_fotografia,
  );

  if (
    url.protocol !== "https:" ||
    url.hostname !== "res.cloudinary.com" ||
    url.username ||
    url.password ||
    url.port ||
    url.search ||
    url.hash
  ) {
    throw new ErrorCloudinary(
      "URL fotografica no permitida.",
    );
  }

  const respuesta = await transporte(
    url,
    {
      method: "GET",
      redirect: "error",
      signal: AbortSignal.timeout(15000),
    },
  );

  if (!respuesta.ok) {
    throw new ErrorCloudinary(
      "No se pudo verificar la imagen remota.",
    );
  }

  const bytes = await leerImagenLimitada(
    respuesta,
  );

  const huella = await calcularHuella(bytes);

  if (huella !== huellaEsperada) {
    throw new ErrorCloudinary(
      "La fotografia remota no corresponde a la solicitud.",
      409,
    );
  }
}

export async function recuperarFotografia(
  config: ConfiguracionCloudinary,
  publicId: string,
  huella: string,
  transporte: TransporteHttp = fetch,
): Promise<ReferenciaFotografia> {
  comprobarConfiguracion(config);

  const url = `https://api.cloudinary.com/v1_1/${config.nube}` +
    `/resources/image/upload/${encodeURIComponent(publicId)}`;

  const respuesta = await transporte(
    url,
    {
      method: "GET",
      headers: {
        Authorization: `Basic ${btoa(`${config.clave}:${config.secreto}`)}`,
      },
      redirect: "error",
      signal: AbortSignal.timeout(12000),
    },
  );

  if (!respuesta.ok) {
    throw new ErrorCloudinary(
      "No se pudo recuperar la fotografia.",
    );
  }

  const datos = await leerRespuesta(
    respuesta,
  );

  const referencia = validarReferencia(
    datos,
    publicId,
    config.nube,
  );

  await comprobarContenidoRemoto(
    referencia,
    huella,
    transporte,
  );

  return referencia;
}

export async function subirORecuperarFotografia(
  config: ConfiguracionCloudinary,
  idAnimal: string,
  idSolicitud: string,
  fotografia: FotografiaValidada,
  transporte: TransporteHttp = fetch,
): Promise<ReferenciaFotografia> {
  comprobarConfiguracion(config);

  const publicId = obtenerPublicId(
    idAnimal,
    idSolicitud,
  );

  if (
    fotografia.bytes.byteLength > LIMITE_FOTO ||
    fotografia.bytes.byteLength === 0 ||
    await calcularHuella(fotografia.bytes) !==
      fotografia.huella
  ) {
    throw new ErrorCloudinary(
      "Contenido fotografico inconsistente.",
      400,
    );
  }

  const parametros = {
    public_id: publicId,
    overwrite: "false",
    timestamp: String(
      Math.floor(Date.now() / 1000),
    ),
    allowed_formats: "jpg,jpeg,png,webp",
  };

  const carga = new FormData();

  for (
    const [clave, valor] of Object.entries(parametros)
  ) {
    carga.set(clave, valor);
  }

  carga.set("api_key", config.clave);

  carga.set(
    "signature",
    await firmaCloudinary(
      parametros,
      config.secreto,
    ),
  );

  carga.set(
    "file",
    new Blob(
      [fotografia.bytes],
      { type: fotografia.tipo_mime },
    ),
    "animal",
  );

  const respuesta = await transporte(
    `https://api.cloudinary.com/v1_1/${config.nube}/image/upload`,
    {
      method: "POST",
      body: carga,
      redirect: "error",
      signal: AbortSignal.timeout(30000),
    },
  );

  if (respuesta.status === 409) {
    return await recuperarFotografia(
      config,
      publicId,
      fotografia.huella,
      transporte,
    );
  }

  if (!respuesta.ok) {
    throw new ErrorCloudinary(
      "No se pudo cargar la fotografia.",
    );
  }

  const datos = await leerRespuesta(
    respuesta,
  );

  if (datos.existing === true) {
    return await recuperarFotografia(
      config,
      publicId,
      fotografia.huella,
      transporte,
    );
  }

  const referencia = validarReferencia(
    datos,
    publicId,
    config.nube,
  );

  await comprobarContenidoRemoto(
    referencia,
    fotografia.huella,
    transporte,
  );

  return referencia;
}
