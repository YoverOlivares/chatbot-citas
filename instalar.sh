#!/bin/bash
# Instala el chatbot en tu computadora, con Docker. Si lo ejecutas otra vez, completa lo que falte y no toca tus datos.
#
#   ./instalar.sh                instalar
#   ./instalar.sh --actualizar   cambiar las reglas y los flujos instalados por los de esta carpeta
#   ./instalar.sh --solo-base    solo PostgreSQL con las reglas, para usarlas desde otro lenguaje, sin n8n
#
# Pide el token de tu bot de Telegram y tu clave de OpenAI. No se ven al pegarlos, y quedan cifrados en n8n.
set -uo pipefail
cd "$(dirname "$0")" && . herramientas/comun.sh
case "${1:-}" in ""|--actualizar|--solo-base) ;; *) ayuda ;; esac
ACTUALIZAR=""; [ "${1:-}" = "--actualizar" ] && ACTUALIZAR=1
MODELO="gpt-6-luna"   # el del nodo Modelo
TELEGRAM_URL="${TELEGRAM_URL:-https://api.telegram.org}"   # se pueden cambiar para las pruebas
OPENAI_URL="${OPENAI_URL:-https://api.openai.com/v1}"
revisar_docker

# ---------------------------------------------------------------------------
# 1. La configuración: completa en .env lo que esté vacío
# ---------------------------------------------------------------------------
al_azar() { od -An -N24 -tx1 /dev/urandom | tr -d ' \n'; }
ZONA="$(readlink /etc/localtime 2>/dev/null | sed -n 's#.*/zoneinfo/##p')"
ORIGEN="$CONFIG"; [ -f "$CONFIG" ] || ORIGEN=.env.example
completar() {
  while IFS= read -r LINEA || [ -n "$LINEA" ]; do
    case "$LINEA" in
      ZONA_HORARIA=) LINEA="$LINEA${ZONA:-America/Lima}" ;;
      CLAVE_*=) LINEA="$LINEA$(al_azar)" ;;
    esac
    printf '%s\n' "$LINEA"
  done < "$ORIGEN"
}
NUEVO="$(completar)"
(umask 077; printf '%s\n' "$NUEVO" > "$CONFIG"); chmod 600 "$CONFIG"
. herramientas/comun.sh   # vuelve a leerla, ya completa

# ---------------------------------------------------------------------------
# 2. La base de datos
# ---------------------------------------------------------------------------
encender() { docker compose ${CALLADO:-} up -d --wait "$@"; }   # muestra el avance solo si hay que descargar algo
if docker compose config --images | sort -u | while read -r IMAGEN; do docker image inspect "$IMAGEN" >/dev/null 2>&1 || exit 1; done; then CALLADO="--progress quiet"
else decir "Es la primera vez: Docker va a descargar PostgreSQL y n8n. Tarda unos minutos."; fi
decir "Encendiendo PostgreSQL..."
encender postgres || fallar "PostgreSQL no encendió. Mira qué pasó con: docker compose logs --tail 50 postgres"
super() { en postgres psql -qX -v ON_ERROR_STOP=1 -U postgres "$@"; }   # lee lo que recibe
existe() { [ "$(super -At -d "${2:-postgres}" <<< "select 1 where $1")" = 1 ]; }
# Varios archivos en una sola transacción: se cargan todos o ninguno.
cargar() { { echo 'BEGIN;'; for ARCHIVO in "$@"; do cat "base-de-datos/$ARCHIVO.sql"; done; echo 'COMMIT;'; } | super -d chatbot_citas >/dev/null; }

existe "exists (select from pg_roles where rolname = 'n8n')" || super -d postgres <<< "CREATE ROLE n8n LOGIN;" || fallar "No pude preparar la base de n8n."
existe "exists (select from pg_database where datname = 'n8n')" || super -d postgres <<< "CREATE DATABASE n8n OWNER n8n;" || fallar "No pude crear la base de n8n."
if ! existe "exists (select from pg_database where datname = 'chatbot_citas')"; then
  decir "Creando la base del chatbot..."
  { printf "\\\\set clave '%s'\n\\\\set zona '%s'\n" "$CLAVE_BOT" "$ZONA_HORARIA"; cat base-de-datos/00-base-y-usuarios.sql; } | super -d postgres \
    || fallar "No pude crear la base. Revisa ZONA_HORARIA en $CONFIG: tiene que ser como America/Bogota."
