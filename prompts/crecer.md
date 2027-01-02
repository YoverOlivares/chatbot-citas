# Atender más

Hoy una instalación atiende **un negocio con una sola agenda**: dos citas no pueden coincidir, aunque haya dos personas atendiendo. Eso es lo primero que se queda chico, mucho antes que la cantidad de mensajes.

## Varias personas atienden a la vez

````text
Hoy este chatbot maneja una sola agenda: la restricción citas_sin_cruces impide dos citas a la
misma hora en todo el negocio. Quiero que [3] personas atiendan a la vez. Lee primero AGENTS.md
y docs/arquitectura.md.

Quiénes atienden, qué servicios hace cada una y en qué horario: [Rosa: limpieza y curación,
lunes a viernes de 9 a 13...] ¿La persona elige con quién, o da igual?: [da igual, salvo que lo
pida]

LA BASE
1. Una tabla de quienes atienden, con sus servicios y su horario. citas y solicitudes guardan
   quién atenderá.
2. La restricción pasa a ser "la misma persona no tiene dos citas que se crucen". Tiene que
   seguir siendo una restricción de la tabla: es lo que protege cuando dos pacientes confirman
   en el mismo instante.
3. Una hora está libre si alguien que hace ese servicio la tiene libre. Al preparar la cita se
   elige a esa persona, y al confirmar se vuelve a comprobar. Reparte las citas de forma pareja.
4. El resumen, la confirmación, el recordatorio y la vista agenda dicen con quién es.

LA IA
Un parámetro opcional en horas_libres y preparar_cita, solo si la persona puede elegir. El
contexto lista quién hace qué. No la dejes inventar nombres: si no existe, la base lo rechaza y
ofrece los que hay.

CÓMO TERMINAR
- Las pruebas de hoy siguen pasando con una sola persona que hace todo.
- Pruebas nuevas: dos citas a la misma hora con personas distintas, tres cuando solo hay dos,
  alguien que no hace ese servicio, y dos confirmaciones simultáneas por la última hora libre.
- herramientas/probar.sh termina en "Todo bien."
- Un archivo SQL que pase una instalación con citas a la versión nueva, sin perder ninguna.
````

## Varios negocios

````text
Quiero atender [5] negocios con una sola instalación, cada uno con su bot, sus datos y su equipo
de recepción. Lee primero AGENTS.md y docs/arquitectura.md.

Hazlo con una base de datos por negocio, no con una columna en cada tabla: así un error nunca
mezcla pacientes de dos negocios, y se puede respaldar o borrar uno solo. Si crees que en mi
caso conviene otra cosa, dímelo antes de empezar.

1. instalar.sh recibe el nombre del negocio y crea su base, su usuario, sus credenciales y su
   copia del flujo de Telegram, con id propios. Las reglas salen de los mismos archivos para
   todos.
2. El asistente recibe a qué base conectarse desde el flujo que lo llama. Si n8n no permite
   elegir la credencial con una expresión, cada negocio lleva su copia, generada por el script y
   nunca editada a mano.
3. --actualizar pone al día las reglas de todos, y se detiene en el primero que falle.
4. Un comando para ver el estado de cada uno: si está conectado, cuántas citas y avisos tiene, y
   cuánto usó la IA hoy.
5. Un comando para dar de baja a uno. Antes de borrar, hace un respaldo y pide escribir el
   nombre del negocio.

Comprueba con dos negocios que una persona que escribe a los dos bots no ve en uno lo que agendó
en el otro.
````

## Más mensajes

El estado vive en la base, y `tomar_turno` deja una sola respuesta en curso por persona. Por eso se pueden sumar procesos sin que contesten dos veces. Los topes de `configuracion` (500 respuestas de la IA en 24 horas entre todos, 40 por persona) están para cuidar el saldo: súbelos cuando sepas cuánto te cuesta cada conversación.

````text
Prepara este chatbot para [2000] conversaciones al día. Lee primero AGENTS.md, compose.yaml y
docs/arquitectura.md.

1. Mide antes de cambiar. Con pruebas/simulador.mjs, simula [30] personas escribiendo a la vez.
   Dime cuánto tarda la primera respuesta, sin contar la espera ni la IA, y qué se satura
   primero: memoria, procesador o conexiones.
2. Si hace falta, pasa n8n al modo de cola, con Redis y procesos aparte. Usa la documentación
   oficial de la versión de VERSION_N8N. Ten en cuenta:
   - A Telegram solo lo escucha un proceso por bot. Los demás atienden.
   - TelegramResponde guarda en memoria el reloj de "escribiendo": con varios procesos hay que
     moverlo o acortarlo.
   - citas_bot admite 20 conexiones. Súbelas según cuántos procesos haya, o usa un repartidor de
     conexiones.
3. Revisa con EXPLAIN las consultas de recibir_mensaje y tomar_turno con [un millón] de mensajes
   guardados.
4. Repite la medida del punto 1 y muéstrame el antes y el después.
5. Cambia los topes de configuracion solo con mi permiso, y calcula primero cuánto costaría el
   peor día posible.

herramientas/probar.sh termina en "Todo bien." Si una mejora no se nota en la medida, no la
dejes.
````

Para dejarlo en un servidor, mira la segunda parte de [whatsapp.md](whatsapp.md).
