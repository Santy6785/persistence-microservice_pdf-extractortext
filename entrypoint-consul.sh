#!/bin/sh
# ==============================================================================
# entrypoint-consul.sh - Registro y desregistro automático en Consul Catalog
#
# Uso: ./entrypoint-consul.sh <comando-de-la-aplicacion...>
#
# Variables de entorno requeridas:
#   SERVICE_NAME       Nombre del servicio en Consul (ej. "persistence")
#   SERVICE_PORT       Puerto interno del contenedor (ej. 8000)
#   SERVICE_HEALTH_PATH Path del endpoint de health (ej. "/health/ready")
#   CONSUL_HTTP_ADDR   Dirección de Consul (ej. "consul:8500")
#   CONSUL_HTTP_TOKEN  Token ACL de Consul (opcional)
#
# Variables opcionales con valor por defecto:
#   SERVICE_ID         ID único de instancia (default: <SERVICE_NAME>-<hostname>)
#   HEALTH_INTERVAL    Intervalo del healthcheck (default: 10s)
#   HEALTH_TIMEOUT     Timeout del healthcheck (default: 2s)
#   DEREGISTER_CRITICAL_AFTER Tiempo antes de deregistro crítico (default: 30s)
#   TRAEFIK_TAGS_JSON  JSON de tags de Traefik (default: [])
#   SERVICE_ADDRESS    Dirección IP a registrar (opcional, sobrescribe detección)
#
# Comportamiento:
#   1. Espera a que Consul esté disponible (máximo 30 intentos, 2s cada uno).
#   2. Si Consul no está disponible, imprime advertencia y continúa el arranque
#      de la aplicación sin registrarse (fallo no bloqueante).
#   3. Obtiene la IP del contenedor dinámicamente (hostname -i).
#   4. Valida la dirección antes de registrarla.
#   5. Registra la instancia en Consul con ID único, healthcheck y tags Traefik.
#   6. Ejecuta la aplicación como proceso hijo y espera su finalización.
#   7. Al recibir SIGTERM/SIGINT, envía señal a la aplicación hija para apagar
#      ordenadamente, luego desregistra la instancia de Consul y termina.
#
# El shell permanece como PID 1 para poder capturar señales y realizar el
# desregistro ordenado al detener el contenedor.
# ==============================================================================

set -e

# --- Validación de variables requeridas ---
: "${SERVICE_NAME:?SERVICE_NAME no definida}"
: "${SERVICE_PORT:?SERVICE_PORT no definida}"
: "${SERVICE_HEALTH_PATH:?SERVICE_HEALTH_PATH no definida}"
: "${CONSUL_HTTP_ADDR:?CONSUL_HTTP_ADDR no definida}"

# --- Valores por defecto ---
SERVICE_ID="${SERVICE_ID:-${SERVICE_NAME}-$(hostname)}"
HEALTH_INTERVAL="${HEALTH_INTERVAL:-10s}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-2s}"
DEREGISTER_CRITICAL_AFTER="${DEREGISTER_CRITICAL_AFTER:-30s}"

# URL base de Consul
CONSUL_BASE="http://${CONSUL_HTTP_ADDR}"

# --- Variable para guardar el PID de la aplicación hija ---
APP_PID=""

# --- Bandera para evitar ejecutar el shutdown varias veces ---
SHUTTING_DOWN=""

# --- Estado de espera por la aplicación: 1 = esperando, 0 = ya terminó ---
WAITING_FOR_APP=0

# --- Estado del registro: 0 = no registrado, 1 = registrado exitosamente ---
SERVICE_REGISTERED=0

# --- Timeouts para comandos curl ---
CONNECT_TIMEOUT="3"
MAX_TIMEOUT="8"

# --- Función: validar que TRAEFIK_TAGS_JSON sea un array JSON de strings ---
validate_tags_json() {
  tags="${1:-[]}"
  if [ -z "$tags" ]; then
    tags="[]"
  fi
  # Validar con jq: debe ser un array y todos sus elementos deben ser strings
  printf '%s' "$tags" | jq -e 'type == "array" and all(.[]; type == "string")' > /dev/null 2>&1
}

