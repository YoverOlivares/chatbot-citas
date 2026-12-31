# Lo que comparten los scripts. No se ejecuta solo.

decir()  { printf '%s\n' "$@"; }                # una línea por argumento
fallar() { printf '\n%s\n' "$*" >&2; exit 1; }
ayuda()  { # los comentarios del inicio del script
  local yo; yo="$(basename "$0")"; [ -f "$yo" ] || yo="herramientas/$yo"
  awk 'NR > 1 { if (!/^#/) exit; sub(/^# ?/, ""); print }' "$yo"; exit 1
}

CONFIG="${COMPOSE_ENV_FILES:-./.env}"   # el mismo archivo que lee docker compose
# shellcheck disable=SC1090
[ -f "$CONFIG" ] && . "$CONFIG"
N8N_URL="http://localhost:${PUERTO:-5678}"

en()     { docker compose exec -T "$@"; }
bd()     { en postgres psql -qAtX -v ON_ERROR_STOP=1 -U postgres -d chatbot_citas <<< "$1"; }
bd_n8n() { en postgres psql -qAtX -v ON_ERROR_STOP=1 -U postgres -d n8n <<< "$1"; }

revisar_docker() {
  command -v docker >/dev/null || fallar "Falta Docker: https://docs.docker.com/get-started/get-docker/"
  docker compose version >/dev/null 2>&1 || fallar "A tu Docker le falta \"docker compose\". Actualízalo."
  docker info >/dev/null 2>&1 || fallar "Docker está apagado, o tu usuario no tiene permiso para usarlo."
}
revisar_n8n() {
  revisar_docker
  [ -f "$CONFIG" ] || fallar "Todavía no está instalado. Ejecuta ./instalar.sh"
  en n8n true >/dev/null 2>&1 || docker compose up -d --wait || fallar "n8n no encendió. Mira qué pasó con: docker compose logs --tail 50 n8n"
}

flujo() { # publish | unpublish, id
  local salida
  salida="$(en n8n n8n "$1:workflow" --id="$2" 2>&1)" || { decir "$salida" >&2; fallar "n8n no pudo cambiar el flujo $2."; }
}
# n8n aplica los cambios unos segundos después de pedirlos. Hay que esperar: si llegan dos juntos, los une.
aplicado() {
  for _ in $(seq 1 60); do
    case "$(bd_n8n "select status from workflow_publication_outbox where \"workflowId\" = '$1' order by id desc limit 1" 2>/dev/null)" in
      pending|in_progress) sleep 1 ;;
      *) return 0 ;;
    esac
  done
}
encendido() { [ "$(bd_n8n "select \"activeVersionId\" is not null from workflow_entity where id = '$1'")" = "t" ]; }
apagar()    { flujo unpublish "$1"; aplicado "$1"; }
