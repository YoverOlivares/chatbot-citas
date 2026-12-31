# Cambiar de IA

Viene con OpenAI (`gpt-6-luna`), que resultó barato: las 68 conversaciones de prueba cuestan unos 8 centavos de dólar. n8n trae nodos para Claude, Gemini, Mistral, DeepSeek, Ollama, OpenRouter y varios más.

En el editor se hace a mano en cinco minutos: borra el nodo **Modelo** del flujo **Citas · Asistente**, agrega el del otro proveedor y conéctalo a **Asistente** y a **¿Vuelve en serio?**. Lo que toma tiempo es comprobar que conversa igual de bien.

````text
Cambia la IA de este chatbot a [Claude, con el modelo ...]. Lee primero AGENTS.md.

Comprueba en la documentación oficial el nombre exacto del modelo, su precio y qué parámetros
acepta. No confíes en tu memoria.

1. En flujos/asistente.json, reemplaza el nodo "Modelo" por el de mi proveedor. Queda conectado
   a "Asistente" y a "¿Vuelve en serio?". Quita el Extra Body, que es propio de OpenAI. Conserva
   un tope de 1500 tokens de respuesta y 15 segundos por llamada, con 3 reintentos.
2. En instalar.sh, pide la clave de mi proveedor en lugar de la de OpenAI y compruébala como
   hoy. La credencial se crea igual que las otras.
3. Las notas de voz las transcribe OpenAI. [Déjalas apagadas, con audios_por_dia = 0 / sigue
   usando OpenAI solo para eso / usa otro servicio: ...].
4. En pruebas/simulador.mjs, agrega la API de mi proveedor, para que la prueba completa siga sin
   gastar.
5. herramientas/probar.sh tiene que terminar en "Todo bien."

DESPUÉS, CON LA IA DE VERDAD
Pídeme permiso, porque gasta. Corre el flujo "Citas · Pruebas" tres veces y dime, por caso,
cuántas veces salió REVISAR. Compara el costo y el tiempo de respuesta con los de antes. Si algo
falla, ajusta primero los ejemplos de tono, que pesan más que las reglas, y repite solo esos
casos con la constante SOLO del nodo "Conversaciones".

No aflojes una comprobación para que pase. Si el modelo no da la talla, dímelo.
````

## Lo que aprendimos con un modelo pequeño

- **Imita los ejemplos mejor que las reglas.** Un ejemplo de cómo suena una persona cambia más que tres párrafos de instrucciones.
- **Cree que lo que no le muestras no existe.** Si una herramienta devuelve "algunas horas sugeridas", dirá que no hay otras. Por eso `horas_libres` devuelve todas, resumidas en tramos.
- **Promete cosas que no hizo.** "Ya le avisé a recepción", sin haber avisado. Por eso cada promesa se comprueba en la base antes de enviar la respuesta.
- **Un cambio chico se nota en otro lado.** Una frase nueva provocó avisos falsos a recepción en 1 de cada 4 casos. Corre siempre las 68 conversaciones, y más de una vez.
