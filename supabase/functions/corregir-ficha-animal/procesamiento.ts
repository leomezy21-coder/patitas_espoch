import { ErrorCloudinary, obtenerPublicId } from "./cloudinary.ts";

import type {
  CodigoErrorCorreccion,
  FotografiaValidada,
  ReferenciaFotografia,
  ResultadoCorreccion,
  SolicitudValidada,
} from "./tipos.ts";

export interface RespuestaRpc {
  data: unknown;
  error: {
    code?: string;
    message?: string;
  } | null;
}

export interface DependenciasProcesamiento {
  rpc: (
    nombre: string,
    parametros: Record<string, unknown>,
  ) => Promise<RespuestaRpc>;

  subirFotografia: (
    idAnimal: string,
    idSolicitud: string,
    fotografia: FotografiaValidada,
  ) => Promise<ReferenciaFotografia>;

  recuperarFotografia: (
    publicId: string,
    huella: string,
  ) => Promise<ReferenciaFotografia>;
}

export interface ResultadoOcupado {
  id_solicitud: string;
  estado: "ocupada";
  reintentar_despues: string;
}

export type RespuestaProcesamiento =
  | ResultadoCorreccion
  | ResultadoOcupado;

export class ErrorProcesamiento extends Error {
  constructor(
    mensaje: string,
    public readonly estado: number,
    public readonly codigo: CodigoErrorCorreccion,
  ) {
    super(mensaje);
    this.name = "ErrorProcesamiento";
  }
}

function errorInterno(): ErrorProcesamiento {
  return new ErrorProcesamiento(
    "No se pudo confirmar el procesamiento.",
    502,
    "ERROR_POSTGRESQL",
  );
}

function objeto(
  valor: unknown,
): Record<string, unknown> {
  if (
    !valor ||
    typeof valor !== "object" ||
    Array.isArray(valor)
  ) {
    throw errorInterno();
  }

  return valor as Record<string, unknown>;
}

function clasificarError(
  codigo?: string,
  mensaje?: string,
): ErrorProcesamiento {
  const detalle = mensaje?.trim() ?? "";

  if (
    codigo === "22023" &&
    [
      "Debe realizar primero la verificacion fisica.",
      "La verificacion no autoriza correcciones.",
      "La verificacion no justifica corregir los datos.",
      "La verificacion no justifica corregir la fotografia.",
    ].includes(detalle)
  ) {
    return new ErrorProcesamiento(
      "La verificacion fisica no permite realizar esta correccion.",
      422,
      "VERIFICACION_INVALIDA",
    );
  }

  if (
    codigo === "22023" &&
    detalle === "No se realizaron cambios efectivos."
  ) {
    return new ErrorProcesamiento(
      "No se realizaron cambios efectivos.",
      422,
      "SIN_CAMBIOS",
    );
  }

  if (
    codigo === "42501" &&
    [
      "La solicitud no tiene procesamiento vigente.",
      "El procesamiento no se encuentra vigente.",
      "El procesamiento perdio vigencia durante la espera de bloqueos.",
    ].includes(detalle)
  ) {
    return new ErrorProcesamiento(
      "El procesamiento perdio vigencia. Reintenta la solicitud.",
      409,
      "ERROR_POSTGRESQL",
    );
  }

  if (
    !codigo ||
    codigo.startsWith("08") ||
    codigo === "PGRST000" ||
    codigo === "PGRST001" ||
    codigo === "PGRST002" ||
    codigo === "PGRST003"
  ) {
    return new ErrorProcesamiento(
      "No se pudo conectar con el servidor.",
      503,
      "ERROR_CONEXION",
    );
  }

  if (
    codigo === "PT409" &&
    [
      "La verificacion original ha cambiado.",
      "Debe realizar una nueva verificacion fisica.",
    ].includes(detalle)
  ) {
    return new ErrorProcesamiento(
      "Debe realizar una nueva verificacion fisica.",
      409,
      "VERIFICACION_INVALIDA",
    );
  }

  if (
    codigo === "42501" &&
    [
      "Identificador de solicitud ya utilizado.",
      "El contenido del reintento ha cambiado.",
      "El contenido de la solicitud ha cambiado.",
      "Identificador de fotografia ya utilizado.",
      "La fotografia no coincide con la registrada.",
      "La solicitud ya contiene otra fotografia.",
      "La fotografia ya se encuentra registrada.",
    ].includes(detalle)
  ) {
    return new ErrorProcesamiento(
      "Existe un conflicto con la solicitud de correccion.",
      409,
      "ERROR_POSTGRESQL",
    );
  }

  if (
    codigo === "22023" &&
    [
      "La fotografia no ha sido confirmada.",
      "Identificador de fotografia incorrecto.",
      "La solicitud no tiene contenido persistido.",
      "La referencia de fotografia no es valida.",
    ].includes(detalle)
  ) {
    return new ErrorProcesamiento(
      "No se pudo confirmar la operacion.",
      502,
      "ERROR_POSTGRESQL",
    );
  }

  switch (codigo) {
    case "42501":
      return new ErrorProcesamiento(
        "La operacion no esta autorizada.",
        403,
        "PERMISOS_RETIRADOS",
      );

    case "PT409":
      if (
        [
          "La ficha fue modificada. Actualiza los datos.",
          "El ciclo de revision ha cambiado.",
          "La verificacion ya no esta vigente. Actualiza la ficha.",
          "La recomendacion ya no esta vigente.",
        ].includes(detalle)
      ) {
        return new ErrorProcesamiento(
          "La ficha o su verificacion ha cambiado.",
          409,
          "VERSION_DESACTUALIZADA",
        );
      }

      return new ErrorProcesamiento(
        "Existe un conflicto con la solicitud de correccion.",
        409,
        "ERROR_POSTGRESQL",
      );

    case "40001":
    case "40P01":
    case "55P03":
      return new ErrorProcesamiento(
        "No se pudo confirmar la operacion temporalmente. Reintenta la solicitud.",
        503,
        "ERROR_POSTGRESQL",
      );

    case "22023":
    case "22P02":
      return new ErrorProcesamiento(
        "La solicitud no cumple las condiciones de correccion.",
        422,
        "DATOS_INVALIDOS",
      );

    case "23505":
      return new ErrorProcesamiento(
        "Existe un conflicto con la solicitud.",
        409,
        "ERROR_POSTGRESQL",
      );

    case "23514":
    case "23502":
    default:
      return new ErrorProcesamiento(
        "No se pudo confirmar la operacion.",
        502,
        "ERROR_POSTGRESQL",
      );
  }
}

