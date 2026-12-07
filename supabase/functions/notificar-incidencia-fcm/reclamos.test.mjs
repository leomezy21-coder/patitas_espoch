import test from 'node:test';
import assert from 'node:assert/strict';
import { procesarReclamoFcm } from './reclamos.ts';

const A = 'A'.repeat(22);
const B = 'B'.repeat(22);

function preparar(cambios = {}) {
  const registro = { validaciones: 0, envios: [], finalizaciones: [] };
  const operaciones = {
    dispositivos: [A],
    validar: async () => { registro.validaciones++; return true; },
    enviar: async (fid) => { registro.envios.push(fid); return true; },
    finalizar: async (estado) => { registro.finalizaciones.push(estado); return true; },
    ...cambios,
  };
  return { registro, operaciones };
}

test('Reclamación vigente permite enviar y finalizar', async () => {
  const { registro, operaciones } = preparar();
  assert.equal(await procesarReclamoFcm(operaciones), 'enviado');
  assert.deepEqual(registro.envios, [A]);
  assert.deepEqual(registro.finalizaciones, ['enviado']);
});

test('Reclamación expirada no envía ni finaliza', async () => {
  const { registro, operaciones } = preparar({ validar: async () => false });
  assert.equal(await procesarReclamoFcm(operaciones), 'omitido');
  assert.deepEqual(registro.envios, []);
  assert.deepEqual(registro.finalizaciones, []);
});

test('Pierde reclamación antes del segundo dispositivo', async () => {
  let validaciones = 0;
  const { registro, operaciones } = preparar({
    dispositivos: [A, B], validar: async () => ++validaciones <= 2,
  });
  assert.equal(await procesarReclamoFcm(operaciones), 'omitido');
  assert.deepEqual(registro.envios, [A]);
  assert.deepEqual(registro.finalizaciones, []);
});

test('Finalización rechazada no se cuenta como envío registrado', async () => {
  const { registro, operaciones } = preparar({ finalizar: async () => false });
  assert.equal(await procesarReclamoFcm(operaciones), 'omitido');
  assert.deepEqual(registro.envios, [A]);
});

test('Sin dispositivos finaliza correctamente', async () => {
  const { registro, operaciones } = preparar({ dispositivos: [] });
  assert.equal(await procesarReclamoFcm(operaciones), 'sin_dispositivo');
  assert.deepEqual(registro.envios, []);
  assert.deepEqual(registro.finalizaciones, ['sin_dispositivo']);
});

test('Sin dispositivos y reclamo perdido no modifica estado', async () => {
  const { registro, operaciones } = preparar({ dispositivos: [], finalizar: async () => false });
  assert.equal(await procesarReclamoFcm(operaciones), 'omitido');
  assert.deepEqual(registro.envios, []);
});

test('Fallo del proveedor permite finalizar como error', async () => {
  const { registro, operaciones } = preparar({ enviar: async () => { throw new Error('Firebase no disponible'); } });
  assert.equal(await procesarReclamoFcm(operaciones), 'error');
  assert.deepEqual(registro.finalizaciones, ['error']);
});

test('Fallo de validación detiene el despacho', async () => {
  const { registro, operaciones } = preparar({ validar: async () => { throw new Error('Supabase no disponible'); } });
  await assert.rejects(() => procesarReclamoFcm(operaciones), /Supabase no disponible/);
  assert.deepEqual(registro.envios, []);
  assert.deepEqual(registro.finalizaciones, []);
});

test('Dispositivo inválido no recibe solicitudes', async () => {
  const { registro, operaciones } = preparar({ dispositivos: ['fid-invalido'] });
  assert.equal(await procesarReclamoFcm(operaciones), 'error');
  assert.deepEqual(registro.envios, []);
  assert.deepEqual(registro.finalizaciones, ['error']);
});

test('Aceptación de un dispositivo se conserva si otro falla', async () => {
  const { registro, operaciones } = preparar({ dispositivos: [A, B], enviar: async (fid) => fid === A });
  assert.equal(await procesarReclamoFcm(operaciones), 'enviado');
  assert.deepEqual(registro.finalizaciones, ['enviado']);
});
