# Guía para agentes de IA

Chatbot que da citas por chat. La IA conversa y propone; la base de datos decide. Antes de cambiar algo, lee [docs/arquitectura.md](docs/arquitectura.md).

## Dónde está cada cosa

| Carpeta | Qué tiene |
|---|---|
| `base-de-datos/` | Tablas, reglas y datos de ejemplo, en el orden en que se cargan. `07-pruebas.sql` son sus pruebas |
| `flujos/` | Los flujos de n8n, en JSON. Las instrucciones de la IA están en el nodo **Asistente** de `asistente.json` |
| `instrucciones/` | Copia en texto de lo que lee la IA. Se genera: no la edites a mano |
| `nodo-telegram/` | Nodos propios de n8n: escuchar, transcribir y responder |
| `arte/` | El código que dibuja los stickers y las tarjetas |
| `prompts/` | Encargos listos para adaptar el proyecto |
| `pruebas/` | Un Telegram, una OpenAI y un Meta de mentira, y la conversación completa contra ellos |

## Reglas que no se rompen

1. **La IA nunca escribe en la base.** Prepara un resumen, y solo se registra si la persona contesta después con un sí claro o con el botón. Lo decide `acepta()`: ante la duda, no.
2. **El contacto lo pone el programa, nunca la IA.** Es lo que impide ver o tocar las citas de otra persona.
3. **El programa entra como `citas_bot`**, que solo puede llamar a funciones. No le des permisos sobre las tablas.
4. **Dos citas no se cruzan** porque lo impide una restricción de la tabla, no una revisión previa.
5. **Todo mensaje se procesa una sola vez**, por su identificador en el canal.
6. **Ninguna conversación puede quedar en bucle.** Los límites de `configuracion` son la defensa: no los quites ni los saltes. Solo una emergencia pasa por encima, con un aviso fijo y sin IA.
7. **La persona siempre sabe que habla con un asistente virtual.**
8. **Si algo falla, nadie se queda sin respuesta:** se reintenta una vez y después el caso pasa a recepción.
9. **Las claves viven en las credenciales de n8n o en `.env`.** Nunca en el código, los flujos, los registros ni este repositorio.

## Cómo se cambia

- **Una regla:** edita la función en `base-de-datos/02-funciones.sql` a `05-telegram.sql`. Escribe antes la prueba en `07-pruebas.sql`: la acción y la comprobación van en sentencias separadas.
- **Una tabla:** `01-tablas.sql` solo corre al instalar. Para quien ya lo tiene instalado, agrega también el `ALTER TABLE` en las notas del cambio.
- **Las instrucciones de la IA:** nodo **Asistente** de `flujos/asistente.json`, y después `node herramientas/instrucciones.mjs`. Los ejemplos de tono pesan más que las reglas. Un cambio chico puede alterar otras respuestas.
- **Un flujo:** en el editor de n8n, y después `herramientas/exportar.sh`. Si editas el JSON a mano, conserva los `id`.

## Cómo se prueba

```bash
herramientas/probar.sh
```

Tarda unos 2 minutos, corre en contenedores aparte y no gasta. También se puede por partes: `reglas`, `nodos` o `completo`. Ningún cambio está terminado si no termina en `Todo bien.`

Si cambiaste las instrucciones o el modelo, falta además el flujo **Citas · Pruebas** en n8n: 68 conversaciones con la IA de verdad, que gastan unos centavos. Pídele permiso a la persona antes de correrlo.

## Estilo

- Código, comentarios y textos en español. Nombres que se entiendan sin comentario.
- Los comentarios explican por qué, no qué.
- Sin dependencias nuevas si se puede evitar: los nodos y las pruebas usan solo lo que trae Node.
- Lo que lee la persona es breve, de usted, sin emojis y sin Markdown.
