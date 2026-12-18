import {
  comprobarConfiguracion,
  type ConfiguracionCloudinary,
  ErrorCloudinary,
  obtenerPublicId,
  subirORecuperarFotografia,
  type TransporteHttp,
  validarReferencia,
} from "../cloudinary.ts";

import { calcularHuella } from "../validacion.ts";

function afirmar(
  condicion: unknown,
  mensaje = "Validacion incorrecta.",
): asserts condicion {
  if (!condicion) {
    throw new Error(mensaje);
  }
}

async function rechazar(
  accion: () => unknown,
  estado: number,
): Promise<void> {
  try {
    await accion();
  } catch (error) {
    afirmar(error instanceof ErrorCloudinary);
    afirmar(error.estado === estado);
    return;
  }

  throw new Error("Se esperaba un rechazo.");
}

function configuracion(): ConfiguracionCloudinary {
  return {
    habilitado: true,
    supabaseUrl: "https://prueba.supabase.co",
    nube: "prueba",
    clave: "clave-ficticia",
    secreto: "secreto-ficticio",
  };
}

const animal = crypto.randomUUID();
const solicitud = crypto.randomUUID();

const publicId = obtenerPublicId(
  animal,
  solicitud,
);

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

async function fotografia() {
  return {
    bytes,
    tipo_mime: "image/jpeg",
    huella: await calcularHuella(bytes),
  };
}

function recurso() {
  return {
    public_id: publicId,
    format: "jpg",
    bytes: bytes.length,
    width: 640,
    height: 480,
    secure_url:
      `https://res.cloudinary.com/prueba/image/upload/v123/${publicId}.jpg`,
  };
}

Deno.test("C01: configuracion valida", () => {
  comprobarConfiguracion(configuracion());
});

Deno.test("C02: entorno local bloqueado", async () => {
  await rechazar(
    () =>
      comprobarConfiguracion({
        ...configuracion(),
        supabaseUrl: "http://localhost:54321",
      }),
    503,
  );
});

Deno.test("C03: Cloudinary deshabilitado", async () => {
  await rechazar(
    () =>
      comprobarConfiguracion({
        ...configuracion(),
        habilitado: false,
      }),
    503,
  );
});

Deno.test("C04: HTTPS obligatorio", async () => {
  await rechazar(
    () =>
      comprobarConfiguracion({
        ...configuracion(),
        supabaseUrl: "http://prueba.supabase.co",
      }),
    503,
  );
});

Deno.test("C05: credenciales incompletas", async () => {
  await rechazar(
    () =>
      comprobarConfiguracion({
        ...configuracion(),
        secreto: "",
      }),
    503,
  );
});

Deno.test("C06: identificador determinista", () => {
  afirmar(
    publicId ===
      `patitas_espoch/animales/${animal}/${solicitud}`,
  );

  afirmar(
    obtenerPublicId(animal, solicitud) === publicId,
  );
});

Deno.test("C07: referencia valida", () => {
  const resultado = validarReferencia(
    recurso(),
    publicId,
    "prueba",
  );

  afirmar(resultado.public_id === publicId);
});

Deno.test("C08: identificador incorrecto", async () => {
  await rechazar(
    () =>
      validarReferencia(
        {
          ...recurso(),
          public_id: "otro",
        },
        publicId,
        "prueba",
      ),
    502,
  );
});

Deno.test("C09: dominio incorrecto", async () => {
  await rechazar(
    () =>
      validarReferencia(
        {
          ...recurso(),
          secure_url: "https://ejemplo.invalid/foto.jpg",
        },
        publicId,
        "prueba",
      ),
    502,
  );
});

Deno.test("C10: dimensiones excesivas", async () => {
  await rechazar(
    () =>
      validarReferencia(
        {
          ...recurso(),
          width: 9000,
        },
        publicId,
        "prueba",
      ),
    502,
  );
});

Deno.test("C11: cantidad de pixeles excesiva", async () => {
  await rechazar(
    () =>
      validarReferencia(
        {
          ...recurso(),
          width: 6000,
          height: 6000,
        },
        publicId,
        "prueba",
      ),
    502,
  );
});

Deno.test("C12: formato no permitido", async () => {
  await rechazar(
    () =>
      validarReferencia(
        {
          ...recurso(),
          format: "gif",
        },
        publicId,
        "prueba",
      ),
    502,
  );
});

Deno.test("C13: URL con parametros rechazada", async () => {
  await rechazar(
    () =>
      validarReferencia(
        {
          ...recurso(),
          secure_url: recurso().secure_url + "?otro=1",
        },
        publicId,
        "prueba",
      ),
    502,
  );
});

