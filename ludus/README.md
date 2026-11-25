# MicroRide lab: crisis-management exercise on Ludus

The target is a fictional ride-hailing company running [MicroRide](https://github.com/Stonetech66/MicroRide),
an open-source ride-hailing app built from Python/FastAPI microservices. It stands in for "Uber".
The lab splits it across three VMs:

| VM | VLAN | IP | Runs |
|----|------|----|------|
| `backend`  | 10 | `10.X.10.10` | nginx API gateway (:80), user-account, ride, driver, tracking, notification, analysis services and their consumers, RabbitMQ (:5672, UI :15672), Redis |
| `billing`  | 20 | `10.X.20.10` | payment-service API (:8000) and its consumer |
| `database` | 30 | `10.X.30.10` | PostgreSQL 15 (:5432, one DB and user per service), MongoDB 6 (:27017) |
| `client` | 50 | `10.X.50.10` | XFCE + Firefox (user demo / demo), opens the demo page; gateway port 80 only |
| `kali` (optional) | 99 | `10.X.99.1` | attacker box |

`X` is your Ludus range number.

```
             kali (VLAN 99)
                  | tcp/80
                  v
   +--------- backend (VLAN 10) ---------+   tcp/8000   +--- billing (VLAN 20) ---+
   | nginx gateway -> microservices      | -----------> | payment-service API     |
   | RabbitMQ  <-------------------------|------ 5672 --| payment consumer        |
   +-------------------------------------+              +-------------------------+
                 | 5432, 27017                                     | 5432
                 v                                                 v
             +------------- database (VLAN 30) ---------------------+
             | PostgreSQL: users_db rides_db drivers_db payments_db |
             | MongoDB:    tracking / notification data             |
             +------------------------------------------------------+
```

All other traffic between VLANs is rejected by the Ludus router (`network:` in `range-config.yml`).

## How the services talk

* Clients reach everything through the gateway: `http://10.X.10.10/<service>/docs` gives the Swagger UI for
  `user-account-service`, `ride-service`, `driver-service`, `tracking-service`, `notification-service` and `payment-service`.
* Services exchange events over RabbitMQ (`ride-events`, `driver-events`, ...). The billing consumer
  receives `driver.ride.confirmed` / `ride.canceled` and keeps its own copy of rides in `payments_db`.
* Auth uses JWTs signed with a shared `SECRET_KEY`, issued by user-account-service.
* The payment endpoints (`POST /payment-service/api/v1/payment/success/` and `.../failed/`) only **simulate**
  payments. Upstream, they are not authenticated.

## Deploy

On the Ludus server, or any machine with the Ludus CLI and an API key:

```bash
# 1. Upload the role
ludus ansible role add -d ./roles/ludus_microride
ludus ansible role add -d ./roles/ludus_xfce_client
#    after editing it later: add --force

# 2. Check templates (Kali is commented out in range-config.yml)
ludus templates list

# 3. Push the range config and deploy
ludus range config set -f range-config.yml
ludus range deploy
ludus range logs -f          # follow progress
ludus range errors           # if something fails

# Re-run only this role on one VM (localhost must be included in --limit)
ludus range deploy -t user-defined-roles --only-roles ludus_microride --limit localhost,<RANGE_ID>-microride-backend
```

The first backend deploy builds 6 Python images, which takes about 5 to 10 minutes. The VMs need internet access
(GitHub, Docker Hub, PyPI). Deploy **before** entering Ludus testing mode, which blocks internet access.

### Smoke test (from Kali or over WireGuard)

```bash
GW=http://10.X.10.10
curl $GW/user-account-service/        # {"message":"success"}
curl $GW/payment-service/             # {"message":"success"} (proxied to billing VM)
# then open $GW/user-account-service/docs to register/login and get a JWT
```

On a VM: `cd /opt/microride && docker compose ps` / `docker compose logs -f <service>`.

## Configuration

Everything is in `roles/ludus_microride/defaults/main.yml`. Override per VM with `role_vars` in `range-config.yml`:

* `microride_component`: `database` | `backend` | `billing` (set for you in the range config)
* Credentials: `microride_pg_superuser_password`, `microride_db_users`, `microride_mongo_root_password`,
  `microride_rabbitmq_*`, `microride_jwt_secret`, `microride_websocket_secret`. They are lab defaults, so make them
  weaker or stronger to suit your scenario.
* `microride_use_prebuilt_images: true` pulls the author's images (`stonetech66/micro-ride:<service>`)
  instead of building from source. Use it if the build fails. Those images don't include the fix below.
* `microride_backend_ip` / `microride_billing_ip` / `microride_db_ip`: these are derived from the VM's own IP.
  Override them only if you change VLANs or octets.

### Changes to upstream

The source is pinned to commit `3f32f57`. The role then applies these changes:

1. The base image changes from `python:3.9-alpine` to `python:3.9-slim`. The pinned dependencies have no musl
   wheels, and they fail to compile on Alpine.
2. A bug fix in `payment-service/core/main.py`. `/payment/success` used `ride.driver_id` without selecting it.
   That returned a 500 after writing the payment row, and the `payment.success` event was never published.

3. `notification-service` listens for the routing keys the payment service really publishes.
4. `pymongo` is pinned to 4.3.3: newer releases break the app's `motor` 3.1.2, so tracking and
   notification crash on start.

The upstream deploys with Kubernetes and Helm. The role replaces that with Docker Compose on each VM.
Service names, env vars and URL prefixes match the upstream Helm values.

## Blue-team visibility (where to look)

* Gateway access log (client IP, upstream, timing): `docker compose logs gateway` on backend
* PostgreSQL logs connections, disconnections and DDL: `docker compose logs postgres` on database
* RabbitMQ management UI: `http://10.X.10.10:15672` (from the backend VM, or open a firewall rule)
* App logs per service: `docker compose logs <service>`

To get a SIEM, uncomment the Wazuh block in `range-config.yml`, or add the
`badsectorlabs.ludus_elastic_container` / `ludus_elastic_agent` roles.
