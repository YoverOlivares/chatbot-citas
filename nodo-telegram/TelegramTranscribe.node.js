'use strict';

// Nodo propio de n8n: pasa a texto una nota de voz de Telegram.
//
// Descarga el audio, mide cuánto dura de verdad y recién entonces lo manda a OpenAI, que cobra por minuto.
// Devuelve solo el texto: el audio y las claves no quedan en la ejecución. Con los nodos oficiales no se puede
// comprobar la duración antes de pagar, y el audio queda guardado en n8n.
// Nunca detiene el flujo: si algo falla, lo dice en "error" y la base decide qué contestar.
//
// Va en la carpeta "custom" de n8n (~/.n8n/custom). compose.yaml ya la conecta con esta.

const BYTES_POR_SEGUNDO = 16000; // una nota de voz normal usa la cuarta parte
const dormir = (segundos) => new Promise((listo) => setTimeout(listo, segundos * 1000));
const fallo = (mensaje, pasajero = false) => Object.assign(new Error(mensaje), { pasajero });

// Cuánto dura de verdad. La duración que informa Telegram y las marcas de tiempo del archivo las escribe quien
// manda el audio, así que no bastan: se suma lo que dura cada paquete de sonido, que está en su primer byte
// (RFC 6716, sección 3.1), y vale lo que resulte más largo. El formato Ogg es una fila de páginas, y cada una
// dice de qué largo son sus tramos.
const muestras = (primero, segundo) => {
	const tipo = primero >> 3, cuadros = primero & 3;
	const cuadro = tipo < 12 ? [480, 960, 1920, 2880][tipo % 4] : tipo < 16 ? [480, 960][tipo % 2] : [120, 240, 480, 960][tipo % 4];
	return cuadro * (cuadros === 0 ? 1 : cuadros < 3 ? 2 : segundo & 63);
};
const duracion = (ogg) => {
	let total = 0;
	let marca = 0;
	let paquete = -1; // dónde empezó el que se está leyendo
	for (let pagina = 0; pagina < ogg.length || !pagina; ) {
		const tramos = ogg[pagina + 26];
		let aqui = pagina + 27 + tramos;
		if (ogg.toString('latin1', pagina, pagina + 4) !== 'OggS' || !(aqui <= ogg.length)) throw fallo('El archivo no es una nota de voz');
		marca = Math.max(marca, Number(ogg.readBigInt64LE(pagina + 6)));
		for (const largo of ogg.subarray(pagina + 27, aqui)) {
			if (paquete < 0) paquete = aqui;
			aqui += largo;
			if (largo === 255) continue; // sigue en el próximo tramo
			if (ogg.toString('latin1', paquete, paquete + 4) !== 'Opus') total += muestras(ogg[paquete], ogg[paquete + 1]);
			paquete = -1;
		}
		pagina = aqui;
	}
	return Math.max(total, marca) / 48000;
};

// Los errores de red no incluyen la dirección, así que el token nunca queda en la ejecución.
const pedir = async (quien, direccion, opciones, segundos) => {
	try {
		return await fetch(direccion, { ...opciones, signal: AbortSignal.timeout(segundos * 1000) });
	} catch {
		throw fallo(`Sin conexión con ${quien}`, true);
	}
};
const esPasajero = (codigo) => codigo === 429 || codigo >= 500;

const descargar = async ({ accessToken, baseUrl }, archivo, maximo) => {
	const raiz = String(baseUrl || 'https://api.telegram.org').replace(/\/+$/, '');
	const bot = `bot${String(accessToken).trim()}`;
	const datos = { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ file_id: archivo }) };
	const info = await (await pedir('Telegram', `${raiz}/${bot}/getFile`, datos, 15)).json();
	if (!info.ok) throw fallo(`Telegram: ${info.description}`, esPasajero(info.error_code));
	if (info.result.file_size > maximo * BYTES_POR_SEGUNDO) throw fallo('largo');
	const r = await pedir('Telegram', `${raiz}/file/${bot}/${info.result.file_path}`, {}, 20);
	if (!r.ok) throw fallo(`Telegram no entregó el audio (${r.status})`, esPasajero(r.status));
	const ogg = Buffer.from(await r.arrayBuffer());
	if (ogg.length > maximo * BYTES_POR_SEGUNDO || duracion(ogg) > maximo + 1) throw fallo('largo');
	return ogg;
};

const transcribir = async ({ apiKey, organizationId, url }, modelo, ogg) => {
	const datos = new FormData();
	datos.set('model', modelo);
	datos.set('response_format', 'json');
	datos.set('languages[]', 'es');
	datos.set('file', new Blob([ogg], { type: 'audio/ogg' }), 'audio.ogg');
	const headers = { authorization: `Bearer ${apiKey}`, ...(organizationId && { 'OpenAI-Organization': organizationId }) };
	const r = await pedir('OpenAI', `${String(url || 'https://api.openai.com/v1').replace(/\/+$/, '')}/audio/transcriptions`, { method: 'POST', headers, body: datos }, 25);
	const respuesta = await r.json().catch(() => ({}));
	if (r.ok) return String(respuesta.text ?? '');
	const { code, message } = respuesta.error ?? {};
	if (r.status === 401) throw fallo('OpenAI no reconoce la clave');
	if (code === 'insufficient_quota') throw fallo('La cuenta de OpenAI se quedó sin saldo');
	throw fallo(`OpenAI: ${String(message ?? r.status).slice(0, 200)}`, esPasajero(r.status));
};

// Un segundo intento, solo si el fallo puede ser de un momento.
const insistir = async (tarea) => {
	try {
		return await tarea();
	} catch (e) {
		if (!e.pasajero) throw e;
		await dormir(2);
		return tarea();
	}
};

class TelegramTranscribe {
	constructor() {
		this.description = {
			displayName: 'Telegram · Transcribe',
			name: 'telegramTranscribe',
			icon: 'fa:comment',
			iconColor: 'blue',
			group: ['transform'],
			version: 1,
			description: 'Pasa a texto una nota de voz de Telegram',
			defaults: { name: 'Telegram · Transcribe' },
			inputs: ['main'],
			outputs: ['main'],
			credentials: [
				{ name: 'telegramApi', required: true },
				{ name: 'openAiApi', required: true },
			],
			properties: [
				{ displayName: 'Archivo', name: 'archivo', type: 'string', default: '', required: true, description: 'El file_id de la nota de voz' },
				{ displayName: 'Máximo de segundos', name: 'maximo', type: 'number', default: 60, description: 'Si dura más, no se manda a OpenAI' },
				{ displayName: 'Modelo', name: 'modelo', type: 'string', default: 'gpt-transcribe', description: 'Cobra por minuto de audio' },
			],
		};
	}

	async execute() {
		const salida = [];
		for (let i = 0; i < this.getInputData().length; i++) {
			let texto = '';
			let error = null;
			try {
				const telegram = await this.getCredentials('telegramApi', i);
				const openai = await this.getCredentials('openAiApi', i);
				const ogg = await insistir(() => descargar(telegram, this.getNodeParameter('archivo', i), Number(this.getNodeParameter('maximo', i))));
				texto = (await insistir(() => transcribir(openai, this.getNodeParameter('modelo', i), ogg))).replaceAll('\0', '');
			} catch (e) {
				error = e.message;
			}
			salida.push({ json: { texto, error }, pairedItem: { item: i } });
		}
		return [salida];
	}
}

module.exports = { TelegramTranscribe };
