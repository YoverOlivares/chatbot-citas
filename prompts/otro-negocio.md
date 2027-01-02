# Usarlo en otro negocio

Sirve para cualquiera que dé citas: barbería, veterinaria, consultorio, taller, estudio de tatuajes. También para llevar el mismo rubro a otro país.

Completa los corchetes antes de pegarlo. Mientras más preguntas frecuentes pongas, menos veces dirá "eso no lo sé".

````text
Adapta este chatbot de citas a mi negocio. Lee primero AGENTS.md y docs/arquitectura.md.

MI NEGOCIO
- Nombre y rubro: [Barbería El Roble, barbería]
- Dirección, ciudad y país: [Av. España 456, Trujillo, Perú]
- Zona horaria y moneda: [America/Lima, S/]
- Servicios, con duración y precio: [Corte clásico, 30 min, S/ 25. Corte y barba, 45 min, S/ 40.
  ...]
- Servicios que no se agendan por chat sin una revisión previa: [ninguno]
- Horario de cada día, con sus pausas: [lunes a sábado de 10:00 a 20:00, sin pausa]
- Días cerrados de los próximos 12 meses: [1 de enero, 28 y 29 de julio, 25 de diciembre]
- Preguntas frecuentes, con su respuesta: [¿Aceptan tarjeta? Sí. ¿Atienden niños? Desde los 3
  años. ...]
- Cómo habla: [de tú, cercano, sin emojis]
- Cómo se llama quien viene y quien atiende: [cliente, barbero]
- ¿Es un negocio real o una demostración?: [real]

QUÉ CAMBIAR
1. base-de-datos/06-datos-demo.sql: todos los datos. Si el negocio es real, es_demo y reinicio
   van en false: con reinicio en true, cualquiera escribe /reiniciar y se quita las pausas.
   En "palabras" pon los comienzos de palabra propios de mi rubro, en minúsculas y sin tildes.
   En "linea_de_ayuda", la línea oficial de prevención del suicidio de mi país: búscala en una
   fuente oficial y dime cuál usaste.
2. La zona horaria, en .env (ZONA_HORARIA).
3. Los textos que nombran a la clínica. Encuéntralos con:
     grep -rnEi \
       "cl[ií]nica|dental|dentist|odont|muela|diente|tratamiento|evaluaci[oó]n|paciente" \
       base-de-datos/0[1-5]*.sql flujos nodo-telegram/*.js
   Cambia lo que lee la persona o la IA, incluidos los avisos a recepción. "paciente" aparece
   mucho en el código: cámbialo en las frases, no en columnas, funciones, parámetros ni
   herramientas.
   Si pasas de usted a tú, cambia también los mensajes fijos que escribe la base, en 02, 03 y
   05. Los botones "Sí, confirmo" y "No, quiero cambiar algo" se quedan: la base los reconoce.
4. Las expresiones que reconocen mi rubro, en 02-funciones.sql: pide_los_precios (los servicios
   que se contestan con palabras) y es_emergencia (los golpes en la boca). Deja lo demás de las
   emergencias.
5. Las instrucciones de la IA, en el nodo Asistente de flujos/asistente.json: el rubro, el
   trato, los ejemplos de tono y la sección "# Salud". Si mi negocio no es de salud, reduce esa
   sección a las emergencias y a quien dice que quiere morir, que se quedan siempre. Haz lo
   mismo con el nodo "¿Vuelve en serio?". Después corre:
     node herramientas/instrucciones.mjs
6. La descripción del bot, en el nodo "Mensajes de Telegram" de flujos/telegram.json.
7. Las imágenes: los stickers son un diente y las tarjetas llevan el logo de la clínica. Se
   dibujan por código en arte/dibujar.mjs. Propón una mascota y unos colores para mi rubro, y
   muéstramelos antes de reemplazarlos. Si no quiero imágenes, pon gestos = false en
   configuracion.
8. Las pruebas: base-de-datos/07-pruebas.sql y el nodo "Conversaciones" de flujos/pruebas.json
   suponen los datos de la clínica. Adapta los datos y los textos esperados. No borres
   comprobaciones ni las vuelvas más flojas para que pasen.

QUÉ NO CAMBIAR
Las reglas de AGENTS.md, los límites de configuracion y el orden de los pasos: resumen,
confirmación y registro.

CÓMO TERMINAR
- herramientas/probar.sh tiene que terminar en "Todo bien."
- El grep del punto 3 no debe devolver nada que lea una persona o la IA.
- Si algo de mi negocio no encaja, por ejemplo si dos personas atienden a la vez, no lo
  improvises: dímelo.
- Recuérdame elegir el chat de recepción con ./telegram.sh --recepcion: sin eso nadie se entera
  cuando alguien pide una persona.
- Al final, dame la lista de lo que cambiaste, lo que no pudiste comprobar y cinco mensajes
  para que yo lo pruebe.
````

## Cómo saber que quedó bien

- Elige el chat de recepción con `./telegram.sh --recepcion` y comprueba que llegue un aviso cuando pidas hablar con una persona.
- Pregúntale por un servicio de tu negocio y por uno que no tienes.
- Pide una cita para un día cerrado y otra para una hora ocupada.
- Escríbele de otro tema tres veces seguidas: a la tercera avisa que dejará de responder.
- En n8n, abre **Citas · Pruebas** y pulsa **Execute workflow**. Son 68 conversaciones con la IA de verdad y gastan unos centavos.

Si ya lo tenías instalado con los datos de la clínica, los nuevos no entran solos: cámbialos en las tablas `configuracion`, `servicios`, `horario`, `dias_cerrados` e `informacion`, o instala de nuevo en una base vacía.
