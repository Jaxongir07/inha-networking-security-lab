#!/usr/bin/env bash
# Загрузка базы знаний (kb-src/<Тема>/*) в Open WebUI: по одному Knowledge на каждую папку.
# Ключ берётся из переменной окружения OWUI_API_KEY (в файл не пишется, на экран не выводится).
#   export OWUI_API_KEY='sk-...'   # Open WebUI -> Settings -> Account -> API Keys
#   bash ~/ai-agent-kathara/upload-kb.sh
set -u
BASE="${OWUI_URL:-http://127.0.0.1:3001}"
KEY="${OWUI_API_KEY:?задайте OWUI_API_KEY (Settings -> Account -> API Keys)}"
SRC="${KB_SRC:-$HOME/ai-agent-kathara/kb-src}"
AUTH=(-H "Authorization: Bearer $KEY")

declare -A DESC=(
  [Kathara]="Kathara network emulator: CLI commands, Python API, troubleshooting, device images"
  [OpenWRT]="OpenWrt: UCI, nftables/firewall4, dnsmasq, DHCP, ubus, command references"
  [OVS]="Open vSwitch: configuration, VLAN, OpenFlow, ovs-vsctl, ovs-ofctl"
  [Suricata]="Suricata: user guide, inline IPS, YAML configuration, rules, EVE JSON"
)

code=$(curl -s -o /dev/null -w '%{http_code}' "${AUTH[@]}" "$BASE/api/v1/auths/")
[ "$code" = 200 ] || { echo "Ключ не принят (HTTP $code). Проверьте ключ и что API-ключи включены в Admin -> Settings -> General."; exit 1; }

existing=$(curl -s "${AUTH[@]}" "$BASE/api/v1/knowledge/")
total_ok=0; total_fail=0
for dir in OpenWRT OVS Suricata Kathara; do
  [ -d "$SRC/$dir" ] || { echo "нет папки $SRC/$dir"; continue; }
  case "$dir" in
    OpenWRT)  name="KB01 — OpenWRT" ;;
    OVS)      name="KB02 — Open vSwitch" ;;
    Suricata) name="KB03 — Suricata" ;;
    Kathara)  name="KB04 — Kathara" ;;
  esac
  kid=$(echo "$existing" | jq -r --arg n "$name" 'if type=="array" then . else (.items // []) end | map(select(.name==$n)) | .[0].id // empty')
  if [ -z "$kid" ]; then
    kid=$(curl -s "${AUTH[@]}" -H 'Content-Type: application/json' \
          -d "$(jq -n --arg n "$name" --arg d "${DESC[$dir]}" '{name:$n,description:$d}')" \
          "$BASE/api/v1/knowledge/create" | jq -r '.id // empty')
  fi
  [ -n "$kid" ] || { echo "== $name: не удалось создать Knowledge"; continue; }
  echo "== $name (id $kid)"
  ok=0; fail=0
  while IFS= read -r -d '' f; do
    resp=$(curl -s "${AUTH[@]}" -F "file=@$f" "$BASE/api/v1/files/")
    fid=$(echo "$resp" | jq -r '.id // empty')
    if [ -z "$fid" ]; then echo "  ! загрузка: $(basename "$f"): $(echo "$resp" | head -c 150)"; fail=$((fail+1)); continue; fi
    for _ in $(seq 1 40); do   # ждём обработки файла (векторизация)
      st=$(curl -s "${AUTH[@]}" "$BASE/api/v1/files/$fid/process/status" | jq -r '.status // empty')
      [ "$st" = completed ] || [ "$st" = failed ] && break
      [ -z "$st" ] && break
      sleep 1
    done
    r=$(curl -s "${AUTH[@]}" -H 'Content-Type: application/json' -d "{\"file_id\":\"$fid\"}" "$BASE/api/v1/knowledge/$kid/file/add")
    if echo "$r" | jq -e '.id' >/dev/null 2>&1; then ok=$((ok+1)); else echo "  ! добавление: $(basename "$f"): $(echo "$r" | head -c 150)"; fail=$((fail+1)); fi
  done < <(find "$SRC/$dir" -type f \( -name '*.md' -o -name '*.txt' \) -print0 | sort -z)
  echo "   добавлено: $ok, ошибок: $fail"
  total_ok=$((total_ok+ok)); total_fail=$((total_fail+fail))
done
echo "ИТОГО: добавлено $total_ok, ошибок $total_fail"
