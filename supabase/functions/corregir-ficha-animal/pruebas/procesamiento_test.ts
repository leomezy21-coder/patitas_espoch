import {
  type DependenciasProcesamiento,
  ErrorProcesamiento,
  procesarCorreccion,
  type RespuestaRpc,
} from "../procesamiento.ts";

import { ErrorCloudinary, obtenerPublicId } from "../cloudinary.ts";

import type { SolicitudValidada } from "../tipos.ts";

import { calcularHuella } from "../validacion.ts";

const usuario = crypto.randomUUID();
const animal = crypto.randomUUID();
const solicitud = crypto.randomUUID();
const token = crypto.randomUUID();
const huella = "a".repeat(64);

const INICIAR = "iniciar_correccion_animal_con_contenido";

const FOTO = "confirmar_fotografia_correccion_animal";

const GUARDAR = "confirmar_correccion_animal_persistida";

const FALLAR = "finalizar_solicitud_correccion_fallida";

const publicId = obtenerPublicId(
  animal,
  solicitud,
);

const referencia = {
  public_id: publicId,
  url_fotografia:
    `https://res.cloudinary.com/prueba/image/upload/v123/${publicId}.jpg`,
};

function afirmar(
  condicion: unknown,
  mensaje = "Validacion incorrecta.",
): asserts condicion {
  if (!condicion) {
    throw new Error(mensaje);
  }
}

function iguales(
  actual: unknown,
  esperado: unknown,
): void {
  afirmar(
    JSON.stringify(actual) ===
      JSON.stringify(esperado),
    "Los resultados no coinciden.",
  );
}

async function entrada(
  datos = true,
  foto = false,
): Promise<SolicitudValidada> {
  const bytes = new Uint8Array([
    255,
    216,
    255,
    224,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
    0,
  ]);

  return {
    solicitud: {
      id_solicitud: solicitud,
      id_animal: animal,
      version_esperada: 10,
      corregir_datos: datos,
      corregir_fotografia: foto,
      datos: datos
        ? {
          nombre: "Animal corregido",
          especie: "Perro",
          raza: null,
          sexo: "Macho",
          caracteristicas_fisicas: "Pelaje oscuro",
          observaciones: null,
        }
        : null,
      motivo: "Correccion de prueba",
    },
    fotografia: foto
      ? {
        bytes,
        tipo_mime: "image/jpeg",
        huella: await calcularHuella(bytes),
      }
      : null,
  };
}

function inicio(
  estado = "procesando",
) {
  return {
    id_solicitud: solicitud,
    estado,
    token_procesamiento: token,
    huella_solicitud: huella,
    fotografia_public_id: estado === "fotografia_subida"
      ? referencia.public_id
      : null,
    fotografia_url: estado === "fotografia_subida"
      ? referencia.url_fotografia
      : null,
  };
}

function completada(
  datos = true,
  foto = false,
) {
  return {
    id_solicitud: solicitud,
    id_animal: animal,
    estado: "completada",
    version_anterior: 10,
    version_resultante: 10 + Number(datos) + Number(foto),
    id_fotografia: foto ? solicitud : null,
    requiere_verificacion: true,
  };
}

function ok(data: unknown): RespuestaRpc {
  return { data, error: null };
}

function errorRpc(
  code: string,
): RespuestaRpc {
  return {
    data: null,
    error: { code, message: "Error simulado" },
  };
}

type Manejador = (
  parametros: Record<string, unknown>,
) => RespuestaRpc | Promise<RespuestaRpc>;

