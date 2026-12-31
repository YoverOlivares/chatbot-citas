# Usarlo en otro canal

Instagram, Messenger, Discord, Slack, SMS, una página web. Las reglas no saben por dónde escribe la persona: un canal nuevo es un flujo que recibe, otro que envía y unas pocas líneas en la base.

Hay dos caminos, explicados en [docs/canales.md](../docs/canales.md):

- **Si el chat lo haces tú,** como el de una página web, lo más corto es que hable igual que Telegram. La base y los nodos ya lo entienden.
- **Si el canal tiene su propia API,** se copia el camino de WhatsApp.

````text
Agrega a este chatbot de citas el canal [Instagram]. Lee primero AGENTS.md, docs/arquitectura.md
y docs/canales.md.

Usa la documentación oficial vigente de [Instagram]. Antes de escribir código, dime:
- qué cuenta, permisos o revisión pide, y cuánto suele tardar;
- cómo se comprueba que un mensaje viene de verdad de ahí;
- si se puede escribir primero a la persona, o solo contestarle dentro de un plazo;
- qué admite: botones, imágenes, reacciones, notas de voz, "escribiendo".

LA BASE
1. En 01-tablas.sql, agrega el prefijo del canal al CHECK de contactos.id. Los contactos son
   "[instagram]:identificador".
2. Crea base-de-datos/[08-instagram].sql con recibir_[instagram](cuerpo jsonb), con el mismo
   contrato que recibir_whatsapp: una fila por cada mensaje que hay que atender o avisar. Por
   dentro llama a recibir_mensaje.
3. Descarta ahí los ecos de lo que envió el propio bot, los repetidos y los avisos de entregado
   o leído.
4. Decide qué vale para este canal en estas funciones: segundos_de_espera,
   avisos_para_recepcion, seguimientos, numero_en_chat, contexto, tomar_turno. Encuéntralas con:
     grep -nE "whatsapp:|telegram:|web:|telegram\|web" base-de-datos/0[1-5]*.sql
5. Da permiso de ejecución a citas_bot solo sobre las funciones nuevas que use el flujo.

EL FLUJO
Copia flujos/whatsapp.json si el canal llama a una dirección tuya, o flujos/telegram.json si hay
que preguntarle. Cambia los id y los nombres. Conserva: responder al instante y trabajar
después, la espera, "Pedir respuesta", "Rescatar respuesta", los 3 intentos de envío, "Anotar
envío" y los avisos a recepción.

LAS CLAVES
Van en una credencial de n8n que instalar.sh crea con un texto de relleno, como las otras. Nunca
en el flujo.

CÓMO TERMINAR
- Pruebas de recibir_[instagram] en 07-pruebas.sql: un mensaje normal, uno repetido, un eco, uno
  sin texto y uno mal formado. Y el recorrido completo en pruebas/, con el canal simulado.
- herramientas/probar.sh termina en "Todo bien."
- Una guía docs/[instagram].md con los pasos para conectar una cuenta, y los errores más
  comunes.
- Dime qué no pudiste probar sin una cuenta real.
````

## Un chat en tu página web

````text
Agrega a este chatbot un chat para mi página web. Lee primero AGENTS.md y docs/canales.md, la
parte "Un chat web".

Mi página está hecha en [WordPress / Astro / HTML] y vive en [Cloudflare / un hosting con PHP /
Vercel].

1. Un buzón: un servicio pequeño que imita los métodos de la API de bots de Telegram que usan
   TelegramEscucha y TelegramResponde. Guarda los mensajes que van y vienen por un día como
   mucho.
2. El chat: un botón que abre la conversación. Tiene que servir en el teléfono, con teclado y
   con lector de pantalla.
3. Cada navegador recibe su propia clave en una cookie HttpOnly, Secure y SameSite. Con ella
   nadie lee la conversación de otro. El identificador del contacto en la base no es esa clave,
   sino uno derivado.
4. En flujos/telegram.json, una segunda escucha y un segundo envío con otra credencial, que
   apunta a la dirección del buzón en Base URL. Los contactos "web:" salen por ahí, y los
   "telegram:" por el de siempre.
5. Límites por navegador y por dirección IP, para que nadie gaste mi saldo de IA.

Al terminar, herramientas/probar.sh tiene que seguir en "Todo bien.", y el buzón necesita sus
propias pruebas.
````
