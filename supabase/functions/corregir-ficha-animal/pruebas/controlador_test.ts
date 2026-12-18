import {
  crearControlador,
  type DependenciasControlador,
} from "../controlador.ts";

import { ErrorSolicitud } from "../tipos.ts";

import { ErrorProcesamiento } from "../procesamiento.ts";

const usuario = crypto.randomUUID();
const animal = crypto.randomUUID();
const solicitud = crypto.randomUUID();

function afirmar(
  condicion: unknown,
  mensaje = "Validacion incorrecta.",
): asserts condicion {
  if (!condicion) {
    throw new Error(mensaje);
  }
}

function datosBase() {
  return {
    id_solicitud: solicitud,
    id_animal: animal,
    version_esperada: 10,
    corregir_datos: true,
    corregir_fotografia: false,
    datos: {
      nombre: "Animal corregido",
      especie: "Perro",
      raza: null,
      sexo: "Macho",
      caracteristicas_fisicas: "Pelaje oscuro",
      observaciones: null,
    },
    motivo: "Correccion de prueba",
  };
}

function completada() {
  return {
    id_solicitud: solicitud,
    id_animal: animal,
    estado: "completada" as const,
    version_anterior: 10,
    version_resultante: 11,
    id_fotografia: null,
    requiere_verificacion: true,
  };
}

function peticion(
  datos: unknown = datosBase(),
  autorizacion: string | null = "Bearer token-prueba",
): Request {
  const formulario = new FormData();

  formulario.set(
    "datos",
    JSON.stringify(datos),
  );

  const headers = new Headers();

  if (autorizacion !== null) {
    headers.set("Authorization", autorizacion);
  }

  return new Request(
    "http://localhost/corregir-ficha-animal",
    {
      method: "POST",
      headers,
      body: formulario,
    },
  );
}

function entorno(
  cambios: Partial<DependenciasControlador> = {},
) {
  const llamadas: string[] = [];

  const controlador = crearControlador({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    autenticar: async (token) => {
      llamadas.push("autenticar");

      afirmar(token === "token-prueba");

      return usuario;
    },

    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    procesar: async (identidad, entrada) => {
      llamadas.push("procesar");

      afirmar(identidad === usuario);

      afirmar(
        entrada.solicitud.id_solicitud === solicitud,
      );

      return completada();
    },

    ...cambios,
  });

  return {
    controlador,
    llamadas,
  };
}

Deno.test("H01: preflight OPTIONS", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    new Request("http://localhost/prueba", {
      method: "OPTIONS",
    }),
  );

  afirmar(respuesta.status === 204);
  afirmar(e.llamadas.length === 0);

  afirmar(
    respuesta.headers.get(
      "Access-Control-Allow-Origin",
    ) === "*",
  );
});

Deno.test("H02: metodo GET rechazado", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    new Request("http://localhost/prueba"),
  );

  afirmar(respuesta.status === 405);
  afirmar(e.llamadas.length === 0);
});

Deno.test("H03: autorizacion ausente", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    peticion(datosBase(), null),
  );

  afirmar(respuesta.status === 401);
  afirmar(e.llamadas.length === 0);
});

Deno.test("H04: autorizacion incorrecta", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    peticion(datosBase(), "Basic incorrecto"),
  );

  afirmar(respuesta.status === 401);
  afirmar(e.llamadas.length === 0);
});

Deno.test("H05: sesion invalida", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    autenticar: async () => {
      throw new ErrorSolicitud(
        "Sesion invalida.",
        401,
      );
    },
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  afirmar(respuesta.status === 401);
  afirmar(!e.llamadas.includes("procesar"));
});

Deno.test("H06: perfil sin permisos", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    autenticar: async () => {
      throw new ErrorSolicitud(
        "Sin permisos.",
        403,
      );
    },
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  afirmar(respuesta.status === 403);
  afirmar(!e.llamadas.includes("procesar"));
});

Deno.test("H07: servicio de autenticacion no disponible", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    autenticar: async () => {
      throw new ErrorSolicitud(
        "Servicio no disponible.",
        503,
      );
    },
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  afirmar(respuesta.status === 503);
  afirmar(!e.llamadas.includes("procesar"));
});

Deno.test("H08: identidad invalida rechazada", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    autenticar: async () => "incorrecto",
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  afirmar(respuesta.status === 401);
  afirmar(!e.llamadas.includes("procesar"));
});

