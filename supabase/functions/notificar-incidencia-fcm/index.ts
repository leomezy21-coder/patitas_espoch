// Patitas ESPOCH — I03 / RF-17. Despacho FCM por solicitud de usuario o Cron.
// Credenciales únicamente en Supabase Edge Function Secrets (nunca en Flutter).
// IMPORTANTE: verify_jwt = false requiere los controles de este archivo.
// SQL 76h: reclamaciones individuales y finalización protegida.

import { createClient } from 'npm:@supabase/supabase-js@2';
import {
  procesarReclamoFcm,
  type EstadoFinalFcm,
} from './reclamos.ts';

const cabeceras = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, apikey, x-client-info, content-type, x-patitas-cron-secret',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Content-Type': 'application/json; charset=utf-8',
};

const responder = (estado: number, cuerpo: Record<string, unknown>) =>
  new Response(JSON.stringify(cuerpo), { status: estado, headers: cabeceras });

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const MAX_INCIDENCIAS_POR_CRON = 3; // MVP: limitar trabajo y duración de una ejecución.
const SEGUNDOS_LEASE = 600; // Vigencia de 10 minutos, según SQL 76h.

interface CuentaServicioFirebase {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
}

interface NotificacionReclamada {
  id_notificacion: string;
  id_usuario: string;
  titulo: string | null;
  mensaje: string | null;
  id_reclamo: string;
  intento: number;
}

interface Incidencia {
  id_incidencia: string;
  id_usuario_reporta: string;
  tipo: string;
  estado: string;
}

interface Resultado {
  id_incidencia: string;
  enviadas: number;
  sin_dispositivo: number;
  fallidas: number;
  reclamadas: number;
  omitidas: number;
}

type ClienteAdministrador = ReturnType<typeof createClient<any, 'public'>>;

// SQL 72: comprobar disponibilidad con permisos exclusivos del servidor.
async function incidenciaDisponibleFcm(
  admin: ClienteAdministrador,
  idIncidencia: string,
  idNotificacion: string | null = null,
): Promise<boolean> {
  const { data, error } = await admin.rpc('incidencia_fcm_disponible', {
    p_id_incidencia: idIncidencia,
    p_id_notificacion: idNotificacion,
  });
  if (error || typeof data !== 'boolean') {
    throw new Error('No se pudo comprobar la disponibilidad de la incidencia.');
  }
  return data;
}

function base64Url(bytes: Uint8Array): string {
  let binario = '';
  for (const byte of bytes) binario += String.fromCharCode(byte);
  return btoa(binario).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function codificar(texto: string): string {
  return base64Url(new TextEncoder().encode(texto));
}

function clavePkcs8(pem: string): ArrayBuffer {
  const base64 = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, '')
    .replace(/-----END PRIVATE KEY-----/g, '')
    .replace(/\s+/g, '');
  const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
  return bytes.buffer;
}

async function obtenerTokenAccesoFcm(credencial: CuentaServicioFirebase): Promise<string> {
  const ahora = Math.floor(Date.now() / 1000);
  // El destino OAuth es fijo: no permitir URLs arbitrarias en credenciales.
  const tokenUri = 'https://oauth2.googleapis.com/token';
  const encabezado = codificar(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const carga = codificar(JSON.stringify({
    iss: credencial.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: tokenUri,
    iat: ahora,
    exp: ahora + 3600,
  }));
  const entrada = `${encabezado}.${carga}`;
  const clave = await crypto.subtle.importKey(
    'pkcs8', clavePkcs8(credencial.private_key),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign'],
  );
  const firma = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5', clave, new TextEncoder().encode(entrada),
  );
  const assertion = `${entrada}.${base64Url(new Uint8Array(firma))}`;
  const respuesta = await fetch(tokenUri, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion,
    }),
    signal: AbortSignal.timeout(10000),
  });
  if (!respuesta.ok) throw new Error('Falló la autenticación OAuth de Firebase.');
  const datos = await respuesta.json();
  if (typeof datos?.access_token !== 'string' || datos.access_token.length === 0) {
    throw new Error('Firebase OAuth no devolvió un token de acceso.');
  }
  return datos.access_token;
}

