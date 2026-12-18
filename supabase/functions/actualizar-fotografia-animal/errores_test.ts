import { clasificarErrorFotografia } from "./errores.ts";

const conflicto =
  "La ficha cambi\u00f3 durante la operaci\u00f3n. Actual\u00edzala.";

const tecnico =
  "No se pudo confirmar temporalmente la operaci\u00f3n. Comprueba el estado de la ficha antes de reintentar.";

const permisos = "Los permisos o la disponibilidad de la ficha cambiaron.";

const desconocido = "No se pudo confirmar la sustituci\u00f3n.";

const casos: Array<[string | undefined, number, string]> = [
  ["PT409", 409, conflicto],
  ["40001", 503, tecnico],
  ["40P01", 503, tecnico],
  ["55P03", 503, tecnico],
  ["42501", 403, permisos],
  ["55000", 409, conflicto],
  ["22023", 409, conflicto],
  ["P0001", 409, conflicto],
  ["XX000", 502, desconocido],
  [undefined, 502, desconocido],
];

casos.forEach(([codigo, estado, mensaje], indice) => {
  Deno.test(
    `FOTO-AUD07-${indice + 1}: ${codigo} -> ${estado}`,
    () => {
      const resultado = clasificarErrorFotografia(codigo);

      if (resultado.estado !== estado) {
        throw new Error(
          `Estado esperado: ${estado}. Obtenido: ${resultado.estado}`,
        );
      }

      if (resultado.mensaje !== mensaje) {
        throw new Error(`Mensaje inesperado: ${resultado.mensaje}`);
      }
    },
  );
});
