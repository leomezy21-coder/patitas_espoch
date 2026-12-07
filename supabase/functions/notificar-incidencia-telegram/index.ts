import { timingSafeEqual } from 'node:crypto';
import { createClient } from 'npm:@supabase/supabase-js@2';
import { enviarAviso, type AvisoReclamado } from './telegram.ts';

const codificador = new TextEncoder();

type ClienteAdministrador = ReturnType<
  typeof createClient<any, 'public'>
>;

// =====================================================
// AUTORIZACION DEL PROGRAMADOR
// =====================================================

function autorizar(solicitud: Request): boolean {
  const esperado =
    Deno.env.get('PATITAS_TELEGRAM_CRON_SECRET') ?? '';

  const recibido =
    solicitud.headers.get('x-patitas-telegram-secret') ?? '';

  if (esperado.length < 32) return false;

  const claveEsperada = codificador.encode(esperado);
  const claveRecibida = codificador.encode(recibido);

  return claveEsperada.length === claveRecibida.length &&
    timingSafeEqual(claveRecibida, claveEsperada);
}

// =====================================================
// FINALIZACION Y AUDITORIA DEL AVISO
// =====================================================

async function finalizarAviso(
  cliente: ClienteAdministrador,
  idSincronizacion: string,
  idMensaje: number | null,
  motivoError: string | null,
): Promise<boolean> {
  const { data: registrado, error } = await cliente.rpc(
    'finalizar_aviso_telegram_piloto',
    {
      p_id_sincronizacion: idSincronizacion,
      p_id_mensaje: idMensaje,
      p_error: motivoError,
    },
  );

  return !error && registrado === true;
}

// =====================================================
// EDGE FUNCTION
// =====================================================

Deno.serve(async (solicitud) => {
  // ---------------------------------------------------
  // 1. Validar metodo HTTP y autorizacion
  // ---------------------------------------------------

  if (solicitud.method !== 'POST') {
    return Response.json(
      { error: 'Usa POST.' },
      { status: 405 },
    );
  }

  if (!autorizar(solicitud)) {
    return Response.json(
      { error: 'Acceso restringido.' },
      { status: 403 },
    );
  }

  // ---------------------------------------------------
  // 2. Verificar configuracion del servidor
  // ---------------------------------------------------

  const token = Deno.env.get('TELEGRAM_BOT_TOKEN');

  const idGrupo = Deno.env.get('TELEGRAM_CHAT_ID');

  const url = Deno.env.get('SUPABASE_URL');

  const claveServicio = Deno.env.get(
    'SUPABASE_SERVICE_ROLE_KEY',
  );

  if (!token || !idGrupo || !url || !claveServicio) {
    return Response.json(
      { error: 'Falta configurar I04.' },
      { status: 500 },
    );
  }

  // No reclamar datos si el grupo no esta autorizado.

  if (
    Deno.env.get('TELEGRAM_GRUPO_AUTORIZADO') !== 'true'
  ) {
    return Response.json({
      enviados: 0,
      omitidos: 0,
      motivo: 'grupo_no_habilitado',
    });
  }

  // ---------------------------------------------------
  // 3. Crear cliente del servidor
  // ---------------------------------------------------

  const cliente = createClient<any, 'public'>(
    url,
    claveServicio,
    {
      auth: {
        persistSession: false,
        autoRefreshToken: false,
      },
    },
  );

  // ---------------------------------------------------
  // 4. Reclamar un aviso elegible
  //
  // El SQL 73 excluye las fichas eliminadas.
  // ---------------------------------------------------

  const { data, error: errorReclamo } = await cliente
    .rpc('reclamar_aviso_telegram_general');

  if (errorReclamo) {
    return Response.json(
      {
        error: 'No se pudo reclamar un aviso.',
      },
      { status: 500 },
    );
  }

  const aviso: AvisoReclamado | undefined = data?.[0];

  if (!aviso) {
    return Response.json({
      enviados: 0,
      omitidos: 0,
    });
  }

  // ---------------------------------------------------
  // 5. Verificar disponibilidad antes del envio
  //
  // La ficha o la incidencia pudieron cambiar
  // despues de reclamar el aviso.
  // ---------------------------------------------------

  const {
    data: disponible,
    error: errorDisponibilidad,
  } = await cliente.rpc(
    'aviso_telegram_disponible',
    {
      p_id_sincronizacion: aviso.id_sincronizacion,
      p_id_incidencia: aviso.id_incidencia,
    },
  );

  const falloValidacion =
    Boolean(errorDisponibilidad) ||
    typeof disponible !== 'boolean';

  // Nunca enviar si la validacion falla.

  if (falloValidacion || disponible !== true) {
    const motivo = falloValidacion
      ? 'validacion_no_disponible'
      : 'incidencia_no_disponible';

    // Cerrar la reclamacion sin inventar un nuevo
    // estado de sincronizacion.

    const registrado = await finalizarAviso(
      cliente,
      aviso.id_sincronizacion,
      null,
      motivo,
    );

    if (!registrado) {
      return Response.json(
        {
          enviados: 0,
          omitidos: 1,
          error: 'No se pudo cerrar el aviso omitido.',
        },
        { status: 500 },
      );
    }

    if (falloValidacion) {
      return Response.json(
        {
          enviados: 0,
          omitidos: 1,
          error: 'No se pudo verificar la incidencia.',
        },
        { status: 503 },
      );
    }

    return Response.json({
      enviados: 0,
      omitidos: 1,
      motivo: 'incidencia_no_disponible',
    });
  }

  // ---------------------------------------------------
  // 6. Enviar aviso a Telegram
  //
  // Se conserva el formato y los botones originales
  // implementados en telegram.ts.
  // ---------------------------------------------------

  const resultado = await enviarAviso(
  token,
  idGrupo,
  aviso,
  undefined,
  undefined,
  async () => {

    const { data, error } = await cliente.rpc(
      'aviso_telegram_disponible',
      {
        p_id_sincronizacion: aviso.id_sincronizacion,
        p_id_incidencia: aviso.id_incidencia,
      },
    );

    if (error || typeof data !== 'boolean') {
      throw new Error(
        'No se pudo comprobar la disponibilidad del aviso.',
      );
    }

    return data;
  },
);

  // ---------------------------------------------------
  // 7. Registrar el resultado real del envio
  // ---------------------------------------------------

  const registrado = await finalizarAviso(
    cliente,
    aviso.id_sincronizacion,
    resultado.idMensaje,
    resultado.error,
  );

  if (!registrado) {
    return Response.json(
      {
        error: 'No se pudo cerrar el registro del aviso.',
      },
      { status: 500 },
    );
  }
if (
  resultado.error === 'incidencia_no_disponible' ||
  resultado.error === 'validacion_no_disponible'
) {
  return Response.json(
    {
      enviados: 0,
      omitidos: 1,
      motivo: resultado.error,
    },
    {
      status:
        resultado.error === 'validacion_no_disponible'
          ? 503
          : 200,
    },
  );
}
  if (resultado.idMensaje === null) {
    return Response.json(
      {
        enviados: 0,
        omitidos: 0,
        error: resultado.error,
      },
      { status: 502 },
    );
  }

  // ---------------------------------------------------
  // 8. Confirmar resultado
  // ---------------------------------------------------

  return Response.json({
    enviados: 1,
    omitidos: 0,
    id_incidencia: aviso.id_incidencia,
  });
});