async function compararSecretos(recibido: string, esperado: string): Promise<boolean> {
  if (recibido.length < 32 || esperado.length < 32) return false;
  // Compara hashes de longitud fija sin salir anticipadamente por carácter.
  const enc = new TextEncoder();
  const a = new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(recibido)));
  const b = new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(esperado)));
  let diferencia = 0;
  for (let i = 0; i < a.length; i++) diferencia |= a[i] ^ b[i];
  return diferencia === 0;
}

// SQL 76h: comprobar la propiedad y vigencia de la reclamación.
async function reclamoVigenteFcm(
  admin: ClienteAdministrador,
  idIncidencia: string,
  idNotificacion: string,
  idReclamo: string,
): Promise<boolean> {
  const { data, error } = await admin.rpc('reclamo_fcm_vigente', {
    p_id_incidencia: idIncidencia,
    p_id_notificacion: idNotificacion,
    p_id_reclamo: idReclamo,
  });

  if (error || typeof data !== 'boolean') {
    throw new Error('No se pudo comprobar la reclamación FCM.');
  }
  return data;
}

// SQL 76h: la RPC valida y finaliza bajo bloqueo de la notificación.
async function finalizarNotificacionFcm(
  admin: ClienteAdministrador,
  idNotificacion: string,
  idReclamo: string,
  estado: EstadoFinalFcm,
): Promise<boolean> {
  const { data, error } = await admin.rpc('finalizar_notificacion_fcm', {
    p_id_notificacion: idNotificacion,
    p_id_reclamo: idReclamo,
    p_estado: estado,
  });

  if (error || typeof data !== 'boolean') {
    throw new Error('No se pudo finalizar la reclamación FCM.');
  }
  return data;
}

function eventoParaNotificacion(
  noti: NotificacionReclamada,
): 'registro' | 'cambio_estado' {
  // Los títulos se generan en los triggers SQL 22, no en el cliente.
  return String(noti.titulo ?? '').startsWith('Nueva incidencia:')
    ? 'registro'
    : 'cambio_estado';
}

