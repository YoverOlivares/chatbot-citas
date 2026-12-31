# Conectar Telegram

Se hace una vez, en cinco minutos. No hace falta una dirección pública ni un túnel: n8n le pregunta a Telegram si hay mensajes.

## 1. Crea el bot

1. En Telegram, abre [@BotFather](https://t.me/BotFather) y envía `/newbot`.
2. Ponle un nombre y un usuario que termine en `bot`.
3. Copia el token. Son números, dos puntos y letras. **Es una clave:** quien la tenga controla tu bot.

## 2. Conéctalo

`./instalar.sh` te lo pide. Si lo dejaste para después, o quieres cambiarlo:

1. Abre la credencial [Citas · Telegram](http://localhost:5678/home/credentials/CitasTelegBot001) en n8n.
2. Pega el token en **Access Token** y guarda. **Base URL** queda como está.
3. Ejecuta `./telegram.sh`.

Termina con el enlace de tu bot. Después puedes cerrar la ventana: sigue solo, y vuelve a encenderse con Docker.

## 3. Pruébalo

Escribe como un paciente:

- `Quiero una limpieza el martes en la tarde`
- `Sí, pero mejor a las 5`
- `¿Me hace un descuento?`
- `Me sangra mucho la encía y no para`
- Una pregunta partida en tres mensajes seguidos
- Una nota de voz

**Para empezar de cero**, usa `/reiniciar` en el menú. Olvida la conversación, las pausas y las faltas, pero conserva las citas y el tope diario. Con pacientes reales, apágalo: `reinicio` en la [configuración](configuracion.md).

## 4. Elige dónde llegan los avisos

Sin este paso el bot funciona, pero nadie se entera cuando alguien pide una persona. Los avisos quedan guardados en la base.

1. Crea un grupo, por ejemplo `Recepción`, y agrega tu bot. También puede ser tu propio chat con él.
2. Envía ahí el mensaje que te muestra este comando:

```bash
./telegram.sh --recepcion
```

**Para contestarle a un paciente, responde al aviso.** Le llega como `Recepción: ...`, y desde ahí el asistente calla. Vuelve cuando pasan 30 minutos sin que escribas, o si el paciente empieza una conversación nueva.

El código sirve una sola vez, así que nadie del grupo puede llevarse los avisos a otro chat.

## 5. Dale una cara

En @BotFather, `/setuserpic` cambia la foto y `/setname` el nombre. Para la clínica de ejemplo, la foto es `arte/foto-telegram.png`. La descripción la pone el nodo **Mensajes de Telegram** del flujo.

## Qué esperar

- **Funciona con la computadora encendida, despierta y con internet.** Si se apaga, los mensajes esperan en Telegram hasta 24 horas y el bot los contesta al volver.
- **Cualquiera con el enlace puede usarlo**, y cada respuesta gasta un poco de tu saldo de IA. Por eso hay topes por persona y por día.

## Si algo falla

| Qué ves | Qué hacer |
|---|---|
| `Falta el token de tu bot, o está mal copiado` | Cópialo otra vez de @BotFather, completo, y pégalo en la credencial |
| `Telegram no respondió` | Revisa tu internet. Si usas una VPN o una red de trabajo, puede estar bloqueado |
| Dice que tiene problemas de conexión | Casi siempre es la IA. Revisa que la clave de OpenAI esté bien pegada y que la cuenta tenga saldo |
| No contesta nada | Mira las ejecuciones de **Citas · Telegram** en n8n. Si no aparece tu mensaje, ejecuta otra vez `./telegram.sh` |
| `Otro programa está usando el mismo token` | Ese bot está conectado en otro lugar. Ciérralo ahí, o crea otro bot |
| El código de recepción no hace nada en el grupo | Escríbelo con el `@` de tu bot, como lo muestra el comando |
| Se filtró el token | En @BotFather envía `/revoke`, pega el token nuevo y ejecuta `./telegram.sh` |
