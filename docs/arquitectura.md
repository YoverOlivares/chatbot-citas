# Arquitectura

La IA conversa y propone. Lo que no puede fallar lo decide la base de datos.

Por eso el chatbot se puede llevar a otro canal o a otro lenguaje sin rehacer las reglas: n8n solo pasa mensajes de un lado a otro. Todo lo demás está en funciones de PostgreSQL y en dos textos con las instrucciones de la IA.

| Pieza | Dónde está | ¿Cambia al cambiar de lenguaje? |
|---|---|---|
| Reglas: horarios, cruces, límites, pausas, confirmaciones | `base-de-datos/` | No |
| Instrucciones y herramientas de la IA | `instrucciones/` | No |
| El recorrido de cada mensaje | `flujos/` | Sí. Es lo que se reescribe |
| Escuchar, transcribir y responder en Telegram | `nodo-telegram/` | Sí, o se reemplaza por una librería |

## El recorrido de un mensaje

```mermaid
sequenceDiagram
  participant P as Persona
  participant O as n8n, o tu programa
  participant B as PostgreSQL
  participant IA
  P->>O: mensaje
  O->>B: recibir_telegram(novedad)
  B-->>O: atender, avisar, escuchar o nada
  Note over O: espera los segundos que dijo la base
  O->>B: tomar_turno(contacto, mensaje)
  B-->>O: contexto y entrada, o nada
  O->>IA: instrucciones + contexto + entrada
  IA->>O: usa una herramienta
  O->>B: preparar_cita(...)
  B-->>O: resumen por confirmar
  O->>IA: resultado
  IA-->>O: texto
  O->>B: cerrar_turno(contacto, turno, texto)
  B-->>O: respuesta revisada
  O->>P: la envía
  O->>B: registrar_envio(...)
```

## Las funciones

El programa entra a la base como `citas_bot`, que solo puede llamar a estas funciones. No puede leer ni modificar tablas. Todas devuelven JSON. Los tipos de cada parámetro están en los `GRANT` del final de cada archivo de `base-de-datos/`.

**Los contactos** se escriben `canal:identificador`, por ejemplo `telegram:123456`. El chat al que se responde es lo que va después de los dos puntos.

**Los mensajes de Telegram** se identifican `tg:chat:número`, por ejemplo `tg:123456:57`. Así hay que pasarlos en `registrar_envio` y `registrar_aviso`: con eso la base sabe si dos mensajes se cruzaron y a qué paciente le contesta recepción.

| Paso | Función | Qué devuelve |
|---|---|---|
| Al conectarse con Telegram | `recibir_telegram({"conectado": {"id": 1, "username": "mi_bot"}})` | Lo que quedó sin responder si el programa se cortó |
| 1. Llega algo de Telegram | `recibir_telegram(novedad)`, con el *update* tal como llega | Cero o más filas, cada una con `accion` y `contacto` |
| 1. Llega algo de WhatsApp | `recibir_whatsapp(cuerpo)` | Lo mismo, con `destino` y `numero_id` para responder |
| 1. Llega algo de otro canal | `recibir_mensaje(contacto, nombre, id_externo, tipo, texto)` | Un solo objeto con la `accion` |
| 2. Si era una nota de voz | `recibir_audio(mensaje_id, texto, error, ejecucion)` | Cero o más filas, como el paso 1 |
| 3. Empezar a responder | `tomar_turno(contacto, mensaje_id)` | Qué hacer, o `NULL` si no toca |
| 3b. Si pidió una `consulta` | `decidir_vuelta(contacto, hasta, decision, fallo)` | Lo mismo que `tomar_turno` |
| 4. Cuando la IA contestó | `cerrar_turno(contacto, turno, texto, fallo)` | La respuesta que se envía, ya revisada |
| 5. Después de enviar | `registrar_envio(salida_id, id_externo, error)` | Nada |
| Al final | `avisos_para_recepcion(canal)` | Los avisos para el equipo: `derivacion_id`, `destino` y `texto` |
| Después de enviar cada aviso | `registrar_aviso(derivacion_id, id_externo, error)` | Nada |
| Si el programa falla a medio camino | `rescatar_turno(contacto)` | Una disculpa para enviar, en `respuesta` y `salida_id`, o `NULL` |
| Cada 5 minutos | `seguimientos()` | Recordatorios para enviar, con `accion: avisar` |
| Un fallo inesperado | `registrar_error(flujo, nodo, mensaje, ejecucion)` | A quién avisar, si toca |

### Las acciones

| `accion` | Qué hacer |
|---|---|
| `atender` | Esperar `espera` segundos y llamar a `tomar_turno(contacto, mensaje_id)`. Si `callado` es verdadero, no mostrar "escribiendo" |
| `avisar` | Enviar el texto de `aviso`, con sus `botones` y `gestos` si trae. Si trae `salida_id`, anotar el envío |
| `escuchar` | Descargar el audio `archivo`, de `maximo` segundos como mucho, pasarlo a texto y llamar a `recibir_audio` con lo que devuelva |
| `ignorar` | Nada. `recibir_telegram` y `recibir_whatsapp` ni siquiera lo devuelven |