function entorno(
  opciones: {
    datos?: boolean;
    foto?: boolean;
    manejadores?: Record<string, Manejador>;
    falloFoto?: boolean;
  } = {},
) {
  const llamadas: string[] = [];

  const parametros: Record<
    string,
    Record<string, unknown>
  > = {};

  const dependencias: DependenciasProcesamiento = {
    rpc: async (nombre, valores) => {
      llamadas.push(nombre);
      parametros[nombre] = valores;

      const manejador = opciones.manejadores?.[nombre];

      if (manejador) {
        return await manejador(valores);
      }

      switch (nombre) {
        case INICIAR:
          return ok(inicio());

        case FOTO:
          return ok({
            id_solicitud: solicitud,
            estado: "fotografia_subida",
          });

        case GUARDAR:
          return ok(completada(
            opciones.datos ?? true,
            opciones.foto ?? false,
          ));

        case FALLAR:
          return ok({
            id_solicitud: solicitud,
            estado: "fallida",
          });

        default:
          throw new Error("RPC no esperada.");
      }
    },

    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    subirFotografia: async () => {
      llamadas.push("subir");

      if (opciones.falloFoto) {
        throw new ErrorCloudinary(
          "Error fotografico simulado.",
        );
      }

      return referencia;
    },

    // deno-lint-ignore require-await -- Dependencia asincrona simulada.
    recuperarFotografia: async () => {
      llamadas.push("recuperar");
      return referencia;
    },
  };

  return {
    dependencias,
    llamadas,
    parametros,
  };
}

async function rechazar(
  accion: () => Promise<unknown>,
  estado: number,
  codigo?: string,
) {
  try {
    await accion();
  } catch (error) {
    afirmar(error instanceof ErrorProcesamiento);
    afirmar(error.estado === estado);

    if (codigo) {
      afirmar(error.codigo === codigo);
    }

    return;
  }

  throw new Error("Se esperaba un rechazo.");
}

Deno.test("P01: correccion exclusiva de datos", async () => {
  const e = entorno();

  const resultado = await procesarCorreccion(
    usuario,
    await entrada(),
    e.dependencias,
  );

  iguales(resultado, completada());
  iguales(e.llamadas, [INICIAR, GUARDAR]);
});

Deno.test("P02: correccion exclusiva de fotografia", async () => {
  const e = entorno({
    datos: false,
    foto: true,
  });

  const resultado = await procesarCorreccion(
    usuario,
    await entrada(false, true),
    e.dependencias,
  );

  iguales(resultado, completada(false, true));

  iguales(e.llamadas, [
    INICIAR,
    "subir",
    FOTO,
    GUARDAR,
  ]);
});

Deno.test("P03: correccion combinada", async () => {
  const e = entorno({ foto: true });

  const resultado = await procesarCorreccion(
    usuario,
    await entrada(true, true),
    e.dependencias,
  );

  iguales(resultado, completada(true, true));

  iguales(e.llamadas, [
    INICIAR,
    "subir",
    FOTO,
    GUARDAR,
  ]);
});

Deno.test("P04: identidad obtenida del servidor", async () => {
  const e = entorno();

  await procesarCorreccion(
    usuario,
    await entrada(),
    e.dependencias,
  );

  afirmar(
    e.parametros[INICIAR].p_usuario === usuario,
  );

  afirmar(
    e.parametros[GUARDAR].p_usuario === usuario,
  );
});

Deno.test("P05: contenido enviado correctamente", async () => {
  const e = entorno();

  await procesarCorreccion(
    usuario,
    await entrada(),
    e.dependencias,
  );

  afirmar(
    e.parametros[INICIAR].p_nombre ===
      "Animal corregido",
  );

  afirmar(
    e.parametros[INICIAR].p_version_esperada === 10,
  );

  afirmar(
    e.parametros[INICIAR].p_huella_fotografia === null,
  );
});

Deno.test("P06: huella fotografica enviada", async () => {
  const e = entorno({ foto: true });
  const solicitud = await entrada(true, true);

  await procesarCorreccion(
    usuario,
    solicitud,
    e.dependencias,
  );

  afirmar(
    e.parametros[INICIAR].p_huella_fotografia ===
      solicitud.fotografia?.huella,
  );
});

