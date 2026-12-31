# Usarlo en WhatsApp

WhatsApp ya viene incluido: recibe mensajes, comprueba que vengan de Meta, contesta y avisa a recepción. Para conectarlo no hace falta un prompt, sino una cuenta: sigue [docs/whatsapp.md](../docs/whatsapp.md).

**Lo que hay que saber antes:** está probado contra un Meta de mentira, no contra una cuenta real verificada. Si lo conectas, cuéntanos cómo te fue en un *issue*.

A diferencia de Telegram, en WhatsApp todavía no manda botones, tarjetas ni reacciones, no escucha notas de voz y no recuerda las citas. Este prompt lo pone a la par:

````text
Pon el canal de WhatsApp de este proyecto a la par del de Telegram. Lee primero AGENTS.md,
docs/arquitectura.md, base-de-datos/04-whatsapp.sql y flujos/whatsapp.json. Compáralos con
05-telegram.sql y flujos/telegram.json.

Usa la documentación oficial vigente de la API de WhatsApp de Meta. No confíes en tu memoria
para límites, formatos ni precios: compruébalos y dime qué página usaste.

QUÉ AGREGAR, una cosa a la vez y en este orden
1. Botones al pedir la confirmación, cuando por_confirmar es verdadero. Los títulos tienen un
   largo máximo: si "No, quiero cambiar algo" no cabe, acórtalo en el botón, pero manda a la
   base el texto completo, que es el que reconoce.
2. Notas de voz: descargar el audio, medir cuánto dura antes de pagar, pasarlo a texto y seguir
   por recibir_audio. nodo-telegram/TelegramTranscribe.node.js ya mide y transcribe; reutiliza
   esa parte.
3. La tarjeta de la cita y la lista de precios, con los mismos dibujos de
   TelegramResponde.node.js.
4. Reacciones y respuestas que citan un mensaje. numero_en_chat() solo entiende los números de
   Telegram: en WhatsApp los mensajes tienen un identificador de texto.
5. Recordatorios de citas. seguimientos() hoy solo mira Telegram. Fuera de las 24 horas desde el
   último mensaje de la persona, WhatsApp exige una plantilla aprobada: prepara el texto de la
   plantilla y dime cómo registrarla.
6. Que recepción conteste desde WhatsApp respondiendo al aviso, como en Telegram.

En la base, busca dónde se separan los canales:
  grep -nE "whatsapp:|telegram:|web:|telegram\|web" base-de-datos/0[1-5]*.sql

QUÉ NO CAMBIAR
La comprobación de la firma de Meta, que solo se publique la ruta /webhook/citas-whatsapp, ni
las reglas de AGENTS.md.

CÓMO TERMINAR
- Por cada punto: su prueba en 07-pruebas.sql si toca la base, y en la parte de WhatsApp de
  pruebas/punta-a-punta.test.mjs. Amplía pruebas/simulador.mjs con lo que haga falta de Meta.
- herramientas/probar.sh termina en "Todo bien."
- Dime qué quedó sin probar contra el Meta verdadero.
````

## Una dirección fija en lugar del túnel

`whatsapp.sh` abre un túnel gratuito que cambia de dirección cada vez: sirve para probar. Para dejarlo funcionando hace falta un servidor con dominio y HTTPS. Pídelo así:

````text
Deja este chatbot funcionando en mi servidor, con una dirección fija para los webhooks de
WhatsApp. Lee AGENTS.md, compose.yaml y whatsapp.sh.

Mi servidor: [Ubuntu 24.04, 2 GB de memoria]. Mi dominio: [bot.midominio.com].

- Pon delante un proxy con HTTPS automático, por ejemplo Caddy, en compose.yaml.
- Publica solo /webhook/citas-whatsapp. El editor de n8n no se publica: explícame cómo entrar
  por un túnel SSH.
- Cambia N8N_WEBHOOK_URL por la dirección nueva y separa whatsapp.sh en dos: con túnel, para
  probar, y sin túnel.
- Agrega un respaldo diario de la base chatbot_citas y del volumen de n8n, y explícame cómo
  restaurarlo.
- Antes de tocar mi servidor, muéstrame el plan. Dime qué comandos ejecuto yo y qué hace cada
  uno.
````
