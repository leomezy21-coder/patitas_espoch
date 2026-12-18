export function clasificarErrorFotografia(
  codigo: string | undefined,
): { estado: number; mensaje: string } {
  if (codigo === "42501") {
    return {
      estado: 403,
      mensaje: "Los permisos o la disponibilidad de la ficha cambiaron.",
    };
  }

  if (["40001", "40P01", "55P03"].includes(codigo ?? "")) {
    return {
      estado: 503,
      mensaje:
        "No se pudo confirmar temporalmente la operaci\u00f3n. Comprueba el estado de la ficha antes de reintentar.",
    };
  }

  if (["PT409", "55000", "22023", "P0001"].includes(codigo ?? "")) {
    return {
      estado: 409,
      mensaje:
        "La ficha cambi\u00f3 durante la operaci\u00f3n. Actual\u00edzala.",
    };
  }

  return {
    estado: 502,
    mensaje: "No se pudo confirmar la sustituci\u00f3n.",
  };
}
