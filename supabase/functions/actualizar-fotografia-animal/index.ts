import { createClient } from "npm:@supabase/supabase-js@2";

import {
  construirPublicId,
  LIMITE_FOTO,
  tipoFotografia,
  validarSolicitudFotografia,
  validarUrlFotografia,
} from "./validacion.mjs";

const LIMITE_SOLICITUD = LIMITE_FOTO + 32768;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

class ErrorSolicitud extends Error {
  estado: number;

  constructor(mensaje: string, estado = 400) {
    super(mensaje);
    this.estado = estado;
  }
}

function responder(
  datos: Record<string, unknown>,
  estado = 200,
): Response {
  return new Response(JSON.stringify(datos), {
    status: estado,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
  });
}

function variable(nombre: string): string {
  const valor = Deno.env.get(nombre)?.trim();

  if (!valor) {
    throw new Error("Configuración del servidor incompleta.");
  }

  return valor;
}

async function leerSolicitud(
  solicitud: Request,
): Promise<FormData> {
  const longitud = solicitud.headers.get("content-length");

  if (
    longitud !== null &&
    Number(longitud) > LIMITE_SOLICITUD
  ) {
    throw new ErrorSolicitud(
      "La fotografía supera el tamaño permitido.",
      413,
    );
  }

  const tipo = solicitud.headers.get("content-type") ?? "";

  if (!tipo.toLowerCase().startsWith("multipart/form-data;")) {
    throw new ErrorSolicitud(
      "Formato de solicitud no permitido.",
      415,
    );
  }

  const lector = solicitud.body?.getReader();

  if (!lector) {
    throw new ErrorSolicitud("Solicitud vacía.");
  }

  const fragmentos: Uint8Array[] = [];
  let total = 0;

  try {
    while (true) {
      const { done, value } = await lector.read();

      if (done) break;

      total += value.byteLength;

      if (total > LIMITE_SOLICITUD) {
        await lector.cancel();

        throw new ErrorSolicitud(
          "La solicitud supera el tamaño permitido.",
          413,
        );
      }

      fragmentos.push(value);
    }
  } finally {
    lector.releaseLock();
  }

  const bytes = new Uint8Array(total);
  let posicion = 0;

  for (const fragmento of fragmentos) {
    bytes.set(fragmento, posicion);
    posicion += fragmento.byteLength;
  }

  try {
    return await new Response(bytes, {
      headers: {
        "Content-Type": tipo,
      },
    }).formData();
  } catch {
    throw new ErrorSolicitud(
      "No se pudo interpretar la solicitud.",
    );
  }
}

async function firma(
  parametros: Record<string, string>,
  secreto: string,
): Promise<string> {
  const contenido = Object.keys(parametros)
    .sort()
    .map((clave) => `${clave}=${parametros[clave]}`)
    .join("&") + secreto;

  const hash = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(contenido),
  );

  return Array.from(new Uint8Array(hash))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

async function subirFotografia(
  fotografia: File,
  tipoMime: string,
  publicId: string,
): Promise<string> {
  const nube = variable("CLOUDINARY_CLOUD_NAME");
  const apiKey = variable("CLOUDINARY_API_KEY");
  const apiSecret = variable("CLOUDINARY_API_SECRET");

  if (!/^[A-Za-z0-9_-]+$/.test(nube)) {
    throw new Error("Configuración de Cloudinary inválida.");
  }

  const parametros = {
    overwrite: "false",
    public_id: publicId,
    timestamp: Math.floor(Date.now() / 1000).toString(),
  };

  const signature = await firma(parametros, apiSecret);

  const formulario = new FormData();

  formulario.append(
    "file",
    new Blob(
      [await fotografia.arrayBuffer()],
      { type: tipoMime },
    ),
    "fotografia",
  );

  formulario.append("api_key", apiKey);
  formulario.append("signature", signature);

  for (const [clave, valor] of Object.entries(parametros)) {
    formulario.append(clave, valor);
  }

  const respuesta = await fetch(
    `https://api.cloudinary.com/v1_1/${nube}/image/upload`,
    {
      method: "POST",
      body: formulario,
      signal: AbortSignal.timeout(30000),
    },
  );

  const datos = await respuesta.json();

  if (!respuesta.ok) {
    if (respuesta.status === 409) {
      throw new ErrorSolicitud(
        "Ya existe una fotografía con este identificador.",
        409,
      );
    }

    throw new ErrorSolicitud(
      "No se pudo almacenar la fotografía.",
      502,
    );
  }

  // No aceptar una imagen anterior como una subida nueva.
  if (datos.existing === true) {
    throw new ErrorSolicitud(
      "El identificador de fotografía ya fue utilizado.",
      409,
    );
  }

  return validarUrlFotografia(
    datos,
    publicId,
    nube,
  );
}