async function despacharIncidencia(
  admin: ClienteAdministrador,
  idIncidencia: string,
  tokenAccesoFcm: string,
  proyectoFirebase: string,
): Promise<Resultado> {
  const resultado: Resultado = {
    id_incidencia: idIncidencia,
    enviadas: 0,
    sin_dispositivo: 0,
    fallidas: 0,
    reclamadas: 0,
    omitidas: 0,
  };

  // SQL 72: excluir fichas eliminadas antes de consultar o reclamar.
  if (!await incidenciaDisponibleFcm(admin, idIncidencia)) {
    return resultado;
  }

  const { data: incidencia, error: errorIncidencia } = await admin
    .from('incidencias')
    .select('id_incidencia,id_usuario_reporta,tipo,estado')
    .eq('id_incidencia', idIncidencia)
    .single();

  if (errorIncidencia || !incidencia) {
    throw new Error('Incidencia no encontrada.');
  }

  // SQL 76h: reclamar y obtener el identificador individual de cada intento.
  const { data, error: errorReclamo } = await admin.rpc(
    'reclamar_notificaciones_fcm_v2',
    { p_id_incidencia: idIncidencia },
  );

  if (errorReclamo || !Array.isArray(data)) {
    throw new Error('No se pudo reclamar la cola FCM.');
  }

  // No realizar envíos si la respuesta de la cola es inválida.
  if (data.some((fila) =>
    typeof fila?.id_notificacion !== 'string' ||
    !UUID_REGEX.test(fila.id_notificacion) ||
    typeof fila?.id_reclamo !== 'string' ||
    !UUID_REGEX.test(fila.id_reclamo) ||
    typeof fila?.id_usuario !== 'string' ||
    !UUID_REGEX.test(fila.id_usuario) ||
    !Number.isInteger(fila?.intento) ||
    fila.intento < 1 || fila.intento > 3
  )) {
    throw new Error('La cola contiene reclamaciones inválidas.');
  }

  const pendientes = data as NotificacionReclamada[];
  resultado.reclamadas = pendientes.length;

  if (pendientes.length === 0) return resultado;

  const idsUsuarios = [...new Set(pendientes.map((n) => n.id_usuario))];
  const { data: dispositivos, error: errorDispositivos } = await admin
    .from('dispositivos_fcm')
    .select('id_usuario,token_fcm')
    .in('id_usuario', idsUsuarios);

  if (errorDispositivos) {
    // Las reclamaciones siguen en procesamiento para su recuperación.
    throw new Error('No fue posible consultar los dispositivos FCM.');
  }

  const porUsuario = new Map<string, string[]>();
  for (const dispositivo of dispositivos ?? []) {
    const idUsuario = String(dispositivo.id_usuario);
    const fid = String(dispositivo.token_fcm ?? '').trim();
    if (!fid) continue;
    porUsuario.set(idUsuario, [...(porUsuario.get(idUsuario) ?? []), fid]);
  }

  const endpoint =
    `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(proyectoFirebase)}/messages:send`;
  const datosIncidencia = incidencia as Incidencia;

  for (const noti of pendientes) {
    const estado = await procesarReclamoFcm({
      dispositivos: porUsuario.get(noti.id_usuario) ?? [],

      // Validar antes de cada intento de envío a un dispositivo.
      validar: () => reclamoVigenteFcm(
        admin,
        idIncidencia,
        noti.id_notificacion,
        noti.id_reclamo,
      ),

      // Nunca actualizar estado_envio directamente.
      finalizar: (estadoFinal) => finalizarNotificacionFcm(
        admin,
        noti.id_notificacion,
        noti.id_reclamo,
        estadoFinal,
      ),

      enviar: async (fid) => {
        const respuesta = await fetch(endpoint, {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${tokenAccesoFcm}`,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            message: {
              fid,
              notification: {
                title: String(noti.titulo ?? 'Patitas ESPOCH'),
                body: String(noti.mensaje ?? ''),
              },
              data: {
                id_incidencia: idIncidencia,
                id_notificacion: noti.id_notificacion,
                evento: eventoParaNotificacion(noti),
                estado: String(datosIncidencia.estado ?? ''),
                tipo: String(datosIncidencia.tipo ?? ''),
              },
              android: {
                priority: 'high',
                notification: { channel_id: 'patitas_alertas_v1' },
              },
            },
          }),
          signal: AbortSignal.timeout(10000),
        });

        // HTTP 2xx indica aceptación por FCM, no entrega física garantizada.
        return respuesta.ok;
      },
    });

    switch (estado) {
      case 'enviado':
        resultado.enviadas++;
        break;
      case 'sin_dispositivo':
        resultado.sin_dispositivo++;
        break;
      case 'error':
        resultado.fallidas++;
        break;
      case 'omitido':
        resultado.omitidas++;
        break;
    }
  }

  // Conservar la auditoría original del despacho.
  // Las reclamaciones individuales se conservan como historial de intentos.
  const { error: errorBitacora } = await admin
    .from('sincronizaciones_incidencias')
    .insert({
      id_incidencia: idIncidencia,
      servicio: 'fcm',
      estado: resultado.fallidas > 0
        ? (resultado.enviadas > 0 ? 'parcial' : 'error')
        : (resultado.omitidas > 0 ? 'parcial' : 'enviado'),
      datos_enviados: {
        destinatarios: idsUsuarios.length,
        reclamadas: resultado.reclamadas,
        omitidas: resultado.omitidas,
      },
      respuesta: `enviadas=${resultado.enviadas}, sin_dispositivo=${resultado.sin_dispositivo}, fallidas=${resultado.fallidas}, omitidas=${resultado.omitidas}`,
      fecha_envio: new Date().toISOString(),
      reintentos: 0,
    });

  if (errorBitacora) {
    throw new Error('El despacho finalizó, pero falló su auditoría.');
  }
  return resultado;
}

Deno.serve(async (peticion: Request) => {
  if (peticion.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: cabeceras });
  }
  if (peticion.method !== 'POST') return responder(405, { mensaje: 'Método no permitido.' });

  const url = Deno.env.get('SUPABASE_URL');
  const anon = Deno.env.get('SUPABASE_ANON_KEY');
  const servicio = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const firebaseJson = Deno.env.get('FIREBASE_SERVICE_ACCOUNT_JSON');
  if (!url || !anon || !servicio) {
    return responder(503, { mensaje: 'Falta configuración de Supabase en el servidor.' });
  }

  let cuerpo: Record<string, unknown>;
  try {
    const entrada = await peticion.json();
    if (!entrada || typeof entrada !== 'object' || Array.isArray(entrada)) {
      return responder(400, { mensaje: 'Se requiere un objeto JSON.' });
    }
    cuerpo = entrada as Record<string, unknown>;
  } catch {
    return responder(400, { mensaje: 'JSON inválido.' });
  }

  const modoCron = cuerpo.modo === 'pendientes';
  const opciones = { auth: { persistSession: false, autoRefreshToken: false } };
  const admin = createClient(url, servicio, opciones);

  if (modoCron) {
    // Entrada exclusiva para Supabase Cron. NO aceptar un JWT de usuario aquí.
    const secreto = Deno.env.get('PATITAS_CRON_SECRET') ?? '';
    const recibido = peticion.headers.get('x-patitas-cron-secret') ?? '';
    if (!await compararSecretos(recibido, secreto)) {
      return responder(401, { mensaje: 'Despacho del servidor no autorizado.' });
    }
  } else {
    // Ruta Flutter: incluso con verify_jwt=false, validar JWT y rol en Auth.
    const autorizacion = peticion.headers.get('Authorization') ?? '';
    if (!autorizacion.startsWith('Bearer ')) {
      return responder(401, { mensaje: 'Debes iniciar sesión.' });
    }
    const cliente = createClient(url, anon, {
      ...opciones, global: { headers: { Authorization: autorizacion } },
    });
    const { data: sesion, error: errorSesion } = await cliente.auth.getUser(
      autorizacion.slice(7),
    );
    if (errorSesion || !sesion?.user) {
      return responder(401, { mensaje: 'La sesión no es válida.' });
    }
    const { data: perfil, error: errorPerfil } = await admin.from('perfiles_usuario')
      .select('id_rol,activo').eq('id_usuario', sesion.user.id).single();
    if (errorPerfil || !perfil?.activo || ![1, 2, 3].includes(perfil.id_rol)) {
      return responder(403, { mensaje: 'Perfil sin autorización.' });
    }

    const idIncidencia = typeof cuerpo.id_incidencia === 'string'
      ? cuerpo.id_incidencia.trim() : '';
    const evento = typeof cuerpo.evento === 'string'
      ? cuerpo.evento.trim().toLowerCase() : '';
    if (!UUID_REGEX.test(idIncidencia) || !['registro', 'cambio_estado'].includes(evento)) {
      return responder(400, { mensaje: 'Incidencia o evento inválido.' });
    }
    // No revelar ni despachar incidencias de fichas eliminadas.
    try {
      if (!await incidenciaDisponibleFcm(admin, idIncidencia)) {
        return responder(404, { success: false, mensaje: 'Incidencia no encontrada.' });
      }
    } catch {
      return responder(503, { success: false, mensaje: 'No se pudo comprobar la incidencia.' });
    }

    const { data: incidencia, error: errorIncidencia } = await admin.from('incidencias')
      .select('id_usuario_reporta').eq('id_incidencia', idIncidencia).single();
    if (errorIncidencia || !incidencia) {
      return responder(404, { mensaje: 'Incidencia no encontrada.' });
    }
    if (evento === 'registro' &&
      incidencia.id_usuario_reporta !== sesion.user.id && ![2, 3].includes(perfil.id_rol)) {
      return responder(403, { mensaje: 'No puedes despachar este reporte.' });
    }
    if (evento === 'cambio_estado' && ![2, 3].includes(perfil.id_rol)) {
      return responder(403, { mensaje: 'Solo el personal puede despachar cambios de estado.' });
    }

    if (!firebaseJson) {
      return responder(503, { success: false, mensaje: 'Firebase sin configurar.' });
    }
    try {
      // Revalidar tras comprobar los permisos y antes de solicitar el token OAuth.
      if (!await incidenciaDisponibleFcm(admin, idIncidencia)) {
        return responder(404, { success: false, mensaje: 'Incidencia no encontrada.' });
      }
      const credencial = JSON.parse(firebaseJson) as CuentaServicioFirebase;
      if (credencial?.project_id !== 'patitas-espoch' ||
          !credencial.client_email || !credencial.private_key) {
        throw new Error('Proyecto Firebase incorrecto o credenciales incompletas.');
      }
      const token = await obtenerTokenAccesoFcm(credencial);
      const resultado = await despacharIncidencia(admin, idIncidencia, token, credencial.project_id);
      return responder(resultado.fallidas === 0 ? 200 : 502, {
        success: resultado.fallidas === 0,
        evento,
        ...resultado,
      });
    } catch {
      return responder(502, { success: false, mensaje: 'No se pudo completar el envío FCM.' });
    }
  }

  // Ruta del servidor, tras validar PATITAS_CRON_SECRET.
  if (!firebaseJson) {
    return responder(503, { success: false, mensaje: 'Firebase sin configurar.' });
  }
  let credencial: CuentaServicioFirebase;
  let token: string;
  try {
    credencial = JSON.parse(firebaseJson) as CuentaServicioFirebase;
    if (credencial?.project_id !== 'patitas-espoch' ||
        !credencial.client_email || !credencial.private_key) {
      throw new Error('Credenciales inválidas.');
    }
    token = await obtenerTokenAccesoFcm(credencial);
  } catch {
    return responder(502, { success: false, mensaje: 'No se pudo autenticar con Firebase.' });
  }

  // SQL 24 lista solamente incidencias con al menos una notificación elegible.
  const { data: elegibles, error: errorListado } = await admin
    .rpc('listar_incidencias_fcm_elegibles', {
      p_limite: MAX_INCIDENCIAS_POR_CRON,
      p_max_reintentos: 3,
      p_segundos_expiracion_procesando: SEGUNDOS_LEASE,
    });
  if (errorListado || !Array.isArray(elegibles)) {
    return responder(503, { success: false, mensaje: 'La cola del servidor no está disponible.' });
  }

  const resultados: Resultado[] = [];
  let errores = 0;
  for (const fila of elegibles) {
    const id = String(fila?.id_incidencia ?? '');
    if (!UUID_REGEX.test(id)) continue;
    try {
      resultados.push(await despacharIncidencia(admin, id, token, credencial.project_id));
    } catch {
      errores++;
      // La cola conserva el intento; el lease recupera una interrupción.
    }
  }
  return responder(errores === 0 ? 200 : 502, {
    success: errores === 0,
    modo: 'pendientes',
    incidencias_procesadas: resultados.length,
    fallos_procesamiento: errores,
    enviadas: resultados.reduce((a, r) => a + r.enviadas, 0),
    fallidas: resultados.reduce((a, r) => a + r.fallidas, 0),
    sin_dispositivo: resultados.reduce((a, r) => a + r.sin_dispositivo, 0),
    omitidas: resultados.reduce((a, r) => a + r.omitidas, 0),
  });
});
