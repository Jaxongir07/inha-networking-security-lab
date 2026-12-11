#!/bin/sh
# Creates the database accounts and the 802.1X test user. Idempotent: safe to run again.
# scripts/db-up.sh and scripts/db-seed-user.sh run it with `docker exec`, i.e. as root.
# It is deliberately not a hook in /docker-entrypoint-initdb.d: the official image runs
# those hooks as the unprivileged "mysql" user, which cannot read the secret files
# (mode 600, owned by the host user), so the accounts would silently not be created.
# Passwords are read from the mounted secret files and are passed to the client through
# the environment / standard input, never as command-line arguments.
set -eu

pw_radius="$(cat /run/secrets/db_password)"
pw_admin="$(cat /run/secrets/db_admin_password)"
pw_nac="$(cat /run/secrets/nac_user_password)"
NAC_USER="${NAC_USER:-nacuser}"

MYSQL_PWD="$(cat /run/secrets/db_root_password)"
export MYSQL_PWD

mariadb -uroot --protocol=socket radius <<SQL
-- FreeRADIUS only reads: authorization data via the radius account.
CREATE USER IF NOT EXISTS 'radius'@'%' IDENTIFIED BY '${pw_radius}';
ALTER USER 'radius'@'%' IDENTIFIED BY '${pw_radius}';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'radius'@'%';
GRANT SELECT ON radius.* TO 'radius'@'%';

-- Administration (daloRADIUS, manual changes) uses a separate full-access account.
CREATE USER IF NOT EXISTS 'radadmin'@'%' IDENTIFIED BY '${pw_admin}';
ALTER USER 'radadmin'@'%' IDENTIFIED BY '${pw_admin}';
GRANT ALL PRIVILEGES ON radius.* TO 'radadmin'@'%';

-- 802.1X test user. EAP-MD5 needs the plaintext password (lab shortcut; use hashed
-- passwords with PAP-only methods outside a lab).
DELETE FROM radcheck WHERE username = '${NAC_USER}';
INSERT INTO radcheck (username, attribute, op, value)
VALUES ('${NAC_USER}', 'Cleartext-Password', ':=', '${pw_nac}');
FLUSH PRIVILEGES;
SQL
echo "radius accounts and test user '${NAC_USER}' are in place"
