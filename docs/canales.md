# Canales

| Canal | Estado |
|---|---|
| **Telegram** | Completo y en uso. [Cómo conectarlo](telegram.md) |
| **WhatsApp** | Recibe, contesta y avisa a recepción. Probado contra un Meta de mentira: falta probarlo con una cuenta verificada. [Cómo conectarlo](whatsapp.md) |
| **Un chat web** | La base ya lo atiende. Falta el chat |
| **Otro** | [Un prompt para agregarlo](../prompts/otro-canal.md) |

Un canal hace tres cosas: recibe el mensaje, le pregunta a la base qué hacer y envía la respuesta. Las reglas no cambian, y una misma instalación puede atender varios a la vez. Los avisos de todos llegan al mismo chat de recepción de Telegram, salvo los de WhatsApp, que van a un WhatsApp.

## Qué puede hacer cada uno

| | Telegram | WhatsApp | Chat web |
|---|---|---|---|
| Conversar y dar citas | Sí | Sí | Sí |
| Pasar el caso a una persona | Sí | Sí | Sí |
| Que esa persona conteste desde el aviso | Sí | No | Sí |
| Botones para confirmar | Sí | No | Sí |
| Notas de voz | Sí | No | No |
| Reacciones, stickers y tarjetas | Sí | No | Sí |
| Recordar la cita del día siguiente | Sí | No | No |
| Dirección pública o túnel | No hace falta | Sí | Depende de dónde esté |

## Un chat web

Lo más corto es que tu chat hable como Telegram. Los nodos `TelegramEscucha` y `TelegramResponde` funcionan con cualquier servidor que imite estos métodos, si pones su dirección en **Base URL** de la credencial:

| Método | Qué tiene que hacer tu servidor |
|---|---|
| `getMe` | Contestar con `username: "web"`. Así la base sabe quién se conectó |
| `getUpdates` | Entregar los mensajes nuevos, y dejar la consulta abierta hasta que haya uno |
| `sendMessage`, `sendPhoto`, `sendSticker` | Mostrar la respuesta en el chat |
| `sendChatAction` | Mostrar "escribiendo" |
| `setMessageReaction` | Mostrar la reacción |
| `deleteWebhook`, `setMyCommands` | Contestar `{"ok": true, "result": true}` |

Los identificadores de esos chats llevan al menos una letra, como `a1b2-c3d4`: la base los distingue de los de Telegram, que son solo números, y los guarda como `web:a1b2-c3d4`.

La espera es distinta: un chat web sabe si la persona sigue escribiendo, así que conviene que junte sus mensajes antes de entregarlos. La base los contesta casi de inmediato.

El prompt para construirlo está en [prompts/otro-canal.md](../prompts/otro-canal.md#un-chat-en-tu-página-web).
