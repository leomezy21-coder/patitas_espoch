import {
  calcularHuella,
  leerFormulario,
  LIMITE_SOLICITUD,
  validarFormulario,
  validarFotografia,
  validarSolicitud,
} from "../validacion.ts";

import { ErrorSolicitud } from "../tipos.ts";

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
  estado = 400,
): Promise<void> {
  try {
    await accion();
  } catch (error) {
    afirmar(error instanceof ErrorSolicitud);
    afirmar(error.estado === estado);
    return;
  }

  throw new Error(
    "Se esperaba rechazar la solicitud.",
  );
}

function base() {
  return {
    id_solicitud: crypto.randomUUID(),
    id_animal: crypto.randomUUID(),
    version_esperada: 1,
    corregir_datos: true,
    corregir_fotografia: false,
    datos: {
      nombre: "Animal de prueba",
      especie: "Perro",
      raza: null,
      sexo: "Macho",
      caracteristicas_fisicas: "Pelaje oscuro",
      observaciones: null,
    },
    motivo: "Correccion de prueba",
  };
}

function foto(): File {
  return new File(
    [
      new Uint8Array([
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
      ]),
    ],
    "prueba.jpg",
    { type: "image/jpeg" },
  );
}

function formulario(
  datos: unknown,
  fotografia?: File,
): FormData {
  const form = new FormData();

  form.set("datos", JSON.stringify(datos));

  if (fotografia) {
    form.set("fotografia", fotografia);
  }

  return form;
}

Deno.test("V01: correccion exclusiva de datos", async () => {
  const resultado = await validarFormulario(
    formulario(base()),
  );

  afirmar(resultado.solicitud.corregir_datos);
  afirmar(resultado.fotografia === null);
});

Deno.test("V02: correccion exclusiva de fotografia", async () => {
  const resultado = await validarFormulario(
    formulario({
      ...base(),
      corregir_datos: false,
      corregir_fotografia: true,
      datos: null,
    }, foto()),
  );

  afirmar(resultado.solicitud.datos === null);
  afirmar(resultado.fotografia !== null);
});

Deno.test("V03: correccion combinada", async () => {
  const resultado = await validarFormulario(
    formulario({
      ...base(),
      corregir_fotografia: true,
    }, foto()),
  );

  afirmar(resultado.solicitud.datos !== null);
  afirmar(resultado.fotografia !== null);
});

Deno.test("V04: modalidad obligatoria", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      corregir_datos: false,
      datos: null,
    })
  );
});

Deno.test("V05: UUID invalido", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      id_solicitud: "incorrecto",
    })
  );
});

Deno.test("V06: version negativa", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      version_esperada: -1,
    })
  );
});

Deno.test("V07: version decimal", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      version_esperada: 1.5,
    })
  );
});

Deno.test("V08: version insegura", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      version_esperada: Number.MAX_SAFE_INTEGER + 1,
    })
  );
});

Deno.test("V09: campos adicionales", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      id_usuario: crypto.randomUUID(),
    })
  );
});

Deno.test("V10: nombre obligatorio", async () => {
  const datos = base();
  datos.datos.nombre = " ";

  await rechazar(() => validarSolicitud(datos));
});

Deno.test("V11: nombre demasiado largo", async () => {
  const datos = base();
  datos.datos.nombre = "a".repeat(101);

  await rechazar(() => validarSolicitud(datos));
});

Deno.test("V12: especie invalida", async () => {
  const datos = base();
  datos.datos.especie = "Ave";

  await rechazar(() => validarSolicitud(datos));
});

Deno.test("V13: sexo invalido", async () => {
  const datos = base();
  datos.datos.sexo = "Otro";

  await rechazar(() => validarSolicitud(datos));
});

Deno.test("V14: motivo obligatorio", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      motivo: "",
    })
  );
});

Deno.test("V15: motivo de 2000 caracteres", () => {
  const resultado = validarSolicitud({
    ...base(),
    motivo: "a".repeat(2000),
  });

  afirmar(resultado.motivo.length === 2000);
});

Deno.test("V16: motivo demasiado largo", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      motivo: "a".repeat(2001),
    })
  );
});

Deno.test("V17: fotografia obligatoria", async () => {
  await rechazar(() =>
    validarFormulario(
      formulario({
        ...base(),
        corregir_fotografia: true,
      }),
    )
  );
});

Deno.test("V18: fotografia no solicitada", async () => {
  await rechazar(() =>
    validarFormulario(
      formulario(base(), foto()),
    )
  );
});

Deno.test("V19: formato de fotografia invalido", async () => {
  await rechazar(() =>
    validarFotografia(
      new File(
        [new Uint8Array(20)],
        "archivo.txt",
        { type: "image/jpeg" },
      ),
    )
  );
});

Deno.test("V20: fotografia demasiado grande", async () => {
  await rechazar(() =>
    validarFotografia(
      new File(
        [new Uint8Array(5 * 1024 * 1024 + 1)],
        "grande.jpg",
      ),
    ), 413);
});

Deno.test("V21: SHA-256 conocido", async () => {
  const huella = await calcularHuella(
    new TextEncoder().encode("abc"),
  );

  afirmar(
    huella ===
      "ba7816bf8f01cfea414140de5dae2223" +
        "b00361a396177a9cb410ff61f20015ad",
  );
});

Deno.test("V22: huella determinista", async () => {
  const primera = await validarFotografia(foto());
  const segunda = await validarFotografia(foto());

  afirmar(primera.huella === segunda.huella);
  afirmar(/^[0-9a-f]{64}$/.test(primera.huella));
});

Deno.test("V23: datos duplicados", async () => {
  const form = formulario(base());

  form.append("datos", JSON.stringify(base()));

  await rechazar(() => validarFormulario(form));
});

Deno.test("V24: campo de formulario adicional", async () => {
  const form = formulario(base());

  form.set("token_procesamiento", "no permitido");

  await rechazar(() => validarFormulario(form));
});

Deno.test("V25: datos no permitidos en modalidad fotografica", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      corregir_datos: false,
      corregir_fotografia: true,
    })
  );
});

Deno.test("V26: JSON incorrecto", async () => {
  const form = new FormData();

  form.set("datos", "{");

  await rechazar(() => validarFormulario(form));
});

Deno.test("V27: cuerpo multipart valido", async () => {
  const peticion = new Request(
    "http://localhost/prueba",
    {
      method: "POST",
      body: formulario(base()),
    },
  );

  const resultado = await validarFormulario(
    await leerFormulario(peticion),
  );

  afirmar(resultado.solicitud.corregir_datos);
});

Deno.test("V28: formato HTTP no permitido", async () => {
  const peticion = new Request(
    "http://localhost/prueba",
    {
      method: "POST",
      body: "{}",
      headers: {
        "Content-Type": "application/json",
      },
    },
  );

  await rechazar(
    () => leerFormulario(peticion),
    415,
  );
});

Deno.test("V29: cuerpo excesivo sin Content-Length", async () => {
  const peticion = new Request(
    "http://localhost/prueba",
    {
      method: "POST",
      body: new Uint8Array(LIMITE_SOLICITUD + 1),
      headers: {
        "Content-Type": "multipart/form-data; boundary=prueba",
      },
    },
  );

  await rechazar(
    () => leerFormulario(peticion),
    413,
  );
});

Deno.test("V30: caracter nulo rechazado", async () => {
  await rechazar(() =>
    validarSolicitud({
      ...base(),
      motivo: "Texto\u0000invalido",
    })
  );
});
