#!/bin/bash
# Trae a esta carpeta lo que cambiaste en el editor de n8n: los flujos y las instrucciones de la IA.
# Úsalo antes de guardar tus cambios en git. Lo que ves después con "git diff" es lo que cambió.
#
#   herramientas/exportar.sh
set -uo pipefail
cd "$(dirname "$0")/.." && . herramientas/comun.sh
[ $# = 0 ] || ayuda
revisar_n8n

decir "Leyendo los flujos de n8n..."
TODOS="$(en n8n sh -c 'rm -f /tmp/e.json; n8n export:workflow --all --output=/tmp/e.json >/dev/null 2>&1; cat /tmp/e.json; rm -f /tmp/e.json')"
[ -n "$TODOS" ] || fallar "n8n no pudo exportar los flujos. Mira qué pasó con: docker compose logs --tail 50 n8n"
docker compose run --rm --no-deps -T --entrypoint node --user "$(id -u):$(id -g)" -v "$PWD:/repo" -w /repo n8n herramientas/exportar.mjs <<< "$TODOS" || fallar "No pude guardar los flujos."
