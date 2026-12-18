import { createClient } from "npm:@supabase/supabase-js@2";

import { crearControlador } from "./controlador.ts";

import { procesarCorreccion } from "./procesamiento.ts";

import {
  type ConfiguracionCloudinary,
  recuperarFotografia,
  subirORecuperarFotografia,
} from "./cloudinary.ts";

import { ErrorSolicitud } from "./tipos.ts";

function variable(
  nombre: string,
): string {
  const valor = Deno.env.get(nombre)?.trim();

  if (!valor) {
    throw new ErrorSolicitud(
      "Configuracion del servidor incompleta.",
      503,
    );
  }

  return valor;
}

function crearServidor() {
  return createClient(
    variable("SUPABASE_URL"),
    variable("SUPABASE_SERVICE_ROLE_KEY"),
    {
      auth: {
        persistSession: false,
        autoRefreshToken: false,
        detectSessionInUrl: false,
      },
    },
  );
}

function configuracionCloudinary(): ConfiguracionCloudinary {
  return {
    habilitado: Deno.env.get("HABILITAR_CLOUDINARY") === "true",

    supabaseUrl: variable("SUPABASE_URL"),

    nube: Deno.env.get("CLOUDINARY_CLOUD_NAME")?.trim() ?? "",

    clave: Deno.env.get("CLOUDINARY_API_KEY")?.trim() ?? "",

    secreto: Deno.env.get("CLOUDINARY_API_SECRET")?.trim() ?? "",
  };
}

Deno.serve(
  crearControlador({
    autenticar: async (token) => {
      const servidor = crearServidor();

      const {
        data: sesion,
        error: errorSesion,
      } = await servidor.auth.getUser(token);

      if (errorSesion) {
        if (
          errorSesion.status === 400 ||
          errorSesion.status === 401 ||
          errorSesion.status === 403
        ) {
          throw new ErrorSolicitud(
            "La sesion no es valida.",
            401,
          );
        }

        throw new ErrorSolicitud(
          "No se pudo comprobar la sesion.",
          503,
        );
      }

      if (!sesion.user) {
        throw new ErrorSolicitud(
          "La sesion no es valida.",
          401,
        );
      }

      const usuario = sesion.user.id;

      const {
        data: perfil,
        error: errorPerfil,
      } = await servidor
        .from("perfiles_usuario")
        .select("id_usuario,id_rol,activo")
        .eq("id_usuario", usuario)
        .maybeSingle();

      if (errorPerfil) {
        throw new ErrorSolicitud(
          "No se pudo comprobar el perfil.",
          503,
        );
      }

      if (
        !perfil ||
        perfil.id_usuario !== usuario ||
        perfil.activo !== true ||
        ![2, 3].includes(Number(perfil.id_rol))
      ) {
        throw new ErrorSolicitud(
          "No tienes permisos para corregir fichas.",
          403,
        );
      }

      return usuario;
    },

    procesar: async (usuario, entrada) => {
      const servidor = crearServidor();

      return await procesarCorreccion(
        usuario,
        entrada,
        {
          rpc: async (nombre, parametros) => {
            const { data, error } = await servidor.rpc(
              nombre,
              parametros,
            );

            return { data, error };
          },

          subirFotografia: (
            idAnimal,
            idSolicitud,
            fotografia,
          ) =>
            subirORecuperarFotografia(
              configuracionCloudinary(),
              idAnimal,
              idSolicitud,
              fotografia,
            ),

          recuperarFotografia: (
            publicId,
            huella,
          ) =>
            recuperarFotografia(
              configuracionCloudinary(),
              publicId,
              huella,
            ),
        },
      );
    },
  }),
);
