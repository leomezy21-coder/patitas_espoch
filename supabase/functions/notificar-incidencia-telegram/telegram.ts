export interface AvisoReclamado {
  id_sincronizacion: string;
  id_incidencia: string;
  animal: string | null;
  tipo: string | null;
  descripcion: string | null;
  fecha_registro: string;
}

export interface ResultadoTelegram {
  idMensaje: number | null;
  error: string | null;
}

function limitar(valor: string | null, defecto: string, maximo: number): string {
  const texto = (valor ?? '').trim() || defecto;
  // Cuenta unidades UTF-16 sin cortar pares sustitutos de los emoji.
  let salida = '';
  for (const caracter of texto) {
    if (salida.length + caracter.length > maximo - 1) return salida + '…';
    salida += caracter;
  }
  return salida;
}

export function construirMensaje(aviso: AvisoReclamado): string {
  const fecha = new Date(aviso.fecha_registro);
  const fechaLocal = Number.isNaN(fecha.getTime()) ? 'No disponible' :
    new Intl.DateTimeFormat('es-EC', {
      timeZone: 'America/Guayaquil', dateStyle: 'short', timeStyle: 'short',
    }).format(fecha);
  return [
    '🐾 Patitas ESPOCH | Nueva incidencia',
    '',
    `Animal: ${limitar(aviso.animal, 'Sin identificar', 200)}`,
    `Tipo: ${limitar(aviso.tipo, 'No especificado', 200)}`,
    `Descripción: ${limitar(aviso.descripcion, 'Sin descripción', 2500)}`,
    `Fecha: ${fechaLocal} (Ecuador)`,
    'Estado inicial: Reportada',
    `ID: ${aviso.id_incidencia}`,
  ].join('\n');
}

export function construirSolicitud(idGrupo: string, aviso: AvisoReclamado) {
  return {
    chat_id: idGrupo,
    text: construirMensaje(aviso),
    protect_content: true,
    link_preview_options: { is_disabled: true },
    reply_markup: {
      inline_keyboard: [[{ text: 'En atención', callback_data: `i04:a:${aviso.id_incidencia}` }]],
    },
  };
}

// Solo se reintenta una vez si Telegram confirma expresamente un límite 429
// y solicita una espera corta. Un resultado ambiguo nunca se reenvía.
export async function enviarAviso(
  token: string,
  idGrupo: string,
  aviso: AvisoReclamado,
  solicitar: typeof fetch = fetch,
  esperar: (ms: number) => Promise<void> =
    (ms) => new Promise(resolve => setTimeout(resolve, ms)),
  comprobarDisponibilidad: () => Promise<boolean> =
    async () => true,
): Promise<ResultadoTelegram> {

  for (let intento = 0; intento < 2; intento++) {

    // Verificar antes de cada intento, incluido el
    // reintento posterior a una respuesta HTTP 429.

    try {
      const disponible = await comprobarDisponibilidad();

      if (disponible !== true) {
        return {
          idMensaje: null,
          error: 'incidencia_no_disponible',
        };
      }
    } catch {
      return {
        idMensaje: null,
        error: 'validacion_no_disponible',
      };
    }

    try {
      const respuesta = await solicitar(
        `https://api.telegram.org/bot${token}/sendMessage`,
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
          },
          body: JSON.stringify(
            construirSolicitud(idGrupo, aviso),
          ),
          signal: AbortSignal.timeout(8000),
        },
      );

      if (!respuesta.ok) {

        if (respuesta.status === 429 && intento === 0) {

          const datos = await respuesta.json()
            .catch(() => null);

          const segundos = datos?.parameters?.retry_after;

          if (
            datos?.ok === false &&
            datos?.error_code === 429 &&
            typeof segundos === 'number' &&
            Number.isInteger(segundos) &&
            segundos >= 1 &&
            segundos <= 3
          ) {
            await esperar(segundos * 1000);

            // El siguiente intento volvera a comprobar
            // la disponibilidad de la incidencia.
            continue;
          }
        }

        return {
          idMensaje: null,
          error: `telegram_http_${respuesta.status}`,
        };
      }

      const datos = await respuesta.json();

      const idMensaje: unknown =
        datos?.result?.message_id;

      if (
        datos?.ok === true &&
        typeof idMensaje === 'number' &&
        Number.isSafeInteger(idMensaje) &&
        idMensaje > 0
      ) {
        return {
          idMensaje,
          error: null,
        };
      }

      return {
        idMensaje: null,
        error: 'telegram_respuesta_inesperada',
      };

    } catch {

      // No reenviar si Telegram pudo haber recibido
      // el mensaje y desconocemos el resultado.

      return {
        idMensaje: null,
        error: 'telegram_resultado_desconocido',
      };

    }
  }

  return {
    idMensaje: null,
    error: 'telegram_reintento_agotado',
  };
}
