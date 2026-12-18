import { assertEquals, assertRejects } from "jsr:@std/assert";

import { eliminarFotografia } from "./cloudinary.ts";

import {
  type ConfiguracionCloudinary,
  type TransporteHttp,
} from "../corregir-ficha-animal/cloudinary.ts";

const config: ConfiguracionCloudinary = {
  habilitado: true,
  supabaseUrl: "https://pruebas.supabase.co",
  nube: "patitas_pruebas",
  clave: "clave-ficticia",
  secreto: "secreto-ficticio",
};

const publicId =
  "patitas_espoch/animales/11111111-1111-4111-8111-111111111111/22222222-2222-4222-8222-222222222222";

const huella = "a".repeat(64);

Deno.test("F07-C01: sin huella no existe comunicacion externa", async () => {
  let llamadas = 0;

  const transporte: TransporteHttp = async () => {
    llamadas++;
    throw new Error("Comunicacion no permitida");
  };

  assertEquals(
    await eliminarFotografia(config, publicId, null, transporte),
    "conservada",
  );

  assertEquals(llamadas, 0);
});

Deno.test("F07-C02: entorno deshabilitado", async () => {
  let llamadas = 0;

  const transporte: TransporteHttp = async () => {
    llamadas++;
    throw new Error("Comunicacion no permitida");
  };

  await assertRejects(() =>
    eliminarFotografia(
      { ...config, habilitado: false },
      publicId,
      huella,
      transporte,
    )
  );

  assertEquals(llamadas, 0);
});

Deno.test("F07-C03: entorno local bloqueado", async () => {
  let llamadas = 0;

  const transporte: TransporteHttp = async () => {
    llamadas++;
    throw new Error("Comunicacion no permitida");
  };

  await assertRejects(() =>
    eliminarFotografia(
      { ...config, supabaseUrl: "http://127.0.0.1:54321" },
      publicId,
      huella,
      transporte,
    )
  );

  assertEquals(llamadas, 0);
});

Deno.test("F07-C04: ausencia remota recuperable", async () => {
  const metodos: string[] = [];

  const transporte: TransporteHttp = async (_, opciones) => {
    metodos.push(opciones?.method ?? "GET");

    return new Response(null, { status: 404 });
  };

  await assertRejects(() =>
    eliminarFotografia(config, publicId, huella, transporte)
  );

  assertEquals(metodos, ["GET"]);
});

Deno.test("F07-C05: error de consulta impide eliminar", async () => {
  const metodos: string[] = [];

  const transporte: TransporteHttp = async (_, opciones) => {
    metodos.push(opciones?.method ?? "GET");

    return new Response(null, { status: 503 });
  };

  await assertRejects(() =>
    eliminarFotografia(config, publicId, huella, transporte)
  );

  assertEquals(metodos, ["GET"]);
});

Deno.test("F07-C06: referencia remota invalida", async () => {
  const metodos: string[] = [];

  const transporte: TransporteHttp = async (_, opciones) => {
    metodos.push(opciones?.method ?? "GET");

    return Response.json({
      public_id: "otro/recurso",
      secure_url: "https://example.com/foto.jpg",
    });
  };

  await assertRejects(() =>
    eliminarFotografia(config, publicId, huella, transporte)
  );

  assertEquals(metodos, ["GET"]);
});

Deno.test("F07-C07: identificador ajeno rechazado", async () => {
  let llamadas = 0;

  const transporte: TransporteHttp = async () => {
    llamadas++;
    throw new Error("Comunicacion no permitida");
  };

  await assertRejects(() =>
    eliminarFotografia(
      config,
      "otro_proyecto/fotografia",
      huella,
      transporte,
    )
  );

  assertEquals(llamadas, 0);
});
