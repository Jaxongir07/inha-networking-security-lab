# NAC lab: RADIUS + MariaDB (daloRADIUS) + PQC nginx

Образ `kathara-post-quantum-crypto` (Dockerfile: `~/kathara-post-quantum-crypto-build/Dockerfile`)
используют машины `radius`, `nacclient`, `webserver` (заменяет прежние образы в lab.conf).

```
cd ~/kathara-post-quantum-crypto-build
docker build -t kathara-post-quantum-crypto .
```

## 1. RADIUS -> MariaDB (внутри машины radius)

Проверка связи с MySQL/MariaDB (контейнер kathara-radius-mariadb на хосте):

```
mysql -h 172.17.0.1 -P 3306 -u radius -p radius
SELECT username, attribute, op FROM radcheck;
```

Включение SQL-модуля:

```
nano /etc/freeradius/3.0/mods-available/sql
cd /etc/freeradius/3.0/mods-enabled
ln -sfn ../mods-available/sql sql
```

Включение SQL-аутентификации:

```
nano /etc/freeradius/3.0/sites-enabled/default
#   - закомментировать files
#   - заменить [-sql] на [sql]
#   - проверить, что [pap] не закомментирован
nano /etc/freeradius/3.0/sites-enabled/inner-tunnel     # то же самое
freeradius -XC
pkill -x freeradius
freeradius -X
```

Проверка (логин и пароль берутся из daloRADIUS):

```
radtest <username> <password> 127.0.0.1 0 testing123
```

## 2. Webserver: nginx с PQC (X25519MLKEM768), TLS 1.3

```
mkdir -p /etc/nginx/certs
openssl req -x509 -newkey rsa:3072 -nodes \
  -keyout /etc/nginx/certs/server.key \
  -out /etc/nginx/certs/server.crt \
  -days 365 -sha384 \
  -subj "/CN=webserver.kathara.lab" \
  -addext "subjectAltName=DNS:webserver.kathara.lab,IP:10.34.10.2"
chmod 600 /etc/nginx/certs/server.key
cp /etc/nginx/certs/server.crt /shared/webserver-pqc.crt
nano /etc/nginx/conf.d/pqc.conf
```

`/etc/nginx/conf.d/pqc.conf`:

```
server {
    listen 443 ssl;

    server_name webserver.kathara.lab;

    ssl_certificate /etc/nginx/certs/server.crt;
    ssl_certificate_key /etc/nginx/certs/server.key;

    ssl_protocols TLSv1.3;

    ssl_ecdh_curve X25519MLKEM768;

    ssl_conf_command Ciphersuites TLS_AES_256_GCM_SHA384;

    location / {
        default_type text/plain;
        return 200 "Quantum-Resistant HTTPS";
    }
}
```

```
nginx -t && nginx -s reload
```

С usermachine:

```
curl --cacert /shared/webserver-pqc.crt https://webserver.kathara.lab
```

Если в resolv.conf стоят 8.8.8.8 / 1.1.1.1 — переключить на локальный Technitium DNS:

```
echo "nameserver 10.34.10.53" > /etc/resolv.conf
```

## 3. Отдельно: локальный ИИ-агент (Ollama + Open WebUI), WSL2 Ubuntu / Linux

```
sudo apt update && sudo apt install -y zstd tar
curl -fsSL https://ollama.com/install.sh | sh
sudo systemctl enable --now ollama
systemctl status ollama
ollama --version
ollama pull qwen3:4b-instruct        # основная модель агента
ollama pull nomic-embed-text         # embedding-модель для RAG
ollama list
ollama show qwen3:4b-instruct
```

Тест API (ожидается `tool_calls` с `shell_command` и `command: pwd`):

```
curl -s http://localhost:11434/api/chat \
-H "Content-Type: application/json" \
-d '{
  "model": "qwen3:4b-instruct",
  "stream": false,
  "messages": [{"role": "user", "content": "Call the shell_command tool with command pwd."}],
  "tools": [{
    "type": "function",
    "function": {
      "name": "shell_command",
      "description": "Execute a Linux shell command",
      "parameters": {"type": "object", "properties": {"command": {"type": "string"}}, "required": ["command"]}
    }
  }],
  "options": {"temperature": 0.1, "num_ctx": 16384}
}' | python3 -m json.tool
```

Open WebUI в Docker:

```
docker run -d \
  --name open-webui \
  --network host \
  --restart unless-stopped \
  -e HOST=127.0.0.1 \
  -e PORT=3001 \
  -e OLLAMA_BASE_URL=http://127.0.0.1:11434 \
  -v open-webui:/app/backend/data \
  ghcr.io/open-webui/open-webui:main
```

Windows без WSL Ubuntu: в PowerShell нужно самим поставить Ollama, скачать модель,
установить Python, Open Terminal и сгенерировать API-ключ.

Конкурс: https://www.kaggle.com/competitions/gemma-4-developer-agent

## EAP-TLS: nacclient authenticates with a certificate (no SQL credentials)

Scripts (in `shared/cnsa2/`), run after `kathara lstart`:

    kathara exec radius   "bash /shared/cnsa2/radius-eaptls-setup.sh"
    kathara exec nacclient "bash /shared/cnsa2/nacclient-eaptls-start.sh"

- Two ML-DSA-87 CAs: **Server CA** (`ca.crt`, signs the RADIUS server cert, trusted by nacclient) and
  **Client CA** (`client-ca.crt`, signs the nacclient cert, trusted only by RADIUS).
- Client cert: `CN=nacclient.kathara.lab`, EKU clientAuth; FreeRADIUS `check_cert_cn = %{User-Name}`.
- TLS 1.3 only, group ML-KEM-1024, TLS_AES_256_GCM_SHA384 (same OPENSSL_CONF policy as the TTLS mode).
- Delivered via `/shared/eaptls/`: `ca.crt`, `nacclient.crt`, `nacclient.key` (lab only; never commit the key).
- Why two CAs: FreeRADIUS rejects EAP-TLS data > 16384 bytes. ML-DSA-87 leaf = 7.5 KB, CertificateVerify = 4.6 KB;
  with the client's own CA in its trust store OpenSSL appends a 7.5 KB root (19.6 KB total -> "TLS reassembled data
  length ... greater than the TLS maximum record size"). With a Client CA unknown to nacclient only the leaf is sent.
- Rollback to EAP-TTLS/PAP + SQL: rerun `radius-cnsa2-setup.sh` then `nacclient-cnsa2-start.sh`.
- Verified: wpa_cli status -> EAP-TLS, TLSv1.3, TLS_AES_256_GCM_SHA384, Authorized; certificate from an unknown CA -> Access-Reject.