# --- Función: construir JSON de registro de forma segura usando jq ---
build_registration_json() {
  ip="$1"

  tags_json="${TRAEFIK_TAGS_JSON:-[]}"
  if [ -z "$tags_json" ]; then
    tags_json="[]"
  fi

  jq -n \
    --arg id "$SERVICE_ID" \
    --arg name "$SERVICE_NAME" \
    --arg address "$ip" \
    --argjson port "$SERVICE_PORT" \
    --arg address2 "$ip" \
    --arg port2 "$SERVICE_PORT" \
    --arg health_path "$SERVICE_HEALTH_PATH" \
    --arg interval "$HEALTH_INTERVAL" \
    --arg timeout "$HEALTH_TIMEOUT" \
    --arg deregister_after "$DEREGISTER_CRITICAL_AFTER" \
    --argjson tags "$tags_json" \
    '{
      ID: $id,
      Name: $name,
      Address: $address,
      Port: $port,
      Check: {
        HTTP: ("http://" + $address2 + ":" + $port2 + $health_path),
        Interval: $interval,
        Timeout: $timeout,
        DeregisterCriticalServiceAfter: $deregister_after
      },
      Tags: $tags
    }'
}

# --- Función: obtener IP del contenedor ---
get_container_ip() {
  # Si se proporciona SERVICE_ADDRESS, usarla directamente (validada más adelante).
  if [ -n "${SERVICE_ADDRESS:-}" ]; then
    echo "${SERVICE_ADDRESS}"
    return 0
  fi

  ip=$(hostname -i 2>/dev/null || true)
  if [ -z "$ip" ]; then
    # hostname -i puede fallar o devolver vacío en algunos entornos;
    # usar hostname como fallback.
    ip=$(hostname 2>/dev/null || true)
  fi
  if [ -z "$ip" ]; then
    # No inventar 127.0.0.1: devolver vacío para que se omita el registro.
    echo ""
    return 0
  fi
  echo "$ip"
}

# --- Función: validar que una cadena sea un IPv4 válido y no sea 127.0.0.1 ---
is_valid_ip() {
  ip="$1"
  # Debe coincidir con el patrón N.N.N.N donde cada N es 0-255
  case "${ip}" in
    ''|*[!0-9.]*) return 1 ;;
  esac
  # Separar por puntos y validar cada octeto
  o1="${ip%%.*}"; rest="${ip#*.}"
  o2="${rest%%.*}"; rest="${rest#*.}"
  o3="${rest%%.*}"; o4="${rest#*.}"
  for octet in "${o1}" "${o2}" "${o3}" "${o4}"; do
    case "${octet}" in
      ''|*[!0-9]*) return 1 ;;
    esac
    # Sin ceros a la izquierda excepto el cero mismo
    if [ "${#octet}" -gt 1 ] && [ "${octet#0}" != "${octet}" ]; then
      return 1
    fi
    if [ "${octet}" -gt 255 ] 2>/dev/null; then
      return 1
    fi
  done
  # No registrar localhost
  [ "${ip}" = "127.0.0.1" ] && return 1
  return 0
}

# --- Función: validar que SERVICE_PORT sea un puerto TCP válido (1-65535) ---
is_valid_port() {
  port="${SERVICE_PORT:-}"
  # No vacío
  [ -z "$port" ] && return 1
  # Solo dígitos decimales
  case "${port}" in
    ''|*[!0-9]*) return 1 ;;
  esac
  # Sin ceros a la izquierda excepto el cero mismo
  if [ "${#port}" -gt 1 ] && [ "${port#0}" != "${port}" ]; then
    return 1
  fi
  # Longitud máxima 5 dígitos (65535 es el máximo válido)
  if [ "${#port}" -gt 5 ]; then
    return 1
  fi
  # Rango 1-65535
  if [ "$port" -lt 1 ] || [ "$port" -gt 65535 ] 2>/dev/null; then
    return 1
  fi
  return 0
}

# --- Función: esperar a Consul ---
wait_for_consul() {
  echo "[Consul] Esperando a Consul en ${CONSUL_HTTP_ADDR}..."
  i=1
  while [ $i -le 30 ]; do
    if curl --connect-timeout "${CONNECT_TIMEOUT}" --max-time "${MAX_TIMEOUT}" \
        -sf -o /dev/null "${CONSUL_BASE}/v1/status/leader" 2>/dev/null; then
      echo "[Consul] Consul disponible."
      return 0
    fi
    echo "[Consul] Intento ${i}/30 - Consul no disponible aún, reintentando en 2s..."
    i=$((i + 1))
    sleep 2
  done
  echo "[Consul] ADVERTENCIA: Consul no disponible después de 30 intentos. La aplicación arrancará sin registrarse en Consul." >&2
  return 1
}

