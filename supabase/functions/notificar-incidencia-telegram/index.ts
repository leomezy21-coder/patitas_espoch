import { timingSafeEqual } from 'node:crypto';
import { createClient } from 'npm:@supabase/supabase-js@2';
import { enviarAviso, type AvisoReclamado } from './telegram.ts';

const codificador = new TextEncoder();

function autorizar(solicitud: Request): boolean {
  const esperado = Deno.env.get('PATITAS_TELEGRAM_CRON_SECRET') ?? '';
  const recibido = solicitud.headers.get('x-patitas-telegram-secret') ?? '';
  if (esperado.length < 32) return false;
  const claveEsperada = codificador.encode(esperado);
  const claveRecibida = codificador.encode(recibido);
  return claveEsperada.length === claveRecibida.length &&
    timingSafeEqual(claveRecibida, claveEsperada);
}

Deno.serve(async (solicitud) => {
  if (solicitud.method !== 'POST') {
    return Response.json({ error: 'Usa POST.' }, { status: 405 });
  }
  if (!autorizar(solicitud)) {
    return Response.json({ error: 'Acceso restringido.' }, { status: 403 });
  }

  const token = Deno.env.get('TELEGRAM_BOT_TOKEN');
  const idGrupo = Deno.env.get('TELEGRAM_CHAT_ID');
  const url = Deno.env.get('SUPABASE_URL');
  const claveServicio = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!token || !idGrupo || !url || !claveServicio) {
    return Response.json({ error: 'Falta configurar I04.' }, { status: 500 });
  }
  // Segundo bloqueo: no reclamar datos hasta revisar el grupo destinatario.
  if (Deno.env.get('TELEGRAM_GRUPO_AUTORIZADO') !== 'true') {
    return Response.json({ enviados: 0, motivo: 'grupo_no_habilitado' });
  }

  const cliente = createClient(url, claveServicio, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error: errorReclamo } = await cliente
    .rpc('reclamar_aviso_telegram_general');
  if (errorReclamo) {
    return Response.json({ error: 'No se pudo reclamar un aviso.' }, { status: 500 });
  }
  const aviso: AvisoReclamado | undefined = data?.[0];
  if (!aviso) return Response.json({ enviados: 0 });

  const resultado = await enviarAviso(token, idGrupo, aviso);
  // Conserva el finalizador y la clave de operación histórica del SQL 31.
  const { data: registrado, error: errorRegistro } = await cliente
    .rpc('finalizar_aviso_telegram_piloto', {
      p_id_sincronizacion: aviso.id_sincronizacion,
      p_id_mensaje: resultado.idMensaje,
      p_error: resultado.error,
    });
  if (errorRegistro || registrado !== true) {
    return Response.json({ error: 'No se pudo cerrar el registro del aviso.' }, { status: 500 });
  }
  if (resultado.idMensaje === null) {
    return Response.json({ enviados: 0, error: resultado.error }, { status: 502 });
  }
  return Response.json({ enviados: 1, id_incidencia: aviso.id_incidencia });
});
