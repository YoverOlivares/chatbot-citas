// Un Telegram, una OpenAI y un Meta de mentira, para probar el chatbot completo sin claves y sin gastar.
//
// Hablan como los de verdad en lo que el chatbot usa. No saben nada de n8n: sirven igual para probar una versión
// escrita en otro lenguaje. Basta con apuntar las direcciones aquí:
//   Telegram  http://simulador:8080, con un token que empiece con "1:"      OpenAI  http://simulador:8080/v1      Meta  http://simulador:8080/meta
//
// La prueba escribe como paciente con POST /paciente y mira lo que pasó con GET /estado.
// Lo que "piensa" la IA viaja en el propio mensaje, después de "@@". Es una lista de pasos:
//   { "usa": "horas_libres", "con": { ... } }   llama a una herramienta
//   { "dice": "texto" }                         contesta. $CONFIRMACION es la que devolvió la base
//   { "falla": 500, "segundos": 15 }            se cae ese tiempo, y después sigue con el paso siguiente
import { createServer } from 'node:http';

const estado = {
  recibidos: [],     // lo que le llegó a cada chat: { chat, tipo, texto, botones, cita, emoji }
  peticiones: [],    // lo que le pidieron a la IA: { instrucciones, entrada }
  herramientas: [],  // lo que devolvieron las herramientas: { entrada, resultado }
  audios: 0,         // notas de voz pasadas a texto
};
let novedades = [], numero = 1, espera = null, caidas = {}, tropiezos = {}, ids = {};
const siguiente = (chat) => (ids[chat] = (ids[chat] ?? 0) + 1);

