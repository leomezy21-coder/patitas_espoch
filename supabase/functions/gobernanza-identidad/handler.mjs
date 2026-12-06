// No almacenar ni registrar contraseñas, JWT ni respuestas de Auth.
const uuid = x => typeof x === 'string' && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(x);
function claims(jwt) {
  const parts = jwt.split('.');
  if (parts.length !== 3) throw new Error('jwt');
  const p = parts[1].replace(/-/g,'+').replace(/_/g,'/');
  return JSON.parse(atob(p.padEnd(Math.ceil(p.length / 4)*4,'=')));
}
const response = (status, body) => new Response(JSON.stringify(body), {status, headers:{'Content-Type':'application/json','Cache-Control':'no-store'}});
export function crearHandler({url, anon, service, fetcher=fetch}) {
  const base = url.replace(/\/$/, '');
  const call = (path, token, key, body) => fetcher(base+path, {
    method: body === undefined ? 'GET' : 'POST',
    headers:{apikey:key,Authorization:`Bearer ${token}`,'Content-Type':'application/json'},
    ...(body === undefined ? {} : {body:JSON.stringify(body)}),
    signal: AbortSignal.timeout(12000),
  });
  return async req => {
    if (req.method !== 'POST') return response(405,{error:'Método no permitido.'});
    if (!url || !anon || !service) return response(503,{error:'Servicio no configurado.'});
    const match = /^Bearer ([^\s]+)$/i.exec(req.headers.get('Authorization')||'');
    if (!match) return response(401,{error:'Sesión requerida.'});
    let body;
    try { const raw=await req.text(); if(raw.length>16000) return response(413,{error:'Solicitud demasiado grande.'}); body=JSON.parse(raw); } catch { return response(400,{error:'Solicitud inválida.'}); }
    // PostgreSQL no admite NUL en text. Normalizar solo el motivo, nunca la contraseña.
    const motivo = typeof body?.motivo === 'string' ? body.motivo.replace(/\u0000/g, '').trim() : '';
    if (!body || typeof body !== 'object' || !uuid(body.id_operacion) || !uuid(body.id_afectado) || !['renuncia','nombramiento'].includes(body.tipo) || !motivo || motivo.length>2000 || typeof body.contrasena!=='string' || !body.contrasena || body.contrasena.length>1024) return response(400,{error:'Datos de operación inválidos.'});
    let temporal;
    let salida;
    try {
      const actual = match[1];
      // getUser valida el token en Auth; solo después se leen sus claims.
      const userRes=await call('/auth/v1/user',actual,anon);
      if (!userRes.ok) return response(401,{error:'Sesión inválida.'});
      const user=await userRes.json();
      const original=claims(actual);
      if (!uuid(user.id) || original.sub!==user.id || !uuid(original.session_id) || typeof user.email!=='string' || !/^[^@\s]+@espoch\.edu\.ec$/i.test(user.email) || !user.email_confirmed_at) return response(403,{error:'Cuenta institucional no válida.'});
      // Consulta con el JWT del usuario, no con service_role.
      const rolesRes=await call('/rest/v1/rpc/obtener_mis_roles_asignados',actual,anon,{});
      if (!rolesRes.ok) return response(403,{error:'No autorizado.'});
      const roles=await rolesRes.json();
      if (roles.id_rol!==3 || !Array.isArray(roles.roles_asignados) || !roles.roles_asignados.some(r=>r.id_rol===3)) return response(403,{error:'Se requiere rol administrador activo.'});
      if (body.tipo==='renuncia' && body.id_afectado.toLowerCase()!==user.id.toLowerCase()) return response(403,{error:'Solo puede renunciar a su propio rol.'});
      // Autenticación fresca. Nunca usar el correo ni el actor enviados por el cliente.
      const login=await call('/auth/v1/token?grant_type=password',anon,anon,{email:user.email,password:body.contrasena});
      if (!login.ok) return response(login.status===429?429:401,{error:'No se pudo verificar la contraseña.'});
      const data=await login.json();
      if (typeof data.access_token!=='string') return response(503,{error:'Verificación incompleta.'});
      const nueva=claims(data.access_token);
      // No cerrar una sesión que coincida con la original.
      if (!uuid(nueva.session_id) || nueva.session_id===original.session_id) return response(503,{error:'No se obtuvo una sesión independiente.'});
      temporal=data.access_token;
      if (nueva.sub!==user.id || data.user?.id!==user.id || !Array.isArray(nueva.amr) || !nueva.amr.some(a=>a.method==='password')) { salida=response(403,{error:'Identidad no confirmada.'}); }
      else {
        const op=await call('/rest/v1/rpc/ejecutar_gobernanza_identidad_servidor',service,service,{
          p_id:body.id_operacion,p_actor:user.id,p_afectado:body.id_afectado,p_tipo:body.tipo,p_motivo:motivo,p_sesion_actual:original.session_id,p_sesion_verificada:nueva.session_id,
        });
        if (!op.ok) {
          const err=await op.json().catch(()=>({}));
          salida=response(err.code==='42501'?403:err.code==='22023'?409:503,{error:err.code==='22023'?'Operación no permitida por las reglas de gobernanza.':'No se pudo confirmar la operación. Consulte su estado antes de repetirla.'});
        } else { const id=await op.json(); salida=id===body.id_operacion?response(200,{id_operacion:id,estado:'ejecutada'}):response(503,{error:'Resultado no confirmado.'}); }
      }
    } catch { salida=response(503,{error:'No se pudo confirmar la operación. Consulte su estado antes de repetirla.'}); }
    finally {
      if (temporal) {
        try { const logout=await call('/auth/v1/logout?scope=local',temporal,anon,{}); if (!logout.ok) console.warn('No se confirmó cierre de sesión temporal.'); }
        catch { console.warn('No se confirmó cierre de sesión temporal.'); }
      }
    }
    return salida;
  };
}
