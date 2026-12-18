import { clasificarErrorTelegram } from "./errores.ts";

const rechazo =
  "Acci\u00f3n no disponible para tu cuenta o para esta incidencia.";

const tecnico =
  "No se pudo confirmar el cambio. Comprueba el estado en Patitas ESPOCH.";

const casos: Array<[string | undefined, number, string]> = [
  ["PT409", 200, rechazo],
  ["42501", 200, rechazo],
  ["22023", 200, rechazo],
  ["40001", 502, tecnico],
  ["40P01", 502, tecnico],
  ["55P03", 502, tecnico],
  ["55000", 502, tecnico],
  ["P0001", 502, tecnico],
  ["XX000", 502, tecnico],
  [undefined, 502, tecnico],
];

casos.forEach(([codigo, estado, mensaje], indice) => {
  Deno.test(
    `TG-AUD07-${indice + 1}: ${codigo} -> ${estado}`,
    () => {
      const resultado = clasificarErrorTelegram(codigo);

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
