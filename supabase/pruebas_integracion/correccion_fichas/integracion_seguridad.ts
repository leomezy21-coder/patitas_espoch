import { createClient } from "npm:@supabase/supabase-js@2";

import { crearControlador } from "../../functions/corregir-ficha-animal/controlador.ts";

import { procesarCorreccion } from "../../functions/corregir-ficha-animal/procesamiento.ts";

import {
  ErrorSolicitud,
  type SolicitudCorreccion,
} from "../../functions/corregir-ficha-animal/tipos.ts";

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

const idUsuarioGeneral = "ffebc3a1-0100-4fc1-83af-01b455d292c9";

const idAnimal = "c7fa8d74-8f5c-49e4-b885-e1d56638118f";

const idSolicitudExistente = "47764906-b547-4a9d-856a-1f913cf1480f";

afirmar(
  idUsuario === "7b3c5443-abe1-4197-84fb-a3f8d11a111f",
  "Usuario de prueba incorrecto",
);

const servidor = createClient(url, clave, {
  auth: {
    persistSession: false,
    autoRefreshToken: false,
    detectSessionInUrl: false,
  },
});

const INICIAR = "iniciar_correccion_animal_con_contenido";

let llamadas: string[] = [];
let codigoSql = "";
let mensajeSql = "";
let autenticaciones = 0;
let operacionesFotograficas = 0;
let simularIdentidadRpc = false;

const controlador = crearControlador({
  autenticar: async (tokenRecibido) => {
    const { data, error } = await servidor.auth.getUser(
      tokenRecibido,
    );

    if (error || !data.user) {
      throw new ErrorSolicitud(
        "La sesion no es valida.",
        401,
      );
    }

    afirmar(
      data.user.id === idUsuario,
      "Identidad inesperada",
    );

    const { data: perfil, error: errorPerfil } = await servidor
      .from("perfiles_usuario")
      .select("id_usuario,id_rol,activo")
      .eq("id_usuario", data.user.id)
      .maybeSingle();

    afirmar(
      !errorPerfil &&
        perfil !== null &&
        perfil.id_usuario === idUsuario &&
        perfil.activo === true &&
        Number(perfil.id_rol) === 2,
      "Perfil de prueba incorrecto",
    );

    autenticaciones++;

    return data.user.id;
  },

  procesar: async (usuario, entrada) => {
    afirmar(
      usuario === idUsuario,
      "Usuario incorrecto",
    );

    return await procesarCorreccion(
      usuario,
      entrada,
      {
        rpc: async (nombre, parametros) => {
          llamadas.push(nombre);

          afirmar(
            nombre === INICIAR,
            "RPC adicional inesperada",
          );

          afirmar(
            parametros.p_usuario === idUsuario,
            "Identidad original incorrecta",
          );

          const parametrosRpc = simularIdentidadRpc
            ? {
              ...parametros,
              p_usuario: idUsuarioGeneral,
            }
            : parametros;

          const { data, error } = await servidor.rpc(
            nombre,
            parametrosRpc,
          );

          codigoSql = error?.code ?? "";
          mensajeSql = error?.message ?? "";

          console.log(
            "RPC:",
            nombre,
            codigoSql || "OK",
          );

          return { data, error };
        },

        subirFotografia: () => {
          operacionesFotograficas++;

          throw new Error(
            "No debe realizarse ninguna subida",
          );
        },

        recuperarFotografia: () => {
          operacionesFotograficas++;

          throw new Error(
            "No debe recuperarse ninguna fotografia",
          );
        },
      },
    );
  },
});

function crearSolicitud(
  version: number,
  idSolicitud = crypto.randomUUID(),
): SolicitudCorreccion {
  return {
    id_solicitud: idSolicitud,
    id_animal: idAnimal,
    version_esperada: version,
    corregir_datos: true,
    corregir_fotografia: false,
    datos: {
      nombre: "Animal temporal seguridad 07E",
      especie: "Perro",
      raza: null,
      sexo: "Macho",
      caracteristicas_fisicas: "Caracteristicas temporales seguridad",
      observaciones: null,
    },
    motivo: "Prueba integrada de seguridad 07E",
  };
}

async function comprobar(
  nombre: string,
  solicitud: SolicitudCorreccion,
  sqlEsperado: string,
  mensajeSqlEsperado: string,
  httpEsperado: number,
  codigoEsperado: string,
  mensajePublicoEsperado: string,
  cambiarIdentidad = false,
): Promise<void> {
  llamadas = [];
  codigoSql = "";
  mensajeSql = "";
  simularIdentidadRpc = cambiarIdentidad;

  const formulario = new FormData();

  formulario.append(
    "datos",
    JSON.stringify(solicitud),
  );

  const peticion = new Request(
    `${url}/functions/v1/corregir-ficha-animal`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${token}`,
      },
      body: formulario,
    },
  );

  const respuesta = await controlador(peticion);
  const resultado = await respuesta.json();

  console.log("Escenario:", nombre);
  console.log("SQLSTATE:", codigoSql);
  console.log("Mensaje SQL:", mensajeSql);
  console.log("HTTP:", respuesta.status);
  console.log("Respuesta publica:", resultado);

  afirmar(
    codigoSql === sqlEsperado,
    "SQLSTATE incorrecto",
  );

  afirmar(
    mensajeSql === mensajeSqlEsperado,
    "Mensaje SQL inesperado",
  );

  afirmar(
    respuesta.status === httpEsperado &&
      resultado.correcto === false &&
      resultado.codigo === codigoEsperado &&
      resultado.error === mensajePublicoEsperado,
    "Clasificacion publica incorrecta",
  );

  afirmar(
    JSON.stringify(Object.keys(resultado).sort()) ===
      JSON.stringify(["codigo", "correcto", "error"]),
    "Respuesta publica contiene campos inesperados",
  );

  afirmar(
    llamadas.length === 1 &&
      llamadas[0] === INICIAR,
    "Secuencia RPC incorrecta",
  );

  afirmar(
    operacionesFotograficas === 0,
    "Operacion fotografica inesperada",
  );

  console.log(`[OK] ${nombre}`);
}

await comprobar(
  "I79.1: usuario sin permisos",
  crearSolicitud(2),
  "42501",
  "No tienes permiso para esta operacion.",
  403,
  "PERMISOS_RETIRADOS",
  "La operacion no esta autorizada.",
  true,
);

await comprobar(
  "I79.2: verificacion desactualizada",
  crearSolicitud(2),
  "PT409",
  "Debe realizar una nueva verificacion fisica.",
  409,
  "VERIFICACION_INVALIDA",
  "Debe realizar una nueva verificacion fisica.",
);

await comprobar(
  "I80.1: version desactualizada",
  crearSolicitud(1),
  "PT409",
  "La ficha fue modificada. Actualiza los datos.",
  409,
  "VERSION_DESACTUALIZADA",
  "La ficha o su verificacion ha cambiado.",
);

await comprobar(
  "I80.2: identificador reutilizado",
  crearSolicitud(1, idSolicitudExistente),
  "42501",
  "Identificador de solicitud ya utilizado.",
  409,
  "ERROR_POSTGRESQL",
  "Existe un conflicto con la solicitud de correccion.",
);

afirmar(
  autenticaciones === 4,
  "Cantidad de autenticaciones incorrecta",
);

afirmar(
  operacionesFotograficas === 0,
  "Se realizaron operaciones fotograficas",
);

console.log("[OK] I79: clasificacion de autorizacion.");
console.log("[OK] I80: clasificacion de procesamiento.");
console.log("[OK] Cuatro escenarios integrados superados.");