fi
super -d postgres <<< "ALTER ROLE n8n PASSWORD '$CLAVE_N8N'; ALTER ROLE citas_bot PASSWORD '$CLAVE_BOT';" || fallar "No pude fijar las claves de la base."
if ! existe "to_regclass('configuracion') is not null" chatbot_citas; then
  cargar 01-tablas 02-funciones 03-canales 04-whatsapp 05-telegram 06-datos-demo || fallar "No pude cargar las tablas y las reglas."
elif [ -n "$ACTUALIZAR" ]; then
  decir "Actualizando las reglas..."
  super -d postgres <<< "ALTER DATABASE chatbot_citas SET timezone = '$ZONA_HORARIA';" || fallar "ZONA_HORARIA no es válida en $CONFIG."
  cargar 02-funciones 03-canales 04-whatsapp 05-telegram || fallar "No pude actualizar las reglas. Las anteriores siguen puestas."
fi

[ "${1:-}" = "--solo-base" ] && { decir "La base está lista. Cómo usarla: docs/arquitectura.md"; exit 0; }

# ---------------------------------------------------------------------------
# 3. n8n
# ---------------------------------------------------------------------------
decir "Encendiendo n8n..."
[ -z "$(docker compose ps -q n8n)" ] && curl -s --max-time 2 -o /dev/null "$N8N_URL" \
  && fallar "El puerto ${PUERTO:-5678} ya lo usa otro programa, quizá otro n8n. Cambia PUERTO en $CONFIG y vuelve a ejecutar ./instalar.sh"
encender || fallar "n8n no encendió. Mira qué pasó con: docker compose logs --tail 50 n8n"

# ---------------------------------------------------------------------------
# 4. Las credenciales. Solo se crean las que faltan: las que ya pegaste no se tocan.
# ---------------------------------------------------------------------------
hay_credencial() { [ "$(bd_n8n "select count(*) from credentials_entity where id = '$1'")" = 1 ]; }
# Pide un dato sin mostrarlo, hasta que tenga la forma correcta y su dueño lo reconozca. Enter lo deja para después.
pedir() { # variable, qué es, forma, comprobación
  local valor="${!1:-}"
  while :; do
    if [ -z "$valor" ]; then
      [ -t 0 ] || break
      read -rs -p "$2 (o Enter, para dejarlo para después): " valor; echo
      [ -n "$valor" ] || break
    fi
    valor="$(tr -d '[:space:]' <<< "$valor")"
    if ! [[ "$valor" =~ $3 ]]; then decir "  Eso no parece completo. Cópialo otra vez."
    elif MOTIVO="$("$4" "$valor")"; then break
    else decir "  $MOTIVO"; fi
    valor=""
  done
  printf -v "$1" '%s' "$valor"
}
# Las direcciones van por la entrada de curl: así la clave no aparece en la lista de procesos.
probar_telegram() {
  case "$(printf 'url = "%s/bot%s/getMe"\n' "$TELEGRAM_URL" "$1" | curl -s --max-time 15 -o /dev/null -w '%{http_code}' -K -)" in
    401|404) echo "Telegram no reconoce ese token."; return 1 ;;
  esac
}
probar_openai() {
  case "$(printf 'url = "%s/models/%s"\nheader = "Authorization: Bearer %s"\n' "$OPENAI_URL" "$MODELO" "$1" | curl -s --max-time 15 -o /dev/null -w '%{http_code}' -K -)" in
    401) echo "OpenAI no reconoce esa clave."; return 1 ;;
    403|404) echo "Esa clave no tiene acceso al modelo $MODELO."; return 1 ;;
  esac
}
TELEGRAM_TOKEN="${TELEGRAM_TOKEN:-}"; OPENAI_KEY="${OPENAI_KEY:-}"; FALTA=""; ENCENDER=""
CREDENCIALES="{\"id\":\"CitasPostgres001\",\"name\":\"Citas · Base de datos\",\"type\":\"postgres\",\"data\":{\"host\":\"postgres\",\"port\":5432,\"database\":\"chatbot_citas\",\"user\":\"citas_bot\",\"password\":\"$CLAVE_BOT\",\"ssl\":\"disable\"}}"
if ! hay_credencial CitasTelegBot001; then
  pedir TELEGRAM_TOKEN "Token de tu bot, el que te dio @BotFather" '^[0-9]+:[A-Za-z0-9_-]{20,}$' probar_telegram
  if [ -n "$TELEGRAM_TOKEN" ]; then ENCENDER=1; else FALTA="$FALTA
  Token de Telegram:  $N8N_URL/home/credentials/CitasTelegBot001"; fi
  CREDENCIALES="$CREDENCIALES,{\"id\":\"CitasTelegBot001\",\"name\":\"Citas · Telegram\",\"type\":\"telegramApi\",\"data\":{\"accessToken\":\"${TELEGRAM_TOKEN:-0:PEGA_AQUI_EL_TOKEN}\",\"baseUrl\":\"$TELEGRAM_URL\"}}"
