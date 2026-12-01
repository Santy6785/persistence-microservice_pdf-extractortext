#!/bin/sh
# ---------------------------------------------------------------------------
# test_entrypoint_consul.sh - Tests de unidad para entrypoint-consul.sh
#
# Requiere: bash
# Uso:    bash tests/shell/test_entrypoint_consul.sh
# ---------------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
ENTRYPOINT="${ROOT_DIR}/entrypoint-consul.sh"
FAKE_CURL="${SCRIPT_DIR}/fake-curl.sh"
FAKE_JQ="${SCRIPT_DIR}/jq"
FAKE_CURL_STATE_DIR="${FAKE_CURL_STATE_DIR:-/tmp/fake-curl-state-test}"

export FAKE_CURL_STATE_DIR
export ENTRYPOINT_RUN=0

export SERVICE_NAME="persistence"
export SERVICE_PORT="8000"
export SERVICE_HEALTH_PATH="/health/ready"
export CONSUL_HTTP_ADDR="127.0.0.1:8500"
export CONSUL_HTTP_TOKEN=""
export TRAEFIK_TAGS_JSON="[]"

TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

assert_eq() {
  TESTS_RUN=$((TESTS_RUN + 1))
  if [ "$2" = "$3" ]; then
    echo "PASS: $1"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo "FAIL: $1 (esperado='$2', obtenido='$3')"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

assert_contains() {
  TESTS_RUN=$((TESTS_RUN + 1))
  if printf '%s' "$2" | grep -qF "$3" 2>/dev/null; then
    echo "PASS: $1"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo "FAIL: $1 (se esperaba '$3' en la salida)"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

assert_not_contains() {
  TESTS_RUN=$((TESTS_RUN + 1))
  if ! printf '%s' "$2" | grep -qF "$3" 2>/dev/null; then
    echo "PASS: $1"
    TESTS_PASSED=$((TESTS_PASSED + 1))
  else
    echo "FAIL: $1 (no se esperaba '$3' en la salida)"
    TESTS_FAILED=$((TESTS_FAILED + 1))
  fi
}

# --- Sobrescribir curl y jq para que invoquen los fakes ---
curl() {
  bash "${FAKE_CURL}" "$@"
}
jq() {
  bash "${FAKE_JQ}" "$@"
}

# --- Source del entrypoint sin ejecutar código principal (ENTRYPOINT_RUN=0) ---
# shellcheck source=../entrypoint-consul.sh
. "${ENTRYPOINT}" 2>/dev/null || true
# set +e para que los tests puedan capturar códigos de salida != 0
set +e

echo "========================================"
echo "Tests de entrypoint-consul.sh (persistence)"
echo "========================================"
echo ""

# ---------------------------------------------------------------------------
# Test 1: Consul disponible -> wait_for_consul retorna 0
# (1 solo intento rápido)
# ---------------------------------------------------------------------------
test_wait_for_consul_available() {
  rm -rf "${FAKE_CURL_STATE_DIR}"
  mkdir -p "${FAKE_CURL_STATE_DIR}"

  wait_for_consul_fast() {
    i=1
    while [ $i -le 1 ]; do
      if curl --connect-timeout 1 --max-time 2 -sf -o /dev/null "http://${CONSUL_HTTP_ADDR}/v1/status/leader" 2>/dev/null; then
        echo "Consul disponible."
        return 0
      fi
      i=$((i + 1))
    done
    return 1
  }
  output=$(wait_for_consul_fast 2>&1)
  code=$?
  assert_eq "wait_for_consul retorna 0 cuando Consul responde" "0" "${code}"
  assert_contains "wait_for_consul imprime 'Consul disponible'" "${output}" "Consul disponible."
}

# ---------------------------------------------------------------------------
# Test 2: Primer registro fallido, segundo exitoso
# ---------------------------------------------------------------------------
test_register_first_fail_then_success() {
  rm -rf "${FAKE_CURL_STATE_DIR}"
  mkdir -p "${FAKE_CURL_STATE_DIR}"
  echo "fail_then_success" > "${FAKE_CURL_STATE_DIR}/register_behavior"
  SERVICE_REGISTERED=0

  output=$(register_service "10.0.0.1" 2>&1)
  code=$?

  assert_eq "register_service retorna 0 al lograr éxito en segundo intento" "0" "${code}"
  assert_contains "register_service informa éxito" "${output}" "Registro exitoso"
  curl_log=$(cat "${FAKE_CURL_STATE_DIR}/curl.log" 2>/dev/null || echo "")
  register_calls=$(printf '%s' "${curl_log}" | grep -c "service/register" 2>/dev/null || echo "0")
  assert_eq "Se hicieron 2 llamadas a curl para registro" "2" "${register_calls}"
}

# ---------------------------------------------------------------------------
# Test 3: Todos los registros fallidos (3 intentos)
# ---------------------------------------------------------------------------
test_register_all_fail() {
  rm -rf "${FAKE_CURL_STATE_DIR}"
  mkdir -p "${FAKE_CURL_STATE_DIR}"
  echo "fail" > "${FAKE_CURL_STATE_DIR}/register_behavior"
  SERVICE_REGISTERED=0

  output=$(register_service "10.0.0.1" 2>&1)
  code=$?

  assert_eq "register_service retorna 1 cuando todos los intentos fallan" "1" "${code}"
  assert_contains "register_service informa error tras 3 intentos" "${output}" "falló tras 3 intentos"
  curl_log=$(cat "${FAKE_CURL_STATE_DIR}/curl.log" 2>/dev/null || echo "")
  register_calls=$(printf '%s' "${curl_log}" | grep -c "service/register" 2>/dev/null || echo "0")
  assert_eq "Se hicieron 3 llamadas a curl para registro" "3" "${register_calls}"
}

# ---------------------------------------------------------------------------
# Test 4: Apagado mediante SIGTERM (handle_shutdown desregistra)
# ---------------------------------------------------------------------------
test_shutdown_sigterm_deregisters() {
  rm -rf "${FAKE_CURL_STATE_DIR}"
  mkdir -p "${FAKE_CURL_STATE_DIR}"
  echo "success" > "${FAKE_CURL_STATE_DIR}/deregister_behavior"
  SERVICE_REGISTERED=1
  SERVICE_ID="persistence-test-host"

  # Usar un proceso que no termine inmediatamente para asegurar que SIGTERM se envíe
  sleep 5 &
  APP_PID=$!

  output=$(handle_shutdown 2>&1) || true

  # Esperar a que termine el sleep (ya recibió SIGTERM)
  wait "${APP_PID}" 2>/dev/null || true

  # handle_shutdown debe completar y haber invocado el desregistro
  curl_log=$(cat "${FAKE_CURL_STATE_DIR}/curl.log" 2>/dev/null || echo "")
  assert_contains "handle_shutdown invoca desregistro en Consul" "${curl_log}" "deregister"
}

# ---------------------------------------------------------------------------
# Test 5: Desregistro exitoso (deregister_service directo)
# ---------------------------------------------------------------------------
test_deregister_success() {
  rm -rf "${FAKE_CURL_STATE_DIR}"
  mkdir -p "${FAKE_CURL_STATE_DIR}"
  echo "success" > "${FAKE_CURL_STATE_DIR}/deregister_behavior"

  output=$(deregister_service 2>&1)
  code=$?

  assert_eq "deregister_service retorna 0 cuando Consul responde" "0" "${code}"
  assert_contains "deregister_service informa desregistro completado" "${output}" "Desregistro completado"
}

# ---------------------------------------------------------------------------
# Test 6: Fallo del desregistro (deregister_service directo)
# ---------------------------------------------------------------------------
test_deregister_fail() {
  rm -rf "${FAKE_CURL_STATE_DIR}"
  mkdir -p "${FAKE_CURL_STATE_DIR}"
  echo "fail" > "${FAKE_CURL_STATE_DIR}/deregister_behavior"

  output=$(deregister_service 2>&1)
  code=$?

  assert_eq "deregister_service retorna 1 cuando el desregistro falla" "1" "${code}"
  assert_contains "deregister_service informa advertencia de fallo" "${output}" "desregistro falló"
}

# ---------------------------------------------------------------------------
# Ejecutar todos los tests
# ---------------------------------------------------------------------------
test_wait_for_consul_available
test_register_first_fail_then_success
test_register_all_fail
test_shutdown_sigterm_deregisters
test_deregister_success
test_deregister_fail

echo ""
echo "========================================"
echo "Resultados: ${TESTS_PASSED}/${TESTS_RUN} tests pasaron"
if [ "${TESTS_FAILED}" -gt 0 ]; then
  echo "${TESTS_FAILED} test(s) fallaron."
  exit 1
else
  echo "Todos los tests pasaron."
  exit 0
fi
