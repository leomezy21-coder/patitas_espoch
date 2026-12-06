import { test } from 'node:test';
import assert from 'node:assert/strict';
import { crearHandler } from './handler.mjs';
const actor='11111111-1111-4111-8111-111111111111';
const objetivo='22222222-2222-4222-8222-222222222222';
const id='33333333-3333-4333-8333-333333333333';
const original='44444444-4444-4444-8444-444444444444';
const nueva='55555555-5555-4555-8555-555555555555';
const jwt = session_id => 'x.'+Buffer.from(JSON.stringify({sub:actor,session_id,amr:[{method:'password'}]})).toString('base64url')+'.x';
const res = (body,status=200) => new Response(JSON.stringify(body),{status});
function montar({loginStatus=200}={}) {
  const llamadas=[];
  const handler=crearHandler({url:'http://local.test',anon:'anon-simulado',service:'service-simulado',fetcher:async(url,opts)=>{
    const path=new URL(url).pathname;
    const body=opts.body===undefined?undefined:JSON.parse(opts.body);
    llamadas.push({path,body,auth:opts.headers.Authorization});
    if(path==='/auth/v1/user') return res({id:actor,email:'prueba@espoch.edu.ec',email_confirmed_at:'2026-01-01'});
    if(path.endsWith('/obtener_mis_roles_asignados')) return res({id_rol:3,roles_asignados:[{id_rol:3}]});
    if(path==='/auth/v1/token') return loginStatus===200?res({access_token:jwt(nueva),user:{id:actor}}):res({},loginStatus);
    if(path.endsWith('/ejecutar_gobernanza_identidad_servidor')) return res(id);
    if(path==='/auth/v1/logout') return res({});
    throw Error('Ruta inesperada');
  }});
  const ejecutar=(motivo,contrasena='  ejemplo!  ')=>handler(new Request('http://local.test',{method:'POST',headers:{Authorization:`Bearer ${jwt(original)}`},body:JSON.stringify({id_operacion:id,id_afectado:objetivo,tipo:'nombramiento',motivo,contrasena})}));
  return {llamadas,ejecutar};
}
test('elimina NUL del motivo sin modificar la contraseña ni cerrar la sesión original',async()=>{
  const {llamadas,ejecutar}=montar(); const r=await ejecutar('  Nombra\u0000miento\nválido\u0000  ');
  assert.equal(r.status,200); assert.equal((await r.json()).estado,'ejecutada');
  assert.equal(llamadas[2].body.password,'  ejemplo!  ');
  assert.equal(llamadas[3].body.p_motivo,'Nombramiento\nválido');
  assert.equal(llamadas[4].auth,`Bearer ${jwt(nueva)}`);
});
test('motivo vacío después de normalizar se rechaza sin llamar Auth',async()=>{
 const {llamadas,ejecutar}=montar();assert.equal((await ejecutar(' \u0000\u0000 ')).status,400);assert.equal(llamadas.length,0);
});
test('motivo demasiado largo se rechaza',async()=>{
 const {llamadas,ejecutar}=montar();assert.equal((await ejecutar('a'.repeat(2001)+'\u0000')).status,400);assert.equal(llamadas.length,0);
});
test('contraseña incorrecta no ejecuta RPC privilegiada',async()=>{
 const {llamadas,ejecutar}=montar({loginStatus:400});assert.equal((await ejecutar('Motivo válido','incorrecta')).status,401);assert.equal(llamadas.length,3);
});
test('motivo no textual rechazado',async()=>{
 const {llamadas,ejecutar}=montar();assert.equal((await ejecutar(123)).status,400);assert.equal(llamadas.length,0);
});
