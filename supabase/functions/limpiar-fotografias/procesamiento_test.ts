import { assertEquals, assertRejects } from "jsr:@std/assert";

import {
  type DependenciasLimpieza,
  procesarLimpieza,
} from "./procesamiento.ts";

import { validarPublicId } from "./cloudinary.ts";

const idAnimal = "11111111-1111-4111-8111-111111111111";
const idSolicitud = "22222222-2222-4222-8222-222222222222";
const idLimpieza = "33333333-3333-4333-8333-333333333333";
const token = "44444444-4444-4444-8444-444444444444";

const publicId = `patitas_espoch/animales/${idAnimal}/${idSolicitud}`;

const reserva = {
  id_limpieza: idLimpieza,
  id_animal: idAnimal,
  id_solicitud: idSolicitud,
  token_procesamiento: token,
  public_id: publicId,
  huella_fotografia: "a".repeat(64),
  estado: "procesando",
};

function escenario(
  opciones: {
    reserva?: unknown;
    errorReserva?: boolean;
    errorEliminacion?: boolean;
    errorFinalizacion?: boolean;
    resultadoInconsistente?: boolean;
  } = {},
) {
  const llamadas: string[] = [];
  const eliminaciones: string[] = [];
  const resultados: unknown[] = [];

  const dependencias: DependenciasLimpieza = {
    rpc: async (nombre, parametros) => {
      llamadas.push(nombre);

      if (nombre === "reservar_limpieza_fotografica") {
        return {
          data: Object.hasOwn(opciones, "reserva") ? opciones.reserva : reserva,
          error: opciones.errorReserva ? { message: "Error simulado" } : null,
        };
      }

      resultados.push(parametros);

      return {
        data: {
          id_limpieza: idLimpieza,
          estado: opciones.resultadoInconsistente
            ? "conservada"
            : parametros.p_resultado,
        },
        error: opciones.errorFinalizacion
          ? { message: "Error simulado" }
          : null,
      };
    },

    eliminar: async (id) => {
      eliminaciones.push(id);

      if (opciones.errorEliminacion) {
        throw new Error("Fallo externo simulado");
      }

      return "eliminada";
    },
  };

  return {
    dependencias,
    llamadas,
    eliminaciones,
    resultados,
  };
}

Deno.test("F07-01: identificador valido", () => {
  assertEquals(validarPublicId(publicId), true);
});

Deno.test("F07-02: identificadores externos rechazados", () => {
  for (
    const id of [
      "",
      "../fotografia",
      "otro_proyecto/imagen",
      `${publicId}.jpg`,
      `${publicId}/extra`,
      `https://res.cloudinary.com/${publicId}`,
    ]
  ) {
    assertEquals(validarPublicId(id), false);
  }
});

Deno.test("F07-03: cola vacia", async () => {
  const e = escenario({ reserva: null });

  assertEquals(
    await procesarLimpieza(e.dependencias),
    "sin_pendientes",
  );

  assertEquals(e.eliminaciones.length, 0);
  assertEquals(e.llamadas.length, 1);
});

Deno.test("F07-04: recurso conservado", async () => {
  const e = escenario({
    reserva: {
      id_limpieza: idLimpieza,
      estado: "conservada",
    },
  });

  assertEquals(
    await procesarLimpieza(e.dependencias),
    "conservada",
  );

  assertEquals(e.eliminaciones.length, 0);
  assertEquals(e.llamadas.length, 1);
});

Deno.test("F07-05: eliminacion confirmada", async () => {
  const e = escenario();

  assertEquals(
    await procesarLimpieza(e.dependencias),
    "eliminada",
  );

  assertEquals(e.eliminaciones, [publicId]);

  assertEquals(e.resultados, [{
    p_id_limpieza: idLimpieza,
    p_token: token,
    p_resultado: "eliminada",
  }]);
});