Deno.test("P07: token y huella de PostgreSQL", async () => {
  const e = entorno();

  await procesarCorreccion(
    usuario,
    await entrada(),
    e.dependencias,
  );

  afirmar(
    e.parametros[GUARDAR].p_token_procesamiento === token,
  );

  afirmar(
    e.parametros[GUARDAR].p_huella_solicitud === huella,
  );
});

Deno.test("P08: solicitud completada idempotente", async () => {
  const e = entorno({
    manejadores: {
      [INICIAR]: () => ok(completada()),
    },
  });

  const resultado = await procesarCorreccion(
    usuario,
    await entrada(),
    e.dependencias,
  );

  iguales(resultado, completada());
  iguales(e.llamadas, [INICIAR]);
});

Deno.test("P09: solicitud ocupada", async () => {
  const e = entorno({
    manejadores: {
      [INICIAR]: () =>
        ok({
          id_solicitud: solicitud,
          estado: "ocupada",
          reintentar_despues: new Date(Date.now() + 60000).toISOString(),
        }),
    },
  });

  const resultado = await procesarCorreccion(
    usuario,
    await entrada(),
    e.dependencias,
  );

  afirmar(resultado.estado === "ocupada");
  iguales(e.llamadas, [INICIAR]);
});

Deno.test("P10: fotografia previamente confirmada", async () => {
  const e = entorno({
    foto: true,
    manejadores: {
      [INICIAR]: () => ok(inicio("fotografia_subida")),
    },
  });

  await procesarCorreccion(
    usuario,
    await entrada(true, true),
    e.dependencias,
  );

  iguales(e.llamadas, [
    INICIAR,
    "recuperar",
    FOTO,
    GUARDAR,
  ]);
});

Deno.test("P11: autorizacion rechazada al iniciar", async () => {
  const e = entorno({
    manejadores: {
      [INICIAR]: () => errorRpc("42501"),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    403,
  );

  iguales(e.llamadas, [INICIAR]);
});

Deno.test("P12: version desactualizada", async () => {
  const e = entorno({
    manejadores: {
      [INICIAR]: () =>
        errorClasificacion(
          "PT409",
          "La ficha fue modificada. Actualiza los datos.",
        ),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    409,
    "VERSION_DESACTUALIZADA",
  );

  iguales(e.llamadas, [INICIAR]);
});

Deno.test("P13: fallo de Cloudinary recuperable", async () => {
  const e = entorno({
    foto: true,
    falloFoto: true,
  });

  const datos = await entrada(true, true);

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
    "ERROR_CLOUDINARY",
  );

  iguales(e.llamadas, [
    INICIAR,
    "subir",
    FALLAR,
  ]);

  afirmar(
    e.parametros[FALLAR].p_cancelar === false,
  );
});

Deno.test("P14: fallo al confirmar fotografia", async () => {
  const e = entorno({
    foto: true,
    manejadores: {
      [FOTO]: () => errorRpc("42501"),
    },
  });

  const datos = await entrada(true, true);

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    403,
  );

  iguales(e.llamadas, [
    INICIAR,
    "subir",
    FOTO,
    FALLAR,
  ]);
});

Deno.test("P15: fallo al guardar correccion", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () =>
        errorClasificacion(
          "PT409",
          "La ficha fue modificada. Actualiza los datos.",
        ),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    409,
  );

  iguales(e.llamadas, [
    INICIAR,
    GUARDAR,
    FALLAR,
  ]);
});

Deno.test("P16: recuperacion tras respuesta perdida", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () => {
        throw new Error("Conexion interrumpida.");
      },
      [FALLAR]: () => ok(completada()),
    },
  });

  const resultado = await procesarCorreccion(
    usuario,
    await entrada(),
    e.dependencias,
  );

  iguales(resultado, completada());

  iguales(e.llamadas, [
    INICIAR,
    GUARDAR,
    FALLAR,
  ]);
});

