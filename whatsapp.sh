#!/bin/bash
# Conecta el chatbot con WhatsApp mientras esta ventana siga abierta. Ctrl+C lo desconecta.
#
#   ./whatsapp.sh                conectar
#   ./whatsapp.sh --configurar   volver a pedir la cuenta y el número de recepción
#
# Abre un túnel de Cloudflare que publica una sola ruta de n8n: la de los mensajes de Meta.
# El editor y los demás flujos no quedan expuestos.
set -uo pipefail
cd "$(dirname "$0")" && . herramientas/comun.sh
case "${1:-}" in ""|--configurar) ;; *) ayuda ;; esac

RUTA="/webhook/citas-whatsapp"
LOCAL="http://127.0.0.1:${PUERTO:-5678}"
CONTROL="127.0.0.1:20299"   # estado del túnel; también evita abrir dos a la vez
TMP="$(mktemp -d)"
TUNEL=""
DIRECCION=""

cerrar_tunel() {
  [ -n "$TUNEL" ] && kill "$TUNEL" 2>/dev/null && wait "$TUNEL" 2>/dev/null
  TUNEL=""
}
salir() {
  trap - EXIT INT TERM
  cerrar_tunel
  rm -f "$TMP/tunel.yml" "$TMP/tunel.log" "$TMP/informe.txt"
  rmdir "$TMP" 2>/dev/null
  [ -n "$DIRECCION" ] && decir "" "Desconectado. Si alguien escribe ahora, Meta lo reintenta hasta 7 días: llegará cuando vuelvas a conectar."
  exit "${1:-0}"
}
trap 'salir $?' EXIT
trap 'salir 0' INT TERM

# Pregunta a la dirección lo mismo que preguntará Meta. $1 = dirección, resto = opciones de curl.
responde_reto() {
  local base="$1" reto="$RANDOM$RANDOM"; shift
  [ "$(curl -fs --max-time 10 "$@" "$base$RUTA?hub.mode=subscribe&hub.challenge=$reto&hub.verify_token=$CODIGO" 2>/dev/null)" = "$reto" ]
}

# ¿Esa ruta da 404 desde internet? Un corte de red no cuenta como respuesta: se vuelve a probar.
da_404() {
  local codigo
  for _ in 1 2 3 4 5 6; do
    codigo="$(curl -s -o /dev/null --max-time 10 --resolve "$1:443:$2" -w '%{http_code}' "https://$1$3" 2>/dev/null)"
    case "$codigo" in 404) return 0 ;; 000|5??) sleep 2 ;; *) return 1 ;; esac
  done
  return 1
}

# ---------------------------------------------------------------------------
# 1. Lo necesario
# ---------------------------------------------------------------------------
command -v cloudflared >/dev/null || fallar "Falta cloudflared. En macOS: brew install cloudflared. En otros: https://github.com/cloudflare/cloudflared/releases"
revisar_n8n
curl -s --max-time 2 -o /dev/null "http://$CONTROL/ready" && fallar "Ya hay una conexión abierta en otra ventana. Ciérrala con Ctrl+C antes de abrir esta."
CODIGO="$(bd 'select whatsapp_verificacion from configuracion')" || fallar "No pude leer la base chatbot_citas."

FALTAN="$(bd_n8n "select string_agg('  - ' || name, E'\n') from credentials_entity
  where id in ('CitasWhatsApi001', 'CitasFirmaMeta01') and \"updatedAt\" < \"createdAt\" + interval '1 second'")"
[ -n "$FALTAN" ] && fallar "Falta pegar las claves de Meta en estas credenciales de n8n:
$FALTAN
Ábrelas en $N8N_URL/home/credentials (parte 3 de docs/whatsapp.md)."

