// Prueba el nodo que responde, con un Telegram de mentira.
// Uso: node --test nodo-telegram/pruebas/*.test.mjs
import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';

const { TelegramResponde } = createRequire(import.meta.url)('../TelegramResponde.node.js');

let servidor, baseUrl, enviados;
before(async () => {
  servidor = createServer(async (pedido, respuesta) => {
    const cuerpo = [];
    for await (const parte of pedido) cuerpo.push(parte);
    if (pedido.url.endsWith('/sendMessage')) enviados.push(JSON.parse(Buffer.concat(cuerpo)).text);
    respuesta.end(JSON.stringify({ ok: true, result: { message_id: 7 } }));
  }).listen(0, '127.0.0.1');
  await new Promise((r) => servidor.once('listening', r));
  baseUrl = `http://127.0.0.1:${servidor.address().port}`;
});
after(() => servidor.close());

const responder = async (texto) => {
  enviados = [];
  const valores = { operacion: 'enviar', chat: '5', texto, botones: '[]', gestos: '{}' };
  const [[{ json }]] = await TelegramResponde.prototype.execute.call({
    getInputData: () => [{}],
    getCredentials: async () => ({ accessToken: '1:SECRETO', baseUrl }),
    getNodeParameter: (nombre) => valores[nombre],
  });
  assert.deepEqual(json, { externo: 'tg:5:7', error: null });
  return enviados;
};

test('una hora o un precio no se corta entre dos líneas', async () => {
  assert.deepEqual(await responder('Sábado 2, de 9:00 a. m. a 12:00 p. m. Cuesta S/ 90.'), ['Sábado 2, de 9:00\u00a0a.\u00a0m. a 12:00\u00a0p.\u00a0m. Cuesta S/\u00a090.']);
});
test('cada párrafo sale en su mensaje', async () => {
  assert.deepEqual(await responder('Hola.\n\n¿Qué día?'), ['Hola.', '¿Qué día?']);
});
