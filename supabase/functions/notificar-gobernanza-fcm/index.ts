import { crearHandler } from './handler.mjs';
const env = (name: string) => Deno.env.get(name);
async function rpc(name: string, params: Record<string, unknown>) {
  const url = env('SUPABASE_URL'), key = env('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !key) throw new Error('Servidor sin configurar');
  const r = await fetch(`${url}/rest/v1/rpc/${name}`, {
    method: 'POST', headers: { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(params), signal: AbortSignal.timeout(10000),
  });
  if (!r.ok) throw new Error('Error RPC');
  return await r.json();
}
Deno.serve(crearHandler({ env, rpc }));