Deno.test("H09: correccion exitosa", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    peticion(),
  );

  const cuerpo = await respuesta.json();

  afirmar(respuesta.status === 200);
  afirmar(cuerpo.correcto === true);
  afirmar(cuerpo.estado === "completada");
  afirmar(cuerpo.version_resultante === 11);

  afirmar(
    e.llamadas.join(",") ===
      "autenticar,procesar",
  );
});

Deno.test("H10: identidad enviada por cliente rechazada", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    peticion({
      ...datosBase(),
      id_usuario: crypto.randomUUID(),
    }),
  );

  afirmar(respuesta.status === 400);
  afirmar(!e.llamadas.includes("procesar"));
});

Deno.test("H11: solicitud ocupada", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    procesar: async () => ({
      id_solicitud: solicitud,
      estado: "ocupada",
      reintentar_despues: new Date(Date.now() + 60000).toISOString(),
    }),
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  const cuerpo = await respuesta.json();

  afirmar(respuesta.status === 409);
  afirmar(cuerpo.estado === "ocupada");
  afirmar(cuerpo.correcto === false);

  afirmar(
    Number(respuesta.headers.get("Retry-After")) > 0,
  );
});

Deno.test("H12: version desactualizada", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    procesar: async () => {
      throw new ErrorProcesamiento(
        "La ficha ha cambiado.",
        409,
        "VERSION_DESACTUALIZADA",
      );
    },
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  const cuerpo = await respuesta.json();

  afirmar(respuesta.status === 409);

  afirmar(
    cuerpo.codigo === "VERSION_DESACTUALIZADA",
  );
});

Deno.test("H13: permisos retirados durante procesamiento", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    procesar: async () => {
      throw new ErrorProcesamiento(
        "Operacion no autorizada.",
        403,
        "PERMISOS_RETIRADOS",
      );
    },
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  afirmar(respuesta.status === 403);
});

Deno.test("H14: fallo de Cloudinary", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    procesar: async () => {
      throw new ErrorProcesamiento(
        "Error fotografico.",
        502,
        "ERROR_CLOUDINARY",
      );
    },
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  const cuerpo = await respuesta.json();

  afirmar(respuesta.status === 502);
  afirmar(cuerpo.codigo === "ERROR_CLOUDINARY");
});

Deno.test("H15: excepcion interna no expuesta", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    procesar: async () => {
      throw new Error(
        "credencial-privada-de-prueba",
      );
    },
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  const cuerpo = await respuesta.text();

  afirmar(respuesta.status === 500);

  afirmar(
    !cuerpo.includes("credencial-privada-de-prueba"),
  );
});

Deno.test("H16: respuesta sin tokens internos", async () => {
  const e = entorno({
    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    procesar: async () => ({
      ...completada(),
      token_procesamiento: "token-privado",
      huella_solicitud: "huella-privada",
      service_role_key: "clave-privada",
    }),
  });

  const respuesta = await e.controlador(
    peticion(),
  );

  const cuerpo = await respuesta.text();

  afirmar(respuesta.status === 200);
  afirmar(!cuerpo.includes("token-privado"));
  afirmar(!cuerpo.includes("huella-privada"));
  afirmar(!cuerpo.includes("clave-privada"));
});

Deno.test("H17: respuestas sin almacenamiento en cache", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    peticion(),
  );

  afirmar(
    respuesta.headers.get("Cache-Control") ===
      "no-store",
  );

  afirmar(
    respuesta.headers.get("Content-Type")?.includes(
      "application/json",
    ),
  );
});

Deno.test("H18: formato HTTP incorrecto", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    new Request("http://localhost/prueba", {
      method: "POST",
      headers: {
        Authorization: "Bearer token-prueba",
        "Content-Type": "application/json",
      },
      body: "{}",
    }),
  );

  afirmar(respuesta.status === 415);
  afirmar(!e.llamadas.includes("procesar"));
});

Deno.test("H19: fotografia obligatoria ausente", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    peticion({
      ...datosBase(),
      corregir_fotografia: true,
    }),
  );

  afirmar(respuesta.status === 400);
  afirmar(!e.llamadas.includes("procesar"));
});

Deno.test("H20: esquema Bearer sin distincion de mayusculas", async () => {
  const e = entorno();

  const respuesta = await e.controlador(
    peticion(
      datosBase(),
      "bearer token-prueba",
    ),
  );

  afirmar(respuesta.status === 200);
});
