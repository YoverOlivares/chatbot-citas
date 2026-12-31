# Prompts de cambio

Encargos listos para que un agente de IA adapte este proyecto por ti. Sirven con cualquiera que pueda leer y editar una carpeta: Claude Code, Codex, Cursor, Gemini CLI u otro.

| Quiero... | Prompt |
|---|---|
| Usarlo en otro negocio o en otro país | [otro-negocio.md](otro-negocio.md) |
| Usarlo en WhatsApp como en Telegram | [whatsapp.md](whatsapp.md) |
| Usarlo en Instagram, Messenger, Discord, una web... | [otro-canal.md](otro-canal.md) |
| Cambiar n8n por Python, TypeScript, Java, Go, PHP... | [otro-lenguaje.md](otro-lenguaje.md) |
| Cambiar OpenAI por Claude, Gemini o un modelo propio | [otra-ia.md](otra-ia.md) |
| Atender más: varias agendas, varios negocios, más mensajes | [crecer.md](crecer.md) |

## Cómo usarlos

1. Instala el proyecto y comprueba que `herramientas/probar.sh` termina en `Todo bien.`
2. Crea una rama: `git switch -c mi-cambio`. Si algo sale mal, vuelves atrás.
3. Abre la carpeta con tu agente, copia el prompt, cambia lo que está entre [corchetes] y pégalo.
4. Al terminar, revisa los cambios con `git diff` y conversa tú con el bot.

El agente encuentra las reglas del proyecto en [AGENTS.md](../AGENTS.md). **No le pegues claves en el chat:** van en n8n o en `.env`.

¿Hiciste uno que le sirva a otros? [Agrégalo](../CONTRIBUTING.md).
