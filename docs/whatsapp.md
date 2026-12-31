# Conectar WhatsApp

El camino está completo, pero **solo se probó contra un Meta de mentira**. Falta que alguien lo use con una cuenta verificada. Si lo conectas, cuéntalo en un *issue*, salga bien o mal.

Necesitas una cuenta de Facebook, la aplicación `cloudflared` y unos 20 minutos. No hace falta comprar un chip: Meta da un número de prueba. **Las claves van directo en n8n:** no las pegues en un chat con una IA ni en este repositorio.

## Antes de empezar: lo que Meta puede exigir

Nos pasó en diciembre de 2026, con una cuenta nueva:

- **Verificar el negocio.** La cuenta de prueba nació restringida: recibía mensajes, pero no podía enviar ninguno (error 131031, *Business Account locked*). Se levanta en **Centro de seguridad > Iniciar verificación**, con un negocio registrado ante las autoridades.
- **Publicar la app.** Sin publicar, Meta no entrega los mensajes reales. Pide la dirección de una política de privacidad.

Mientras lo resuelves, puedes usar el bot en Telegram: las reglas y las citas son las mismas.

## 1. Crea la app en Meta

1. Entra a <https://developers.facebook.com/apps> y pulsa **Create App**. Meta no suele aceptar nombres que incluyan "WhatsApp".
2. Elige el caso de uso **Connect with customers through WhatsApp**, y tu portafolio comercial o uno nuevo.
3. Llegas a **API Setup**. En **To**, agrega tu número y confírmalo con el código que recibes.
4. Pulsa **Send message** y contéstale "hola" al número de prueba. Así se abren las 24 horas en las que el bot puede escribirte.

El número de prueba solo puede escribir a los números que agregues en **To**.

En el panel en español, **API Setup** es **Casos de uso > Personalizar > Paso 1. Pruébalo**, y **To** es **Destinatario**.

## 2. Copia tres datos

| Dato | Dónde está | Para qué |
|---|---|---|
| **Access token** | **API Setup**, botón **Generate access token** | Enviar mensajes |
| **WhatsApp Business Account ID** | **API Setup** | Saber cuál es tu cuenta |
| **App secret** | **App settings > Basic**, botón **Show** | Comprobar que los mensajes vienen de Meta |

Ese token vence en unas horas. Alcanza para probar.

## 3. Pégalos en n8n

1. [Citas · WhatsApp](http://localhost:5678/home/credentials/CitasWhatsApi001): el token en **Access Token** y el ID en **Business Account ID**.
2. [Citas · Firma de Meta](http://localhost:5678/home/credentials/CitasFirmaMeta01): el app secret en **Hmac Secret**. Los demás campos van vacíos.

## 4. Conecta

```bash
./whatsapp.sh
```

Enciende los flujos, abre un túnel que publica **una sola ruta** de n8n y comprueba que no se vea nada más. La primera vez te pide:

1. El **WhatsApp Business Account ID**.
2. El **número de recepción**, al que llegarán los avisos. Tiene que estar en la lista **To** y haberle escrito al número de prueba en las últimas 24 horas. Con Enter, no avisa a nadie.
3. Configurar el panel de Meta: en **Use cases > Customize > Configuration** pega **Callback URL** y **Verify token**, pulsa **Verify and save** y suscribe el campo **messages**.

Cuando diga `Listo`, escríbele al número que aparece. El bot funciona mientras esa ventana siga abierta. Con `Ctrl+C` se desconecta. Las siguientes veces basta el comando: la dirección del túnel cambia, pero el script se la avisa a Meta.

Para cambiar la cuenta o el número de recepción: `./whatsapp.sh --configurar`.

## 5. Un token que dure más

1. En <https://business.facebook.com/settings>, abre **System users** y crea uno con rol **Admin**.
2. En **Assign assets**, dale control total de tu app y de tu cuenta de WhatsApp.
3. Pulsa **Generate token**, elige tu app y la duración, y marca `whatsapp_business_messaging`, `whatsapp_business_management` y `business_management`.
4. Reemplaza el **Access Token** en la credencial **Citas · WhatsApp**.

## Si algo falla

| Qué pasa | Qué hacer |
|---|---|
| **Verify and save** da error | Deja el script abierto, espera un minuto y repite: la dirección es nueva y Meta puede tardar en verla |
| El script marca `x Token y cuenta` | Lee el motivo que muestra. Casi siempre es el token vencido |
| `Business Account locked` (131031) | Meta restringió la cuenta: hay que verificar el negocio |
| Le escribo y no responde | Mira las ejecuciones de **Citas · WhatsApp**. Si no hay ninguna, revisa que **messages** esté suscrito y que la app esté publicada |
| Las ejecuciones se cortan en **¿Viene de Meta?** | El app secret está mal pegado en **Citas · Firma de Meta** |
| `not in allowed list` | Ese número no está en la lista **To** |
| Algo sobre `24 hours` | Pasó un día sin que esa persona escribiera. Que mande un mensaje y vuelve a funcionar |

## Lo que todavía no hace

Botones, tarjetas, reacciones, notas de voz y recordatorios. Hay un prompt para agregarlos, y otro para cambiar el túnel por una dirección fija: [prompts/whatsapp.md](../prompts/whatsapp.md).
