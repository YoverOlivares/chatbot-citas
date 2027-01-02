# Chatbot de citas

Agenda, cambia y cancela citas por chat, contesta dudas y le pasa el caso a una persona cuando hace falta. Funciona en Telegram, trae el camino para WhatsApp y se puede llevar a otro canal, otro negocio u otro lenguaje.

*In English: an open source chatbot that books appointments on Telegram and WhatsApp, built with n8n, PostgreSQL and an LLM. The model talks, the database decides. Code and docs are in Spanish.*

![Dos capturas de Telegram: una persona pide una limpieza dental, elige la hora, confirma con un botón y recibe la tarjeta de su cita](docs/imagenes/telegram.png)

**La IA conversa. La base de datos decide.** La IA nunca escribe en la agenda: arma un resumen, y la cita se registra solo si la persona acepta. Si dice que agendó y no agendó, la respuesta se corrige antes de salir.

El ejemplo es una clínica dental ficticia de Cajamarca, Perú. Para llevarlo al tuyo hay [un prompt](prompts/otro-negocio.md) que guía a un agente de IA por los ocho pasos: datos, textos, tono, imágenes y pruebas.

## Qué hace

- **Conversa como una persona.** Espera a que termines de escribir, junta tus mensajes, entiende notas de voz y contesta en el idioma en que le hablan.
- **Cuida la agenda.** Conoce horarios, feriados y duración de cada servicio. Dos citas no se cruzan, aunque dos personas confirmen en el mismo instante.
- **Sabe cuándo parar.** A quien insiste en otros temas lo deja en visto, y a otro bot no le sigue la conversación. Así nadie gasta tu saldo de IA.
- **Pasa el caso a una persona.** Avisa a tu grupo de recepción, y desde ahí le contestas al paciente respondiendo al aviso.
- **Recuerda la cita** el día anterior, con un botón para decir si vendrá.

Todo lo que hace en cada situación está en [docs/comportamiento.md](docs/comportamiento.md).

## Instalarlo

