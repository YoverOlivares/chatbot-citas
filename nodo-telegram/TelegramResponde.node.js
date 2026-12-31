'use strict';

// Nodo propio de n8n: responde por Telegram como lo haría una persona.
//
// Parte la respuesta en mensajes cortos, con "escribiendo" entre uno y otro. Según los gestos que decidió la base,
// también reacciona a un mensaje, cita el que contesta, manda un sticker o una tarjeta con los datos de la cita.
// Todo lo importante va escrito: si un adorno falla, el paciente igual recibe su respuesta.
// Si un envío falla por un momento, reintenta solo ese: los que ya salieron no se repiten.
// Sirve también para cualquier chat que hable el mismo idioma que Telegram (docs/canales.md).
//
// Va en la carpeta "custom" de n8n (~/.n8n/custom), con su carpeta "gestos". compose.yaml ya la conecta con esta.

const { execFile } = require('node:child_process');
const { readFile } = require('node:fs/promises');
const { join } = require('node:path');

const MAXIMO = 3; // mensajes por respuesta
const dormir = (segundos) => new Promise((listo) => setTimeout(listo, segundos * 1000));
// Lo que tarda alguien en escribirlo, sin exagerar.
const pausa = (texto) => Math.min(3.5, 0.8 + texto.length / 40) + Math.random() * 0.5;

// Para que "10:00 a. m." y "S/ 90" no queden cortados entre dos líneas.
const juntar = (texto) => texto.replace(/(?<=\d) (?=[ap]\. m\.)|(?<=\d [ap]\.) (?=m\.)|(?<=[/$€]) (?=\d)/g, '\u00a0');

// Cada párrafo es un mensaje, con el que cita. Si hay demasiados, los últimos van juntos.
const partir = (texto, citas = []) => {
	const partes = juntar(texto).split(/\n{2,}/).map((p, i) => ({ texto: p.trim(), cita: citas[i] ?? null })).filter((p) => p.texto);
	if (partes.length <= MAXIMO) return partes;
	const resto = partes.slice(MAXIMO - 1);
	return [...partes.slice(0, MAXIMO - 1), { texto: resto.map((p) => p.texto).join('\n\n'), cita: resto.find((p) => p.cita)?.cita ?? null }];
};

// ---------------------------------------------------------------------------
// Las tarjetas. Las dibuja GraphicsMagick, que ya viene en n8n.
// ---------------------------------------------------------------------------
const archivo = (nombre) => join(__dirname, 'gestos', nombre);
const BREE = archivo('bree-serif.woff2'), CABIN = archivo('cabin.woff2');
const TINTA = '#2b1710', HONDA = '#7e2f17';

