#!/bin/sh
set -eu

DOMAIN=${PAPER_STORAGE_DOMAIN:-paper.sylulive.online}
systemctl is-active --quiet paper-storage
test "$(ss -lntH 'sport = :8081' | awk '{print $4}' | head -n 1)" = "127.0.0.1:8081"
curl -fsS http://127.0.0.1:8081/healthz
test "$(curl -sS -o /dev/null -w '%{http_code}' "https://$DOMAIN/v1/files/random.pdf")" = "401"
test "$(curl -sS -o /dev/null -w '%{http_code}' "https://$DOMAIN/internal/v1/maintenance")" = "404"

check_preflight() {
    headers=$(curl -fsS --max-time 10 -D - -o /dev/null -X OPTIONS \
        -H 'Origin: https://sylulive.online' \
        -H "Access-Control-Request-Method: $2" \
        -H "Access-Control-Request-Headers: $3" \
        "https://$DOMAIN$1")
    printf '%s\n' "$headers" | grep -qE '^HTTP/[^ ]+ 204([[:space:]]|$)'
    printf '%s\n' "$headers" | tr -d '\r' | grep -iqx 'Access-Control-Allow-Origin: https://sylulive.online'
}

check_preflight /v1/uploads/probe POST 'authorization'
check_preflight /v1/files/random.pdf GET 'x-auth-transport,x-requested-with'
echo "paper-storage 同机部署基础验收通过"
