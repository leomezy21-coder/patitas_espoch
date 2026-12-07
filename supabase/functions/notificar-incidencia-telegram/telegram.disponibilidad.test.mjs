import test from 'node:test';
import assert from 'node:assert/strict';
import { enviarAviso } from './telegram.ts';

const aviso = {
  id_sincronizacion:
    '00000000-0000-4000-8000-000000000001',
  id_incidencia:
    '00000000-0000-4000-8000-000000000002',
  animal: 'Animal de prueba',
  tipo: 'atencion',
  descripcion: 'Prueba simulada',
  fecha_registro: '2026-12-07T12:00:00Z',
};

const respuesta429 = () => Response.json(
  {
    ok: false,
    error_code: 429,
    parameters: { retry_after: 2 },
  },
  { status: 429 },
);

const respuestaExitosa = () => Response.json({
  ok: true,
  result: { message_id: 42 },
});

test('No envia si la incidencia no esta disponible', async () => {

  let envios = 0;

  const resultado = await enviarAviso(
    'simulado',
    '-100123',
    aviso,
    async () => {
      envios++;
      return respuestaExitosa();
    },
    async () => {},
    async () => false,
  );

  assert.equal(envios, 0);
  assert.equal(resultado.idMensaje, null);
  assert.equal(
    resultado.error,
    'incidencia_no_disponible',
  );
});

test('Bloquea el reintento si la incidencia deja de estar disponible', async () => {

  let envios = 0;
  let validaciones = 0;

  const resultado = await enviarAviso(
    'simulado',
    '-100123',
    aviso,
    async () => {
      envios++;
      return respuesta429();
    },
    async () => {},
    async () => {
      validaciones++;
      return validaciones === 1;
    },
  );

  assert.equal(envios, 1);
  assert.equal(validaciones, 2);
  assert.equal(resultado.idMensaje, null);
  assert.equal(
    resultado.error,
    'incidencia_no_disponible',
  );
});

test('No envia si falla la validacion de Supabase', async () => {

  let envios = 0;

  const resultado = await enviarAviso(
    'simulado',
    '-100123',
    aviso,
    async () => {
      envios++;
      return respuestaExitosa();
    },
    async () => {},
    async () => {
      throw new Error('Servidor no disponible');
    },
  );

  assert.equal(envios, 0);
  assert.equal(resultado.idMensaje, null);
  assert.equal(
    resultado.error,
    'validacion_no_disponible',
  );
});

test('Permite reintentar si la incidencia sigue disponible', async () => {

  let envios = 0;
  let validaciones = 0;

  const resultado = await enviarAviso(
    'simulado',
    '-100123',
    aviso,
    async () => {
      envios++;
      return envios === 1
        ? respuesta429()
        : respuestaExitosa();
    },
    async () => {},
    async () => {
      validaciones++;
      return true;
    },
  );

  assert.equal(envios, 2);
  assert.equal(validaciones, 2);
  assert.equal(resultado.idMensaje, 42);
  assert.equal(resultado.error, null);
});