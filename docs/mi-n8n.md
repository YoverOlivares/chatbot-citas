# Instalarlo en un n8n que ya tienes

`./instalar.sh` crea un n8n y un PostgreSQL propios, sin tocar los tuyos. Si prefieres usar los que ya tienes, son cinco pasos a mano. Está probado con n8n 2.48.5 y PostgreSQL 18. También funciona con n8n 3.7.9, salvo las tarjetas.

**1. La base.** Como superusuario, desde `base-de-datos/`. Inventa una clave larga para el usuario del bot:

```bash
psql -d postgres -v clave='UNA_CLAVE_LARGA' -v zona='America/Lima' -f 00-base-y-usuarios.sql
```

```bash
for f in 01-tablas 02-funciones 03-canales 04-whatsapp 05-telegram 06-datos-demo; do psql -d chatbot_citas -f $f.sql; done
```

**2. Los nodos.** Copia `nodo-telegram/` dentro de la carpeta `.n8n/custom` de n8n, y reinícialo. Las tarjetas usan GraphicsMagick, que la imagen de Docker trae en n8n 2 y no en n8n 3. Sin él, la respuesta llega igual, como texto.

**3. Los flujos.** Impórtalos **por comando**, porque se llaman entre sí por su `id` y el editor les pone uno nuevo:

```bash
n8n import:workflow --separate --input=flujos/
```

**4. Las credenciales.** Crea en n8n una de cada tipo y elígela en los nodos que la piden:

| Tipo | Para qué | Qué lleva |
|---|---|---|
| Postgres | Todos los flujos | Base `chatbot_citas`, usuario `citas_bot` y la clave del paso 1 |
| Telegram API | **Citas · Telegram** y **Citas · Errores** | El token de @BotFather |
| OpenAI | **Citas · Asistente** y **Citas · Telegram** | Tu clave |
| WhatsApp API y Crypto | Solo si usas WhatsApp | Mira [whatsapp.md](whatsapp.md) |

**5. Enciende,** en este orden: **Citas · Asistente**, **Citas · Errores** y **Citas · Telegram**. n8n no deja publicar el de Telegram si el asistente no lo está.

`telegram.sh` y `whatsapp.sh` son para la instalación propia. En la tuya, publicar y despublicar el flujo hace lo mismo. El código para elegir el chat de recepción se ve así:

```sql
SELECT telegram_codigo FROM configuracion;
```