fi
if ! hay_credencial CitasOpenAi00001; then
  pedir OPENAI_KEY "Clave de OpenAI, de platform.openai.com/api-keys" '^[A-Za-z0-9_-]{20,}$' probar_openai
  [ -n "$OPENAI_KEY" ] || FALTA="$FALTA
  Clave de OpenAI:    $N8N_URL/home/credentials/CitasOpenAi00001"
  CREDENCIALES="$CREDENCIALES,{\"id\":\"CitasOpenAi00001\",\"name\":\"Citas · OpenAI\",\"type\":\"openAiApi\",\"data\":{\"apiKey\":\"${OPENAI_KEY:-PEGA_AQUI_LA_CLAVE}\",\"url\":\"$OPENAI_URL\"}}"
fi
hay_credencial CitasWhatsApi001 || CREDENCIALES="$CREDENCIALES,{\"id\":\"CitasWhatsApi001\",\"name\":\"Citas · WhatsApp\",\"type\":\"whatsAppApi\",\"data\":{\"accessToken\":\"PEGA_AQUI_EL_TOKEN\",\"businessAccountId\":\"PEGA_AQUI_EL_ID\"}}"
hay_credencial CitasFirmaMeta01 || CREDENCIALES="$CREDENCIALES,{\"id\":\"CitasFirmaMeta01\",\"name\":\"Citas · Firma de Meta\",\"type\":\"crypto\",\"data\":{\"hmacSecret\":\"PEGA_AQUI_EL_APP_SECRET\"}}"
decir "Guardando las credenciales en n8n..."
importado() { case "$2" in *"Successfully imported"*) ;; *) decir "$2" | tail -5 >&2; fallar "n8n no pudo cargar $1." ;; esac; }
importado "las credenciales" "$(en n8n sh -c 'umask 077; cat > /tmp/c.json; n8n import:credentials --input=/tmp/c.json; rm -f /tmp/c.json' <<< "[$CREDENCIALES]" 2>&1)"

# ---------------------------------------------------------------------------
# 5. Los flujos. Sin --actualizar solo se cargan los que faltan: no se pierde lo que cambiaste en el editor.
# ---------------------------------------------------------------------------
FALTAN=""
for ARCHIVO in flujos/*.json; do
  ID="$(sed -n 's/^  "id": "\(.*\)",$/\1/p' "$ARCHIVO")"
  if [ -n "$ACTUALIZAR" ] || [ "$(bd_n8n "select count(*) from workflow_entity where id = '$ID'")" = 0 ]; then FALTAN="$FALTAN /$ARCHIVO"; fi
done
if [ -n "$FALTAN" ]; then
  # Al reemplazar un flujo encendido, n8n deja viva la conexión vieja: primero se apaga.
  encendido CitasTelegram001 && { ENCENDER=1; apagar CitasTelegram001; }
  decir "Cargando los flujos en n8n..."
  # shellcheck disable=SC2086
  importado "los flujos" "$(en n8n sh -c 'rm -rf /tmp/f; mkdir /tmp/f; cp "$@" /tmp/f; n8n import:workflow --separate --input=/tmp/f; rm -rf /tmp/f' - $FALTAN 2>&1 < /dev/null)"
  [ -n "$ACTUALIZAR" ] && { decir "Reiniciando n8n, por si cambiaron los nodos..."; docker compose restart n8n >/dev/null 2>&1; encender >/dev/null 2>&1; }
fi

# ---------------------------------------------------------------------------
# 6. Listo
# ---------------------------------------------------------------------------
decir "" "Instalado. El editor de n8n está en $N8N_URL" \
      "La primera vez te pide crear una cuenta: se queda en tu computadora."
[ -n "$FALTA" ] && { decir "" "Falta pegar en n8n:$FALTA" "" "Después, enciende el bot con ./telegram.sh"; exit 0; }
[ -n "$ENCENDER" ] || { decir "" "Para encender el bot: ./telegram.sh"; exit 0; }
echo; exec ./telegram.sh