Necesitas [Docker](https://docs.docker.com/get-started/get-docker/), un bot de Telegram (gratis, se crea con [@BotFather](https://t.me/BotFather)) y una [clave de OpenAI](https://platform.openai.com/api-keys) con saldo. En Windows, usa WSL.

```bash
git clone https://github.com/YoverOlivares/chatbot-citas.git
```

```bash
cd chatbot-citas && ./instalar.sh
```

Te pide las dos claves, que quedan cifradas en n8n, y termina con el enlace de tu bot. El editor de n8n se abre en <http://localhost:5678>.

| Para... | Ejecuta |
|---|---|
| Apagarlo | `./telegram.sh --apagar` |
| Encenderlo | `./telegram.sh` |
| Elegir dónde llegan los avisos de recepción | `./telegram.sh --recepcion` |
| Traer una versión nueva | `git pull && ./instalar.sh --actualizar` |

`--actualizar` conserva tus citas y tus datos, pero cambia los flujos por los del repositorio. Si editaste alguno en n8n, guárdalo antes con `herramientas/exportar.sh`.

La guía paso a paso y los errores más comunes están en [docs/telegram.md](docs/telegram.md). Si ya tienes un n8n, mira [docs/mi-n8n.md](docs/mi-n8n.md).

## Adaptarlo

En [`prompts/`](prompts/README.md) hay encargos listos para que Claude Code, Codex, Cursor u otro agente haga el cambio por ti: completas los corchetes y lo pegas.

| Quiero... | Qué cambia | Prompt |
|---|---|---|
| Usarlo en otro negocio o país | Datos, textos y tono | [otro-negocio](prompts/otro-negocio.md) |
| Usarlo en WhatsApp | Ya viene. El prompt lo pone a la par de Telegram | [whatsapp](prompts/whatsapp.md) |
| Usarlo en Instagram, Discord, una web... | Un flujo nuevo. Las reglas siguen iguales | [otro-canal](prompts/otro-canal.md) |
| Cambiar n8n por Python, TypeScript, Java... | Lo que pasa los mensajes. Las reglas y las instrucciones se quedan | [otro-lenguaje](prompts/otro-lenguaje.md) |
| Cambiar OpenAI por Claude, Gemini o un modelo propio | Un nodo | [otra-ia](prompts/otra-ia.md) |
| Atender más: varias agendas, negocios o mensajes | La base, según el caso | [crecer](prompts/crecer.md) |

**Cambiar de lenguaje es posible porque n8n no decide nada:** solo lleva mensajes entre el chat, la IA y la base. Lo comprobamos con una versión mínima en Python, de unas 140 líneas, que pasó la misma prueba completa que esta.

## Cómo está hecho

```mermaid
flowchart LR
  P([Persona]) <--> C[Telegram<br>o WhatsApp]
  C <--> N[n8n<br>lleva los mensajes]
  N <--> IA[IA<br>entiende y propone]
  N <--> B[(PostgreSQL<br>reglas, agenda y límites)]
  N -. avisos .-> R([Recepción])
```

El flujo de Telegram, en n8n:

![El flujo de Telegram en el editor de n8n, con notas que explican cada parte: escuchar, filtrar y esperar, responder, avisar a recepción y hacer seguimiento](docs/imagenes/flujo-telegram.png)

| Carpeta | Qué tiene |
|---|---|
| [`base-de-datos/`](base-de-datos) | Tablas, reglas y datos de ejemplo |
| [`flujos/`](flujos) | Los flujos de n8n |
| [`instrucciones/`](instrucciones) | Lo que lee la IA: [cómo conversa](instrucciones/asistente.md) y qué herramientas tiene |
| [`nodo-telegram/`](nodo-telegram) | Nodos propios de n8n, para no necesitar una dirección pública |
| [`prompts/`](prompts) | Los prompts de cambio |
| [`docs/`](docs) | [Arquitectura](docs/arquitectura.md), [configuración](docs/configuracion.md), [canales](docs/canales.md) y guías |

## Probarlo sin gastar

```bash
herramientas/probar.sh
```

Instala todo aparte, conversa con un Telegram, una OpenAI y un Meta de mentira, revisa más de 600 reglas y lo borra. Tarda unos 2 minutos y no toca tu bot.

Hay otra prueba, con la IA de verdad: el flujo **Citas · Pruebas** en n8n. Son 68 conversaciones, desde agendar paso a paso hasta alguien que intenta manipularla, y cuestan unos 8 centavos de dólar.

## Antes de usarlo con personas reales

- En la [configuración](docs/configuracion.md), pon `es_demo` y `reinicio` en `false`, y cambia `linea_de_ayuda` por la de tu país: la que trae es la del Perú.
- Elige el chat de recepción. Sin eso, nadie se entera cuando alguien pide una persona.
- Déjalo en un servidor siempre encendido, con respaldos.
- Avisa cómo se tratan los datos, según la ley de tu país. Las conversaciones se guardan 30 días y la IA las procesa para responder.
- No es un servicio de salud: no diagnostica, y en una urgencia manda a emergencias.

## Lo que falta

- **Probar WhatsApp con una cuenta verificada.** Solo se probó contra un Meta de mentira.
- **Varias agendas a la vez.** Hoy hay una sola para todo el negocio.
- **Las tarjetas en n8n 3.** Viene fijado en n8n 2.48.5. Con la 3.7.9 funciona todo lo demás, pero su imagen ya no trae GraphicsMagick, que es lo que las dibuja.
- **Un panel** para ver conversaciones y citas sin escribir SQL.
- **Más ejemplos** de otros negocios y países.

Son buenas primeras contribuciones. Cómo empezar: [CONTRIBUTING.md](CONTRIBUTING.md).

## Licencia

[MIT](LICENSE): úsalo, cámbialo y véndelo, conservando el aviso de licencia. Las letras de las tarjetas, Bree Serif y Cabin, tienen la [suya](nodo-telegram/gestos/LICENCIA-LETRAS.txt).

n8n no es parte de este proyecto y tiene su [propia licencia](https://docs.n8n.io/n8n-community-license/sustainable-use-license), que limita ofrecerlo a otros como servicio. Léela si piensas vender algo basado en él.
