#!/bin/bash
# Enciende el chatbot en Telegram. Después sigue solo: no hace falta dejar esta ventana abierta.
#
#   ./telegram.sh               encender, o volver a conectar si cambiaste el token
#   ./telegram.sh --apagar      apagar
#   ./telegram.sh --recepcion   ver el código para elegir dónde llegan los avisos
set -uo pipefail
cd "$(dirname "$0")" && . herramientas/comun.sh
case "${1:-}" in ""|--apagar|--recepcion) ;; *) ayuda ;; esac
CREDENCIAL="$N8N_URL/home/credentials/CitasTelegBot001"

# El código cambia cada vez que se usa.
elegir_recepcion() {
  decir "Envía esto al bot, o a un grupo donde lo hayas agregado:" \
        "" "  /recepcion@$(bd 'select telegram_usuario from configuracion') $(bd 'select telegram_codigo from configuracion')"
}

revisar_n8n
if [ "${1:-}" = "--apagar" ]; then
  encendido CitasTelegram001 && { decir "Apagando..."; apagar CitasTelegram001; }
  decir "El bot de Telegram está apagado. Para encenderlo: ./telegram.sh"
  exit 0
fi
[ "${1:-}" = "--recepcion" ] && { elegir_recepcion; exit 0; }

# El orden importa: n8n no publica Telegram sin el asistente.
for FLUJO in CitasAsistente01 CitasErrores0001; do
  encendido "$FLUJO" || { decir "Encendiendo $FLUJO..."; flujo publish "$FLUJO"; }
done
decir "Conectando con Telegram..."
INICIO="$(bd 'select now()')" || fallar "No pude leer la base chatbot_citas."
encendido CitasTelegram001 && apagar CitasTelegram001   # así toma el token nuevo
flujo publish CitasTelegram001

conectado() { [ "$(bd "select telegram_conectado_en > '$INICIO' from configuracion")" = "t" ]; }
MOTIVO=""
for _ in $(seq 1 60); do
  conectado && break
  # Aquí anota n8n por qué no pudo encender un flujo.
  MOTIVO="$(bd_n8n "select \"errorMessage\" from workflow_publication_outbox where \"workflowId\" = 'CitasTelegram001' and \"createdAt\" > '$INICIO' and \"errorMessage\" is not null order by id desc limit 1" 2>/dev/null)"
  [ -n "$MOTIVO" ] && break
  sleep 1
done
if ! conectado; then
  apagar CitasTelegram001   # que n8n no siga intentando con algo que no funciona
  case "$MOTIVO" in
    *"no reconoce ese token"*) fallar "Falta el token de tu bot, o está mal copiado. Pégalo en el campo Access Token, guarda y vuelve a ejecutar ./telegram.sh
  $CREDENCIAL" ;;
    "") fallar "Telegram no respondió. Revisa tu internet y vuelve a ejecutar ./telegram.sh" ;;
    *) fallar "n8n no pudo encender el flujo: $MOTIVO" ;;
  esac
fi

decir "" "Listo. Escríbele a tu bot: https://t.me/$(bd 'select telegram_usuario from configuracion')"
if [ -z "$(bd 'select telegram_recepcion from configuracion')" ]; then
  decir "" "Falta elegir dónde llegan los avisos de recepción."
  elegir_recepcion
fi
decir "" "Ya puedes cerrar esta ventana. El bot responde mientras esta computadora esté encendida y con internet."
