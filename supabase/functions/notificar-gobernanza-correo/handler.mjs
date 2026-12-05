// R11 - procesamiento exclusivo de servidor. Nunca recibe destinatarios del cliente.
const enc = new TextEncoder();
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const institucional = /^[a-z0-9._+\-]+@espoch\.edu\.ec$/i;
const tokenRE = /^[0-9a-f]{64}$/;
const json = (status, body) => new Response(JSON.stringify(body), {status, headers:{'content-type':'application/json; charset=utf-8','cache-control':'no-store'}});
async function equal(a,b) {
  const x = new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(a)));
  const y = new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(b)));
  let diff = 0; for(let i=0;i<x.length;i++) diff |= x[i]^y[i]; return diff===0;
}
const b64 = s => btoa(String.fromCharCode(...enc.encode(s)));
export function crearMensaje(fila, remitente, ahora = new Date()) {
  if (!uuid.test(fila.id_envio) || !uuid.test(fila.id_solicitud) || !institucional.test(fila.correo ?? '') || !/^[a-z0-9._+\-]+@gmail\.com$/i.test(remitente)) throw new Error('Datos invalidos');
  const tipo = {renuncia:'Renuncia administrativa',destitucion:'Retiro administrativo',nombramiento:'Nombramiento administrativo'}[fila.tipo] ?? 'Gobernanza administrativa';
  const evento = {creada:'Nueva solicitud',plazo_iniciado:'Plazo programado',ejecutada:'Operacion ejecutada',rechazada:'Solicitud rechazada',cancelada:'Solicitud cancelada',expirada:'Solicitud expirada',aprobada:'Solicitud aprobada'}[fila.evento] ?? 'Actualizacion administrativa';
  const textos = {creada:'Se registró una solicitud. Sus permisos actuales se conservan mientras esté pendiente. El plazo se inicia después de los avisos obligatorios.',plazo_iniciado:'El plazo está programado. Consulte la fecha límite y la hora de inicio en Patitas ESPOCH. Si no se completan los avisos obligatorios, la solicitud se cancelará sin modificar permisos.',ejecutada:'Se ejecutó una decisión administrativa. Consulte sus roles actuales en Patitas ESPOCH.',rechazada:'La solicitud fue rechazada. Esta solicitud no modificó sus permisos.',cancelada:'La solicitud fue cancelada.',expirada:'La solicitud expiró sin alcanzar el umbral necesario.',aprobada:'La solicitud alcanzó la aprobación. Consulte su estado en Patitas ESPOCH.'};
  const fecha = fila.fecha_limite ? new Date(fila.fecha_limite) : null;
  const limite = fecha && !Number.isNaN(fecha.valueOf()) && ['creada','plazo_iniciado'].includes(fila.evento) ? '\nFecha límite (Ecuador): '+new Intl.DateTimeFormat('es-EC',{dateStyle:'full',timeStyle:'long',timeZone:'America/Guayaquil'}).format(fecha) : '';
  const cuerpo = `${tipo} - ${evento}\n\n${textos[fila.evento] ?? 'Consulte su solicitud administrativa en la aplicación.'}${limite}\n\nReferencia: ${fila.id_solicitud}\nAbra Patitas ESPOCH para revisar la información. No responda con su contraseña ni con códigos de acceso.\n`;
  const codificado = b64(cuerpo).match(/.{1,76}/g).join('\r\n');
  return [`From: Patitas ESPOCH <${remitente}>`,`To: <${fila.correo}>`,`Subject: Patitas ESPOCH - ${tipo} - ${evento}`,`Date: ${ahora.toUTCString()}`,`Message-ID: <${fila.id_envio}@gmail.com>`,'MIME-Version: 1.0','Content-Type: text/plain; charset=UTF-8','Content-Transfer-Encoding: base64','',codificado,'.',''].join('\r\n');
}
class RespuestaSMTP extends Error { constructor(codigo) { super('Respuesta SMTP'); this.codigo=codigo; } }
export async function enviarSMTP(fila, cfg, conectar, timeoutMs=18000) {
  if (!institucional.test(fila.correo ?? '')) return 'sin_destinatario';
  let mensaje; try { mensaje=crearMensaje(fila,cfg.user); } catch { return 'rechazado'; }
  let conn, vencido=false, datos=false, buffer='', timer;
  const decoder = new TextDecoder();
  const cierre = () => { try { conn?.close(); } catch {} };
  const deadline = new Promise((_, reject)=> { timer=setTimeout(()=>{vencido=true;cierre();reject(new Error('timeout'));},timeoutMs); });
  async function linea(){
    while(!buffer.includes('\r\n')){
      const b=new Uint8Array(2048); const n=await conn.read(b);
      if(!n)throw new Error('conexion cerrada'); buffer+=decoder.decode(b.subarray(0,n));
      if(buffer.length>32768)throw new Error('respuesta extensa');
    }
    const p=buffer.indexOf('\r\n'), l=buffer.slice(0,p);buffer=buffer.slice(p+2);return l;
  }
  async function respuesta(permitidos){
    let primero;
    for(let i=0;i<100;i++){
      const m=/^(\d{3})([ -])/.exec(await linea());if(!m)throw new Error('respuesta invalida');
      const c=Number(m[1]);if(primero!==undefined&&primero!==c)throw new Error('respuesta inconsistente');primero=c;
      if(m[2]===' '){if(!permitidos.includes(c))throw new RespuestaSMTP(c);return;}
    }throw new Error('respuesta extensa');
  }
  async function escribir(s){const b=enc.encode(s);let i=0;while(i<b.length){const n=await conn.write(b.subarray(i));if(!n)throw new Error('escritura');i+=n;}}
  async function cmd(s, cod){await escribir(s+'\r\n');await respuesta(cod);}
  async function run(){
    const socket=await conectar({hostname:cfg.host,port:465});if(vencido){socket.close();throw new Error('timeout');}conn=socket;
    await respuesta([220]);await cmd('EHLO patitas-espoch.local',[250]);
    await cmd('AUTH PLAIN '+b64('\0'+cfg.user+'\0'+cfg.pass),[235]);
    await cmd('MAIL FROM:<'+cfg.user+'>',[250]);await cmd('RCPT TO:<'+fila.correo+'>',[250,251]);
    await cmd('DATA',[354]);datos=true;await escribir(mensaje);await respuesta([250]);return 'aceptado';
  }
  try{return await Promise.race([run(),deadline]);}
  catch(e){if(e instanceof RespuestaSMTP){if(e.codigo>=400&&e.codigo<500)return 'reintentar';if(e.codigo>=500&&e.codigo<600)return 'rechazado';}return datos?'incierto':'reintentar';}
  finally{vencido=true;clearTimeout(timer);cierre();}
}
export function crearHandler({env, rpc, conectar}) {
  return async req=>{
    if(req.method!=='POST')return json(405,{error:'Metodo no permitido'});
    const secreto=env('GOBERNANZA_CRON_SECRET')??'', recibido=req.headers.get('x-patitas-gobernanza-secret')??'';
    if(!tokenRE.test(secreto)||!tokenRE.test(recibido)||!await equal(secreto,recibido))return json(403,{error:'Acceso denegado'});
    const cfg={host:(env('GOBERNANZA_SMTP_HOST')??'').trim().toLowerCase(),port:(env('GOBERNANZA_SMTP_PORT')??'').trim(),user:(env('GOBERNANZA_SMTP_USER')??'').trim(),pass:(env('GOBERNANZA_SMTP_PASSWORD')??'').replace(/\s/g,'')};
    if(cfg.host!=='smtp.gmail.com'||cfg.port!=='465'||!/^[a-z0-9._+\-]+@gmail\.com$/i.test(cfg.user)||!cfg.pass)return json(503,{error:'SMTP no configurado'});
    const resumen={reclamados:0,aceptados:0,reintentos:0,inciertos:0,rechazados:0,omitidos:0,errores_registro:0};
    let filas;
    try{filas=await rpc('reclamar_correos_gobernanza',{p_limite:2});if(!Array.isArray(filas)||filas.length>2)throw new Error('cola');}
    catch{return json(503,{error:'Cola no disponible'});}
    resumen.reclamados=filas.length;
    const claves={aceptado:'aceptados',reintentar:'reintentos',incierto:'inciertos',rechazado:'rechazados',sin_destinatario:'omitidos'};
    for(const fila of filas){
      if(!uuid.test(fila?.id_envio??'')||![1,2,3].includes(fila.intento)){resumen.errores_registro++;continue;}
      const resultado=await enviarSMTP(fila,cfg,conectar);
      resumen[claves[resultado]]++;
      try{if(await rpc('finalizar_correo_gobernanza',{p_id:fila.id_envio,p_intento:fila.intento,p_resultado:resultado})!==true)throw new Error('no registrado');}
      catch{resumen.errores_registro++;}
    }
    return json(resumen.errores_registro?502:200,resumen);
  };
}
