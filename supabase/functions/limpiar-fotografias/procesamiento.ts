import { validarPublicId } from "./cloudinary.ts";

import type { RespuestaRpc } from "../corregir-ficha-animal/procesamiento.ts";

export interface DependenciasLimpieza {
  rpc: (
    nombre: string,
    parametros: Record<string, unknown>,
  ) => Promise<RespuestaRpc>;

  eliminar: (
    publicId: string,
    huella: string | null,
  ) => Promise<"eliminada" | "conservada">;
}

function esUuid(valor: unknown): valor is string {
  return typeof valor === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/
      .test(valor);
}

export async function procesarLimpieza(
  dependencias: DependenciasLimpieza,
): Promise<string> {
  const reserva = await dependencias.rpc(
    "reservar_limpieza_fotografica",
    {},
  );

  if (reserva.error) {
    throw new Error("No se pudo reservar la limpieza.");
  }

  if (reserva.data === null) {
    return "sin_pendientes";
  }

  if (
    !reserva.data ||
    typeof reserva.data !== "object" ||
    Array.isArray(reserva.data)
  ) {
    throw new Error("Reserva invalida.");
  }

  const datos = reserva.data as Record<string, unknown>;

  if (
    datos.estado === "conservada" &&
    esUuid(datos.id_limpieza)
  ) {
    return "conservada";
  }

  if (
    datos.estado !== "procesando" ||
    !esUuid(datos.id_limpieza) ||
    !esUuid(datos.token_procesamiento) ||
    !esUuid(datos.id_animal) ||
    !esUuid(datos.id_solicitud) ||
    typeof datos.public_id !== "string" ||
    !validarPublicId(datos.public_id) ||
    datos.public_id !==
      `patitas_espoch/animales/${datos.id_animal}/${datos.id_solicitud}`
  ) {
    throw new Error("Reserva fotografica inconsistente.");
  }

  let resultado: "eliminada" | "conservada" | "fallida";

  try {
    const huella = typeof datos.huella_fotografia === "string" &&
        /^[0-9a-f]{64}$/.test(datos.huella_fotografia)
      ? datos.huella_fotografia
      : null;

    resultado = huella === null
      ? "conservada"
      : await dependencias.eliminar(datos.public_id, huella);
  } catch {
    resultado = "fallida";
  }

  const finalizacion = await dependencias.rpc(
    "finalizar_limpieza_fotografica",
    {
      p_id_limpieza: datos.id_limpieza,
      p_token: datos.token_procesamiento,
      p_resultado: resultado,
    },
  );

  if (finalizacion.error) {
    throw new Error("No se pudo registrar la limpieza.");
  }

  const confirmado = finalizacion.data as
    | Record<string, unknown>
    | null;

  if (
    confirmado?.id_limpieza !== datos.id_limpieza ||
    confirmado?.estado !== resultado
  ) {
    throw new Error("Resultado de limpieza inconsistente.");
  }

  return resultado;
}
