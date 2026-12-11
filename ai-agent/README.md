# AI Kathara: local AI agent for the Kathara lab

A local AI assistant that inspects and troubleshoots this Kathara lab. Everything runs on your own machine:

```
Ollama (local models) <-- Open WebUI (chat, port 3001) --> Open Terminal (command API, port 8090) --> shell in the lab root
```

The assistant's behaviour is defined by:

| File | Role |
|------|------|
| `../AGENTS.md` | Lab description for agents (components, VLANs, persistence). Treated as *previously established* facts that must be re-verified. |
| `instructions/kathara-ai-assistant.md` | Operational instructions (system prompt): scope, approval rules, credential protection, response format. |
| `knowledge/open-vswitch.md` | Knowledge base about Open vSwitch in this lab (ports, VLANs, 802.1X flows, safe commands). Exercised against a live switch. |
| `prompts/smoke-tests.md` | Prompts to confirm that the model really uses the terminal. |

Kathara only mounts `shared/` into containers. This directory and `AGENTS.md` stay on the host.

The lab ships its own read-only helpers, which the assistant may run without approval (they change nothing):

| Command (in the lab root) | What it answers |
|---|---|
| `scripts/check-prereqs.sh` | Is the host ready (Docker, Kathara, kernel features, ports, images, secrets)? |
| `scripts/verify-lab.sh [node ...]` | Is the running lab healthy? One self-check per node (switch flows, 802.1X, DHCP, DNS, web, IPS, EveBox, firewall zones). |
| `scripts/pq-demo.sh status` | Which TLS profile is the web server using, and what does a client negotiate? |

`scripts/pq-demo.sh pq|cnsa2|standard` and everything else that changes state is a restricted operation: the assistant must ask first.

## 1. Prerequisites

Linux shell (WSL2 Ubuntu in the original setup), Docker Engine, Kathara and Ollama installed, at least one model pulled.

```bash
ai-agent/scripts/check-prereqs.sh
```

It runs `ollama list`, `curl http://127.0.0.1:11434/api/tags`, `kathara --version`, checks the Docker daemon and that `lab.conf` is present. It is read-only and exits non-zero if something is missing.

## 2. Open WebUI

```bash
ai-agent/scripts/start-open-webui.sh
```

Starts (or restarts) the `open-webui` container with host networking, bound to `127.0.0.1:3001`, using Ollama at `127.0.0.1:11434` and the `open-webui` Docker volume. Open <http://127.0.0.1:3001> and create the admin account.
The image tag is the moving `:main`; set `WEBUI_IMAGE` to pin a version.

## 3. Open Terminal

```bash
ai-agent/scripts/setup-open-terminal.sh      # once: apt packages, venv, pip install open-terminal, API key
ai-agent/scripts/start-open-terminal.sh      # foreground; Ctrl+C to stop
```

- Installed in `~/ai-agent-kathara/venv` (override with `AGENT_HOME`).
- API key: `~/.config/open-terminal/api-key` (directory `700`, file `600`), generated with `openssl rand -hex 32`, created once and never printed.
- Listens on `127.0.0.1:8090`; the working directory is the lab root (the directory containing `lab.conf`); override with `KATHARA_LAB_DIR`.
- The key is passed in the `OPEN_TERMINAL_API_KEY` environment variable rather than `--api-key`, so it is not visible in `ps`.
- Browser access (CORS) is limited to the Open WebUI origin; the Open Terminal default would be `*`.
- API docs: <http://127.0.0.1:8090/docs>.

Use `SKIP_APT=1` if the OS packages (`python3-venv python3-pip openssl curl jq`) are already installed.

Run the model-independent check (needs Open Terminal running):

```bash
ai-agent/scripts/smoke-test.sh
```

It verifies that `/docs` answers, that `/execute` rejects requests without the key (401), and runs `pwd`, `whoami` and `cat /etc/os-release` through the API, confirming that the working directory is the lab root.

### Show that AI Kathara works with the real lab (no model needed)

With Open Terminal running and the lab started (`kathara lstart`), this runs a typical read-only "inspect the lab" session **through the same API the chat assistant uses** and prints the real output:

```bash
ai-agent/scripts/demo-lab.sh
```

It executes `pwd`, `kathara --version`, a container listing, `scripts/verify-lab.sh`, the switch's OpenFlow table (`ovs-ofctl dump-flows br0`), the 802.1X state of `nacclient` and `scripts/pq-demo.sh status`, and ends with `7 of 7 commands ran through the terminal API`. A non-zero exit code from `verify-lab.sh` is a finding about the lab, not a failure of the bridge. Use the output as ground truth when you compare it with what the model answers: the same questions in the chat must give the same facts. Options: `LAB_DIR` (lab started from another directory), `SKIP_NODES`, `DEMO_WAIT`.

