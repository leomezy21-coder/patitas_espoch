import type {
  ConfiguracionCloudinary,
  TransporteHttp,
} from "../../functions/corregir-ficha-animal/cloudinary.ts";

import { createHash } from "node:crypto";

interface RecursoSimulado {
  public_id: string;
  secure_url: string;
  format: string;
  bytes: number;
  width: number;
  height: number;
  contenido: Uint8Array<ArrayBuffer>;
}

export function crearCloudinarySimulado() {
  // Configuracion ficticia, utilizada exclusivamente en pruebas.
  const config: ConfiguracionCloudinary = {
    habilitado: true,
    supabaseUrl: "https://integracion-prueba.supabase.co",
    nube: "prueba",
    clave: "clave_ficticia",
    secreto: "secreto_ficticio",
  };

  const recursos = new Map<string, RecursoSimulado>();

  const estadisticas = {
    subidas: 0,
    consultas: 0,
    descargas: 0,
    conflictos: 0,
    rechazadas: 0,
  };

  const urlSubida =
    `https://api.cloudinary.com/v1_1/${config.nube}/image/upload`;

  const prefijoConsulta =
    `https://api.cloudinary.com/v1_1/${config.nube}/resources/image/upload/`;

  function respuesta(
    estado: number,
    datos: Record<string, unknown>,
  ): Response {
    return new Response(JSON.stringify(datos), {
      status: estado,
      headers: {
        "Content-Type": "application/json",
      },
    });
  }

  function metadatos(recurso: RecursoSimulado) {
    return {
      public_id: recurso.public_id,
      secure_url: recurso.secure_url,
      format: recurso.format,
      bytes: recurso.bytes,
      width: recurso.width,
      height: recurso.height,
    };
  }

  const transporte: TransporteHttp = async (
    entrada,
    opciones,
  ) => {
    const peticion = new Request(entrada, opciones);
    const url = peticion.url;
    const metodo = peticion.method;

    if (metodo === "POST" && url === urlSubida) {
      estadisticas.subidas++;

      const formulario = await peticion.formData();

      const publicId = formulario.get("public_id");
      const archivo = formulario.get("file");

      if (
        typeof publicId !== "string" ||
        !(archivo instanceof File) ||
        formulario.get("overwrite") !== "false" ||
        formulario.get("api_key") !== config.clave
      ) {
        estadisticas.rechazadas++;

        return respuesta(400, {
          error: "Formulario simulado invalido",
        });
      }

      const parametros: Record<string, string> = {};

      for (const [clave, valor] of formulario.entries()) {
        if (
          !["file", "api_key", "signature"].includes(clave) &&
          typeof valor === "string"
        ) {
          parametros[clave] = valor;
        }
      }

      const contenidoFirma = Object.keys(parametros)
        .sort()
        .map((clave) => `${clave}=${parametros[clave]}`)
        .join("&") + config.secreto;

      const firmaEsperada = createHash("sha256")
        .update(contenidoFirma, "utf8")
        .digest("hex");

      if (formulario.get("signature") !== firmaEsperada) {
        estadisticas.rechazadas++;

        return respuesta(401, {
          error: "Firma simulada incorrecta",
        });
      }

      if (recursos.has(publicId)) {
        estadisticas.conflictos++;

        return respuesta(409, {
          error: "El recurso ya existe",
        });
      }

      const contenido = new Uint8Array(
        await archivo.arrayBuffer(),
      );

      const formato = archivo.type === "image/png"
        ? "png"
        : archivo.type === "image/webp"
        ? "webp"
        : archivo.type === "image/jpeg"
        ? "jpg"
        : null;

      if (!formato || contenido.length === 0) {
        estadisticas.rechazadas++;

        return respuesta(400, {
          error: "Archivo simulado invalido",
        });
      }

      const recurso: RecursoSimulado = {
        public_id: publicId,
        secure_url:
          `https://res.cloudinary.com/${config.nube}/image/upload/v1234567890/${publicId}.${formato}`,
        format: formato,
        bytes: contenido.length,
        width: 1,
        height: 1,
        contenido,
      };

      recursos.set(publicId, recurso);

      return respuesta(200, metadatos(recurso));
    }

    if (metodo === "GET" && url.startsWith(prefijoConsulta)) {
      estadisticas.consultas++;

      const autorizacion = "Basic " +
        btoa(`${config.clave}:${config.secreto}`);

      if (peticion.headers.get("Authorization") !== autorizacion) {
        estadisticas.rechazadas++;

        return respuesta(401, {
          error: "Autorizacion simulada incorrecta",
        });
      }

      const publicId = decodeURIComponent(
        url.slice(prefijoConsulta.length),
      );

      const recurso = recursos.get(publicId);

      return recurso ? respuesta(200, metadatos(recurso)) : respuesta(404, {
        error: "Recurso inexistente",
      });
    }

    if (metodo === "GET") {
      for (const recurso of recursos.values()) {
        if (recurso.secure_url === url) {
          estadisticas.descargas++;

          return new Response(recurso.contenido.slice(), {
            status: 200,
            headers: {
              "Content-Length": String(recurso.bytes),
              "Content-Type": recurso.format === "jpg"
                ? "image/jpeg"
                : `image/${recurso.format}`,
            },
          });
        }
      }
    }

    estadisticas.rechazadas++;

    throw new Error(
      "Operacion HTTP no permitida en el simulador.",
    );
  };

  return {
    config,
    transporte,
    obtenerEstadisticas: () => ({ ...estadisticas }),
    cantidadRecursos: () => recursos.size,
  };
}