Deno.test("P17: conservar error original si falla recuperacion", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () =>
        errorClasificacion(
          "PT409",
          "La ficha fue modificada. Actualiza los datos.",
        ),
      [FALLAR]: () => errorRpc("42501"),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    409,
    "VERSION_DESACTUALIZADA",
  );
});

Deno.test("P18: token invalido rechazado", async () => {
  const e = entorno({
    manejadores: {
      [INICIAR]: () =>
        ok({
          ...inicio(),
          token_procesamiento: null,
        }),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
  );

  iguales(e.llamadas, [INICIAR]);
});

Deno.test("P19: huella de solicitud invalida", async () => {
  const e = entorno({
    manejadores: {
      [INICIAR]: () =>
        ok({
          ...inicio(),
          huella_solicitud: "incorrecta",
        }),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
  );

  iguales(e.llamadas, [INICIAR]);
});

Deno.test("P20: resultado de otra solicitud rechazado", async () => {
  const e = entorno({
    manejadores: {
      [INICIAR]: () =>
        ok({
          ...completada(),
          id_solicitud: crypto.randomUUID(),
        }),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
  );
});

Deno.test("P21: version resultante incorrecta", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () =>
        ok({
          ...completada(),
          version_resultante: 10,
        }),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
  );
});

Deno.test("P22: solicitud cancelada no recuperable", async () => {
  const e = entorno({
    manejadores: {
      [INICIAR]: () => errorRpc("22023"),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    422,
  );

  iguales(e.llamadas, [INICIAR]);
});

Deno.test("P23: referencia persistida inconsistente", async () => {
  const e = entorno({
    foto: true,
    manejadores: {
      [INICIAR]: () =>
        ok({
          ...inicio("fotografia_subida"),
          fotografia_public_id: "incorrecto",
        }),
    },
  });

  const datos = await entrada(true, true);

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
  );

  iguales(e.llamadas, [INICIAR, FALLAR]);
});

Deno.test("P24: no reenviar datos al guardado final", async () => {
  const e = entorno();

  await procesarCorreccion(
    usuario,
    await entrada(),
    e.dependencias,
  );

  iguales(
    Object.keys(e.parametros[GUARDAR]).sort(),
    [
      "p_usuario",
      "p_id_solicitud",
      "p_token_procesamiento",
      "p_huella_solicitud",
    ].sort(),
  );
});

Deno.test("P25: conexion perdida al iniciar", async () => {
  const e = entorno({
    manejadores: {
      [INICIAR]: () => {
        throw new Error("Conexion perdida.");
      },
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    503,
    "ERROR_CONEXION",
  );

  iguales(e.llamadas, [INICIAR]);
});

Deno.test("P26: correccion combinada con datos sin cambios", async () => {
  const e = entorno({
    foto: true,
    manejadores: {
      [GUARDAR]: () =>
        ok({
          ...completada(true, true),
          version_resultante: 11,
        }),
    },
  });

  const resultado = await procesarCorreccion(
    usuario,
    await entrada(true, true),
    e.dependencias,
  );

  afirmar(resultado.estado === "completada");
  afirmar(resultado.version_resultante === 11);
  afirmar(resultado.id_fotografia === solicitud);

  iguales(e.llamadas, [
    INICIAR,
    "subir",
    FOTO,
    GUARDAR,
  ]);
});

Deno.test("P27: correccion combinada con incremento excesivo", async () => {
  const e = entorno({
    foto: true,
    manejadores: {
      [GUARDAR]: () =>
        ok({
          ...completada(true, true),
          version_resultante: 13,
        }),
    },
  });

  const datos = await entrada(true, true);

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
  );
});

Deno.test("P28: correccion combinada sin incremento", async () => {
  const e = entorno({
    foto: true,
    manejadores: {
      [GUARDAR]: () =>
        ok({
          ...completada(true, true),
          version_resultante: 10,
        }),
    },
  });

  const datos = await entrada(true, true);

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
  );
});

Deno.test("P29: correccion exclusiva de datos con incremento excesivo", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () =>
        ok({
          ...completada(),
          version_resultante: 12,
        }),
    },
  });

  const datos = await entrada();

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
  );
});

