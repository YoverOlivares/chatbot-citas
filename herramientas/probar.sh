#!/bin/bash
# Prueba todo sin claves y sin gastar, en contenedores aparte: no toca el bot que tengas instalado.
#
#   herramientas/probar.sh           todo: las reglas, los nodos y el recorrido completo
#   herramientas/probar.sh reglas    solo las reglas de la base
#   herramientas/probar.sh nodos     solo los nodos y las instrucciones
#   herramientas/probar.sh completo  solo el recorrido: instala desde cero y conversa con un Telegram y una IA de mentira
#
#   herramientas/probar.sh mio python3 bot.py
#       lo mismo, pero contra tu propio programa en lugar de n8n. Lo enciende con BASE_DE_DATOS, TELEGRAM_URL,
#       TELEGRAM_TOKEN, OPENAI_URL y OPENAI_KEY, conversa con él y lo apaga. Sin WhatsApp. Necesita Node.
set -uo pipefail
cd "$(dirname "$0")/.."
export COMPOSE_PROJECT_NAME=chatbot-citas-pruebas COMPOSE_FILE=compose.yaml:pruebas/compose.yaml COMPOSE_ENV_FILES=./pruebas/.env
rm -f pruebas/.env   # si la vez anterior se cortó
. herramientas/comun.sh
case "${1:-todo}" in todo|reglas|nodos|completo) QUE="${1:-todo}" ;; mio) QUE=mio; shift; [ $# -gt 0 ] || ayuda ;; *) ayuda ;; esac
revisar_docker
toca() { [ "$QUE" = todo ] || [ "$QUE" = "$1" ]; }

export PUERTO="${PUERTO_PRUEBAS:-5688}" CLAVE_POSTGRES=prueba CLAVE_BOT=prueba CLAVE_N8N=prueba VERSION_N8N="${VERSION_N8N:-$(sed -n 's/^VERSION_N8N=//p' .env.example)}" ZONA_HORARIA="${ZONA_HORARIA:-America/Lima}"
printf '%s\n' "ZONA_HORARIA=$ZONA_HORARIA" "PUERTO=$PUERTO" "VERSION_N8N=$VERSION_N8N" CLAVE_POSTGRES=prueba CLAVE_BOT=prueba CLAVE_N8N=prueba > pruebas/.env
rm -rf pruebas/.flujos; mkdir pruebas/.flujos
for F in flujos/*.json; do sed 's#https://graph.facebook.com#http://simulador:8080/meta#g' "$F" > "pruebas/.$F"; done
PROGRAMA=""
limpiar() { [ -n "$PROGRAMA" ] && kill "$PROGRAMA" 2>/dev/null; docker compose down --volumes --timeout 1 >/dev/null 2>&1; rm -rf pruebas/.flujos pruebas/.env; }
trap limpiar EXIT
MAL=0

if toca nodos; then
  decir "" "== Los nodos y las instrucciones"
  docker compose run --rm --no-deps -T --entrypoint node -v "$PWD:/repo:ro" -w /repo n8n --test 'nodo-telegram/pruebas/*.test.mjs' 'pruebas/instrucciones.test.mjs' | grep -E '^(✖|ℹ (pass|fail))' || MAL=1
  [ "${PIPESTATUS[0]}" = 0 ] || MAL=1
fi
if toca reglas || toca completo; then
  if toca completo; then
    decir "" "== Instalación desde cero"
    docker compose up -d --quiet-pull simulador >/dev/null 2>&1
    TELEGRAM_URL=http://simulador:8080 OPENAI_URL=http://simulador:8080/v1 TELEGRAM_TOKEN=1:una_clave_de_mentira_para_probar OPENAI_KEY=una_clave_de_mentira_para_probar \
      ./instalar.sh < /dev/null || { decir "No se pudo instalar."; exit 1; }
  else
    ./instalar.sh --solo-base < /dev/null || exit 1
  fi
fi
if toca reglas; then
  decir "" "== Las reglas"
  en postgres psql -qX -U postgres -d chatbot_citas < base-de-datos/07-pruebas.sql 2>&1 | grep -E 'FALLA|ERROR|pruebas bien'
  [ "${PIPESTATUS[0]}" = 0 ] || MAL=1
fi
if toca completo; then
  decir "" "== El recorrido completo"
  bd "update configuracion set whatsapp_cuenta = '22222222', whatsapp_numero_id = '333', whatsapp_numero = '+1 555 111 2222'"
  flujo publish CitasWhatsApp001; aplicado CitasWhatsApp001
  docker compose exec -T -e CODIGO="$(bd 'select telegram_codigo from configuracion')" -e WHATSAPP=http://n8n:5678/webhook/citas-whatsapp \
    -e VERIFICACION="$(bd 'select whatsapp_verificacion from configuracion')" -e FIRMA=PEGA_AQUI_EL_APP_SECRET \
    simulador node --test /pruebas/punta-a-punta.test.mjs || MAL=1
  FALLOS="$(bd "select flujo || ', ' || coalesce(nodo, '') || ': ' || coalesce(mensaje, '') from errores")"
  [ -z "$FALLOS" ] || { decir "Fallos que anotó n8n:" "$FALLOS"; MAL=1; }
fi
if [ "$QUE" = mio ]; then
  ./instalar.sh --solo-base < /dev/null && docker compose up -d --wait simulador >/dev/null 2>&1 || fallar "No pude preparar la base y el simulador."
  export BASE_DE_DATOS="postgresql://citas_bot:prueba@127.0.0.1:${PUERTO_BASE:-5434}/chatbot_citas" SIMULADOR="http://127.0.0.1:${PUERTO_SIMULADOR:-5689}"
  TELEGRAM_URL="$SIMULADOR" TELEGRAM_TOKEN=1:una_clave_de_mentira OPENAI_URL="$SIMULADOR/v1" OPENAI_KEY=una_clave_de_mentira "$@" &
  PROGRAMA=$!
  for _ in $(seq 1 30); do curl -s "$SIMULADOR/estado" | grep -q '"escuchando":true' && break; sleep 1; done
  kill -0 "$PROGRAMA" 2>/dev/null || fallar "Tu programa se cerró antes de empezar."
  decir "" "== El recorrido completo, con tu programa"
  CODIGO="$(bd 'select telegram_codigo from configuracion')" node --test pruebas/punta-a-punta.test.mjs || MAL=1
fi
[ "$MAL" = 0 ] && decir "" "Todo bien." || decir "" "Hay algo que revisar."
exit "$MAL"
