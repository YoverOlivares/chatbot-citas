// Prueba el nodo que pasa a texto las notas de voz, con un Telegram y un OpenAI de mentira. No gasta.
// Uso: node --test nodo-telegram/pruebas/*.test.mjs
import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { createRequire } from 'node:module';

const { TelegramTranscribe } = createRequire(import.meta.url)('../TelegramTranscribe.node.js');

// Una nota de voz con la forma de las de verdad: dos cabeceras y paquetes Opus de 60 ms, 50 por página.
// "dice" es la duración que declaran sus marcas de tiempo, que un cliente modificado puede cambiar.
const pagina = (paquetes, muestras) => {
  const tramos = paquetes.flatMap((p) => [...Array(Math.floor(p.length / 255)).fill(255), p.length % 255]);
  const cabeza = Buffer.alloc(27);
  cabeza.write('OggS');
  cabeza.writeBigInt64LE(BigInt(Math.round(muestras)), 6);
  cabeza[26] = tramos.length;
  return Buffer.concat([cabeza, Buffer.from(tramos), ...paquetes]);
};
const nota = (segundos, dice = segundos, paquete = Buffer.from([24, 1, 2])) => {
  const total = Math.round(segundos / 0.06);
  const paginas = Array.from({ length: Math.ceil(total / 50) }, (_, i) => pagina(Array(Math.min(50, total - i * 50)).fill(paquete), dice * 48000));
  return Buffer.concat([pagina([Buffer.from('OpusHead\x01\x01\0\0\x80\xbb\0\0\0\0\0', 'latin1')], 0), pagina([Buffer.from('OpusTags')], 0), ...paginas]);
};

let servidor, raiz, archivo, contesta, pedidos;
const CLAVES = { telegramApi: { accessToken: '1:SECRETO' }, openAiApi: { apiKey: 'sk-SECRETO' } };
before(async () => {
  servidor = createServer(async (pedido, respuesta) => {
    const cuerpo = [];
    for await (const parte of pedido) cuerpo.push(parte);
    pedidos.push({ url: pedido.url, cuerpo: Buffer.concat(cuerpo).toString('latin1') });
    const [estado, datos] = pedido.url.endsWith('/getFile')
      ? [200, { ok: true, result: { file_id: 'a', file_size: archivo.length, file_path: 'voice/a.oga' } }]
      : pedido.url.startsWith('/file/') ? [200, archivo] : contesta();
    respuesta.writeHead(estado).end(Buffer.isBuffer(datos) ? datos : JSON.stringify(datos));
  }).listen(0, '127.0.0.1');
  await new Promise((r) => servidor.once('listening', r));
  raiz = `http://127.0.0.1:${servidor.address().port}`;
});
after(() => servidor.close());

const escuchar = async (audio, { openai = () => [200, { text: 'hola' }], maximo = 60, base = raiz } = {}) => {
  [archivo, contesta, pedidos] = [audio, openai, []];
  const [[{ json }]] = await new TelegramTranscribe().execute.call({
    getInputData: () => [{ json: {} }],
    getCredentials: async (cual) => ({ ...CLAVES[cual], baseUrl: base, url: `${raiz}/v1` }),
    getNodeParameter: (cual) => ({ archivo: 'a', maximo, modelo: 'gpt-transcribe' })[cual],
  });
  return { ...json, pagadas: pedidos.filter((p) => p.url === '/v1/audio/transcriptions') };
};

test('pasa a texto una nota de voz normal', async () => {
  const r = await escuchar(nota(12));
  assert.deepEqual([r.texto, r.error, r.pagadas.length], ['hola', null, 1]);
  assert.match(r.pagadas[0].cuerpo, /gpt-transcribe/);
  assert.equal((await escuchar(nota(60))).error, null, 'justo en el límite');
});

test('no paga lo que pasa del límite, diga lo que diga el audio sobre su duración', async () => {
  for (const audio of [nota(90), nota(600, 1), nota(600, 0), nota(90, 1, Buffer.from([11, 3, 7])), nota(5, 600)]) {
    const r = await escuchar(audio);
    assert.deepEqual([r.error, r.pagadas.length], ['largo', 0]);
  }
});

test('no paga lo que no es una nota de voz', async () => {
  for (const audio of [Buffer.from('ID3 una canción'), Buffer.alloc(0), Buffer.from('OggS'), Buffer.concat([nota(5), Buffer.from('algo más')])]) {
    const r = await escuchar(audio);
    assert.match(r.error, /no es una nota de voz/);
    assert.equal(r.pagadas.length, 0);
  }
});

test('un fallo pasajero se intenta una vez más; uno definitivo, no', async () => {
  let veces = 0;
  assert.equal((await escuchar(nota(5), { openai: () => (++veces === 1 ? [500, {}] : [200, { text: 'sí' }]) })).texto, 'sí');
  const sinSaldo = await escuchar(nota(5), { openai: () => [429, { error: { code: 'insufficient_quota', message: 'x' } }] });
  assert.deepEqual([sinSaldo.error, sinSaldo.pagadas.length], ['La cuenta de OpenAI se quedó sin saldo', 1]);
});

test('ni el token ni la clave salen en el resultado', async () => {
  for (const opciones of [{ openai: () => [401, {}] }, { openai: () => [400, { error: { message: 'mal' } }] }, { base: 'http://127.0.0.1:1' }]) {
    const { pagadas, ...visible } = await escuchar(nota(5), opciones);
    assert.ok(visible.error);
    assert.doesNotMatch(JSON.stringify(visible), /SECRETO|127\.0\.0\.1/);
  }
});