function normalizarError(
  error: unknown,
): ErrorProcesamiento {
  if (error instanceof ErrorProcesamiento) {
    return error;
  }

  if (error instanceof ErrorCloudinary) {
    return new ErrorProcesamiento(
      error.message,
      error.estado,
      "ERROR_CLOUDINARY",
    );
  }

  return new ErrorProcesamiento(
    "No se pudo completar la comunicacion.",
    503,
    "ERROR_CONEXION",
  );
}

async function ejecutarRpc(
  dependencias: DependenciasProcesamiento,
  nombre: string,
  parametros: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  let respuesta: RespuestaRpc;

  try {
    respuesta = await dependencias.rpc(
      nombre,
      parametros,
    );
  } catch {
    throw new ErrorProcesamiento(
      "No se pudo conectar con el servidor.",
      503,
      "ERROR_CONEXION",
    );
  }

  if (respuesta.error) {
    throw clasificarError(
      respuesta.error.code,
      respuesta.error.message,
    );
  }

  return objeto(respuesta.data);
}

function validarResultado(
  datos: Record<string, unknown>,
  entrada: SolicitudValidada,
): ResultadoCorreccion {
  const solicitud = entrada.solicitud;

  if (
    datos.estado !== "completada" ||
    datos.id_solicitud !== solicitud.id_solicitud ||
    datos.id_animal !== solicitud.id_animal ||
    datos.version_anterior !== solicitud.version_esperada ||
    typeof datos.version_resultante !== "number" ||
    !Number.isSafeInteger(datos.version_resultante) ||
    datos.version_resultante <= solicitud.version_esperada ||
    datos.requiere_verificacion !== true
  ) {
    throw errorInterno();
  }

  const incremento = datos.version_resultante -
    solicitud.version_esperada;

  const incrementoMaximo = Number(solicitud.corregir_datos) +
    Number(solicitud.corregir_fotografia);

  if (
    incremento < 1 ||
    incremento > incrementoMaximo
  ) {
    throw errorInterno();
  }

  if (
    solicitud.corregir_fotografia
      ? datos.id_fotografia !== solicitud.id_solicitud
      : datos.id_fotografia !== null
  ) {
    throw errorInterno();
  }

  return {
    id_solicitud: solicitud.id_solicitud,
    id_animal: solicitud.id_animal,
    estado: "completada",
    version_anterior: solicitud.version_esperada,
    version_resultante: datos.version_resultante,
    id_fotografia: solicitud.corregir_fotografia
      ? solicitud.id_solicitud
      : null,
    requiere_verificacion: true,
  };
}

