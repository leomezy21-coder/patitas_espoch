// R11: despachador independiente de FCM. No expone datos administrativos sensibles.
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const FID=/^[A-Za-z0-9_-]{22}$/;
const TOKEN=/^[A-Za-z0-9_-]{32,256}$/;
const json=(status,body)=>new Response(JSON.stringify(body),{status,headers:{'content-type':'application/json; charset=utf-8','cache-control':'no-store'}});
async function equal(a,b){const e=new TextEncoder();const x=new Uint8Array(await crypto.subtle.digest('SHA-256',e.encode(a)));const y=new Uint8Array(await crypto.subtle.digest('SHA-256',e.encode(b)));let d=0;for(let i=0;i<x.length;i++)d|=x[i]^y[i];return d===0;}
const b64url=(bytes)=>btoa(String.fromCharCode(...bytes)).replace(/\+/g,'-').replace(/\//g,'_').replace(/=+$/,'');
const enc=(s)=>b64url(new TextEncoder().encode(s));
export async function obtenerToken(cred,fetcher=fetch){
 const uri='https://oauth2.googleapis.com/token', now=Math.floor(Date.now()/1000);
 const jwt=enc(JSON.stringify({alg:'RS256',typ:'JWT'}))+'.'+enc(JSON.stringify({iss:cred.client_email,scope:'https://www.googleapis.com/auth/firebase.messaging',aud:uri,iat:now,exp:now+3600}));
 const pk=Uint8Array.from(atob(cred.private_key.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g,'')),c=>c.charCodeAt(0));
 const key=await crypto.subtle.importKey('pkcs8',pk,{name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['sign']);
 const sig=await crypto.subtle.sign('RSASSA-PKCS1-v1_5',key,new TextEncoder().encode(jwt));
 const r=await fetcher(uri,{method:'POST',headers:{'content-type':'application/x-www-form-urlencoded'},body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion:jwt+'.'+b64url(new Uint8Array(sig))}),signal:AbortSignal.timeout(10000)});
 if(!r.ok)throw Error('OAuth');const j=await r.json();if(typeof j.access_token!=='string'||!j.access_token)throw Error('OAuth');return j.access_token;
}
export async function despachar(fila,token,fetcher=fetch){
 if(!Array.isArray(fila.dispositivos))return 'rechazado';
 const fids=[...new Set(fila.dispositivos.filter(f=>typeof f==='string'&&FID.test(f)))];
 if(!fids.length)return 'sin_dispositivo';
 // Lote acotado; si excede el limite no realizar un envio parcial silencioso.
 if(fids.length>10)return 'rechazado';
 let ok=0, temporal=0, incierto=0;
 for(const fid of fids){
  try{
   const r=await fetcher('https://fcm.googleapis.com/v1/projects/patitas-espoch/messages:send',{method:'POST',headers:{authorization:'Bearer '+token,'content-type':'application/json'},body:JSON.stringify({message:{fid,notification:{title:'Patitas ESPOCH',body:'Tienes una actualización administrativa. Consulta la aplicación.'},data:{evento:'gobernanza',id_solicitud:fila.id_solicitud},android:{priority:'high',notification:{channel_id:'patitas_alertas_v1'}}}}),signal:AbortSignal.timeout(6000)});
   if(r.ok){ok++;continue;}
   if(r.status===429||r.status===503){temporal++;continue;}
   if(r.status>=500||r.status===408){incierto++;continue;}
   // Otros 4xx: rechazo conocido, no repetir el envio a ese dispositivo.
  }catch{incierto++;}
 }
 // Si al menos un dispositivo acepto, no repetir todo el lote (evita duplicados).
 if(ok)return 'aceptado';
 if(incierto)return 'incierto';
 if(temporal)return 'reintentar';
 return 'rechazado';
}
export function crearHandler({env,rpc,fetcher=fetch,tokenFn=obtenerToken}){
 return async req=>{
  if(req.method!=='POST')return json(405,{error:'Método no permitido'});
  const secret=env('GOBERNANZA_CRON_SECRET')??'',received=req.headers.get('x-patitas-gobernanza-secret')??'';
  if(!TOKEN.test(secret)||!TOKEN.test(received)||!await equal(secret,received))return json(403,{error:'Acceso denegado'});
  let cred,token;
  try{cred=JSON.parse(env('FIREBASE_SERVICE_ACCOUNT_JSON')??'');if(cred.project_id!=='patitas-espoch'||typeof cred.client_email!=='string'||!cred.client_email||typeof cred.private_key!=='string'||!cred.private_key)throw Error('config');token=await tokenFn(cred,fetcher);if(!token)throw Error('token');}catch{return json(503,{error:'Firebase no disponible'});}
  let filas;
  try{filas=await rpc('reclamar_push_gobernanza',{p_limite:1});if(!Array.isArray(filas)||filas.length>1)throw Error('cola');}catch{return json(503,{error:'Cola no disponible'});}
  const resumen={reclamados:filas.length,aceptados:0,omitidos:0,reintentos:0,inciertos:0,rechazados:0,errores_registro:0};
  const keys={aceptado:'aceptados',sin_dispositivo:'omitidos',reintentar:'reintentos',incierto:'inciertos',rechazado:'rechazados'};
  for(const f of filas){
   if(!UUID.test(f?.id_envio??'')||!UUID.test(f?.id_solicitud??'')||![1,2,3].includes(f.intento)){resumen.errores_registro++;continue;}
   const result=await despachar(f,token,fetcher);resumen[keys[result]]++;
   try{if(await rpc('finalizar_push_gobernanza',{p_id:f.id_envio,p_intento:f.intento,p_resultado:result})!==true)throw Error('registro');}catch{resumen.errores_registro++;}
  }
  return json(resumen.errores_registro?502:200,resumen);
 };
}
