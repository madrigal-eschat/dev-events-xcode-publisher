#!/bin/sh
# Starts a throwaway loopback Mosquitto, runs the MQTT integration test
# against it, and stops the broker.
#   ./scripts/integration-test.sh          # Docker Compose (local default)
#   ./scripts/integration-test.sh --brew   # Homebrew mosquitto (CI on macOS)
set -eu

SCRIPT_DIR=$(dirname "$0")
cd "$SCRIPT_DIR/.."
PROJECT_ROOT=$PWD
PROJECT_NAME="xcode-publisher-it-$$"
MQTT_TEST_PORT=$((20000 + $$ % 40000))
MQTT_AUTH_TEST_PORT=$((MQTT_TEST_PORT + 1))
export MQTT_TEST_PORT MQTT_AUTH_TEST_PORT
export MQTT_INTEGRATION_URL="tcp://127.0.0.1:$MQTT_TEST_PORT"
export MQTT_AUTH_INTEGRATION_URL="tcp://127.0.0.1:$MQTT_AUTH_TEST_PORT"

if [ "${1:-}" = "--brew" ]; then
  WORK_DIR=$(mktemp -d)
  printf 'per_listener_settings true\nlistener %s 127.0.0.1\nallow_anonymous true\nlistener %s 127.0.0.1\nallow_anonymous false\npersistence false\n' "$MQTT_TEST_PORT" "$MQTT_AUTH_TEST_PORT" >"$WORK_DIR/mosquitto.conf"
  MOSQUITTO=$(command -v mosquitto || echo "$(brew --prefix)/sbin/mosquitto")
  "$MOSQUITTO" -c "$WORK_DIR/mosquitto.conf" >"$WORK_DIR/mosquitto.log" 2>&1 &
  BROKER_PID=$!
  cleanup() {
    kill "$BROKER_PID" 2>/dev/null || true
    rm -rf "$WORK_DIR"
  }
  trap cleanup EXIT
  i=0
  until nc -z 127.0.0.1 "$MQTT_TEST_PORT" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt 50 ]; then
      cat "$WORK_DIR/mosquitto.log" >&2
      exit 1
    fi
    sleep 0.2
  done
else
  cleanup() {
    docker compose --file "$PROJECT_ROOT/docker-compose.yml" --project-name "$PROJECT_NAME" down --volumes --remove-orphans
  }
  trap cleanup EXIT
  docker compose --file "$PROJECT_ROOT/docker-compose.yml" --project-name "$PROJECT_NAME" up --detach --wait
fi

swift test --filter IntegrationTests