// Escribe un texto. "@" y "%" tienen un uso especial en GraphicsMagick (leer un archivo, por ejemplo): nunca llegan.
// Con "ancho", se achica hasta caber; si aun así no cabe, se corta.
const escribir = (texto, { x, y, letra = CABIN, tamano = 40, color = TINTA, lado = 'NorthWest', ancho = 0 }) => {
	let limpio = String(texto ?? '').replace(/[@%"\\\p{Cc}]/gu, ' ').replace(/ +/g, ' ').trim();
	const caben = (puntos) => Math.floor(ancho / (puntos * 0.47));
	let puntos = tamano;
	while (ancho && puntos > tamano * 0.7 && limpio.length > caben(puntos)) puntos -= 1;
	if (ancho && limpio.length > caben(puntos)) limpio = `${limpio.slice(0, caben(puntos) - 1).trim()}…`;
	const base = Math.round(y + (tamano - puntos) / 2 + puntos * 0.8); // se mide desde el pie de la letra
	return ['-gravity', lado, '-font', letra, '-pointsize', String(puntos), '-fill', color, '-draw', `text ${x},${base} "${limpio}"`];
};
const TARJETAS = {
	cita: (d) => ['tarjeta-cita.png',
		...escribir(d.titulo, { x: 132, y: 236, letra: BREE, tamano: 64 }),
		...escribir(d.dia, { x: -303, y: 388, tamano: 44, color: '#fff', lado: 'North' }),
		...escribir(d.numero, { x: -303, y: 462, letra: BREE, tamano: 148, lado: 'North' }),
		...escribir(d.mes, { x: -303, y: 618, tamano: 44, lado: 'North' }),
		...escribir(d.hora, { x: 512, y: 372, letra: BREE, tamano: 92, color: HONDA }),
		...escribir(d.servicio, { x: 512, y: 492, tamano: 50, ancho: 550 }),
		...escribir(`A nombre de ${d.paciente}`, { x: 512, y: 562, tamano: 40, ancho: 550 }),
		...escribir(`Cita n.º ${d.cita}`, { x: 512, y: 624, tamano: 40, ancho: 550 }),
		...escribir(d.pie, { x: 0, y: 804, tamano: 30, color: '#fff', lado: 'North' })],
	precios: (d) => {
		const filas = d.filas.slice(0, 12), paso = Math.min(106, Math.floor(760 / filas.length)), escala = paso / 106;
		return ['tarjeta-precios.png',
			...escribir(d.titulo, { x: 132, y: 236, letra: BREE, tamano: 64 }),
			...filas.flatMap((f, i) => {
				const y = 344 + i * paso;
				return [...(i ? ['-fill', '#f3d3c0', '-draw', `rectangle 132,${y - 5} 1068,${y - 3}`] : []),
					...escribir(f.nombre, { x: 132, y: y + 6 * escala, tamano: Math.round(46 * escala), ancho: 600 }),
					...escribir(f.detalle, { x: 132, y: y + 58 * escala, tamano: Math.round(30 * escala), color: HONDA }),
					...escribir(f.precio, { x: 132, y: y + 18 * escala, letra: BREE, tamano: Math.round(50 * escala), lado: 'NorthEast' })];
			}),
			...escribir(d.pie, { x: 0, y: 1184, tamano: 30, color: '#fff', lado: 'North' })];
	},
};
const dibujar = (datos) => new Promise((listo, falla) => {
	const [fondo, ...pasos] = TARJETAS[datos.tipo](datos);
	execFile('gm', ['convert', archivo(fondo), ...pasos, 'png:-'], { encoding: 'buffer', maxBuffer: 8e6, timeout: 10000 }, (e, png) => (e ? falla(e) : listo(png)));
});

// "Escribiendo" dura 5 segundos en Telegram: se renueva mientras la IA piensa, y para al responder.
const escribiendo = new Map();
const callar = (quien) => {
	clearInterval(escribiendo.get(quien));
	escribiendo.delete(quien);
};

class TelegramResponde {
	constructor() {
		const alEnviar = { show: { operacion: ['enviar'] } };
		this.description = {
			displayName: 'Telegram · Responde',
			name: 'telegramResponde',
			icon: 'fa:paper-plane',
			iconColor: 'blue',
			group: ['output'],
			version: 1,
			subtitle: '={{ $parameter["operacion"] }}',
			description: 'Envía una respuesta en mensajes cortos, con pausas, reacciones, stickers e imágenes',
			defaults: { name: 'Telegram · Responde' },
			inputs: ['main'],
			outputs: ['main'],
			credentials: [{ name: 'telegramApi', required: true }],
			properties: [
				{
					displayName: 'Operación',
					name: 'operacion',
					type: 'options',
					noDataExpression: true,
					options: [
						{ name: 'Enviar respuesta', value: 'enviar' },
						{ name: 'Mostrar "escribiendo"', value: 'escribiendo' },
					],
					default: 'enviar',
				},
				{ displayName: 'Chat', name: 'chat', type: 'string', default: '', required: true },
				{
					displayName: 'Texto',
					name: 'texto',
					type: 'string',
					typeOptions: { rows: 4 },
					default: '',
					description: 'Una línea en blanco separa un mensaje del siguiente. Vacío: solo van los gestos.',
					displayOptions: alEnviar,
				},
				{
					displayName: 'Botones',
					name: 'botones',
					type: 'json',
					default: '[]',
					description: 'Lista de textos. Salen en el último mensaje. Vacía: quita los que hubiera.',
					displayOptions: alEnviar,
				},
				{
					displayName: 'Gestos',
					name: 'gestos',
					type: 'json',
					default: '{}',
					description: 'Lo que decidió la base: reaccion, responder_a, sticker e imagen',
					displayOptions: alEnviar,
				},
			],
		};
	}

	async execute() {
		const salida = [];
		for (let i = 0; i < this.getInputData().length; i++) {
			const { accessToken, baseUrl } = await this.getCredentials('telegramApi', i);
			const raiz = `${String(baseUrl || 'https://api.telegram.org').replace(/\/+$/, '')}/bot${String(accessToken).trim()}`;
			const chat_id = String(this.getNodeParameter('chat', i));
			const objeto = (nombre, vacio) => {
				const valor = this.getNodeParameter(nombre, i) || vacio;
				return typeof valor === 'string' ? JSON.parse(valor) : valor;
			};

			// Los errores de red no incluyen la dirección, así que el token nunca queda en la ejecución.
			// "subir" lleva un archivo: { campo: Buffer }.
			const pedir = async (metodo, datos, subir) => {
				let body = JSON.stringify({ chat_id, ...datos });
				if (subir) {
					body = new FormData();
					for (const [k, v] of Object.entries({ chat_id, ...datos })) body.set(k, typeof v === 'string' ? v : JSON.stringify(v));
					for (const [k, v] of Object.entries(subir)) body.set(k, new Blob([v]), k === 'sticker' ? 'sticker.webp' : 'tarjeta.png');
				}
				try {
					const r = await fetch(`${raiz}/${metodo}`, {
						method: 'POST',
						headers: subir ? {} : { 'content-type': 'application/json' },
						body,
						signal: AbortSignal.timeout(subir ? 30000 : 15000),
					});
					return await r.json();
				} catch {
					return { ok: false, description: 'Sin conexión con el servidor de mensajes' };
				}
			};
			const enviar = async (metodo, datos, subir) => {
				for (let intento = 1; ; intento++) {
					const r = await pedir(metodo, datos, subir);
					if (r.ok) return r.result.message_id;
					const pasajero = !r.error_code || r.error_code === 429 || r.error_code >= 500;
					if (!pasajero || intento === 3) throw new Error(r.description);
					await dormir(Math.min(60, r.parameters?.retry_after ?? intento * 4));
				}
			};
			const quien = `${raiz}|${chat_id}`;
			callar(quien);

			let externo = null;
			let error = null;
			if (this.getNodeParameter('operacion', i) === 'escribiendo') {
				let veces = 0;
				escribiendo.set(quien, setInterval(() => (++veces > 5 ? callar(quien) : pedir('sendChatAction', { action: 'typing' })), 4500));
				await pedir('sendChatAction', { action: 'typing' });
			} else {
				const { reaccion, responder_a: citas, sticker, imagen } = objeto('gestos', {});
				const botones = objeto('botones', []);
				const teclado = botones.length
					? { keyboard: botones.map((text) => [{ text }]), resize_keyboard: true, one_time_keyboard: true }
					: { remove_keyboard: true };
				const partes = partir(String(this.getNodeParameter('texto', i) ?? ''), citas);
				// Un adorno que falla no detiene la respuesta.
				const pegar = async (nombre) => {
					try {
						await pedir('sendSticker', { disable_notification: true }, { sticker: await readFile(archivo(`${nombre}.webp`)) });
					} catch {}
				};
				try {
					if (reaccion?.mensaje) await pedir('setMessageReaction', { message_id: reaccion.mensaje, reaction: [{ type: 'emoji', emoji: reaccion.emoji }] });
					const primero = sticker === 'saludo' || sticker === 'risa'; // se saluda o se ríe antes de hablar
					if (primero) await pegar(sticker);
					if (imagen && partes.length) {
						const png = await dibujar(imagen).catch(() => null);
						// La tarjeta lleva escrito lo mismo que muestra. En una cita, hasta sus datos; el resto sigue en otro mensaje.
						const hasta = imagen.tipo === 'cita' ? partes.findIndex((p) => p.texto.includes(`n.º ${imagen.cita}`)) + 1 || 1 : partes.length;
						const caption = partes.slice(0, hasta).map((p) => p.texto).join('\n\n');
						if (png && caption.length <= 1000) {
							const ultima = hasta === partes.length;
							const id = await enviar('sendPhoto', { caption, ...(ultima && { reply_markup: teclado }) }, { photo: png }).catch(() => null);
							if (id) {
								externo = `tg:${chat_id}:${id}`;
								partes.splice(0, hasta);
							}
						}
					}
					for (const [n, { texto: text, cita }] of partes.entries()) {
						if (n > 0 || externo) {
							await pedir('sendChatAction', { action: 'typing' });
							await dormir(pausa(text));
						}
						const id = await enviar('sendMessage', {
							text,
							link_preview_options: { is_disabled: true },
							...(cita && { reply_parameters: { message_id: cita, allow_sending_without_reply: true } }),
							...(n === partes.length - 1 && { reply_markup: teclado }),
						});
						externo = `tg:${chat_id}:${id}`;
					}
					if (sticker && !primero) await pegar(sticker);
				} catch (e) {
					error = e.message;
				}
			}
			salida.push({ json: { externo, error }, pairedItem: { item: i } });
		}
		return [salida];
	}
}

module.exports = { TelegramResponde };