Deno.serve(async (solicitud: Request) => {
  if (solicitud.method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: corsHeaders,
    });
  }

  if (solicitud.method !== "POST") {
    return responder(
      { error: "Método no permitido." },
      405,
    );
  }

  try {
    const autorizacion = solicitud.headers.get("Authorization") ?? "";

    const coincidencia = autorizacion.match(/^Bearer\s+(\S+)$/i);

    if (!coincidencia) {
      throw new ErrorSolicitud(
        "Debes iniciar sesión.",
        401,
      );
    }

    const token = coincidencia[1];

    const supabaseUrl = variable("SUPABASE_URL");

    const servidor = createClient(
      supabaseUrl,
      variable("SUPABASE_SERVICE_ROLE_KEY"),
      {
        auth: {
          persistSession: false,
          autoRefreshToken: false,
        },
      },
    );

    // Obtener la identidad desde Supabase.
    // Nunca aceptar el usuario enviado por Flutter.

    const {
      data: sesion,
      error: errorSesion,
    } = await servidor.auth.getUser(token);

    if (errorSesion || !sesion.user) {
      throw new ErrorSolicitud(
        "La sesión no es válida.",
        401,
      );
    }

    const idUsuario = sesion.user.id;

    const {
      data: perfil,
      error: errorPerfil,
    } = await servidor
      .from("perfiles_usuario")
      .select("id_usuario,id_rol,activo")
      .eq("id_usuario", idUsuario)
      .maybeSingle();

    if (errorPerfil) {
      throw new Error("No se pudo consultar el perfil.");
    }

    if (
      !perfil ||
      perfil.activo !== true ||
      ![2, 3].includes(Number(perfil.id_rol))
    ) {
      throw new ErrorSolicitud(
        "No tienes permisos para modificar fotografías.",
        403,
      );
    }

    const formulario = await leerSolicitud(solicitud);

    const campos = Array.from(formulario.keys());

    if (
      campos.length !== 2 ||
      formulario.getAll("datos").length !== 1 ||
      formulario.getAll("fotografia").length !== 1
    ) {
      throw new ErrorSolicitud(
        "La solicitud contiene campos no permitidos.",
      );
    }

    const datosFormulario = formulario.get("datos");
    const fotografia = formulario.get("fotografia");

    if (typeof datosFormulario !== "string") {
      throw new ErrorSolicitud(
        "No se recibieron los datos de la fotografía.",
      );
    }

    if (!(fotografia instanceof File)) {
      throw new ErrorSolicitud(
        "Selecciona una fotografía.",
      );
    }

    let datos;
    let tipoMime: string;

    try {
      datos = validarSolicitudFotografia(
        JSON.parse(datosFormulario),
      );

      tipoMime = tipoFotografia(
        new Uint8Array(
          await fotografia.arrayBuffer(),
        ),
      );
    } catch (error) {
      throw new ErrorSolicitud(
        error instanceof Error ? error.message : "Datos no válidos.",
      );
    }

    const publicId = construirPublicId(
      datos.id_animal,
      datos.id_fotografia,
    );

    // Comprobar la disponibilidad de la ficha.

    const {
      data: animal,
      error: errorAnimal,
    } = await servidor
      .from("animales")
      .select(
        "id_animal,activo,eliminado,revision_administrativa,revision_asignada_a,version_ficha",
      )
      .eq("id_animal", datos.id_animal)
      .maybeSingle();

    if (errorAnimal) {
      throw new Error(
        "No se pudo consultar la ficha.",
      );
    }

    if (
      !animal ||
      animal.activo !== true ||
      animal.eliminado === true
    ) {
      throw new ErrorSolicitud(
        "La ficha no está disponible.",
        403,
      );
    }

    // Recuperar operaciones previamente confirmadas.

    const {
      data: existente,
      error: errorExistente,
    } = await servidor
      .from("fotografias")
      .select(
        "id_fotografia,id_animal,id_avistamiento,subida_por,url_fotografia,public_id_cloudinary",
      )
      .eq("id_fotografia", datos.id_fotografia)
      .maybeSingle();

    if (errorExistente) {
      throw new Error(
        "No se pudo comprobar la fotografía.",
      );
    }

    if (existente) {
      if (
        existente.id_animal !== datos.id_animal ||
        existente.subida_por !== idUsuario ||
        existente.id_avistamiento !== null ||
        existente.public_id_cloudinary !== publicId
      ) {
        throw new ErrorSolicitud(
          "El identificador de fotografía ya fue utilizado.",
          409,
        );
      }

      const {
        data: confirmacion,
        error: errorConfirmacion,
      } = await servidor.rpc(
        "actualizar_fotografia_ficha_animal",
        {
          p_usuario: idUsuario,
          p_id_animal: datos.id_animal,
          p_version_esperada: datos.version_esperada,
          p_id_fotografia: datos.id_fotografia,
          p_url_fotografia: existente.url_fotografia,
          p_public_id: publicId,
          p_motivo: datos.motivo,
        },
      );

      if (
        errorConfirmacion ||
        confirmacion !== datos.id_fotografia
      ) {
        throw new ErrorSolicitud(
          "No se pudo confirmar la operación anterior.",
          409,
        );
      }

      return responder({
        correcto: true,
        id_animal: datos.id_animal,
        id_fotografia: datos.id_fotografia,
        url_fotografia: existente.url_fotografia,
        reintento: true,
      });
    }

    // Validaciones previas a cualquier subida externa.

    if (
      ![
        "pendiente",
        "en_revision",
        "devuelta",
      ].includes(animal.revision_administrativa)
    ) {
      throw new ErrorSolicitud(
        "El estado de la ficha no permite cambiar la fotografía.",
        409,
      );
    }

    if (
      animal.revision_asignada_a !== idUsuario
    ) {
      throw new ErrorSolicitud(
        "Debes ser el responsable de la revisión.",
        403,
      );
    }

    if (
      Number(animal.version_ficha) !==
        datos.version_esperada
    ) {
      throw new ErrorSolicitud(
        "La ficha cambió. Actualízala antes de continuar.",
        409,
      );
    }

    // Bloquear servicios externos por defecto.
    // Esta variable no debe habilitarse en el entorno local.

    if (
      Deno.env.get("HABILITAR_CLOUDINARY") !== "true"
    ) {
      throw new ErrorSolicitud(
        "El almacenamiento externo está deshabilitado.",
        503,
      );
    }

    const hostSupabase = new URL(supabaseUrl).hostname;

    if (
      !hostSupabase.endsWith(".supabase.co") ||
      new URL(supabaseUrl).protocol !== "https:"
    ) {
      throw new ErrorSolicitud(
        "Las subidas externas no están permitidas en el entorno local.",
        503,
      );
    }

    const urlFotografia = await subirFotografia(
      fotografia,
      tipoMime,
      publicId,
    );

    // La RPC vuelve a validar los permisos y la versión
    // dentro de una transacción con bloqueo de la ficha.

    const {
      data: resultado,
      error: errorActualizacion,
    } = await servidor.rpc(
      "actualizar_fotografia_ficha_animal",
      {
        p_usuario: idUsuario,
        p_id_animal: datos.id_animal,
        p_version_esperada: datos.version_esperada,
        p_id_fotografia: datos.id_fotografia,
        p_url_fotografia: urlFotografia,
        p_public_id: publicId,
        p_motivo: datos.motivo,
      },
    );

    if (errorActualizacion) {
      console.error(
        "Error al confirmar fotografía:",
        datos.id_fotografia,
        errorActualizacion.code,
      );

      const codigo = errorActualizacion.code;

      if (codigo === "42501") {
        throw new ErrorSolicitud(
          "Los permisos o la disponibilidad de la ficha cambiaron.",
          403,
        );
      }

      if (
        [
          "40001",
          "40P01",
          "55P03",
          "55000",
          "22023",
          "P0001",
        ].includes(codigo)
      ) {
        throw new ErrorSolicitud(
          "La ficha cambió durante la operación. Actualízala.",
          409,
        );
      }

      throw new ErrorSolicitud(
        "No se pudo confirmar la sustitución.",
        502,
      );
    }

    if (resultado !== datos.id_fotografia) {
      throw new ErrorSolicitud(
        "No se pudo verificar el resultado de la operación.",
        502,
      );
    }

    return responder({
      correcto: true,
      id_animal: datos.id_animal,
      id_fotografia: datos.id_fotografia,
      url_fotografia: urlFotografia,
      reintento: false,
    });
  } catch (error) {
    if (error instanceof ErrorSolicitud) {
      return responder(
        { error: error.message },
        error.estado,
      );
    }

    console.error(
      "Error interno de actualización de fotografía.",
      error instanceof Error ? error.name : "Desconocido",
    );

    return responder(
      {
        error: "No se pudo completar la actualización de la fotografía.",
      },
      500,
    );
  }
});
