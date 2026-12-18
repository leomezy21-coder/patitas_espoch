import { createClient } from "npm:@supabase/supabase-js@2";
import { createHash } from "node:crypto";

import { crearControlador } from "../../functions/corregir-ficha-animal/controlador.ts";

import { procesarCorreccion } from "../../functions/corregir-ficha-animal/procesamiento.ts";

import {
  obtenerPublicId,
  recuperarFotografia,
  subirORecuperarFotografia,
} from "../../functions/corregir-ficha-animal/cloudinary.ts";

import { ErrorSolicitud } from "../../functions/corregir-ficha-animal/tipos.ts";

import { crearCloudinarySimulado } from "./cloudinary_simulado.ts";

function afirmar(
  condicion: boolean,
  mensaje: string,
): void {
  if (!condicion) {
    throw new Error(mensaje);
  }
}

function variable(nombre: string): string {
  const valor = Deno.env.get(nombre)?.trim();

  if (!valor) {
    throw new Error(`Variable requerida: ${nombre}`);
  }

  return valor;
}

const url = variable("PATITAS_PRUEBA_URL");

afirmar(
  url === "http://127.0.0.1:54321",
  "Solo se permite Supabase local",
);

const clave = variable("PATITAS_PRUEBA_SERVICE_KEY");
const token = variable("PATITAS_PRUEBA_TOKEN");
const idUsuario = variable("PATITAS_PRUEBA_USUARIO");
const idAnimal = variable("PATITAS_PRUEBA_ANIMAL");
const idSolicitud = variable("PATITAS_PRUEBA_SOLICITUD");

afirmar(
  idAnimal === "e32080e3-9a44-4c6b-ba4d-9851988c4c3c",
  "Animal de prueba incorrecto",
);

afirmar(
  idSolicitud === "aae7c573-40f0-4164-b092-28d2291c4a03",
  "Solicitud de prueba incorrecta",
);

afirmar(
  idUsuario === "7b3c5443-abe1-4197-84fb-a3f8d11a111f",
  "Usuario de prueba incorrecto",
);

function crearServidor() {
  return createClient(url, clave, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
  });
}

const simulador = crearCloudinarySimulado();

const llamadasRpc: string[] = [];

let autenticaciones = 0;
let huellaValidada = "";

const bytes = Uint8Array.from(
  atob(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aWZkAAAAASUVORK5CYII=",
  ),
  (caracter) => caracter.charCodeAt(0),
);

const huellaEsperada = createHash("sha256")
  .update(bytes)
  .digest("hex");

const controlador = crearControlador({
  autenticar: async (tokenRecibido) => {
    const servidor = crearServidor();

    const {
      data: sesion,
      error: errorSesion,
    } = await servidor.auth.getUser(tokenRecibido);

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
      ![2, 3].includes(Number(perfil.id_rol)) ||
      usuario !== idUsuario
    ) {
      throw new ErrorSolicitud(
        "No tienes permisos para corregir fichas.",
        403,
      );
    }

    autenticaciones++;

    return usuario;
  },

  procesar: async (usuario, entrada) => {
    afirmar(
      usuario === idUsuario,
      "Identidad inesperada",
    );

    afirmar(
      entrada.solicitud.id_animal === idAnimal &&
        entrada.solicitud.id_solicitud === idSolicitud &&
        entrada.solicitud.version_esperada === 1 &&
        entrada.solicitud.corregir_datos === true &&
        entrada.solicitud.corregir_fotografia === true &&
        entrada.solicitud.datos !== null,
      "Solicitud validada incorrecta",
    );

    afirmar(
      entrada.fotografia !== null,
      "Fotografia no validada",
    );

    afirmar(
      entrada.solicitud.datos?.nombre ===
          "Animal Integracion Combinada corregido" &&
        entrada.solicitud.datos?.especie === "Perro" &&
        entrada.solicitud.datos?.raza === null &&
        entrada.solicitud.datos?.sexo === "Macho" &&
        entrada.solicitud.datos?.caracteristicas_fisicas ===
          "Caracteristicas combinadas corregidas" &&
        entrada.solicitud.datos?.observaciones ===
          "Observaciones combinadas corregidas",
      "Datos combinados incorrectos",
    );

    huellaValidada = entrada.fotografia!.huella;

    afirmar(
      huellaValidada === huellaEsperada,
      "Huella fotografica incorrecta",
    );

    const servidor = crearServidor();

    return await procesarCorreccion(
      usuario,
      entrada,
      {
        rpc: async (nombre, parametros) => {
          llamadasRpc.push(nombre);

          const { data, error } = await servidor.rpc(
            nombre,
            parametros,
          );

          console.log(
            "RPC:",
            nombre,
            error ? `ERROR ${error.code}` : "OK",
          );

          return { data, error };
        },

        subirFotografia: (
          animal,
          solicitud,
          fotografia,
        ) =>
          subirORecuperarFotografia(
            simulador.config,
            animal,
            solicitud,
            fotografia,
            simulador.transporte,
          ),

        recuperarFotografia: (
          publicId,
          huella,
        ) =>
          recuperarFotografia(
            simulador.config,
            publicId,
            huella,
            simulador.transporte,
          ),
      },
    );
  },
});

