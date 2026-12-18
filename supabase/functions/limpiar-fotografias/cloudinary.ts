import {
  comprobarConfiguracion,
  comprobarContenidoRemoto,
  type ConfiguracionCloudinary,
  ErrorCloudinary,
  type TransporteHttp,
  validarReferencia,
} from "../corregir-ficha-animal/cloudinary.ts";

import { firmaCloudinary } from "../registrar-animal/validacion.mjs";

export function validarPublicId(publicId: string): boolean {
  const uuid = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";

  return new RegExp(
    `^patitas_espoch/animales/${uuid}/${uuid}$`,
  ).test(publicId);
}

export async function eliminarFotografia(
  config: ConfiguracionCloudinary,
  publicId: string,
  huella: string | null,
  transporte: TransporteHttp = fetch,
): Promise<"eliminada" | "conservada"> {
  comprobarConfiguracion(config);

  if (!validarPublicId(publicId)) {
    throw new ErrorCloudinary(
      "Identificador de limpieza invalido.",
      400,
    );
  }

  // Sin una huella confiable no se permite eliminar.
  if (!huella || !/^[0-9a-f]{64}$/.test(huella)) {
    return "conservada";
  }

  const consulta = await transporte(
    `https://api.cloudinary.com/v1_1/${config.nube}` +
      `/resources/image/upload/${encodeURIComponent(publicId)}`,
    {
      method: "GET",
      headers: {
        Authorization: `Basic ${btoa(`${config.clave}:${config.secreto}`)}`,
      },
      redirect: "error",
      signal: AbortSignal.timeout(12000),
    },
  );

  // Una ausencia temporal no confirma la eliminacion.
  if (consulta.status === 404) {
    throw new ErrorCloudinary(
      "Recurso ausente; requiere reconciliacion posterior.",
    );
  }

  if (!consulta.ok) {
    throw new ErrorCloudinary(
      "No se pudo verificar el recurso antes de eliminar.",
    );
  }

  const datosRemotos = await consulta.json();

  if (
    !datosRemotos ||
    typeof datosRemotos !== "object" ||
    Array.isArray(datosRemotos)
  ) {
    throw new ErrorCloudinary(
      "Respuesta remota invalida.",
    );
  }

  const referencia = validarReferencia(
    datosRemotos,
    publicId,
    config.nube,
  );

  try {
    await comprobarContenidoRemoto(
      referencia,
      huella,
      transporte,
    );
  } catch (error) {
    if (
      error instanceof ErrorCloudinary &&
      error.estado === 409
    ) {
      return "conservada";
    }

    throw error;
  }

  const parametros = {
    public_id: publicId,
    invalidate: "true",
    timestamp: String(Math.floor(Date.now() / 1000)),
  };

  const formulario = new FormData();

  for (const [clave, valor] of Object.entries(parametros)) {
    formulario.set(clave, valor);
  }

  formulario.set("api_key", config.clave);

  formulario.set(
    "signature",
    await firmaCloudinary(parametros, config.secreto),
  );

  const respuesta = await transporte(
    `https://api.cloudinary.com/v1_1/${config.nube}/image/destroy`,
    {
      method: "POST",
      body: formulario,
      redirect: "error",
      signal: AbortSignal.timeout(30000),
    },
  );

  if (!respuesta.ok) {
    throw new ErrorCloudinary(
      "No se pudo confirmar la limpieza externa.",
    );
  }

  const datos = await respuesta.json();

  if (
    datos?.result !== "ok"
  ) {
    throw new ErrorCloudinary(
      "Resultado de limpieza no reconocido.",
    );
  }

  return "eliminada";
}
