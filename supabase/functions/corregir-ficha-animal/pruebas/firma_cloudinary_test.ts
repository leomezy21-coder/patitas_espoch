import { createHash } from "node:crypto";

import { firmaCloudinary } from "../../registrar-animal/validacion.mjs";

function afirmar(condicion: boolean, mensaje: string): void {
  if (!condicion) {
    throw new Error(mensaje);
  }
}

Deno.test("C21 - Firma SHA-256 correcta", async () => {
  const parametros = {
    timestamp: "1700000000",
    public_id: "patitas/prueba",
    overwrite: "false",
  };

  const secreto = "secreto_exclusivo_de_prueba";

  const contenido =
    "overwrite=false&public_id=patitas/prueba&timestamp=1700000000" +
    secreto;

  const esperada = createHash("sha256")
    .update(contenido, "utf8")
    .digest("hex");

  const obtenida = await firmaCloudinary(parametros, secreto);

  afirmar(
    obtenida === esperada,
    "La firma no coincide con SHA-256",
  );

  afirmar(
    /^[a-f0-9]{64}$/.test(obtenida),
    "Formato de firma incorrecto",
  );
});

Deno.test("C22 - Orden determinista de parametros", async () => {
  const primera = await firmaCloudinary(
    {
      timestamp: "1700000000",
      public_id: "patitas/prueba",
      overwrite: "false",
    },
    "secreto_prueba",
  );

  const segunda = await firmaCloudinary(
    {
      overwrite: "false",
      public_id: "patitas/prueba",
      timestamp: "1700000000",
    },
    "secreto_prueba",
  );

  afirmar(
    primera === segunda,
    "El orden de insercion altera la firma",
  );
});

Deno.test("C23 - Firma sensible al contenido y secreto", async () => {
  const parametros = {
    public_id: "patitas/prueba",
    timestamp: "1700000000",
  };

  const original = await firmaCloudinary(
    parametros,
    "secreto_prueba",
  );

  const otrosParametros = await firmaCloudinary(
    {
      ...parametros,
      timestamp: "1700000001",
    },
    "secreto_prueba",
  );

  const otroSecreto = await firmaCloudinary(
    parametros,
    "otro_secreto_prueba",
  );

  afirmar(
    original !== otrosParametros,
    "La firma no detecta cambios en los parametros",
  );

  afirmar(
    original !== otroSecreto,
    "La firma no detecta cambios en el secreto",
  );
});
