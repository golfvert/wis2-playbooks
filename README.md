# WIS2 Test Environment Deployment

Ansible playbooks that deploy the WIS2 (WMO Information System 2.0) Docker test infrastructure: MQTT brokers, reverse proxy / TLS, Redis, monitoring, fake WIS2 nodes and test tools.

This repository has two parts:

- **The repository root** (this README): the infrastructure. Docker, Traefik, Redis, EMQX, Prometheus, Caddy and the test tools.
- **[`config/`](config/README.md)**: the application configuration that runs once the infrastructure is up, including registering WIS2 nodes on a Global Broker (`addnode.sh` / `delnode.sh`). It has its own `variables.yml`, `secret.yml` and inventory, and its playbooks are run from inside `config/`.

One playbook (`site.yml`) serves every installation type. What a host gets is decided by its inventory group, not by which playbooks you run.

## Architecture

Installation types (= inventory groups):

| Type | Purpose | Services |
|------|---------|----------|
| `globalbroker_dev` | Global Broker: central MQTT broker aggregating WIS2 nodes | docker, gb_config, traefik, redis, emqx, prometheus |
| `wis2node` | Fake WIS2 node with test tools (hosts named `test-node-<N>`) | docker, traefik, redis, emqx, caddy, wis2node, wis2benchtools, wis2benchgb |
| `local_cache` | Local cache | docker, gb_config, traefik, redis, emqx, prometheus |
| `master` | Configuration message propagation to the fake nodes | docker, traefik, emqx |

The list lives in `group_vars/<type>.yml` (`services:`). Edit it to change what a type gets.

How it is built:

- **Every container is a docker compose project** in `/home/gbnode/<service>/` (`docker-compose.yml` + `.env`, mode 0600). You can always restart one locally on the target: `cd ~/emqx && docker compose up -d`.
- **Traefik uses two providers.** Services deployed by `site.yml` are routed by files: static config in `~/traefik/traefik.yml`, shared middlewares in `~/traefik/dynamic/global.yml`, and one `~/traefik/dynamic/<service>.yml` per service, with backends addressed by container name. Containers started outside `site.yml` are routed by Docker labels (`traefik.enable=true`; `exposedByDefault` is off). An example is the per-centre containers that `config/` `add_wis2node.sh` creates on a Global Broker. Those labels can use the file middlewares, e.g. `auth@file`.
- **EMQX is configured from files** (`base.hocon`, `acl.conf`, `authn_users.csv`), never through REST/curl.
- All containers share the external Docker network `gbnet` (`172.30.0.0/16`) and use `restart: unless-stopped`.

```
Internet -> Traefik (80, 443, 8883) -> gbnet -> EMQX, Redis, Prometheus, Caddy, applications
```

Repository layout:

```
site.yml                  single play, one tagged role per service
deploy.sh                 short syntax: ./deploy.sh <host|group> [service...]
inventory.yml             your hosts (git-ignored, copy from inventory.example.yml)
group_vars/all/vars.yml   versions and defaults for everything
group_vars/all/secret.yml credentials (git-ignored, copy from secret.yml.example)
group_vars/<type>.yml     services list and type-specific settings
roles/compose_service     generic deployer used by every service role
roles/<service>/          one role per service
templates/<service>/      docker-compose, Traefik dynamic file and config templates
config/                   application configuration and node registration (separate, see config/README.md)
```

## Prerequisites

- Control machine with Ansible (Linux or macOS) and Python 3 with `bcrypt` (`pip install bcrypt`; used to hash the Traefik / Prometheus passwords locally).
- Targets: Debian-like OS, an `ansible` user with sudo, SSH access.
- DNS records for every target host. Traefik gets Let's Encrypt certificates through the DNS-01 challenge (Infomaniak or Gandi; set `traefik_dns_provider`).
- `ansible-galaxy collection install -r requirements.yml` (community.docker >= 3.10).

## Setup

```bash
cp inventory.example.yml inventory.yml
cp group_vars/all/secret.yml.example group_vars/all/secret.yml
$EDITOR inventory.yml group_vars/all/secret.yml
ansible-galaxy collection install -r requirements.yml
```

**inventory.yml**: put each host in exactly one group (the installation type). `dns_name` is required. `wis2node` hosts must be named `test-node-<N>`.

```yaml
globalbroker_dev:
  hosts:
    gb1:
      ansible_host: 192.168.0.10
      ansible_user: ansible
      dns_name: globalbroker.mydomain.org
wis2node:
  hosts:
    test-node-1:
      ansible_host: 192.168.0.21
      ansible_user: ansible
      dns_name: test-node-1.mydomain.org
```

**secret.yml**: EMQX admin / superuser / user passwords, DNS provider token, Traefik dashboard and Prometheus passwords. Never commit it.