const solicitud = {
  id_solicitud: idSolicitud,
  id_animal: idAnimal,
  version_esperada: 1,
  corregir_datos: true,
  corregir_fotografia: true,
  datos: {
    nombre: "Animal Integracion Combinada corregido",
    especie: "Perro",
    raza: null,
    sexo: "Macho",
    caracteristicas_fisicas: "Caracteristicas combinadas corregidas",
    observaciones: "Observaciones combinadas corregidas",
  },
  motivo: "Correccion combinada de integracion 07E",
};

function crearPeticion(): Request {
  const formulario = new FormData();

  formulario.append(
    "datos",
    JSON.stringify(solicitud),
  );

  formulario.append(
    "fotografia",
    new File(
      [bytes],
      "integracion.png",
      { type: "image/png" },
    ),
  );

  return new Request(
    `${url}/functions/v1/corregir-ficha-animal`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
      },
      body: formulario,
    },
  );
}

console.log("=== CORRECCION COMBINADA ===");

const respuesta = await controlador(crearPeticion());
const resultado = await respuesta.json();

console.log("HTTP:", respuesta.status);
console.log("Resultado:", JSON.stringify(resultado));

afirmar(
  respuesta.status === 200 &&
    resultado.correcto === true &&
    resultado.estado === "completada",
  "La correccion combinada no se completo",
);

afirmar(
  resultado.id_animal === idAnimal &&
    resultado.id_solicitud === idSolicitud &&
    resultado.id_fotografia === idSolicitud,
  "Identificadores resultantes incorrectos",
);

afirmar(
  resultado.version_anterior === 1 &&
    resultado.version_resultante === 3 &&
    resultado.requiere_verificacion === true,
  "Versionamiento incorrecto",
);

afirmar(
  autenticaciones === 1,
  "Autenticacion incorrecta",
);

const rpcEsperadas = [
  "iniciar_correccion_animal_con_contenido",
  "confirmar_fotografia_correccion_animal",
  "confirmar_correccion_animal_persistida",
];

afirmar(
  JSON.stringify(llamadasRpc) ===
    JSON.stringify(rpcEsperadas),
  "Secuencia RPC incorrecta",
);

const estadisticas = simulador.obtenerEstadisticas();

afirmar(
  estadisticas.subidas === 1 &&
    estadisticas.descargas === 1 &&
    estadisticas.consultas === 0 &&
    estadisticas.conflictos === 0 &&
    estadisticas.rechazadas === 0 &&
    simulador.cantidadRecursos() === 1,
  "Operaciones fotograficas inesperadas",
);

console.log("[OK] I42: autenticacion real");
console.log("[OK] I43: formulario multipart validado");
console.log("[OK] I44: huella SHA-256 correcta");
console.log("[OK] I45: inicio RPC real");
console.log("[OK] I46: subida simulada");
console.log("[OK] I46: contenido descargado comprobado");
console.log("[OK] I47: confirmacion fotografica");
console.log("[OK] I48: guardado transaccional");

console.log("Huella:", huellaValidada);
console.log(
  "Public ID esperado:",
  obtenerPublicId(idAnimal, idSolicitud),
);
console.log("Estadisticas:", JSON.stringify(estadisticas));

console.log("=== REINTENTO IDEMPOTENTE ===");

const segundaRespuesta = await controlador(crearPeticion());
const segundoResultado = await segundaRespuesta.json();

console.log("HTTP reintento:", segundaRespuesta.status);
console.log(
  "Resultado reintento:",
  JSON.stringify(segundoResultado),
);

afirmar(
  segundaRespuesta.status === 200 &&
    JSON.stringify(resultado) ===
      JSON.stringify(segundoResultado),
  "Resultado idempotente incorrecto",
);

afirmar(
  JSON.stringify(estadisticas) ===
    JSON.stringify(simulador.obtenerEstadisticas()),
  "El reintento volvio a procesar la fotografia",
);

afirmar(
  autenticaciones === 2 &&
    llamadasRpc.length === 4 &&
    llamadasRpc[3] ===
      "iniciar_correccion_animal_con_contenido",
  "El reintento ejecuto operaciones inesperadas",
);

console.log("[OK] Reintento sin nueva subida");
console.log("[OK] Resultado original recuperado");
console.log("[OK] Integracion combinada ejecutada");
