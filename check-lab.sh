#!/bin/bash
# Проверка готовности nac-lab. Запуск на хосте kali:  bash ~/nac-lab/check-lab.sh
# Ждёт готовности служб до WAIT секунд (по умолчанию 120):  WAIT=300 bash check-lab.sh ;  WAIT=0 - без ожидания
D() { docker ps --format '{{.Names}}' | grep "_$1_" | head -1; }
ok()   { printf '  [ OK ] %s\n' "$1"; }
bad()  { printf '  [FAIL] %s\n' "$1"; FAIL=$((FAIL+1)); }
# Ожидание: проверки повторяются каждые 3 с, пока не пройдут или не истечёт
# общий срок WAIT секунд (по умолчанию 120). WAIT=0 отключает ожидание.
WAIT=${WAIT:-120}
DEADLINE=$(( $(date +%s) + WAIT ))
chk()  {
  local t0=$(date +%s)
  until eval "$2" >/dev/null 2>&1; do
    if [ "$(date +%s)" -ge "$DEADLINE" ]; then bad "$1"; return; fi
    sleep 3
  done
  local w=$(( $(date +%s) - t0 ))
  if [ "$w" -ge 3 ]; then ok "$1 (дождался: ${w}с)"; else ok "$1"; fi
}
FAIL=0
R=$(D radius); S=$(D switch); N=$(D nacclient); W=$(D webserver); U=$(D usermachine); T=$(D dns)

echo "== 1. Контейнеры (нужно 10)"
CNT=$(docker ps --format '{{.Names}}' | grep -c kathara_root)
chk "запущено машин: $CNT" "[ $CNT -ge 10 ]"
for m in radius nacclient webserver; do
  chk "$m на образе kathara-post-quantum-crypto" "docker inspect -f '{{.Config.Image}}' \$(D $m) | grep -q kathara-post-quantum-crypto"
done
chk "switch на образе nac-lab (hostapd)" "docker inspect -f '{{.Config.Image}}' $S | grep -q nac-lab"

echo "== 2. MariaDB / daloRADIUS на хосте"
chk "kathara-radius-mariadb healthy" "docker ps --filter name=kathara-radius-mariadb --filter health=healthy -q | grep -q ."
chk "daloRADIUS отвечает (127.0.0.1:8097)" "curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8097 | grep -qE '200|30[0-9]'"

echo "== 3. RADIUS"
chk "freeradius запущен" "docker exec $R pgrep -x freeradius"
chk "конфиг freeradius -XC" "docker exec $R freeradius -XC 2>&1 | tail -1 | grep -q 'appears to be OK'"
chk "модуль sql включён (mods-enabled/sql)" "docker exec $R test -L /etc/freeradius/3.0/mods-enabled/sql"
chk "radius -> MariaDB 172.17.0.1:3306" "docker exec $R bash -c 'mysql -h 172.17.0.1 -P 3306 -u radius -p\"\$(cat /shared/radius-sql.pass)\" radius -e \"SELECT 1\"'"
ROOTPW=$(grep -E '^MYSQL_ROOT_PASSWORD=' ~/kathara-radius-management/.env | cut -d= -f2-)
UPW=$(docker exec kathara-radius-mariadb mariadb -uroot -p"$ROOTPW" -N -e "SELECT value FROM radius.radcheck WHERE username='nacstudent' AND attribute='Cleartext-Password' LIMIT 1" 2>/dev/null)
chk "radtest nacstudent (SQL) -> Access-Accept" "docker exec $R radtest nacstudent '$UPW' 127.0.0.1 0 testing123 | grep -q Access-Accept"

echo "== 4. 802.1X (коммутатор + клиент)"
chk "hostapd запущен на switch" "docker exec $S pgrep -x hostapd"
chk "nacclient: suppPortStatus=Authorized" "docker exec $N wpa_cli -i eth0 status | grep -q 'suppPortStatus=Authorized'"
chk "nacclient получил IPv4 по DHCP" "docker exec $N ip -4 addr show eth0 | grep -q 'inet '"

chk "nacclient: адрес из 10.34.40.0/24" "docker exec $N ip -4 addr show eth0 | grep -q 'inet 10.34.40.'"
chk "nacclient: ping шлюза 10.34.40.1" "docker exec $N ping -c1 -W2 10.34.40.1"

echo "== 5. DNS (Technitium 10.34.10.53)"
chk "dns: 10.34.10.53 поднят" "docker exec $T ip -4 addr show eth0 | grep -q 10.34.10.53"
chk "dns: веб-интерфейс :5380 слушает" "docker exec $T bash -c 'ss -ltn | grep -q :5380'"

echo "== 6. Webserver: PQC nginx"
chk "webserver: IP 10.34.10.2" "docker exec $W ip -4 addr show eth0 | grep -q 10.34.10.2"
chk "nginx запущен" "docker exec $W pgrep -x nginx"
chk "pqc.conf существует" "docker exec $W test -f /etc/nginx/conf.d/pqc.conf"
chk "сертификат скопирован в /shared/webserver-pqc.crt" "docker exec $W test -f /shared/webserver-pqc.crt"
chk "TLS1.3 + X25519MLKEM768 на localhost:443" "docker exec $W bash -c 'openssl s_client -connect 127.0.0.1:443 -tls1_3 -groups X25519MLKEM768 -servername webserver.kathara.lab -CAfile /shared/webserver-pqc.crt </dev/null 2>&1 | grep -qi \"X25519MLKEM768\"'"
chk "usermachine: curl https://webserver.kathara.lab" "docker exec $U curl -s --cacert /shared/webserver-pqc.crt https://webserver.kathara.lab | grep -q Quantum"
chk "nacclient (после 802.1X): curl https://10.34.10.2 по PQC" "docker exec $N curl -s -m 8 --cacert /shared/webserver-pqc.crt --resolve webserver.kathara.lab:443:10.34.10.2 https://webserver.kathara.lab | grep -q Quantum"

echo
if [ "$FAIL" -eq 0 ]; then echo "ИТОГО: всё готово."; else echo "ИТОГО: не пройдено проверок: $FAIL"; fi