### Lo que devuelve `tomar_turno`

- `NULL`: no hay nada que hacer. Otro proceso ya está respondiendo, o llegó un mensaje más nuevo.
- Con `entrada`: le toca a la IA. Trae también `turno`, `contexto` y `linea_de_ayuda`.
- Con `consulta`: la persona estaba en pausa y no es claro si vuelve en serio. Se le pasa ese texto a la IA con `instrucciones/vuelve-en-serio.md`, y su palabra a `decidir_vuelta` junto con `hasta`.
- Con `respuesta` o solo `gestos`: ya está resuelto, sin la IA. Se envía tal cual.

### Lo que devuelve `cerrar_turno`

- `respuesta` y `salida_id`: lo que se envía. Si no viene `respuesta`, solo van los `gestos`, si hay.
- `por_confirmar`: si es verdadero, van los botones **Sí, confirmo** y **No, quiero cambiar algo**. Los textos tienen que ser esos: la base los reconoce.
- `pendientes`: si es mayor que cero, la persona escribió algo más, o la IA se cayó. Hay que esperar `espera` segundos y volver al paso 3 con `ultimo` como `mensaje_id`. Como mucho, 5 vueltas seguidas.

## La llamada a la IA

1. **Instrucciones:** `instrucciones/asistente.md`, cambiando `{{contexto}}` y `{{linea_de_ayuda}}` por lo que devolvió `tomar_turno`.
2. **Mensaje de la persona:** `entrada`, tal cual. Es un JSON con la conversación y el mensaje nuevo.
3. **Herramientas:** `instrucciones/herramientas.json`. Cada una trae su descripción, sus parámetros en JSON Schema, la consulta que ejecuta y, en `valores`, qué va en `$1`, `$2`...
4. **El contacto lo pone el programa, nunca la IA.** Así nadie puede ver ni tocar las citas de otra persona, aunque convenza a la IA.
5. **Límites:** 8 pasos como mucho y 110 segundos en total. La base espera 120 antes de dar el turno por perdido.
6. **Si falla,** `cerrar_turno(contacto, turno, NULL, true)`. La base decide si pide un momento y lo intenta otra vez, o si pasa el caso a recepción.

La IA puede empezar su respuesta con marcas como `[otro tema]` o `[reacción 😢]`. No hay que quitarlas: `cerrar_turno` las lee, decide y devuelve el texto limpio.

## Los gestos

`gestos` es un objeto con lo que acompaña a la respuesta. Son adornos: si uno falla, la respuesta se envía igual.

| Clave | Qué es |
|---|---|
| `reaccion` | `{ "mensaje": 12, "emoji": "👍" }`. El número es el del mensaje en su chat |
| `responder_a` | A qué mensaje cita cada párrafo: `[12, null, 14]` |
| `sticker` | `saludo`, `risa`, `animo` o `adios`. Los dibujos están en `nodo-telegram/gestos/` |
| `imagen` | Los datos de una tarjeta, de `tipo` `cita` o `precios`. La dibuja quien responde, y la respuesta va como pie |

Cada párrafo de `respuesta`, separado por una línea en blanco, sale como un mensaje aparte.

## Usar la base sin n8n

Esto levanta solo PostgreSQL, con las tablas y las reglas ya cargadas:

```bash
./instalar.sh --solo-base
```

Queda dentro de Docker. Para entrar desde tu computadora, crea `compose.override.yaml` con esto y ejecuta `docker compose up -d postgres`:

```yaml
services:
  postgres:
    ports:
      - 127.0.0.1:5433:5432
```

Entonces la conexión es `postgresql://citas_bot:CLAVE@127.0.0.1:5433/chatbot_citas`, con la `CLAVE_BOT` de `.env`.

## Cómo saber si tu versión está completa

`pruebas/punta-a-punta.test.mjs` conversa con el chatbot a través de un Telegram y una OpenAI de mentira, y solo mira lo que entra y lo que sale. No sabe nada de n8n. Este comando prepara la base, enciende tu programa, conversa con él y lo apaga:

```bash
herramientas/probar.sh mio python3 bot.py
```

Tu programa recibe `BASE_DE_DATOS`, `TELEGRAM_URL`, `TELEGRAM_TOKEN`, `OPENAI_URL` y `OPENAI_KEY` como variables de entorno.

Esta guía se comprobó así: siguiéndola al pie de la letra, una versión mínima en Python, sin n8n, salió en unas 140 líneas y pasó la prueba.

Para reescribirlo con ayuda de una IA, usa [prompts/otro-lenguaje.md](../prompts/otro-lenguaje.md).

## Una sola respuesta, aunque haya varios procesos

El estado vive en la base, no en el programa. `tomar_turno` bloquea la ficha del contacto y deja un solo turno abierto por persona, así que se pueden correr varias copias a la vez sin que dos contesten lo mismo. Hay una excepción: a Telegram solo lo puede escuchar un proceso por bot. Está explicado en [prompts/crecer.md](../prompts/crecer.md).