**Settings to review** in `group_vars/all/vars.yml` and the type file: image versions, `traefik_acme_email`, `traefik_acme_staging` (true while testing, to avoid Let's Encrypt rate limits), `traefik_dns_provider`, `redis_cluster` / `redis_nodes`, `emqx_cluster`.

## Deploying

Whole host (everything in its type's `services` list, in the right order):

```bash
./deploy.sh gb1
./deploy.sh test-node-3
./deploy.sh wis2node          # every host of a group
```

One or several services only:

```bash
./deploy.sh test-node-3 emqx
./deploy.sh test-node-3 traefik emqx
```

`deploy.sh` is just `ansible-playbook site.yml --limit <target> --tags <services>`. Use that directly if you prefer, with any Ansible option (`--check`, `-v`, ...).

Available tags: `docker`, `gb_config`, `traefik`, `redis`, `emqx`, `caddy`, `prometheus`, `wis2node`, `wis2benchtools`, `wis2benchgb`. A tag only runs if the service is in the host's `services` list.

### Typical results

- **Global Broker**: `./deploy.sh gb1`
- **WIS2 node with test tools**: `./deploy.sh test-node-X`

Roles are idempotent. Re-running changes nothing unless a template, a value or an image version changed.

## Updating

- **Image version**: change it in `group_vars/all/vars.yml`, then `./deploy.sh <host> <service>`. Containers are recreated, volumes are kept.
- **Config change** (a template or variable): re-run the service. If a mounted config file changed, the project is restarted.
- **Force recreate / re-pull**: `ansible-playbook site.yml --limit <host> --tags <service> -e compose_recreate=always` (or `-e compose_pull=always`). `deploy.sh` does not forward extra options.
- **Add a node**: add the host to `inventory.yml` in the right group, then `./deploy.sh <host>`.
- **Remove a node**: on the host, `cd ~/<service> && docker compose down` for each service, then remove it from the inventory.

## Service notes

### Traefik
Dashboard at the host's `dns_name` (or `traefik_dashboard_rule`), protected by basic auth. All per-service routes are plain files in `~/traefik/dynamic/`: edit one on the target and Traefik reloads it without a restart. `acme.json` is kept at mode 0600.

### EMQX
Users and ACL come from `authn_users.csv` and `acl.conf`. EMQX imports the user file **only into an empty database**, so after changing users or passwords run:

```bash
ansible-playbook site.yml --limit gb1 --tags emqx -e emqx_wipe_data=true
```

Clustering is off by default (`emqx_cluster: false`). Set it to `true` to cluster all hosts of the same type; this needs a licence file `emqx.lic` next to `site.yml` for EMQX >= 5.9. A shared Erlang cookie is generated once and stored in `.emqx_erlang_cookie` (git-ignored).

### Redis
Standalone by default. With `redis_cluster: true` and a `redis_nodes` list the cluster is created automatically when `cluster_state:ok` is not reported.

### Caddy / Prometheus
Routes: Caddy `/storage/` (serves `~/wis2node/files` only), Prometheus `/prometheus/` (basic auth).

### Test tools (wis2node type)
`wis2node` is exposed under `/admin/` and `/metrics`, `wis2benchtools` under `/wis2tools/`, `wis2benchgb` (two instances, load-balanced) under `/bench/`.

## Centre ID allocation

Unique centre IDs are computed from the host name, which must follow `test-node-<N>`:

| Component | Formula | test-node-1 | test-node-2 |
|-----------|---------|-------------|-------------|
| wis2node | N + 10 | 11 | 12 |
| wis2benchgb (instance 1) | (N-1) * 40 + 100 | 100 | 140 |
| wis2benchgb (instance 2) | (N-1) * 40 + 120 | 120 | 160 |
| wis2benchtools | N + 999 | 1000 | 1001 |

## Troubleshooting

On the target, as `gbnode` (or via `ansible <host> -m shell -a "..."`):

```bash
docker ps
docker logs emqx
cd ~/emqx && docker compose ps          # each service is a compose project
cd ~/emqx && docker compose up -d       # restart it locally
docker network inspect gbnet
ls ~/traefik/dynamic                    # one file per service + global.yml
```

Certificate problems: check that DNS resolves, that the DNS provider token in `secret.yml` is valid, and that `~/traefik/acme.json` is mode 0600. Use `traefik_acme_staging: true` while testing.

Check the playbook without a host: `ansible-playbook site.yml --syntax-check`.

## Security notes

- Credentials live only in `secret.yml` and the 0600 `.env` files; both are git-ignored.
- Traefik terminates TLS; services are reachable only through `gbnet`.
- Use strong MQTT and admin passwords and update images regularly.

## Application configuration

Registering a node on a Global Broker and the rest of the application configuration are not part of this deployment. They live in [`config/`](config/README.md): `cd config` and follow that README.
