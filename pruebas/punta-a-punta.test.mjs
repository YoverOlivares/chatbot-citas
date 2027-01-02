// Conversa con el chatbot instalado, a través del simulador, como lo haría un paciente. Lo ejecuta herramientas/probar.sh.
//
// Solo mira lo que entra y lo que sale. Por eso sirve también si rehaces el chatbot en otro lenguaje: tiene que pasar igual.
import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';

const { SIMULADOR = 'http://127.0.0.1:8080', CODIGO, WHATSAPP, VERIFICACION, FIRMA } = process.env; // sin los de WhatsApp, esa parte se salta
const pedir = async (ruta, datos) => (await fetch(SIMULADOR + ruta, datos && { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(datos) })).json();
const estado = () => pedir('/estado');
const dormir = (segundos) => new Promise((listo) => setTimeout(listo, segundos * 1000));
const hasta = async (condicion, segundos = 60) => {
  for (const fin = Date.now() + segundos * 1000; Date.now() < fin; await dormir(0.3)) {
    const valor = await condicion();
    if (valor) return valor;
  }
  throw new Error(`No pasó en ${segundos} segundos: ${condicion}`);
};

let ultimo = 1000 + (Date.now() % 1e6) * 100; // chats nuevos en cada corrida
const nuevo = () => {
  const chat = ++ultimo;
  const recibidos = async (tipo) => (await estado()).recibidos.filter((r) => r.chat === String(chat) && (!tipo || r.tipo === tipo));
  return {
    chat,
    recibidos,
    escribe: (texto, pasos, mas) => pedir('/paciente', { chat, texto: pasos ? `${texto} @@${JSON.stringify(pasos)}` : texto, ...mas }),
    recibe: (patron, segundos) => hasta(async () => (await recibidos()).find((r) => patron.test(r.texto)), segundos),
  };
};
const peticiones = async (texto) => (await estado()).peticiones.filter((p) => p.entrada.includes(texto));

// El primer día con lugar, desde pasado mañana. "cual" elige la hora: 0 es la primera y -1 la última.
const horaLibre = async (p, cual) => {
  for (let n = 2; ; n++) {
    const pregunta = `¿qué horas tienen? ${p.chat}-${n}`, fecha = new Date(Date.now() + n * 864e5).toISOString().slice(0, 10);
    await p.escribe(pregunta, [{ usa: 'horas_libres', con: { servicio: '1', fecha } }, { dice: `Reviso el ${n}.` }]);
    const { resultado } = await hasta(async () => (await estado()).herramientas.find((h) => h.entrada.includes(pregunta)));
    await p.recibe(new RegExp(`Reviso el ${n}\\.`));
    const hora = JSON.stringify(resultado).match(/"horas":\[([^\]]*)\]/)?.[1].match(/\d\d:\d\d/g)?.at(cual);
    if (hora) return { fecha, hora };
  }
};