# ---------------------------------------------------------------------------
# 2. Cuenta y recepción
# ---------------------------------------------------------------------------
CUENTA="$(bd 'select whatsapp_cuenta from configuracion')"
if [ -z "$CUENTA" ] || [ "${1:-}" = "--configurar" ]; then
  while :; do
    read -r -p "WhatsApp Business Account ID: " CUENTA || exit 1
    CUENTA="${CUENTA//[^0-9]/}"
    [ "${#CUENTA}" -ge 8 ] && [ "${#CUENTA}" -le 20 ] && break
    decir "Son solo números, entre 8 y 20 dígitos."
  done
  decir "" "¿A qué WhatsApp aviso cuando alguien pida una persona? Tiene que estar en la lista \"To\" de Meta."
  while :; do
    read -r -p "Número con código de país (51...), o Enter para no avisar: " RECEPCION || exit 1
    RECEPCION="${RECEPCION//[^0-9]/}"
    { [ -z "$RECEPCION" ] || { [ "${#RECEPCION}" -ge 10 ] && [ "${#RECEPCION}" -le 15 ]; }; } && break
    decir "Escríbelo con el código de país, sin el +. Por ejemplo: 51987654321"
  done
  bd "update configuracion set whatsapp_cuenta = '$CUENTA', whatsapp_recepcion = nullif('$RECEPCION', '')" || fallar "No pude guardar los datos."
fi

# ---------------------------------------------------------------------------
# 3. Flujos encendidos. El orden importa: n8n no publica WhatsApp sin el asistente.
# ---------------------------------------------------------------------------
for FLUJO in CitasAsistente01 CitasErrores0001 CitasWhatsApp001; do
  case "$(bd_n8n "select case when \"activeVersionId\" is null then 'apagado' when \"activeVersionId\" <> \"versionId\" then 'cambios' else 'listo' end from workflow_entity where id = '$FLUJO'")" in
    listo) ;;
    cambios) decir "Aviso: $FLUJO tiene cambios sin publicar en n8n. Se usa la última versión publicada." ;;
    apagado)
      decir "Encendiendo $FLUJO..."
      flujo publish "$FLUJO" ;;
    *) fallar "No encuentro el flujo $FLUJO en n8n." ;;
  esac
done
for _ in $(seq 1 40); do responde_reto "$LOCAL" && break; sleep 1; done
responde_reto "$LOCAL" || fallar "El flujo Citas · WhatsApp no responde. Ábrelo en n8n y revisa que esté publicado."

# ---------------------------------------------------------------------------
# 4. Túnel
# ---------------------------------------------------------------------------
cat > "$TMP/tunel.yml" <<YML
ingress:
  - path: ^${RUTA}\$
    service: $LOCAL
  - service: http_status:404
YML

abrir_tunel() {
  local host="" ip="" ruta
  DIRECCION=""
  cloudflared tunnel --no-autoupdate --config "$TMP/tunel.yml" --metrics "$CONTROL" --url "$LOCAL" >"$TMP/tunel.log" 2>&1 &
  TUNEL=$!
  for _ in $(seq 1 30); do
    kill -0 "$TUNEL" 2>/dev/null || { tail -5 "$TMP/tunel.log" >&2; return 1; }
    host="$(curl -fs --max-time 2 "http://$CONTROL/quicktunnel" 2>/dev/null | grep -oE '[a-z0-9-]+\.trycloudflare\.com')" && break
    sleep 1
  done
  [ -n "$host" ] || return 1
  # La dirección es nueva: tarda unos segundos en existir para todo internet. Se pregunta directo a
  # Cloudflare (DoH), porque macOS recordaría por un rato que "no existe".
  for _ in $(seq 1 60); do
    [ -n "$ip" ] || ip="$(curl -s -o /dev/null --max-time 10 --doh-url https://1.1.1.1/dns-query -w '%{remote_ip}' "https://$host/" 2>/dev/null)"
    if [ -n "$ip" ] && responde_reto "https://$host" --resolve "$host:443:$ip"; then
      # Antes de seguir, comprobar que de verdad no se ve nada más.
      for ruta in / /signin /rest/settings /webhook-test/x /webhook/otra; do
        da_404 "$host" "$ip" "$ruta" || { decir "No pude confirmar que $ruta esté oculta. Cierro el túnel por seguridad." >&2; return 1; }
      done
      DIRECCION="https://$host$RUTA"
      return 0
    fi
    sleep 1
  done
  return 1
}

