#!/usr/bin/env bash
# MicroRide smoke test. Run from the Proxmox node shell (or any host that can reach the gateway).
#   bash microride-smoke.sh 10.X.10.10
# Goes through: gateway -> every service -> PostgreSQL / MongoDB / Redis / RabbitMQ -> billing VM.
set -uo pipefail

GW_IP="${1:-}"
[[ -n "$GW_IP" ]] || { echo "usage: $0 <backend IP, e.g. 10.2.10.10>"; exit 2; }
GW="http://$GW_IP"
PASS=0; FAIL=0
TS="$(date +%s)"
J='Content-Type: application/json'

ok()   { printf '  \033[32mPASS\033[0m %s\n' "$*"; PASS=$((PASS+1)); }
ko()   { printf '  \033[31mFAIL\033[0m %s\n' "$*"; FAIL=$((FAIL+1)); }
step() { printf '\n\033[1;36m== %s\033[0m\n' "$*"; }
# req METHOD PATH [BODY] [TOKEN] -> sets CODE and BODY
req() {
  local out auth=()
  [[ -n "${4:-}" ]] && auth=(-H "Authorization: Bearer $4")
  out="$(curl -s -m 15 -w $'\n%{http_code}' -X "$1" "${auth[@]}" -H "$J" ${3:+-d "$3"} "$GW$2")"
  CODE="${out##*$'\n'}"; BODY="${out%$'\n'*}"
}
jget() { python3 -c "import sys,json; d=json.load(sys.stdin); print(eval('d'+sys.argv[1]))" "$1" 2>/dev/null <<<"$BODY"; }

step "1. Reachability"
if curl -s -m 5 "$GW/healthz" | grep -q "MicroRide API gateway"; then ok "gateway $GW answers"; else
  ko "no MicroRide gateway at $GW"
  echo "     Check the IP with:  ludus --url https://127.0.0.1:8080 range list"
  echo "     If the IP is right, this host has no route to the range: run the test from the backend VM console instead (use 127.0.0.1)."
  exit 1
fi
for s in user-account-service ride-service driver-service tracking-service notification-service payment-service; do
  req GET "/$s/"
  [[ "$CODE" == 200 && "$BODY" == *success* ]] && ok "$s is up" || ko "$s -> HTTP $CODE ${BODY:0:120}"
done

step "2. Accounts (user-account-service -> PostgreSQL users_db)"
RIDER="rider$TS@lab.local"; DRIVER="driver$TS@lab.local"; PW='Passw0rd!'
for who in "$RIDER:Rider Test" "$DRIVER:Driver Test"; do
  req POST /user-account-service/api/v1/signup "{\"email\":\"${who%%:*}\",\"password\":\"$PW\",\"fullname\":\"${who#*:}\"}"
  [[ "$CODE" == 201 ]] && ok "signup ${who%%:*}" || ko "signup ${who%%:*} -> HTTP $CODE ${BODY:0:150}"
done
req POST /user-account-service/api/v1/login "{\"email\":\"$RIDER\",\"password\":\"$PW\"}"
RTOK="$(jget "['access_token']")"
[[ -n "$RTOK" ]] && ok "rider login, got a JWT" || ko "rider login -> HTTP $CODE ${BODY:0:150}"
req POST /user-account-service/api/v1/login "{\"email\":\"$DRIVER\",\"password\":\"$PW\"}"
DTOK="$(jget "['access_token']")"
[[ -n "$DTOK" ]] && ok "driver login, got a JWT" || ko "driver login -> HTTP $CODE ${BODY:0:150}"
req GET /user-account-service/api/v1/user "" "$RTOK"
[[ "$CODE" == 200 ]] && ok "authenticated /user call" || ko "/user -> HTTP $CODE ${BODY:0:150}"

step "3. Driver (driver-service -> PostgreSQL drivers_db, Redis, RabbitMQ -> tracking/MongoDB)"
req POST /driver-service/api/v1/profile '{"country":"France","state":"Ile-de-France","bio":"lab driver"}' "$DTOK"
[[ "$CODE" == 200 ]] && ok "driver profile created" || ko "driver profile -> HTTP $CODE ${BODY:0:150}"
req GET /driver-service/api/v1/profile "" "$DTOK"
DID="$(jget "['id']")"
[[ -n "$DID" ]] && ok "driver id $DID" || ko "get driver profile -> HTTP $CODE ${BODY:0:150}"
req PUT "/driver-service/api/v1/status?driver_status=available" "" "$DTOK"
[[ "$CODE" == 200 ]] && ok "driver set to available" || ko "driver status -> HTTP $CODE ${BODY:0:150}"
echo "  (waiting 5s for the driver.created event to reach tracking-service)"; sleep 5
req PUT "/tracking-service/api/v1/driver/location?driver_id=$DID" '{"lon":2.3522,"lat":48.8566}'
[[ "$CODE" == 200 ]] && ok "driver location stored (event went through RabbitMQ to MongoDB)" || ko "driver location -> HTTP $CODE ${BODY:0:150}  (404 = event not consumed: check tracking-consumer logs)"

step "4. Ride (ride-service -> Redis, RabbitMQ, PostgreSQL rides_db)"
req POST /ride-service/api/v1/rides/ '{"pickup_location":{"lon":2.3530,"lat":48.8570},"destination":{"lon":2.2945,"lat":48.8584}}' "$RTOK"
[[ "$CODE" == 200 ]] && ok "ride request accepted" || ko "ride request -> HTTP $CODE ${BODY:0:150}"
req GET /ride-service/api/v1/rides/ "" "$RTOK"
[[ "$CODE" == 200 ]] && ok "ride history readable" || ko "ride history -> HTTP $CODE ${BODY:0:150}"

step "5. Billing VM (gateway -> 10.X.20.10 -> PostgreSQL payments_db)"
req POST /payment-service/api/v1/payment/success/ '{"ride_id":"00000000-0000-0000-0000-000000000000"}'
[[ "$CODE" == 404 && "$BODY" == *"ride not found"* ]] && ok "payment-service queried payments_db (unknown ride -> 404, expected)" || ko "payment -> HTTP $CODE ${BODY:0:150}"

printf '\n\033[1m%d passed, %d failed\033[0m\n' "$PASS" "$FAIL"
[[ "$FAIL" == 0 ]]
