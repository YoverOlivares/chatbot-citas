# Cambiar de lenguaje

n8n es cómodo para ver y tocar el recorrido de un mensaje, pero no es obligatorio. Lo que decide está en PostgreSQL, y lo que la IA lee está en `instrucciones/`. Al cambiar de lenguaje se reescribe solo lo del medio: recibir, esperar, llamar a la IA y enviar.

**Hay una prueba que dice si quedó completo.** Conversa con tu versión como lo haría una persona, con un Telegram y una IA de mentira, y no le importa en qué está escrita:

```bash
herramientas/probar.sh mio python3 bot.py
```

````text
Reescribe en [Python 3.13] la parte de este chatbot que hoy hace n8n. Lee primero AGENTS.md y
docs/arquitectura.md completos: ahí están las funciones de la base, el orden en que se llaman y
lo que devuelve cada una.

CÓMO LO QUIERO
- Dónde va a correr: [en un contenedor, junto a la base]
- Librerías que prefiero: [psycopg y httpx, nada más]
- Canal: [Telegram]. IA: [OpenAI, el mismo modelo]
- Carpeta: [python/]

QUÉ SE QUEDA IGUAL
- base-de-datos/: ni una función nueva ni un permiso más. Si crees que falta algo, dímelo antes.
- instrucciones/asistente.md, vuelve-en-serio.md y herramientas.json: se leen de ahí, no se
  copian al código.
- Las reglas de AGENTS.md.

QUÉ HACER
1. Escuchar a Telegram con getUpdates. Un solo proceso escucha; cada novedad se atiende aparte,
   sin bloquear a las demás. Si la base falla al recibir una novedad, se repite: la base
   descarta lo que ya tiene.
2. Seguir las acciones atender, avisar y escuchar como dice docs/arquitectura.md.
3. Llamar a la IA con sus herramientas: 8 pasos y 110 segundos como mucho. El contacto lo pone
   el programa. Si la IA falla, cerrar_turno con fallo en verdadero: la base decide qué
   contestar.
4. Enviar cada párrafo como un mensaje, con "escribiendo" entre uno y otro, los botones y los
   gestos. Si un adorno falla, la respuesta sale igual. Un envío que falla por un momento se
   intenta 3 veces.
5. Al conectarse, llamar a recibir_telegram con {"conectado": {"id": ..., "username": ...}}:
   retoma a quien se quedó esperando si el programa se cortó.
6. Cada 5 minutos, seguimientos(). Después de cada mensaje, avisos_para_recepcion.
7. La configuración viene de variables de entorno: BASE_DE_DATOS, TELEGRAM_URL, TELEGRAM_TOKEN,
   OPENAI_URL y OPENAI_KEY. Ni el token ni la clave pueden aparecer en los registros, tampoco
   dentro de un mensaje de error.

CÓMO TERMINAR
- herramientas/probar.sh mio [python3 python/bot.py] termina en "Todo bien."
- Un README corto en la carpeta: cómo se instala, cómo se enciende y qué variables necesita.
- Dime qué hace n8n que tu versión no hace: por ejemplo, el historial de ejecuciones o el editor
  visual.
````

## ¿También las reglas?

Se puede, pero conviene dejarlo para el final y tener un motivo, como una empresa que no usa PostgreSQL. Las 600 comprobaciones de `base-de-datos/07-pruebas.sql` son la especificación:

````text
Pasa a [Java con Spring Boot] las reglas que hoy están en base-de-datos/02-funciones.sql a
05-telegram.sql. La versión que reemplaza a n8n ya existe en [carpeta] y pasa
herramientas/probar.sh mio.

1. Primero traduce base-de-datos/07-pruebas.sql a pruebas de [JUnit], en el mismo orden y con
   los mismos textos. Todas tienen que fallar al inicio.
2. Pasa las funciones por grupos, hasta que su grupo de pruebas quede bien: textos, lectura del
   lenguaje, agenda, citas, límites y pausas, turno, canales.
3. Lo que hoy asegura la base tiene que seguir asegurado por ella: que dos citas no se crucen,
   una sola respuesta por turno y que un mensaje no se procese dos veces. No lo cambies por una
   consulta previa: dos personas pueden confirmar en el mismo instante. Escribe una prueba con
   dos confirmaciones a la vez.
4. Al terminar, herramientas/probar.sh mio tiene que seguir en "Todo bien."
````