# Ejecuta el flujo "Citas · Conectar WhatsApp" y muestra su informe.
informe() {
  en -e N8N_RUNNERS_BROKER_PORT=5691 n8n sh -c 'n8n execute --id=CitasConectar001 --rawOutput 2>/dev/null | node -e "
    let t = \"\"; process.stdin.on(\"data\", (d) => (t += d)).on(\"end\", () => {
      let informe;
      try { informe = JSON.parse(t.slice(t.indexOf(\"{\"), t.lastIndexOf(\"}\") + 1)).data.resultData.runData[\"Resultado\"][0].data.main[0][0].json.informe; } catch {}
      if (!informe) { console.log(\"  x No pude leer el resultado. Ejecuta Citas · Conectar WhatsApp en n8n.\"); process.exit(1); }
      for (const p of informe.pasos) console.log((p.ok ? \"  ok \" : \"  x  \") + p.paso + \": \" + p.detalle);
      process.exit(informe.ok ? 0 : 1);
    });"'
}

# Le dice a Meta la dirección nueva. Si solo falla la dirección, espera: puede que Meta aún no la vea.
conectar() {
  bd "update configuracion set whatsapp_url = '$DIRECCION'" || return 1
  for _ in 1 2 3 4; do
    informe >"$TMP/informe.txt" && { cat "$TMP/informe.txt"; return 0; }
    grep -q 'x  Token' "$TMP/informe.txt" && break
    sleep 10
  done
  cat "$TMP/informe.txt"
  return 1
}

decir "Abriendo el túnel..."
abrir_tunel || fallar "No se pudo abrir el túnel. Revisa tu internet y vuelve a intentarlo."

if [ "$(bd 'select whatsapp_panel_listo from configuracion')" != "t" ]; then
  decir "" "Solo esta vez, configura el panel de Meta (parte 4 de docs/whatsapp.md):" "" \
        "  Callback URL:  $DIRECCION" \
        "  Verify token:  $CODIGO" "" \
        "Pulsa Verify and save, y después suscribe el campo \"messages\"."
  read -r -p "Cuando termines, pulsa Enter aquí. " _ || exit 1
fi

decir "" "Conectando con Meta..."
conectar || fallar "Todavía no está conectado. Corrige lo marcado con x y vuelve a ejecutar ./whatsapp.sh"
bd "update configuracion set whatsapp_panel_listo = true"

decir "" "Listo. Escríbele al chatbot por WhatsApp: $(bd 'select whatsapp_numero from configuracion')" \
      "Deja esta ventana abierta. Con Ctrl+C lo desconectas."

# ---------------------------------------------------------------------------
# 5. Vigilar: si el túnel se cae, abrir otro y avisarle a Meta. Con espera creciente, sin insistir sin fin.
# ---------------------------------------------------------------------------
command -v caffeinate >/dev/null && caffeinate -i -w $$ &   # en macOS, la computadora no se duerme mientras esté conectado
MALAS=0; INTENTOS=0
while :; do
  sleep 15 & wait $!
  if curl -fs --max-time 5 -o /dev/null "http://$CONTROL/ready"; then MALAS=0; INTENTOS=0; continue; fi
  MALAS=$((MALAS + 1))
  kill -0 "$TUNEL" 2>/dev/null && [ "$MALAS" -lt 6 ] && continue   # suele recuperarse solo en un minuto
  INTENTOS=$((INTENTOS + 1))
  [ "$INTENTOS" -gt 6 ] && fallar "El túnel no se recupera. Revisa tu internet y vuelve a ejecutar ./whatsapp.sh"
  decir "$(date +%H:%M) Se cortó el túnel. Abriendo otro (intento $INTENTOS)..."
  cerrar_tunel; sleep $((INTENTOS * 10 - 10))
  abrir_tunel && conectar && { MALAS=0; decir "$(date +%H:%M) Conectado de nuevo."; }
done