Deno.test("C14: subida sin sobrescritura", async () => {
  let llamadas = 0;

  // deno-lint-ignore require-await -- Dependencia asincrona simulada.
  const transporte: TransporteHttp = async (entrada, opciones) => {
    llamadas++;

    if (llamadas === 1) {
      afirmar(opciones?.method === "POST");

      afirmar(
        opciones.body instanceof FormData,
      );

      afirmar(
        opciones.body.get("overwrite") === "false",
      );

      afirmar(
        opciones.body.get("public_id") === publicId,
      );

      afirmar(
        /^[a-f0-9]{64}$/.test(String(opciones.body.get("signature"))),
      );

      return Response.json(recurso());
    }

    afirmar(
      String(entrada) === recurso().secure_url,
    );

    return new Response(bytes);
  };

  const resultado = await subirORecuperarFotografia(
    configuracion(),
    animal,
    solicitud,
    await fotografia(),
    transporte,
  );

  afirmar(resultado.public_id === publicId);
  afirmar(llamadas === 2);
});

Deno.test("C15: recuperacion por conflicto 409", async () => {
  let llamadas = 0;

  // deno-lint-ignore require-await -- Dependencia asincrona simulada.
  const transporte: TransporteHttp = async () => {
    llamadas++;

    if (llamadas === 1) {
      return new Response(null, { status: 409 });
    }

    if (llamadas === 2) {
      return Response.json(recurso());
    }

    return new Response(bytes);
  };

  const resultado = await subirORecuperarFotografia(
    configuracion(),
    animal,
    solicitud,
    await fotografia(),
    transporte,
  );

  afirmar(resultado.public_id === publicId);
  afirmar(llamadas === 3);
});

Deno.test("C16: recuperacion de recurso existente", async () => {
  let llamadas = 0;

  // deno-lint-ignore require-await -- Dependencia asincrona simulada.
  const transporte: TransporteHttp = async () => {
    llamadas++;

    if (llamadas === 1) {
      return Response.json({
        ...recurso(),
        existing: true,
      });
    }

    if (llamadas === 2) {
      return Response.json(recurso());
    }

    return new Response(bytes);
  };

  await subirORecuperarFotografia(
    configuracion(),
    animal,
    solicitud,
    await fotografia(),
    transporte,
  );

  afirmar(llamadas === 3);
});

Deno.test("C17: contenido remoto diferente rechazado", async () => {
  let llamadas = 0;

  // deno-lint-ignore require-await -- Dependencia asincrona simulada.
  const transporte: TransporteHttp = async () => {
    llamadas++;

    if (llamadas === 1) {
      return Response.json(recurso());
    }

    return new Response(
      new Uint8Array([1, 2, 3]),
    );
  };

  const foto = await fotografia();

  await rechazar(
    () =>
      subirORecuperarFotografia(
        configuracion(),
        animal,
        solicitud,
        foto,
        transporte,
      ),
    409,
  );
});

Deno.test("C18: huella local inconsistente", async () => {
  let llamadas = 0;

  // deno-lint-ignore require-await -- Dependencia asincrona simulada.
  const transporte: TransporteHttp = async () => {
    llamadas++;
    return Response.json(recurso());
  };

  const foto = {
    ...await fotografia(),
    huella: "a".repeat(64),
  };

  await rechazar(
    () =>
      subirORecuperarFotografia(
        configuracion(),
        animal,
        solicitud,
        foto,
        transporte,
      ),
    400,
  );

  afirmar(llamadas === 0);
});

Deno.test("C19: error de subida", async () => {
  // deno-lint-ignore require-await -- Dependencia asincrona simulada.
  const transporte: TransporteHttp = async () =>
    new Response(null, { status: 500 });

  const foto = await fotografia();

  await rechazar(
    () =>
      subirORecuperarFotografia(
        configuracion(),
        animal,
        solicitud,
        foto,
        transporte,
      ),
    502,
  );
});

Deno.test("C20: entorno local sin llamadas externas", async () => {
  let llamadas = 0;

  // deno-lint-ignore require-await -- Dependencia asincrona simulada.
  const transporte: TransporteHttp = async () => {
    llamadas++;
    return Response.json(recurso());
  };

  const foto = await fotografia();

  await rechazar(
    () =>
      subirORecuperarFotografia(
        {
          ...configuracion(),
          supabaseUrl: "http://127.0.0.1:54321",
        },
        animal,
        solicitud,
        foto,
        transporte,
      ),
    503,
  );

  afirmar(llamadas === 0);
});