const json = (res, codigo, datos) => res.writeHead(codigo, { 'content-type': 'application/json' }).end(JSON.stringify(datos));
const bien = (res, result) => json(res, 200, { ok: true, result });
const mal = (res, error_code, description) => json(res, error_code, { ok: false, error_code, description });
const formulario = (cuerpo) => Object.fromEntries([...cuerpo.matchAll(/name="([\w[\]]+)"(; filename="[^"]*")?\r\n(?:Content-Type:[^\r\n]*\r\n)?\r\n([\s\S]*?)\r\n--/g)]
  .map(([, campo, archivo, valor]) => [campo, archivo ? valor.length : Buffer.from(valor, 'latin1').toString()]));

// ---------------------------------------------------------------- Telegram
const entregar = () => {
  if (!espera || !novedades.length) return;
  clearTimeout(espera.reloj);
  bien(espera.res, novedades);
  espera = null;
};
// Una nota de voz con la forma de las de verdad: cabeceras Opus y un paquete de 60 ms por cada 0.06 segundos.
const pagina = (paquetes, muestras) => {
  const cabeza = Buffer.alloc(27);
  cabeza.write('OggS');
  cabeza.writeBigInt64LE(BigInt(muestras), 6);
  cabeza[26] = paquetes.length;
  return Buffer.concat([cabeza, Buffer.from(paquetes.map((p) => p.length)), ...paquetes]);
};
const NOTA = Buffer.concat([pagina([Buffer.from('OpusHead')], 0), pagina([Buffer.from('OpusTags')], 0), pagina(Array(50).fill(Buffer.from([24, 1, 2])), 144000)]);

const telegram = (res, metodo, datos) => {
  const chat = String(datos.chat_id ?? '');
  if (metodo === 'getMe') return bien(res, { id: 1, is_bot: true, username: 'bot_de_prueba' });
  if (metodo === 'getFile') return bien(res, { file_id: datos.file_id, file_size: NOTA.length, file_path: 'voice/nota.oga' });
  if (metodo === 'getUpdates') {
    if (datos.offset) novedades = novedades.filter((n) => n.update_id >= datos.offset);
    if (espera) { clearTimeout(espera.reloj); mal(espera.res, 409, 'Conflict: terminated by other getUpdates request'); }
    const esta = { res, reloj: setTimeout(() => { if (espera === esta) espera = null; bien(res, []); }, (datos.timeout ?? 0) * 1000) };
    espera = esta;
    res.on('close', () => { if (espera === esta) { clearTimeout(esta.reloj); espera = null; } });
    return entregar();
  }
  if (metodo === 'setMessageReaction') { estado.recibidos.push({ chat, tipo: 'reaccion', emoji: datos.reaction[0].emoji, cita: datos.message_id }); return bien(res, true); }
  const tipo = { sendMessage: 'texto', sendPhoto: 'imagen', sendSticker: 'sticker' }[metodo];
  if (!tipo) return bien(res, true); // deleteWebhook, setMyCommands, sendChatAction...
  if (tropiezos[chat] > 0) { tropiezos[chat]--; return mal(res, 502, 'Bad Gateway'); }
  const id = siguiente(chat);
  const marcado = typeof datos.reply_markup === 'string' ? JSON.parse(datos.reply_markup) : datos.reply_markup;
  let texto = datos.text ?? datos.caption ?? '';
  if (datos.parse_mode === 'HTML') texto = texto.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&amp;', '&');
  estado.recibidos.push({ chat, id, tipo, texto: texto.replaceAll('\u00a0', ' '), botones: marcado?.keyboard?.flat().map((b) => b.text) ?? [], cita: datos.reply_parameters?.message_id });
  return bien(res, { message_id: id, chat: { id: Number(chat) } });
};

// ---------------------------------------------------------------- OpenAI
const texto = (mensaje) => (typeof mensaje.content === 'string' ? mensaje.content : (mensaje.content ?? []).map((c) => c.text ?? '').join(''));
const leer = (json) => { try { return JSON.parse(json); } catch { return json; } };
const buscar = (x, clave) => (x && typeof x === 'object' ? x[clave] ?? Object.values(x).map((v) => buscar(v, clave)).find(Boolean) : undefined); // a cualquier profundidad
const ia = (res, pedido) => {
  const instrucciones = [pedido.instructions ?? '', ...pedido.input.filter((m) => ['system', 'developer'].includes(m.role)).map(texto)].join('\n');
  const entrada = texto(pedido.input.filter((m) => m.role === 'user').at(-1));
  const devueltas = pedido.input.filter((m) => m.type === 'function_call_output').map((m) => (typeof m.output === 'string' ? m.output : texto({ content: m.output })));
  const nuevo = JSON.parse(entrada).mensaje_nuevo;
  if (!devueltas.length) estado.peticiones.push({ instrucciones, entrada: nuevo, modelo: pedido.model, herramientas: (pedido.tools ?? []).map((t) => t.name) });
  else estado.herramientas.push({ entrada: nuevo, resultado: leer(devueltas.at(-1)) });

  const pasos = nuevo.includes('@@') ? JSON.parse(nuevo.slice(nuevo.lastIndexOf('@@') + 2).split('\n')[0]) : [{ dice: 'Entendido.' }];
  if (pasos[0].falla) {
    caidas[nuevo] ??= Date.now();
    if (Date.now() - caidas[nuevo] < pasos[0].segundos * 1000) return json(res, pasos[0].falla, { error: { message: 'caída de prueba', type: 'server_error' } });
    pasos.shift();
  }
  const paso = pasos[devueltas.length] ?? { dice: 'Entendido.' };
  const confirmacion = buscar(leer(devueltas.at(-1)), 'confirmacion') ?? '';
  const base = { id: `x${numero}`, status: 'completed' };
  return json(res, 200, { id: `resp_${numero++}`, object: 'response', created_at: 1, status: 'completed', model: pedido.model, usage: { input_tokens: 1, output_tokens: 1, total_tokens: 2 },
    output: [paso.usa
      ? { ...base, type: 'function_call', call_id: `call_${numero}`, name: paso.usa, arguments: JSON.stringify(paso.con ?? {}) }
      : { ...base, type: 'message', role: 'assistant', content: [{ type: 'output_text', text: paso.dice.replace('$CONFIRMACION', confirmacion), annotations: [] }] }] });
};

// ---------------------------------------------------------------- Lo que usa la prueba
const paciente = (res, { chat, texto: escribe, id = siguiente(chat), repetir = 1, tropiezo = 0, tipo = 'private', bot = false, extra = {} }) => {
  tropiezos[chat] = tropiezo;
  const mensaje = { message_id: id, date: Math.floor(Date.now() / 1000), chat: { id: chat, type: tipo }, from: { id: Math.abs(chat), is_bot: bot, first_name: 'Rita' }, ...(escribe && { text: escribe }), ...extra };
  ids[chat] = Math.max(ids[chat] ?? 0, id);
  for (let i = 0; i < repetir; i++) novedades.push({ update_id: numero++, message: mensaje });
  entregar();
  return json(res, 200, { id });
};

createServer(async (req, res) => {
  const partes = [];
  for await (const p of req) partes.push(p);
  const cuerpo = Buffer.concat(partes).toString(/multipart/.test(req.headers['content-type']) ? 'latin1' : 'utf8');
  const datos = cuerpo ? (cuerpo[0] === '{' ? JSON.parse(cuerpo) : formulario(cuerpo)) : {};
  const ruta = req.url.split('?')[0];
  try {
    if (ruta === '/estado') return json(res, 200, { ...estado, escuchando: Boolean(espera) });
    if (ruta === '/paciente') return paciente(res, datos);
    if (ruta === '/v1/audio/transcriptions') { estado.audios++; return json(res, 200, { text: 'hola, quiero una limpieza' }); }
    if (ruta === '/v1/responses') return ia(res, datos);
    if (ruta.startsWith('/file/')) return res.end(NOTA);
    if (ruta.endsWith('/phone_numbers')) return json(res, 200, { data: [{ id: '333', display_phone_number: '+1 555 111 2222', verified_name: 'Test Number' }] });
    if (ruta.endsWith('/subscribed_apps')) {
      if (req.method === 'POST') estado.direccion = datos.override_callback_uri;
      return json(res, 200, req.method === 'POST' ? { success: true } : { data: [{ override_callback_uri: estado.direccion }] });
    }
    if (ruta.startsWith('/meta/')) {
      if (datos.type === 'text') estado.recibidos.push({ chat: datos.to, tipo: 'whatsapp', texto: datos.text.body });
      return json(res, 200, { messages: [{ id: `wamid.${numero++}` }] });
    }
    const [, token, metodo] = ruta.match(/^\/bot([^/]+)\/(\w+)$/) ?? [];
    if (metodo && !token.startsWith('1:')) return mal(res, 401, 'Unauthorized');
    return metodo ? telegram(res, metodo, datos) : json(res, 404, {});
  } catch (e) {
    console.error(ruta, e);
    json(res, 500, { error: { message: String(e) } });
  }
}).listen(8080, () => console.log('Simulador listo'));