# --- Función: registrar en Consul ---
register_service() {
  ip="$1"

  echo "[Consul] Registrando servicio '${SERVICE_NAME}' con ID '${SERVICE_ID}' en ${ip}:${SERVICE_PORT}"

  # Validar tags antes de construir el payload
  if ! validate_tags_json "${TRAEFIK_TAGS_JSON:-[]}"; then
    echo "[Consul] ERROR: TRAEFIK_TAGS_JSON no es un array JSON válido de strings. Omitiendo registro." >&2
    return 1
  fi

  # Validar puerto antes de construir el JSON
  if ! is_valid_port; then
    echo "[Consul] ERROR: SERVICE_PORT '${SERVICE_PORT:-}' no es un puerto TCP válido (1-65535). Omitiendo registro." >&2
    return 1
  fi

  json=$(build_registration_json "${ip}")

  # Enviar registro con reintentos limitados (máximo 3 intentos, 2s entre cada uno)
  attempt=1
  max_attempts=3
  while [ $attempt -le $max_attempts ]; do
    echo "[Consul] Intento ${attempt}/${max_attempts} de registro..."
    # Ejecutar curl y capturar código de salida real sin que set -e aborté
    # ante un fallo de curl (necesitamos el código para decidir reintento).
    set +e
    if [ -n "${CONSUL_HTTP_TOKEN:-}" ]; then
      response=$(curl --connect-timeout "${CONNECT_TIMEOUT}" --max-time "${MAX_TIMEOUT}" \
        -sf -X PUT -H "Content-Type: application/json" \
        -H "$(printf 'X-Consul-Token:%s' "${CONSUL_HTTP_TOKEN}")" \
        -d "${json}" \
        "${CONSUL_BASE}/v1/agent/service/register" 2>&1)
    else
      response=$(curl --connect-timeout "${CONNECT_TIMEOUT}" --max-time "${MAX_TIMEOUT}" \
        -sf -X PUT -H "Content-Type: application/json" \
        -d "${json}" \
        "${CONSUL_BASE}/v1/agent/service/register" 2>&1)
    fi
    curl_code=$?
    set -e

    if [ $curl_code -eq 0 ]; then
      echo "[Consul] Registro exitoso para '${SERVICE_ID}'."
      SERVICE_REGISTERED=1
      return 0
    fi

    echo "[Consul] Intento ${attempt} falló (código ${curl_code}). Reintentando en 2s..."
    attempt=$((attempt + 1))
    sleep 2
  done

  echo "[Consul] ERROR: Registro falló tras ${max_attempts} intentos. La aplicación iniciará sin registrarse en Consul." >&2
  return 1
}

# --- Función: desregistrar de Consul ---
deregister_service() {
  echo "[Consul] Desregistrando servicio '${SERVICE_ID}'..."
  # Timeout y código de salida reales, sin ocultar errores con || true.
  set +e
  if [ -n "${CONSUL_HTTP_TOKEN:-}" ]; then
    response=$(curl --connect-timeout "${CONNECT_TIMEOUT}" --max-time "${MAX_TIMEOUT}" \
      -sf -X PUT \
      -H "$(printf 'X-Consul-Token:%s' "${CONSUL_HTTP_TOKEN}")" \
      "${CONSUL_BASE}/v1/agent/service/deregister/${SERVICE_ID}" 2>&1)
  else
    response=$(curl --connect-timeout "${CONNECT_TIMEOUT}" --max-time "${MAX_TIMEOUT}" \
      -sf -X PUT \
      "${CONSUL_BASE}/v1/agent/service/deregister/${SERVICE_ID}" 2>&1)
  fi
  curl_code=$?
  set -e

  if [ $curl_code -eq 0 ]; then
    echo "[Consul] Desregistro completado para '${SERVICE_ID}'."
    return 0
  else
    echo "[Consul] ADVERTENCIA: desregistro falló (código ${curl_code})." >&2
    return 1
  fi
}