Deno.test("P30: correccion exclusiva de fotografia con incremento excesivo", async () => {
  const e = entorno({
    datos: false,
    foto: true,
    manejadores: {
      [GUARDAR]: () =>
        ok({
          ...completada(false, true),
          version_resultante: 12,
        }),
    },
  });

  const datos = await entrada(false, true);

  await rechazar(
    () =>
      procesarCorreccion(
        usuario,
        datos,
        e.dependencias,
      ),
    502,
  );
});

function errorClasificacion(
  code: string | undefined,
  message: string,
): RespuestaRpc {
  return {
    data: null,
    error: { code, message },
  };
}

async function comprobarClasificacionInicio(
  codigo: string | undefined,
  mensaje: string,
  estadoEsperado: number,
  codigoEsperado: string,
): Promise<void> {
  const e = entorno({
    manejadores: {
      [INICIAR]: () => errorClasificacion(codigo, mensaje),
    },
  });

  const datos = await entrada();

  await rechazar(
    () => procesarCorreccion(usuario, datos, e.dependencias),
    estadoEsperado,
    codigoEsperado,
  );

  iguales(e.llamadas, [INICIAR]);
}

Deno.test("P31: verificacion inexistente", async () => {
  await comprobarClasificacionInicio(
    "22023",
    "Debe realizar primero la verificacion fisica.",
    422,
    "VERIFICACION_INVALIDA",
  );
});

Deno.test("P32: verificacion no autorizada", async () => {
  await comprobarClasificacionInicio(
    "22023",
    "La verificacion no autoriza correcciones.",
    422,
    "VERIFICACION_INVALIDA",
  );
});

Deno.test("P33: verificacion incompatible con datos", async () => {
  await comprobarClasificacionInicio(
    "22023",
    "La verificacion no justifica corregir los datos.",
    422,
    "VERIFICACION_INVALIDA",
  );
});

Deno.test("P34: verificacion incompatible con fotografia", async () => {
  await comprobarClasificacionInicio(
    "22023",
    "La verificacion no justifica corregir la fotografia.",
    422,
    "VERIFICACION_INVALIDA",
  );
});

Deno.test("P35: correccion sin cambios", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () =>
        errorClasificacion(
          "22023",
          "No se realizaron cambios efectivos.",
        ),
    },
  });

  const datos = await entrada();

  await rechazar(
    () => procesarCorreccion(usuario, datos, e.dependencias),
    422,
    "SIN_CAMBIOS",
  );

  iguales(e.llamadas, [INICIAR, GUARDAR, FALLAR]);

  iguales(
    e.parametros[FALLAR].p_codigo_error,
    "SIN_CAMBIOS",
  );
});

