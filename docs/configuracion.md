# Configuración

Todo se cambia en la base, y el asistente lo usa desde el siguiente mensaje. Para entrar:

```bash
docker compose exec postgres psql -U postgres -d chatbot_citas
```

Se sale con `\q`. Si prefieres una aplicación con ventanas, mira cómo abrir la conexión en [arquitectura.md](arquitectura.md#usar-la-base-sin-n8n).

## El negocio

| Tabla | Qué tiene |
|---|---|
| `servicios` | Nombre, duración y precio de cada uno |
| `horario` | Un bloque por fila: un día con pausa de almuerzo tiene dos |
| `dias_cerrados` | Feriados y vacaciones |
| `informacion` | Las preguntas frecuentes, con su respuesta |
| `configuracion` | Nombre, dirección, moneda y límites |

```sql
UPDATE servicios SET precio = 100 WHERE id = 2;
INSERT INTO dias_cerrados VALUES ('2027-02-14', 'Aniversario');
INSERT INTO informacion VALUES ('Wifi', 'Hay wifi gratis en la sala de espera.');
```

La hora sale de `ZONA_HORARIA`, en `.env`. Si la cambias, ejecuta `./instalar.sh --actualizar`.

## Los límites

En la tabla `configuracion`. Por ejemplo: `UPDATE configuracion SET desvios_maximos = 2;`

| Columna | De fábrica | Qué controla |
|---|---|---|
| `es_demo` | `true` | Avisa que es una demostración. Con un negocio real, `false` |
| `linea_de_ayuda` | Línea 113, opción 5 | A dónde llamar si alguien dice que no quiere vivir. **Es la del Perú: cámbiala por la de tu país** |
| `antelacion_minutos` | 120 | Con cuánta anticipación se agenda |
| `dias_maximos` | 60 | Hasta cuántos días adelante |
| `citas_por_contacto` | 3 | Citas vigentes por persona |
| `segundos_espera` | 3 | La espera normal, de 0 a 10. Se acorta o alarga según lo que escribió |
| `desvios_maximos` | 3 | A la cuántas veces de irse por otro tema queda en visto |
| `horas_en_visto` | 6 | Cuánto dura el visto |
| `respuestas_por_dia` | 40 | Respuestas de la IA al día por persona |
| `mensajes_por_dia_total` | 500 | Respuestas de la IA al día entre todos. Lo que se ignora no cuenta |
| `audios_por_dia` | 10 | Notas de voz al día por persona. 0 para no escuchar ninguna |
| `audios_por_dia_total` | 30 | Las mismas, entre todos |
| `segundos_audio` | 60 | La nota de voz más larga que escucha |
| `turnos_por_rafaga` | 20 | Respuestas en `minutos_rafaga` (10) antes de la pausa |
| `minutos_pausa` | 60 | Cuánto dura la pausa |
| `faltas_maximas` | 4 | Faltas para ignorarlo por completo |
| `horas_ignorado` | 24 | Cuánto dura eso |
| `minutos_seguimiento` | 10 | Cuándo recordar una cita sin confirmar. 0 para no hacerlo |
| `recordar_citas` | `true` | El aviso del día anterior |
| `gestos` | `true` | Reacciones, stickers e imágenes |
| `dias_guardar` | 30 | Días que se guardan las conversaciones. 0 para no borrarlas nunca |
| `reinicio` | `true` | El comando `/reiniciar`. Con pacientes reales, `false`: también levanta las pausas |

Una emergencia pasa antes que estos límites: recibe un aviso fijo y recepción se entera como urgente.

## La IA

| Qué | Dónde |
|---|---|
| Tono e instrucciones | n8n, flujo **Citas · Asistente**, nodo **Asistente**, campo **System Message**. Se leen mejor en [instrucciones/asistente.md](../instrucciones/asistente.md) |
| Modelo | Nodo **Modelo** del mismo flujo |

Después de cambiarlas, corre **Citas · Pruebas** en n8n: un cambio chico puede alterar otras respuestas.

En el nodo **Modelo**, el esfuerzo de razonamiento va dentro de **Extra Body**, porque n8n 2.48.5 ignora la opción normal con los modelos `gpt-6`. Ahí también se le pide a OpenAI que no guarde las conversaciones.

## Ver qué pasa

```sql
SELECT * FROM agenda;       -- las citas que vienen
SELECT * FROM por_atender;  -- lo que espera recepción
SELECT * FROM errores ORDER BY id DESC LIMIT 5;
```

Para volver a atender a alguien que quedó en pausa o ignorado, responde a uno de sus avisos desde recepción. También se puede en la base:

```sql
UPDATE contactos SET ignorado_hasta = NULL, en_visto_hasta = NULL, pausado_hasta = NULL, faltas = 0 WHERE id = 'telegram:123';
```

## Respaldar

```bash
docker compose exec -T postgres pg_dump -Fc -U postgres chatbot_citas > citas.dump
```

Los respaldos tienen datos de personas: guárdalos fuera de este repositorio. Las claves cifradas de n8n no van ahí, sino en su propio volumen.
