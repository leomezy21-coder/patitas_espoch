export function clasificarErrorTelegram(
  codigo: string | undefined,
): { estado: number; mensaje: string } {
  const rechazo = ["42501", "22023", "PT409"].includes(codigo ?? "");

  return {
    estado: rechazo ? 200 : 502,
    mensaje: rechazo
      ? "Acci\u00f3n no disponible para tu cuenta o para esta incidencia."
      : "No se pudo confirmar el cambio. Comprueba el estado en Patitas ESPOCH.",
  };
}