Deno.test("P36: procesamiento vencido", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () =>
        errorClasificacion(
          "42501",
          "La solicitud no tiene procesamiento vigente.",
        ),
    },
  });

  const datos = await entrada();

  await rechazar(
    () => procesarCorreccion(usuario, datos, e.dependencias),
    409,
    "ERROR_POSTGRESQL",
  );

  iguales(e.llamadas, [INICIAR, GUARDAR, FALLAR]);

  iguales(
    e.parametros[FALLAR].p_codigo_error,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P37: procesamiento sin vigencia", async () => {
  await comprobarClasificacionInicio(
    "42501",
    "El procesamiento no se encuentra vigente.",
    409,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P38: vencimiento durante bloqueos", async () => {
  await comprobarClasificacionInicio(
    "42501",
    "El procesamiento perdio vigencia durante la espera de bloqueos.",
    409,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P39: errores de integridad interna", async () => {
  for (const codigo of ["23514", "23502"]) {
    await comprobarClasificacionInicio(
      codigo,
      "Restriccion interna incumplida.",
      502,
      "ERROR_POSTGRESQL",
    );
  }
});

Deno.test("P40: conexion sin SQLSTATE", async () => {
  for (const codigo of [undefined, ""]) {
    await comprobarClasificacionInicio(
      codigo,
      "Conexion interrumpida.",
      503,
      "ERROR_CONEXION",
    );
  }
});

Deno.test("P41: error de conexion PostgreSQL", async () => {
  for (const codigo of ["08000", "08001", "08006"]) {
    await comprobarClasificacionInicio(
      codigo,
      "Conexion PostgreSQL interrumpida.",
      503,
      "ERROR_CONEXION",
    );
  }
});

Deno.test("P42: errores de conexion PostgREST", async () => {
  for (
    const codigo of [
      "PGRST000",
      "PGRST001",
      "PGRST002",
      "PGRST003",
    ]
  ) {
    await comprobarClasificacionInicio(
      codigo,
      "Servidor temporalmente no disponible.",
      503,
      "ERROR_CONEXION",
    );
  }
});

Deno.test("P43: proteccion de mensajes internos", async () => {
  const detalleInterno = "DETALLE_INTERNO_SIMULADO_NO_PUBLICAR";

  const e = entorno({
    manejadores: {
      [INICIAR]: () => errorClasificacion("P0001", detalleInterno),
    },
  });

  let rechazado = false;

  try {
    await procesarCorreccion(
      usuario,
      await entrada(),
      e.dependencias,
    );
  } catch (error) {
    afirmar(error instanceof ErrorProcesamiento);

    iguales(
      error.message,
      "No se pudo confirmar la operacion.",
    );

    afirmar(!error.message.includes(detalleInterno));

    rechazado = true;
  }

  afirmar(rechazado);
  iguales(e.llamadas, [INICIAR]);
});

Deno.test("P44: conservar error durante recuperacion", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () =>
        errorClasificacion(
          "22023",
          "La verificacion no autoriza correcciones.",
        ),

      [FALLAR]: () =>
        errorClasificacion(
          "42501",
          "El procesamiento no se encuentra vigente.",
        ),
    },
  });

  const datos = await entrada();

  await rechazar(
    () => procesarCorreccion(usuario, datos, e.dependencias),
    422,
    "VERIFICACION_INVALIDA",
  );

  iguales(e.llamadas, [INICIAR, GUARDAR, FALLAR]);

  iguales(
    e.parametros[FALLAR].p_codigo_error,
    "VERIFICACION_INVALIDA",
  );
});

Deno.test("P45: verificacion original modificada", async () => {
  await comprobarClasificacionInicio(
    "PT409",
    "La verificacion original ha cambiado.",
    409,
    "VERIFICACION_INVALIDA",
  );
});

Deno.test("P46: nueva verificacion requerida", async () => {
  await comprobarClasificacionInicio(
    "PT409",
    "Debe realizar una nueva verificacion fisica.",
    409,
    "VERIFICACION_INVALIDA",
  );
});

Deno.test("P47: conflictos de contenido e identificadores", async () => {
  for (
    const mensaje of [
      "Identificador de solicitud ya utilizado.",
      "El contenido del reintento ha cambiado.",
      "El contenido de la solicitud ha cambiado.",
      "Identificador de fotografia ya utilizado.",
      "La fotografia no coincide con la registrada.",
      "La solicitud ya contiene otra fotografia.",
      "La fotografia ya se encuentra registrada.",
    ]
  ) {
    await comprobarClasificacionInicio(
      "42501",
      mensaje,
      409,
      "ERROR_POSTGRESQL",
    );
  }
});

