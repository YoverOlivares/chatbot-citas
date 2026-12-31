'use strict';

// Nodo propio de n8n: recibe los mensajes de un bot de Telegram sin necesitar una dirección pública.
//
// El nodo oficial "Telegram Trigger" espera a que Telegram llame a n8n, y para eso n8n tiene que
// estar publicado en internet. Este hace lo contrario: le pregunta a Telegram si hay algo nuevo, y
// Telegram deja la consulta abierta hasta que lo haya (long polling). Funciona detrás de cualquier
// router, y lo que llegue con la computadora apagada espera hasta 24 horas en Telegram.
//
// Va en la carpeta "custom" de n8n (~/.n8n/custom). compose.yaml ya la conecta con esta.

const SEGUNDOS_ABIERTA = 50; // cuánto deja abierta Telegram cada consulta
const dormir = (segundos) => new Promise((listo) => setTimeout(listo, segundos * 1000));

class TelegramEscucha {
	constructor() {
		this.description = {
			displayName: 'Telegram · Escucha',
			name: 'telegramEscucha',
			icon: 'fa:paper-plane',
			iconColor: 'blue',
			group: ['trigger'],
			version: 1,
			description: 'Recibe los mensajes de un bot de Telegram sin necesitar una dirección pública',
			defaults: { name: 'Telegram · Escucha' },
			inputs: [],
			outputs: ['main'],
			credentials: [{ name: 'telegramApi', required: true }],
			properties: [
				{
					displayName: 'Descripción del bot',
					name: 'descripcion',
					type: 'string',
					typeOptions: { rows: 4 },
					default: '',
					description: 'Lo que se lee antes de pulsar Iniciar. Máximo 512 caracteres. Vacío: no la cambia.',
				},
				{
					displayName: 'Descripción corta',
					name: 'descripcionCorta',
					type: 'string',
					default: '',
					description: 'La que aparece en el perfil del bot. Máximo 120 caracteres. Vacío: no la cambia.',
				},
			],
		};
	}

	async trigger() {
		const { accessToken, baseUrl } = await this.getCredentials('telegramApi');
		const raiz = `${String(baseUrl || 'https://api.telegram.org').replace(/\/+$/, '')}/bot${String(accessToken).trim()}`;
		const descripcion = this.getNodeParameter('descripcion', '');
		const descripcionCorta = this.getNodeParameter('descripcionCorta', '');
		const esPrueba = this.getMode() === 'manual';
		const cierre = new AbortController();

		// Telegram contesta en JSON también cuando hay un error. Los errores de red no incluyen el token.
		const pedir = async (metodo, datos = {}, segundos = 15) => {
			const respuesta = await fetch(`${raiz}/${metodo}`, {
				method: 'POST',
				headers: { 'content-type': 'application/json' },
				body: JSON.stringify(datos),
				signal: AbortSignal.any([cierre.signal, AbortSignal.timeout(segundos * 1000)]),
			});
			return await respuesta.json();
		};
		const sinConexion = () => ({ ok: false });
		const tokenMalo = (r) => r.error_code === 401 || r.error_code === 404;
		const errorDeToken = () => new Error('Telegram no reconoce ese token. Cópialo otra vez de @BotFather.');
		// Si una entrega falla (la base estaba reiniciando), la repite a los 5, 15, 45 y 135 segundos.
		// Repetir no duplica respuestas: la base descarta lo que ya tiene.
		const entregar = (dato, intento = 1) => {
			const fin = this.helpers.createDeferredPromise();
			this.emit([this.helpers.returnJsonArray([dato])], undefined, esPrueba ? undefined : fin);
			fin.promise
				.then((ejecucion) => ejecucion?.status === 'error', () => true)
				.then(async (fallo) => {
					if (!fallo || intento > 4) return;
					await dormir(5 * 3 ** (intento - 1));
					if (!cierre.signal.aborted) entregar(dato, intento + 1);
				});
		};

		// Con un token malo, el flujo no se publica. Sin internet sí: ya conectará.
		let yo = await pedir('getMe').catch(sinConexion);
		if (tokenMalo(yo)) throw errorDeToken();

		const presentarse = async () => {
			await pedir('deleteWebhook', { drop_pending_updates: false }); // con un webhook puesto no se puede escuchar
			if (descripcion) await pedir('setMyDescription', { description: descripcion.slice(0, 512) });
			if (descripcionCorta) await pedir('setMyShortDescription', { short_description: descripcionCorta.slice(0, 120) });
			await pedir('setMyCommands', { commands: [{ command: 'reiniciar', description: 'Reiniciar el chat y olvidar todo (para probar)' }, { command: 'start', description: 'Empezar una conversación nueva' }] });
			if (!esPrueba) entregar({ conectado: { id: yo.result.id, username: yo.result.username } });
		};

		const escuchar = async () => {
			let presentado = false;
			let siguiente; // pedir a partir de aquí le confirma a Telegram lo anterior
			let fallos = 0;
			while (!cierre.signal.aborted) {
				let r;
				const inicio = Date.now();
				try {
					if (!presentado) {
						if (!yo.ok) yo = await pedir('getMe');
						if (yo.ok) {
							await presentarse();
							presentado = true;
						}
					}
					r = presentado
						? await pedir('getUpdates', { offset: siguiente, timeout: SEGUNDOS_ABIERTA, allowed_updates: ['message', 'edited_message'] }, SEGUNDOS_ABIERTA + 10)
						: yo;
				} catch {
					r = sinConexion(); // sin internet, o la computadora se durmió
				}
				if (cierre.signal.aborted) return;

				if (r.ok) {
					fallos = 0;
					for (const novedad of r.result) {
						if (cierre.signal.aborted) return; // lo que falta vuelve a llegar al encender
						entregar(novedad);
						siguiente = novedad.update_id + 1;
						await dormir(0.2); // si hay muchas acumuladas, que no arranquen todas a la vez
					}
					// Una respuesta vacía e inmediata no es normal: no preguntar sin parar.
					if (!r.result.length && Date.now() - inicio < 1000) await dormir(2);
					continue;
				}
				if (tokenMalo(r)) {
					this.emitError(errorDeToken());
					return;
				}
				fallos += 1;
				if (r.error_code === 409) {
					// Alguien puso un webhook, u otro programa escucha con el mismo token y se quitan los mensajes.
					await pedir('deleteWebhook').catch(sinConexion);
					if (fallos === 5) this.saveFailedExecution(new Error('Otro programa está usando el mismo token de Telegram. Ciérralo o crea otro bot.'));
				}
				await dormir(r.parameters?.retry_after ?? Math.min(60, 2 ** fallos));
			}
		};
		escuchar().catch((error) => this.emitError(error instanceof Error ? error : new Error(String(error))));

		return { closeFunction: async () => cierre.abort() };
	}
}

module.exports = { TelegramEscucha };
