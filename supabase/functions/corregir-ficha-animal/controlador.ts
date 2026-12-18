import { leerFormulario, validarFormulario } from "./validacion.ts";

import { ErrorSolicitud, type SolicitudValidada } from "./tipos.ts";

import {
  ErrorProcesamiento,
  type RespuestaProcesamiento,
} from "./procesamiento.ts";

export interface DependenciasControlador {
  autenticar: (
    token: string,
  ) => Promise<string>;

  procesar: (
    usuario: string,
    entrada: SolicitudValidada,
  ) => Promise<RespuestaProcesamiento>;
}

const cabeceras = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Expose-Headers": "Retry-After",
  "Cache-Control": "no-store",
};

function responder(
  datos: object,
  estado = 200,
  adicionales: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(datos), {
    status: estado,
    headers: {
      ...cabeceras,
      ...adicionales,
      "Content-Type": "application/json; charset=utf-8",
    },
  });
}

export function crearControlador(
  dependencias: DependenciasControlador,
): (peticion: Request) => Promise<Response> {
  return async (peticion: Request): Promise<Response> => {
    if (peticion.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: cabeceras,
      });
    }

    if (peticion.method !== "POST") {
      return responder(
        {
          correcto: false,
          error: "Metodo no permitido.",
        },
        405,
        {
          Allow: "POST, OPTIONS",
        },
      );
    }

    try {
      const autorizacion = peticion.headers.get("Authorization") ?? "";

      const coincidencia = autorizacion.match(/^Bearer\s+(\S+)$/i);

      if (!coincidencia) {
        throw new ErrorSolicitud(
          "Debes iniciar sesion.",
          401,
        );
      }

      const usuario = await dependencias.autenticar(
        coincidencia[1],
      );

      if (
        typeof usuario !== "string" ||
        !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
          .test(usuario)
      ) {
        throw new ErrorSolicitud(
          "La sesion no es valida.",
          401,
        );
      }

      const formulario = await leerFormulario(
        peticion,
      );

      const entrada = await validarFormulario(
        formulario,
      );

      const resultado = await dependencias.procesar(
        usuario,
        entrada,
      );

      if (resultado.estado === "ocupada") {
        const segundos = Math.max(
          1,
          Math.ceil(
            (
              Date.parse(resultado.reintentar_despues) -
              Date.now()
            ) / 1000,
          ),
        );

        return responder(
          {
            correcto: false,
            estado: "ocupada",
            id_solicitud: resultado.id_solicitud,
            reintentar_despues: resultado.reintentar_despues,
          },
          409,
          {
            "Retry-After": String(segundos),
          },
        );
      }

      // Construir explicitamente la respuesta publica.
      // No devolver tokens ni huellas internas.

      return responder({
        correcto: true,
        estado: "completada",
        id_solicitud: resultado.id_solicitud,
        id_animal: resultado.id_animal,
        version_anterior: resultado.version_anterior,
        version_resultante: resultado.version_resultante,
        id_fotografia: resultado.id_fotografia,
        requiere_verificacion: resultado.requiere_verificacion,
      });
    } catch (error) {
      if (error instanceof ErrorSolicitud) {
        return responder({
          correcto: false,
          error: error.message,
        }, error.estado);
      }

      if (error instanceof ErrorProcesamiento) {
        return responder({
          correcto: false,
          codigo: error.codigo,
          error: error.message,
        }, error.estado);
      }

      // No exponer excepciones, JWT, credenciales
      // ni respuestas privadas de servicios externos.

      return responder({
        correcto: false,
        codigo: "ERROR_INTERNO",
        error: "No se pudo completar la correccion.",
      }, 500);
    }
  };
}
