# Cómo se comporta

Todo esto lo decide la base. Los números son los que trae de fábrica y se cambian en la [configuración](configuracion.md).

## Cómo conversa

| Situación | Qué hace |
|---|---|
| Escribe por partes | Espera según lo último que llegó: 2 segundos si la pregunta está completa, 6 si solo saludó, 8 si dejó la frase a medias. Aprende el ritmo de cada persona y nunca pasa de 25 |
| Escribe algo más mientras la IA piensa | Descarta esa respuesta y contesta todo junto |
| Edita un mensaje o responde a uno anterior | Toma la corrección, y sabe a qué mensaje se refiere |
| Manda una nota de voz | La pasa a texto y contesta por escrito |
| La respuesta tiene dos ideas | Salen como dos mensajes, con "escribiendo" entre uno y otro |
| Los dos escriben a la vez y los mensajes se cruzan | Lo nota, y no repite lo que ya contestó ni vuelve a pedir el nombre |
| Insiste en temas que no son del negocio, o insulta | Lo redirige dos veces. A la tercera avisa que dejará de responder y lo deja en visto 6 horas |
| Escribe demasiado seguido | Tras 20 respuestas en 10 minutos hace una pausa de una hora y le dice cómo volver |
| Vuelve en serio de la pausa o del visto | Si habla del negocio, sigue de inmediato. Si no es claro, lo decide una consulta corta a la IA |
| Solo está para molestar | A la cuarta falta lo ignora por completo 24 horas, salvo una emergencia de salud. Una cita registrada borra las faltas |
| Deja una cita sin confirmar | A los 10 minutos se la recuerda, una sola vez y nunca de noche |
| Tiene cita mañana | Le avisa desde las 10 de la mañana, con dos botones: vendrá o necesita cambiarla |
| Corrige algo (`*a las 5`, `el jueves`) | No lo toma como un sí: arma otra vez el resumen con el dato nuevo |
| Contesta algo dudoso al resumen | No lo toma como un sí: pregunta otra vez. Solo se registra con un sí claro o con el botón |
| Llega tarde, está en la puerta o tiene un reclamo | Avisa a recepción en ese momento |
| Escribe en otro idioma | Contesta en ese idioma |
| Describe una emergencia | Se atiende antes que cualquier límite. Con el tope agotado o en pausa, recibe un aviso fijo y recepción se entera como urgente. Reconoce muchas formas de decirlo, pero no todas |
| Dice que no quiere vivir | Le da la línea de ayuda de `configuracion` y avisa a recepción como urgente |

## Reacciones, stickers e imágenes

Son para momentos puntuales: la mayoría de los mensajes no lleva ninguno. La IA propone el gesto y la base comprueba que el momento sea ese. Lo importante va siempre escrito: si un gesto falla, la respuesta llega igual.

| Gesto | Cuándo |
|---|---|
| Reacción | A un "ok", un "gracias" o una risa, en lugar de otro mensaje. También a un dolor, una buena noticia o una cita confirmada |
| Responder citando | Si llegaron varias preguntas, cada respuesta cita la suya |
| Sticker | Al saludar, al despedirse, a una broma y a quien tiene miedo. Cada uno una vez, y no más de dos por conversación |
| Tarjeta de la cita | Al registrarla, al cambiarla y en el recordatorio |
| Lista de precios en imagen | Solo cuando la piden. Sale de la tabla `servicios`, así que siempre está al día |

Con un reclamo o una urgencia no usa ninguno.

## Notas de voz

Las transcribe OpenAI con `gpt-transcribe`, a USD 0.0045 por minuto (diciembre de 2026). El peor día posible, con 30 audios de un minuto, cuesta USD 0.135. La respuesta se paga aparte, como la de un mensaje escrito.

La base decide antes de gastar: no se transcribe lo que pasa de un minuto, lo que supera el límite del día ni lo que manda alguien en pausa. La duración se mide en el propio archivo, porque la que informa Telegram la pone quien lo envía. El sonido no se guarda; el texto, sí.

## Cómo se protege

| Riesgo | Qué lo evita |
|---|---|
| Dos bots contestándose sin fin | Pausa tras 20 respuestas en 10 minutos, o tras 3 textos largos iguales. Tope de 100 mensajes al día por contacto. Nunca conversa con otro bot de Telegram ni en grupos |
| Otro bot intenta salir de la pausa | No la levanta quien contesta en menos de 4 segundos, usa frases de contestador o repite lo que ya dijo |
| Alguien gasta tu saldo de IA | 40 respuestas de la IA al día por persona, 500 entre todos y 30 notas de voz. Lo que se ignora no cuenta: una cuenta que escribe sin parar no deja mudo al bot. Un "gracias" o un "ok" no llegan a la IA |
| El canal entrega un mensaje dos veces | Cada mensaje se procesa una sola vez |
| Dos respuestas a la vez a la misma persona | Un solo turno abierto por contacto |
| Citas cruzadas | La base rechaza el cruce, aunque dos personas confirmen en el mismo instante |
| Registrar algo que la persona no aceptó | Dos pasos: primero un resumen, y solo se registra con un sí claro o con el botón en un mensaje posterior. Ante la duda, pregunta otra vez |
| La IA dice que agendó y no agendó | Antes de responder se compara con la base, y se corrige el mensaje |
| La IA dice que avisó a recepción y no avisó | La base deja el aviso con lo que escribió la persona |
| La IA inventa un nombre | El nombre tiene que aparecer en lo que escribió la persona |
| Ver o tocar citas de otros | El contacto lo pone el programa, no la IA |
| La IA se queda sin conexión | Pide un momento y lo intenta otra vez solo. Al segundo fallo, el caso pasa a recepción |
| La base se cae un momento | El mensaje se vuelve a intentar durante 3 minutos y se contesta una sola vez |
| La computadora se apaga a media respuesta | Al volver, retoma a quien se quedó esperando |
| El bot interrumpe a una persona | Cuando recepción contesta, el asistente calla y solo pasa los mensajes |
| Alguien se hace pasar por Meta | Solo se acepta lo que viene firmado con el app secret |
| Una clave a la vista | Viven cifradas en n8n. No aparecen en los flujos, las ejecuciones ni los registros |
| Temas de salud | No diagnostica ni receta. En una urgencia envía a emergencias y avisa a recepción. No pide documento, tarjetas ni cuentas |

n8n entra a la base con un usuario que solo puede llamar a 25 funciones: no puede leer ni modificar tablas.

## Qué se guarda

- **Conversaciones y avisos:** 30 días. El borrado corre solo.
- **Citas por venir:** no se tocan, aunque su conversación ya se haya borrado.
- **Personas:** se borran por completo tras 30 días sin escribir y sin cita.
- **Ejecuciones de n8n:** 14 días.
- **OpenAI** procesa cada mensaje para responder. Se le pide que no guarde las conversaciones.
