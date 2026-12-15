# WIS2 node registration on a Global Broker

These playbooks register remote WIS2 nodes on a Global Broker and remove them. Registering a node creates a per-centre MQTT bridge container (`golfvert/wis2gb`), which subscribes to the node's broker and republishes to the Global Broker.

The Global Broker itself (Docker, Traefik, Redis, EMQX, Prometheus) is deployed by `site.yml` at the repository root; see [the root README](../README.md). Deploy it first.

Run everything below from this directory (`cd config`).

## Files

| File | Purpose |
|------|---------|
| `setup_gb_dev.yml` | Installs the registration scripts and per-centre templates on the Global Broker (`~/config`) |
| `addnode.sh` / `addnode.yml` | Registers a node |
| `delnode.sh` / `delnode.yml` | Unregisters a node |
| `variables.yml` | Global Broker id, bridge image version, Docker user and network |
| `files_gb_dev/config/` | What `setup_gb_dev.yml` installs: `add_wis2node.sh`, `del_wis2node.sh`, `auto_crud_wis2node.sh`, the per-centre `docker-compose.yml` and Prometheus target templates |
| `wis2node/<centre-id>.env` | One file per remote node (git-ignored, see below) |

## Inventory

`addnode.sh` and `delnode.sh` run on the host named `globalbroker` in group `node` (see `inventory.example`). Use your usual inventory (e.g. `ANSIBLE_INVENTORY=inventory.yml`). `setup_gb_dev.yml` also accepts the root inventory, where the Global Broker is in group `globalbroker_dev`:

```bash
ansible-playbook -i ../inventory.yml setup_gb_dev.yml --limit globalbroker
```

## Setup (once, after site.yml)

```bash
ansible-playbook setup_gb_dev.yml --limit globalbroker
```

It installs `jq`, the scripts in `~/config`, the templates in `~/config/data`, and writes `~/installation_type`. The shared env files (`~/config/data/globalenv/*.env`) are written by `site.yml` (`gb_config` role).

## Registering a node

Create `wis2node/<centre-id>.env`, where `<centre-id>` is the official centre-id of the remote WIS2 node:

```
MQTT_SUB_BROKER=mqtt://mybroker.example.xy      # URL of the node's local broker. Add :port if it is not the standard one.
MQTT_SUB_USERNAME=username
MQTT_SUB_PASSWORD=password
MQTT_SUB_TOPIC=origin/a/wis2/xy-example/#       # Topic(s) to subscribe to; adapt to the role of the remote node (Global Cache, Global Broker, ...)
CENTRE_ID=xy-example                            # Official centre-id of the remote WIS2 node
MSG_CHECK_OPTION=discard                        # no | verify | discard: conformance to the WNM specification
TOPIC_CHECK_OPTION=verify                       # no | verify | discard: conformance to the WTH specification
METADATA_CHECK_OPTION=verify                    # no | verify | discard: existence of metadata for the topic
```

`no` disables the check, `verify` checks but lets the message through, `discard` drops non-conforming messages.

```bash
./addnode.sh <centre-id>
```

On the Global Broker this starts a compose project `<centre-id>`, adds its Prometheus target to `~/prometheus/mqtt.json`, and exposes its admin page at `https://<gb>/<centre-id>/` (Traefik labels, basic auth).

## Unregistering a node

```bash
./delnode.sh <centre-id>
```

Requires `wis2node/<centre-id>.env`. It stops and removes the container and its Prometheus target.