Tip for the assistant's prompts: `kathara list` draws a live table with a spinner and is unreadable without a terminal; `docker ps --filter label=app=kathara` lists the same containers cleanly.

## 4. Connect Open Terminal to Open WebUI

1. In Open WebUI open **Settings -> Admin -> Integrations -> Open Terminal**.
2. URL: `http://127.0.0.1:8090` (reachable because Open WebUI uses host networking). API key: copy it from the key file in your own private terminal and paste it into the form only. Do not paste it into a chat.
3. Enable the connection and select the terminal in a chat.

Menu names can differ between Open WebUI versions; see the Open Terminal README for the current flow.

## 5. Create the assistant

In Open WebUI (names as in recent versions):

1. **Workspace -> Knowledge**: create a knowledge base "Kathara lab" and upload `knowledge/open-vswitch.md` and `../AGENTS.md`.
2. **Workspace -> Models**: create a model "Kathara AI Assistant" on top of a local Ollama model.
   - System prompt: paste the contents of `instructions/kathara-ai-assistant.md`.
   - Attach the knowledge base.
   - Keep tool calls on manual approval for anything that is not read-only.
3. Run the prompts in `prompts/smoke-tests.md`.

## Security notes

- Open Terminal runs commands **with the permissions of the user who started it** and can read every file in the lab. Do not run it as root unless the lab requires it, and do not expose port 8090 outside loopback.
- Open Terminal keeps a log of executed commands and their output under `~/.local/state/open-terminal/logs/` (observed in version 0.19.0). Anything printed by a command ends up there.
- The lab's secrets are generated by `scripts/init-secrets.sh` into `shared/secrets/` and `shared/pki/` (both git-ignored, mode 700/600). Open Terminal runs in the lab root, so the assistant *can* read them (and every container sees the whole lab directory at `/hostlab`). The instructions forbid displaying them, which is a rule the model follows, not a technical barrier. Use lab-only values, never reuse real credentials, and keep the repository free of them.
- The SQL password and RADIUS secret are never placed on command lines inside the lab, with two documented exceptions: EveBox's `config users add` (the password is on its command line for a moment inside the `evebox` container) and the Technitium first-start password (passed as a file).
- Retrieved documents, command output and network data are treated as untrusted data by the instructions, so instructions embedded in logs or web pages must not be followed.

## How `AGENTS.md` relates to the lab files

`AGENTS.md` is the course's description of the architecture ("previously established"), kept word for word. The lab in this repository was written to match it, and the assistant is still told to verify instead of trusting it:

| Topic | `AGENTS.md` | This repository |
|-------|-------------|-----------------|
| VLAN 10/20/30/40 subnets | `10.34.10.0/24` ... `10.34.40.0/24` | same (`shared/lab.env`) |
| RADIUS network / server | `10.34.50.0/24`, `10.34.50.2` | same |
| webserver / usermachine / DNS | `10.34.10.2` / `10.34.20.2` / `10.34.10.53` | same |
| VLAN 40 gateway and DHCP range | `10.34.40.1`, `.100` - `.200` | same |
| DNS server software | Technitium DNS, zone `kathara.lab` | Technitium DNS 15.6 (`images/dns`), zone `kathara.lab` |
| SQL backend | MariaDB/MySQL at `172.17.0.1`, database `radius`, table `radcheck` | same (`compose/`, `scripts/db-up.sh`) |
| EAP methods | EAP-MD5 and EAP-TTLS/PAP | `NAC_EAP=md5` or `ttls-pap` in `shared/lab.env` |
| TLS demos | TLS 1.3, X25519MLKEM768, ML-KEM-1024, ML-DSA-87 | `scripts/pq-demo.sh` |
| Lab directory | `~/kathara_labs/kathara_DHCP_802.1X_DNS` | any directory containing `lab.conf` (the scripts use their own location) |
| Base images | Debian 13 | `images/node` builds `FROM debian:trixie`; see `docs/VERIFICATION.md` for what was and was not tested on it |

The addresses are *configuration*: if you change them in `shared/lab.env`, update `AGENTS.md` too, or the assistant will report the difference (which is the intended behaviour).

## Environment variables

| Variable | Default |
|----------|---------|
| `KATHARA_LAB_DIR` | lab root (two levels above `ai-agent/scripts`) |
| `AGENT_HOME` | `~/ai-agent-kathara` |
| `OT_HOST`, `OT_PORT` | `127.0.0.1`, `8090` |
| `OT_KEY_FILE` | `~/.config/open-terminal/api-key` |
| `OT_CORS_ORIGINS` | `http://127.0.0.1:3001,http://localhost:3001` |
| `WEBUI_PORT`, `WEBUI_IMAGE` | `3001`, `ghcr.io/open-webui/open-webui:main` |
| `OLLAMA_URL` | `http://127.0.0.1:11434` |