Deno.test("P48: fallos internos de confirmacion fotografica", async () => {
  for (
    const mensaje of [
      "La fotografia no ha sido confirmada.",
      "Identificador de fotografia incorrecto.",
      "La solicitud no tiene contenido persistido.",
      "La referencia de fotografia no es valida.",
    ]
  ) {
    const e = entorno({
      foto: true,
      manejadores: {
        [FOTO]: () => errorClasificacion("22023", mensaje),
      },
    });

    const datos = await entrada(true, true);

    await rechazar(
      () => procesarCorreccion(usuario, datos, e.dependencias),
      502,
      "ERROR_POSTGRESQL",
    );

    iguales(e.llamadas, [
      INICIAR,
      "subir",
      FOTO,
      FALLAR,
    ]);

    iguales(
      e.parametros[FALLAR].p_codigo_error,
      "ERROR_POSTGRESQL",
    );
  }
});

Deno.test("P49: conflicto PT409 desconocido", async () => {
  await comprobarClasificacionInicio(
    "PT409",
    "Conflicto funcional desconocido.",
    409,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P50: conflicto funcional de version", async () => {
  await comprobarClasificacionInicio(
    "PT409",
    "La ficha fue modificada. Actualiza los datos.",
    409,
    "VERSION_DESACTUALIZADA",
  );
});

Deno.test("P51: conflicto funcional de ciclo", async () => {
  await comprobarClasificacionInicio(
    "PT409",
    "El ciclo de revision ha cambiado.",
    409,
    "VERSION_DESACTUALIZADA",
  );
});

Deno.test("P52: serializacion tecnica al iniciar", async () => {
  await comprobarClasificacionInicio(
    "40001",
    "could not serialize access",
    503,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P53: serializacion tecnica al guardar", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () => errorRpc("40001"),
    },
  });

  const datos = await entrada();

  await rechazar(
    () => procesarCorreccion(usuario, datos, e.dependencias),
    503,
    "ERROR_POSTGRESQL",
  );

  iguales(e.llamadas, [INICIAR, GUARDAR, FALLAR]);

  iguales(
    e.parametros[FALLAR].p_codigo_error,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P54: interbloqueo tecnico al iniciar", async () => {
  await comprobarClasificacionInicio(
    "40P01",
    "deadlock detected",
    503,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P55: interbloqueo tecnico al guardar", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () => errorRpc("40P01"),
    },
  });

  const datos = await entrada();

  await rechazar(
    () => procesarCorreccion(usuario, datos, e.dependencias),
    503,
    "ERROR_POSTGRESQL",
  );

  iguales(e.llamadas, [INICIAR, GUARDAR, FALLAR]);

  iguales(
    e.parametros[FALLAR].p_codigo_error,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P56: bloqueo tecnico no disponible", async () => {
  await comprobarClasificacionInicio(
    "55P03",
    "could not obtain lock",
    503,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P57: conservar error tecnico durante recuperacion", async () => {
  const e = entorno({
    manejadores: {
      [GUARDAR]: () => errorRpc("40001"),
      [FALLAR]: () => errorRpc("42501"),
    },
  });

  const datos = await entrada();

  await rechazar(
    () => procesarCorreccion(usuario, datos, e.dependencias),
    503,
    "ERROR_POSTGRESQL",
  );

  iguales(e.llamadas, [INICIAR, GUARDAR, FALLAR]);

  iguales(
    e.parametros[FALLAR].p_codigo_error,
    "ERROR_POSTGRESQL",
  );
});

Deno.test("P58: codigo tecnico con mensaje funcional antiguo", async () => {
  for (
    const mensaje of [
      "La ficha fue modificada. Actualiza los datos.",
      "El ciclo de revision ha cambiado.",
      "La verificacion original ha cambiado.",
      "Debe realizar una nueva verificacion fisica.",
    ]
  ) {
    await comprobarClasificacionInicio(
      "40001",
      mensaje,
      503,
      "ERROR_POSTGRESQL",
    );
  }
});
