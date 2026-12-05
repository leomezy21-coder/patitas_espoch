// Entrada de servidor. No registrar secretos ni cuerpos de correo.
import { crearHandler } from './handler.mjs';
const env = (nombre: string) => Deno.env.get(nombre);
async function rpc(nombre: string, parametros: Record<string, unknown>) {
  const url = env('SUPABASE_URL');
  const key = env('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !key) throw new Error('Servidor sin configurar');
  const response = await fetch(`${url}/rest/v1/rpc/${nombre}`, {
    method: 'POST', headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(parametros), signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Error('Error RPC');
  return await response.json();
}
Deno.serve(crearHandler({env, rpc, conectar: (opciones: {hostname:string;port:number}) => Deno.connectTls(opciones)}));