Deno.test("F07-06: error externo recuperable", async () => {
  const e = escenario({ errorEliminacion: true });

  assertEquals(
    await procesarLimpieza(e.dependencias),
    "fallida",
  );

  assertEquals(e.resultados, [{
    p_id_limpieza: idLimpieza,
    p_token: token,
    p_resultado: "fallida",
  }]);
});

Deno.test("F07-07: reserva rechazada", async () => {
  const e = escenario({ errorReserva: true });

  await assertRejects(
    () => procesarLimpieza(e.dependencias),
  );

  assertEquals(e.eliminaciones.length, 0);
});

Deno.test("F07-08: identificador inconsistente", async () => {
  const e = escenario({
    reserva: {
      ...reserva,
      public_id: `patitas_espoch/animales/${idSolicitud}/${idAnimal}`,
    },
  });

  await assertRejects(
    () => procesarLimpieza(e.dependencias),
  );

  assertEquals(e.eliminaciones.length, 0);
});

Deno.test("F07-09: token invalido", async () => {
  const e = escenario({
    reserva: {
      ...reserva,
      token_procesamiento: "invalido",
    },
  });

  await assertRejects(
    () => procesarLimpieza(e.dependencias),
  );

  assertEquals(e.eliminaciones.length, 0);
});

Deno.test("F07-10: estado no autorizado", async () => {
  const e = escenario({
    reserva: {
      ...reserva,
      estado: "pendiente",
    },
  });

  await assertRejects(
    () => procesarLimpieza(e.dependencias),
  );

  assertEquals(e.eliminaciones.length, 0);
});

Deno.test("F07-11: fallo al registrar eliminacion", async () => {
  const e = escenario({ errorFinalizacion: true });

  await assertRejects(
    () => procesarLimpieza(e.dependencias),
  );

  assertEquals(e.eliminaciones.length, 1);
  assertEquals(e.llamadas.length, 2);
});

Deno.test("F07-12: confirmacion inconsistente", async () => {
  const e = escenario({ resultadoInconsistente: true });

  await assertRejects(
    () => procesarLimpieza(e.dependencias),
  );

  assertEquals(e.eliminaciones.length, 1);
});

Deno.test("F07-13: reserva malformada", async () => {
  for (const valor of [[], "", 123, true, {}]) {
    const e = escenario({ reserva: valor });

    await assertRejects(
      () => procesarLimpieza(e.dependencias),
    );

    assertEquals(e.eliminaciones.length, 0);
  }
});

Deno.test("F07-14: ausencia de huella impide eliminar", async () => {
  const e = escenario({
    reserva: {
      ...reserva,
      huella_fotografia: null,
    },
  });

  assertEquals(
    await procesarLimpieza(e.dependencias),
    "conservada",
  );

  assertEquals(e.eliminaciones.length, 0);

  assertEquals(e.resultados, [{
    p_id_limpieza: idLimpieza,
    p_token: token,
    p_resultado: "conservada",
  }]);
});

Deno.test("F07-15: huella invalida impide eliminar", async () => {
  const e = escenario({
    reserva: {
      ...reserva,
      huella_fotografia: "incorrecta",
    },
  });

  assertEquals(
    await procesarLimpieza(e.dependencias),
    "conservada",
  );

  assertEquals(e.eliminaciones.length, 0);
});

Deno.test("F07-16: transmitir huella al adaptador", async () => {
  const e = escenario();

  let huellaRecibida: string | null = null;

  e.dependencias.eliminar = async (id, huella) => {
    assertEquals(id, publicId);
    huellaRecibida = huella;
    return "eliminada";
  };

  assertEquals(
    await procesarLimpieza(e.dependencias),
    "eliminada",
  );

  assertEquals(huellaRecibida, "a".repeat(64));
});

Deno.test("F07-17: conservar contenido no coincidente", async () => {
  const e = escenario();

  e.dependencias.eliminar = async () => "conservada";

  assertEquals(
    await procesarLimpieza(e.dependencias),
    "conservada",
  );

  assertEquals(e.resultados, [{
    p_id_limpieza: idLimpieza,
    p_token: token,
    p_resultado: "conservada",
  }]);
});