# --- Manejador de señales para desregistro ordenado ---
handle_shutdown() {
  # Evitar ejecutar el shutdown más de una vez (señales repetidas).
  if [ -n "${SHUTTING_DOWN}" ]; then
    return 0
  fi
  SHUTTING_DOWN="1"

  echo "[Consul] Señal recibida, iniciando desregistro ordenado..."

  # Si hay un proceso de aplicación hija, enviarle SIGTERM para que termine ordenadamente.
  if [ -n "${APP_PID}" ] && kill -0 "${APP_PID}" 2>/dev/null; then
    echo "[Consul] Enviando SIGTERM a la aplicación (PID ${APP_PID})..."
    kill -TERM "${APP_PID}" 2>/dev/null || true

    # Esperar a que la termine con tiempo limitado (máximo 10 segundos).
    waited=0
    while [ $waited -lt 10 ]; do
      if ! kill -0 "${APP_PID}" 2>/dev/null; then
        break
      fi
      sleep 1
      waited=$((waited + 1))
    done

    if kill -0 "${APP_PID}" 2>/dev/null; then
      echo "[Consul] Aplicación no terminó tras el timeout; enviando SIGKILL (PID ${APP_PID})..."
      kill -KILL "${APP_PID}" 2>/dev/null || true
    else
      echo "[Consul] Aplicación finalizada."
    fi

    # Capturar el código de salida del hijo ahora que ha terminado.
    # Si el hijo era zombie (terminó antes de la señal), wait retorna inmediatamente.
    # Si el hijo fue terminado por SIGTERM/SIGKILL, wait captura su código de salida.
    # set -e está activo: wait puede devolver distinto de cero (ej. 143 por señal)
    # y no debe abortar el script antes del desregistro de Consul.
    if [ -n "${APP_PID}" ]; then
      wait "${APP_PID}" 2>/dev/null || APP_EXIT_CODE=$?
    fi
  fi

  # Solo deregistrar si hubo registro exitoso previo.
  if [ "${SERVICE_REGISTERED}" -eq 1 ]; then
    deregister_service || true
  else
    echo "[Consul] El servicio no estaba registrado; se omite el desregistro."
  fi

  echo "[Consul] Desregistro completado. Saliendo."

  # Leer el código de salida de la aplicación si se persistió en el archivo.
  # Esto permite conservar el código real incluso si la señal llegó durante
  # wait (antes de que WAITING_FOR_APP se pusiera a 0).
  if [ -f "$APP_EXIT_CODE_FILE" ]; then
    APP_EXIT_CODE_FROM_FILE=$(cat "$APP_EXIT_CODE_FILE" 2>/dev/null)
    rm -f "$APP_EXIT_CODE_FILE" 2>/dev/null
    if [ -n "${APP_EXIT_CODE_FROM_FILE}" ] && [ "${APP_EXIT_CODE_FROM_FILE}" -eq "${APP_EXIT_CODE_FROM_FILE}" ] 2>/dev/null; then
      APP_EXIT_CODE="${APP_EXIT_CODE_FROM_FILE}"
    fi
  fi

  # Código de salida: si capturamos el código de la aplicación (ya sea del
  # flujo normal o del archivo persistido), usarlo. Si la señal llegó mientras
  # la aplicación aún se ejecutaba y no hubo código capturado, usar 143.
  if [ -n "${APP_EXIT_CODE}" ] && [ "${APP_EXIT_CODE}" -eq "${APP_EXIT_CODE}" ] 2>/dev/null; then
    exit "${APP_EXIT_CODE}"
  else
    exit 143
  fi
}

trap handle_shutdown TERM INT

# --- Ejecución principal (saltada en modo test mediante ENTRYPOINT_RUN=0) ---
if [ "${ENTRYPOINT_RUN:-1}" = "1" ]; then
  wait_for_consul || true

  ip=$(get_container_ip)

  # Validar la dirección IP antes de registrar. Si no es confiable, omitir registro
  # y continuar con el arranque de la aplicación (Consul no debe impedir el arranque).
  if [ -n "${ip}" ] && is_valid_ip "${ip}"; then
    register_service "${ip}" || true
  else
    if [ -z "${ip}" ]; then
      echo "[Consul] ADVERTENCIA: no se pudo determinar una dirección IP del contenedor. La aplicación iniciará sin registrarse en Consul." >&2
    else
      echo "[Consul] ADVERTENCIA: dirección IP '${ip}' no es válida o es localhost. La aplicación iniciará sin registrarse en Consul." >&2
    fi
  fi

  # Ejecutar la aplicación como proceso hijo y esperar su finalización.
  # Usar "exec" NO es posible aquí porque necesitamos que el shell siga vivo
  # para manejar señales y hacer el desregistro. En su lugar, ejecutamos como
  # proceso hijo y esperamos.
  "$@" &
  APP_PID=$!
  WAITING_FOR_APP=1

  # Esperar a que la aplicación termine.
  # set -e está activo: wait puede devolver distinto de cero si la aplicación
  # falla. Usar "|| APP_EXIT_CODE=$?" evita que set -e termine el shell antes
  # de capturar el código de salida.
  APP_EXIT_CODE=0
  wait "${APP_PID}" || APP_EXIT_CODE=$?
  WAITING_FOR_APP=0

  # La aplicación ha terminado. Desregistrar de Consul solo si se registró exitosamente.
  if [ "${SERVICE_REGISTERED}" -eq 1 ]; then
    deregister_service || true
  fi

  # Salir con el código de salida de la aplicación para preservar el código de
  # salida original.
  exit "${APP_EXIT_CODE}"
fi
