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
  idAnimal === "d2717764-cd29-4057-8cb5-39cb41c0d9eb",
  "Animal de prueba incorrecto",
);

afirmar(
  idSolicitud === "de029fe9-8dcf-46e2-80aa-c0886751709b",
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

let codigoFalloPersistencia = "";
let mensajeFalloPersistencia = "";
let finalizacionFallidaCorrecta = false;
let rpcPreviasCorrectas = true;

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
          "Animal Recuperacion corregido" &&
        entrada.solicitud.datos?.especie === "Perro" &&
        entrada.solicitud.datos?.raza === null &&
        entrada.solicitud.datos?.sexo === "Macho" &&
        entrada.solicitud.datos?.caracteristicas_fisicas ===
          "Caracteristicas recuperadas 07E" &&
        entrada.solicitud.datos?.observaciones ===
          "Observaciones recuperadas 07E",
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

          if (
            nombre === "confirmar_correccion_animal_persistida" &&
            autenticaciones === 1
          ) {
            codigoFalloPersistencia = "P0001";
            mensajeFalloPersistencia = "FALLO_SIMULADO_RECUPERACION";

            return {
              data: null,
              error: {
                code: codigoFalloPersistencia,
                message: mensajeFalloPersistencia,
              },
            };
          }

          const { data, error } = await servidor.rpc(
            nombre,
            parametros,
          );

          console.log(
            "RPC:",
            nombre,
            error ? `ERROR ${error.code}` : "OK",
          );

          if (nombre === "confirmar_correccion_animal_persistida") {
            codigoFalloPersistencia = error?.code ?? "";
            mensajeFalloPersistencia = error?.message ?? "";
          } else if (nombre === "finalizar_solicitud_correccion_fallida") {
            finalizacionFallidaCorrecta = error === null &&
              parametros.p_codigo_error === "ERROR_POSTGRESQL" &&
              parametros.p_cancelar === false;
          } else if (error !== null) {
            rpcPreviasCorrectas = false;
          }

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
    nombre: "Animal Recuperacion corregido",
    especie: "Perro",
    raza: null,
    sexo: "Macho",
    caracteristicas_fisicas: "Caracteristicas recuperadas 07E",
    observaciones: "Observaciones recuperadas 07E",
  },
  motivo: "Correccion combinada de recuperacion 07E",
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

console.log("=== RECUPERACION COMBINADA ===");

const primerIntento = await controlador(crearPeticion());
const primerResultado = await primerIntento.json();

afirmar(
  primerIntento.status === 502 &&
    primerResultado.correcto === false &&
    primerResultado.codigo === "ERROR_POSTGRESQL",
  "El primer intento debia fallar",
);

afirmar(
  codigoFalloPersistencia === "P0001" &&
    mensajeFalloPersistencia === "FALLO_SIMULADO_RECUPERACION",
  "No se produjo el fallo simulado esperado",
);

afirmar(
  finalizacionFallidaCorrecta && rpcPreviasCorrectas,
  "Gestion incorrecta del fallo",
);

afirmar(
  huellaValidada === huellaEsperada,
  "Huella incorrecta",
);

const publicId = obtenerPublicId(idAnimal, idSolicitud);

afirmar(
  publicId === `patitas_espoch/animales/${idAnimal}/${idSolicitud}`,
  "Public ID incorrecto",
);

const primeraEstadistica = simulador.obtenerEstadisticas();

afirmar(
  primeraEstadistica.subidas === 1 &&
    primeraEstadistica.consultas === 0 &&
    primeraEstadistica.descargas === 1 &&
    simulador.cantidadRecursos() === 1,
  "Estado fotografico inicial incorrecto",
);

console.log("[OK] Primer intento fallido.");
console.log("Estadisticas iniciales:", primeraEstadistica);

const segundoIntento = await controlador(crearPeticion());
const segundoResultado = await segundoIntento.json();

afirmar(
  segundoIntento.status === 200 &&
    segundoResultado.correcto === true &&
    segundoResultado.estado === "completada" &&
    segundoResultado.id_animal === idAnimal &&
    segundoResultado.id_solicitud === idSolicitud &&
    segundoResultado.id_fotografia === idSolicitud &&
    segundoResultado.version_anterior === 1 &&
    segundoResultado.version_resultante === 3 &&
    segundoResultado.requiere_verificacion === true,
  "Recuperacion combinada incorrecta",
);

const segundaEstadistica = simulador.obtenerEstadisticas();

afirmar(
  segundaEstadistica.subidas === 1 &&
    segundaEstadistica.consultas === 1 &&
    segundaEstadistica.descargas === 2 &&
    segundaEstadistica.conflictos === 0 &&
    segundaEstadistica.rechazadas === 0 &&
    simulador.cantidadRecursos() === 1,
  "La fotografia no fue recuperada correctamente",
);

console.log("[OK] Segundo intento completado.");
console.log("[OK] Fotografia recuperada sin duplicacion.");
console.log("Resultado:", segundoResultado);
console.log("Estadisticas:", segundaEstadistica);

const tercerIntento = await controlador(crearPeticion());
const tercerResultado = await tercerIntento.json();

afirmar(
  tercerIntento.status === 200 &&
    JSON.stringify(tercerResultado) ===
      JSON.stringify(segundoResultado),
  "Resultado idempotente incorrecto",
);

afirmar(
  JSON.stringify(simulador.obtenerEstadisticas()) ===
    JSON.stringify(segundaEstadistica),
  "El tercer intento modifico los recursos fotograficos",
);

afirmar(
  autenticaciones === 3,
  "Numero incorrecto de autenticaciones",
);

afirmar(
  JSON.stringify(llamadasRpc) === JSON.stringify([
    "iniciar_correccion_animal_con_contenido",
    "confirmar_fotografia_correccion_animal",
    "confirmar_correccion_animal_persistida",
    "finalizar_solicitud_correccion_fallida",
    "iniciar_correccion_animal_con_contenido",
    "confirmar_fotografia_correccion_animal",
    "confirmar_correccion_animal_persistida",
    "iniciar_correccion_animal_con_contenido",
  ]),
  "Secuencia RPC incorrecta",
);

console.log("[OK] Tercer intento idempotente.");
console.log("[OK] Secuencia RPC correcta.");
console.log("[OK] Recuperacion combinada ejecutada.");
console.log("[PENDIENTE] Verificacion final en PostgreSQL.");
