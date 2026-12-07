export type EstadoFinalFcm = 'enviado' | 'sin_dispositivo' | 'error';
export type ResultadoReclamoFcm = EstadoFinalFcm | 'omitido';

interface OperacionesReclamoFcm {
  dispositivos: string[];
  validar: () => Promise<boolean>;
  enviar: (fid: string) => Promise<boolean>;
  finalizar: (estado: EstadoFinalFcm) => Promise<boolean>;
}

const FID_REGEX = /^[A-Za-z0-9_-]{22}$/;

export async function procesarReclamoFcm(
  operaciones: OperacionesReclamoFcm,
): Promise<ResultadoReclamoFcm> {
  const { dispositivos, validar, enviar, finalizar } = operaciones;

  // No enviar ni finalizar una reclamación que ya no nos pertenece.
  if (await validar() !== true) return 'omitido';

  if (dispositivos.length === 0) {
    return await finalizar('sin_dispositivo') === true
      ? 'sin_dispositivo' : 'omitido';
  }

  let aceptadoPorFcm = false;
  for (const fid of dispositivos) {
    if (!FID_REGEX.test(fid)) continue;

    // Validar otra vez antes de cada envío. Un fallo de Supabase
    // debe detener el despacho, no tratarse como un fallo de Firebase.
    if (await validar() !== true) return 'omitido';
    try {
      if (await enviar(fid) === true) aceptadoPorFcm = true;
    } catch {
      // Conservar la posibilidad de enviar a los demás dispositivos.
    }
  }

  const estado: EstadoFinalFcm = aceptadoPorFcm ? 'enviado' : 'error';
  // La RPC verifica atómicamente la propiedad de la reclamación.
  return await finalizar(estado) === true ? estado : 'omitido';
}