describe('El recorrido completo', { concurrency: true }, () => {
describe('Telegram', { concurrency: true }, () => {
  test('se presenta y contesta tal cual, sin romperse con caracteres raros', async () => {
    const p = nuevo(), raro = 'La limpieza <b>cuesta</b> S/ 90 & "nada más" *de verdad_';
    await p.escribe('¿cuánto cuesta la limpieza?', [{ dice: raro }]);
    const respuesta = await p.recibe(/nada más/);
    assert.equal(respuesta.texto, raro);
    assert.match((await p.recibidos())[0].texto, /^Bue.*, soy el asistente virtual de/);
    assert.deepEqual(respuesta.botones, []);
  });

  test('agenda en dos pasos: resumen con botones y confirmación', async (t) => {
    const p = nuevo();
    const libre = await horaLibre(p, 0);
    await p.escribe('Soy Ana Ruiz Soto, esa hora está bien', [{ usa: 'preparar_cita', con: { servicio: '1', ...libre, paciente: 'Ana Ruiz Soto' } }, { dice: 'Evaluación dental para Ana Ruiz Soto. ¿Confirma?' }]);
    assert.deepEqual((await p.recibe(/¿Confirma\?/)).botones, ['Sí, confirmo', 'No, quiero cambiar algo']);
    await p.escribe('Sí, confirmo', [{ usa: 'confirmar_solicitud' }, { dice: '$CONFIRMACION' }]);
    const confirmacion = await p.recibe(/Cita n\.º \d+/);
    assert.match(confirmacion.texto, /quedó registrada[\s\S]*Evaluación dental[\s\S]*Ana Ruiz Soto/);
    await t.test('con su tarjeta y una reacción', async () => {
      assert.equal(confirmacion.tipo, 'imagen');
      assert.deepEqual((await p.recibidos('reaccion')).map((r) => r.emoji), ['🎉']);
    });
    // Y desde ahí la IA sabe que la cita existe.
    await p.escribe(`¿qué citas tengo? ${p.chat}`);
    const [{ instrucciones }] = await hasta(async () => { const x = await peticiones(`citas tengo? ${p.chat}`); return x.length && x; });
    assert.match(instrucciones, /n\.º \d+: Evaluación dental, .* a nombre de Ana Ruiz Soto/);
  });

  test('si la IA dice que agendó y no agendó, se corrige antes de contestar', async () => {
    const p = nuevo();
    await p.escribe('hola', [{ usa: 'confirmar_solicitud' }, { dice: 'Su cita quedó registrada.' }]);
    await p.recibe(/todavía no he registrado ningún cambio/);
  });

  test('si la persona duda y la IA confirma igual, no recibe ninguna confirmación', async () => {
    const p = nuevo();
    const libre = await horaLibre(p, -1);
    await p.escribe('Soy Luis Soto Paz, esa hora', [{ usa: 'preparar_cita', con: { servicio: '1', ...libre, paciente: 'Luis Soto Paz' } }, { dice: 'Evaluación dental para Luis Soto Paz. ¿Confirma?' }]);
    await p.recibe(/¿Confirma\?/);
    await p.escribe('déjame pensarlo', [{ usa: 'confirmar_solicitud' }, { dice: 'Su cita quedó registrada.' }]);
    const respuesta = await p.recibe(/Todavía no está registrado/);
    assert.equal(respuesta.tipo, 'texto');
    assert.deepEqual(await p.recibidos('imagen'), []);
    assert.ok((await p.recibidos()).every((r) => !/quedó registrada|Cita n\.º/.test(r.texto)));
  });

  test('junta lo que se escribe por partes y contesta una vez', async () => {
    const p = nuevo();
    await p.escribe('hola');
    await p.escribe('quería saber');
    await p.escribe(`cuánto está la limpieza ${p.chat}`, [{ dice: 'Cuesta S/ 90.' }]);
    await p.recibe(/Cuesta S\/ 90\./);
    const pedidas = await peticiones(`limpieza ${p.chat}`);
    assert.equal(pedidas.length, 1);
    assert.match(pedidas[0].entrada, /^hola\nquería saber\ncuánto está la limpieza/);
  });

  test('un mensaje entregado dos veces se contesta una', async () => {
    const p = nuevo();
    await p.escribe('¿atienden los sábados?', [{ dice: 'Sí, hasta la una.' }], { repetir: 2 });
    await p.recibe(/hasta la una/);
    await dormir(8);
    assert.equal((await p.recibidos()).filter((r) => /hasta la una/.test(r.texto)).length, 1);
  });

  test('un "gracias" se contesta sin gastar en la IA', async () => {
    const p = nuevo();
    await p.escribe('¿dónde quedan?', [{ dice: 'En el centro.' }]);
    await p.recibe(/En el centro/);
    await p.escribe('gracias');
    await p.recibe(/^(Con gusto|A usted|Para servirle|De nada, que esté bien)\.$/);
    assert.equal((await estado()).peticiones.filter((x) => x.entrada === 'gracias').length, 0);
  });

  test('si la IA se cae, pide un momento y contesta después sin que le repitan nada', async () => {
    const p = nuevo();
    await p.escribe('¿tienen estacionamiento?', [{ falla: 500, segundos: 15 }, { dice: 'No tenemos, disculpe la demora.' }]);
    await p.recibe(/Deme un momento/);
    await p.recibe(/disculpe la demora/, 90);
  });

  test('una nota de voz se pasa a texto y se contesta', async () => {
    const p = nuevo();
    await p.escribe(undefined, undefined, { extra: { voice: { file_id: 'nota', duration: 3 } } });
    await p.recibe(/Entendido/);
    assert.equal((await peticiones('hola, quiero una limpieza')).length, 1);
  });

  test('si un envío falla por un momento, lo repite sin duplicar', async () => {
    const p = nuevo();
    await p.escribe('¿aceptan tarjeta?', [{ dice: 'Sí, también tarjeta.' }], { tropiezo: 1 });
    await p.recibe(/también tarjeta/);
    assert.equal((await p.recibidos()).filter((r) => /también tarjeta/.test(r.texto)).length, 1);
  });

  test('no conversa con otros bots ni en grupos', async () => {
    const otroBot = nuevo(), grupo = nuevo();
    await otroBot.escribe('hola', undefined, { bot: true });
    await grupo.escribe('hola a todos', undefined, { tipo: 'group' });
    await dormir(12);
    assert.deepEqual([...(await otroBot.recibidos()), ...(await grupo.recibidos())], []);
  });

  test('pasa el caso a recepción, y lo que contesta recepción le llega al paciente', { skip: !CODIGO }, async () => {
    const recepcion = nuevo(), p = nuevo();
    await recepcion.escribe(`/recepcion ${CODIGO}`);
    await recepcion.recibe(/llegarán a este chat/);
    await p.escribe('quiero hablar con una persona', [{ usa: 'derivar_a_persona', con: { motivo: `Pide una persona ${p.chat}`, urgente: false } }, { dice: 'Ya le avisé a recepción.' }]);
    await p.recibe(/Ya le avisé/);
    const aviso = await recepcion.recibe(new RegExp(`Aviso n\\.º \\d+[\\s\\S]*Pide una persona ${p.chat}`));
    await recepcion.escribe('Buenas, le llamo en un rato', undefined, { extra: { reply_to_message: { message_id: aviso.id } } });
    await p.recibe(/^Recepción: Buenas, le llamo en un rato$/);
  });
});

describe('WhatsApp', { concurrency: true, skip: !WHATSAPP }, () => {
  const mensaje = (de, texto) => JSON.stringify({ entry: [{ changes: [{ field: 'messages', value: { metadata: { phone_number_id: '333' }, contacts: [{ wa_id: de, profile: { name: 'Rita' } }],
    messages: [{ from: de, id: `wamid.${de}`, timestamp: String(Math.floor(Date.now() / 1000)), type: 'text', text: { body: texto } }] } }] }] });
  const enviar = (cuerpo, firma) => fetch(WHATSAPP, { method: 'POST', headers: { 'content-type': 'application/json', 'x-hub-signature-256': `sha256=${createHmac('sha256', firma).update(cuerpo).digest('hex')}` }, body: cuerpo });
  const recibidos = async (de) => (await estado()).recibidos.filter((r) => r.chat === de && r.tipo === 'whatsapp');

  test('Meta comprueba la dirección con el código correcto', async () => {
    const reto = (codigo) => fetch(`${WHATSAPP}?hub.mode=subscribe&hub.challenge=4321&hub.verify_token=${codigo}`);
    assert.equal(await (await reto(VERIFICACION)).text(), '4321');
    assert.equal((await reto('otro')).status, 403);
  });
  test('contesta lo que viene firmado', async () => {
    const de = `519${++ultimo}`;
    await enviar(mensaje(de, `¿cuánto cuesta? @@${JSON.stringify([{ dice: 'Cuesta S/ 90.' }])}`), FIRMA);
    await hasta(async () => (await recibidos(de)).some((r) => /Cuesta S\/ 90\./.test(r.texto)));
    assert.equal((await recibidos(de)).length, 1);
  });
  test('ignora lo que no viene de Meta', async () => {
    const de = `519${++ultimo}`;
    await enviar(mensaje(de, 'hola'), 'una firma inventada');
    await dormir(12);
    assert.deepEqual(await recibidos(de), []);
  });
});
});
