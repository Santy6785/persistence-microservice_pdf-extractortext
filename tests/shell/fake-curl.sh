#!/bin/sh
# ---------------------------------------------------------------------------
# fake-curl.sh - Doble de prueba para curl usado por entrypoint-consul.sh.
#
# Simula respuestas de Consul permitiendo controlar el resultado de cada
# endpoint mediante archivos de estado en FAKE_CURL_STATE_DIR.
#
# Variables de entorno:
#   FAKE_CURL_STATE_DIR  Directorio donde se leen/escriben los archivos de
#                        estado (default: /tmp/fake-curl-state).
# ---------------------------------------------------------------------------

STATE_DIR="${FAKE_CURL_STATE_DIR:-/tmp/fake-curl-state}"
LOG_FILE="${STATE_DIR}/curl.log"
mkdir -p "${STATE_DIR}"

# Registrar la invocación para inspección posterior en los tests.
printf '%s\n' "$*" >> "${LOG_FILE}"

# Extraer la URL: el último argumento que no empieza con '-'.
URL=""
for arg in "$@"; do
  case "$arg" in
    -*) ;;
    *) URL="$arg" ;;
  esac
done

case "$URL" in
  */v1/status/leader)
    # Healthcheck de Consul.
    echo '{"leader":"consul:8300"}'
    exit 0
    ;;
  */v1/agent/service/register)
    BEHAVIOR_FILE="${STATE_DIR}/register_behavior"
    if [ -f "${BEHAVIOR_FILE}" ]; then
      BEHAVIOR=$(cat "${BEHAVIOR_FILE}")
    else
      BEHAVIOR="success"
    fi
    case "$BEHAVIOR" in
      success)
        exit 0
        ;;
      fail)
        # Código 7 de curl: Failed to connect to host.
        exit 7
        ;;
      fail_then_success)
        # Primer llamada falla, siguientes exitosas.
        echo "success" > "${BEHAVIOR_FILE}"
        exit 7
        ;;
    esac
    ;;
  */v1/agent/service/deregister/*)
    BEHAVIOR_FILE="${STATE_DIR}/deregister_behavior"
    if [ -f "${BEHAVIOR_FILE}" ]; then
      BEHAVIOR=$(cat "${BEHAVIOR_FILE}")
    else
      BEHAVIOR="success"
    fi
    case "$BEHAVIOR" in
      success)
        exit 0
        ;;
      fail)
        exit 7
        ;;
    esac
    ;;
  *)
    exit 0
    ;;
esac