export async function procesarCorreccion(
  usuario: string,
  entrada: SolicitudValidada,
  dependencias: DependenciasProcesamiento,
): Promise<RespuestaProcesamiento> {
  const solicitud = entrada.solicitud;
  const fotografia = entrada.fotografia;
  const datos = solicitud.datos;

  let token: string | null = null;
  let huella: string | null = null;

  const parametrosBase = {
    p_usuario: usuario,
    p_id_solicitud: solicitud.id_solicitud,
  };

  try {
    const inicio = await ejecutarRpc(
      dependencias,
      "iniciar_correccion_animal_con_contenido",
      {
        ...parametrosBase,
        p_id_animal: solicitud.id_animal,
        p_version_esperada: solicitud.version_esperada,
        p_corregir_datos: solicitud.corregir_datos,
        p_corregir_fotografia: solicitud.corregir_fotografia,
        p_nombre: datos?.nombre ?? null,
        p_especie: datos?.especie ?? null,
        p_raza: datos?.raza ?? null,
        p_sexo: datos?.sexo ?? null,
        p_caracteristicas_fisicas: datos?.caracteristicas_fisicas ?? null,
        p_observaciones: datos?.observaciones ?? null,
        p_motivo: solicitud.motivo,
        p_huella_fotografia: fotografia?.huella ?? null,
      },
    );

    if (
      inicio.id_solicitud !== solicitud.id_solicitud
    ) {
      throw errorInterno();
    }

    if (inicio.estado === "completada") {
      return validarResultado(inicio, entrada);
    }

    if (inicio.estado === "ocupada") {
      if (
        typeof inicio.reintentar_despues !== "string" ||
        !Number.isFinite(
          Date.parse(inicio.reintentar_despues),
        )
      ) {
        throw errorInterno();
      }

      return {
        id_solicitud: solicitud.id_solicitud,
        estado: "ocupada",
        reintentar_despues: inicio.reintentar_despues,
      };
    }

    if (
      inicio.estado !== "procesando" &&
      inicio.estado !== "fotografia_subida"
    ) {
      throw errorInterno();
    }

    if (
      typeof inicio.token_procesamiento !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i
        .test(inicio.token_procesamiento) ||
      typeof inicio.huella_solicitud !== "string" ||
      !/^[0-9a-f]{64}$/.test(inicio.huella_solicitud)
    ) {
      throw errorInterno();
    }

    token = inicio.token_procesamiento;
    huella = inicio.huella_solicitud;

    const parametrosProcesamiento = {
      ...parametrosBase,
      p_token_procesamiento: token,
      p_huella_solicitud: huella,
    };

    if (solicitud.corregir_fotografia) {
      if (!fotografia) {
        throw new ErrorProcesamiento(
          "Falta la fotografia de la solicitud.",
          400,
          "DATOS_INVALIDOS",
        );
      }

      const publicId = obtenerPublicId(
        solicitud.id_animal,
        solicitud.id_solicitud,
      );

      let referencia: ReferenciaFotografia;

      if (inicio.estado === "fotografia_subida") {
        if (
          inicio.fotografia_public_id !== publicId ||
          typeof inicio.fotografia_url !== "string"
        ) {
          throw errorInterno();
        }

        referencia = await dependencias.recuperarFotografia(
          publicId,
          fotografia.huella,
        );

        if (
          referencia.public_id !== publicId ||
          referencia.url_fotografia !== inicio.fotografia_url
        ) {
          throw new ErrorProcesamiento(
            "La referencia fotografica ha cambiado.",
            409,
            "ERROR_CLOUDINARY",
          );
        }
      } else {
        referencia = await dependencias.subirFotografia(
          solicitud.id_animal,
          solicitud.id_solicitud,
          fotografia,
        );
      }

      if (referencia.public_id !== publicId) {
        throw new ErrorProcesamiento(
          "Identificador fotografico incorrecto.",
          502,
          "ERROR_CLOUDINARY",
        );
      }

      const confirmacion = await ejecutarRpc(
        dependencias,
        "confirmar_fotografia_correccion_animal",
        {
          ...parametrosProcesamiento,
          p_public_id: referencia.public_id,
          p_url_fotografia: referencia.url_fotografia,
        },
      );

      if (confirmacion.estado === "completada") {
        return validarResultado(
          confirmacion,
          entrada,
        );
      }

      if (
        confirmacion.estado !== "fotografia_subida" ||
        confirmacion.id_solicitud !== solicitud.id_solicitud
      ) {
        throw errorInterno();
      }
    } else if (inicio.estado === "fotografia_subida") {
      throw errorInterno();
    }

    const resultado = await ejecutarRpc(
      dependencias,
      "confirmar_correccion_animal_persistida",
      parametrosProcesamiento,
    );

    return validarResultado(resultado, entrada);
  } catch (error) {
    const fallo = normalizarError(error);

    if (token && huella) {
      try {
        const recuperacion = await ejecutarRpc(
          dependencias,
          "finalizar_solicitud_correccion_fallida",
          {
            ...parametrosBase,
            p_token_procesamiento: token,
            p_huella_solicitud: huella,
            p_codigo_error: fallo.codigo,
            p_cancelar: false,
          },
        );

        // La confirmacion pudo completarse aunque
        // se perdiera la respuesta HTTP.
        if (recuperacion.estado === "completada") {
          return validarResultado(
            recuperacion,
            entrada,
          );
        }
      } catch {
        // No borrar recursos ni sustituir el error
        // original si el procesamiento perdio vigencia.
      }
    }

    throw fallo;
  }
}
