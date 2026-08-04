#!/bin/bash
# Runs once, on mariadb's very first start (empty data dir). One user + one
# database per consumer, granted on that database only. The host part is '%'
# because every client connects over the docker `data` network, never locally.
#
# utf8mb4 is set explicitly per database rather than relied on from the server
# default: Nextcloud needs 4-byte characters, and MariaDB's own utf8mb4
# default collation (uca1400_ai_ci) is newer than what Nextcloud expects.
#
# Passwords come from the root .env via the compose environment. Changing one
# later does NOT re-run this file - use ALTER USER (see docs/data.md).
set -euo pipefail

sql() { mariadb --protocol=socket -uroot -p"$MARIADB_ROOT_PASSWORD"; }

create_db() {
	local db="$1" user="$2" pass="$3"
	sql <<-SQL
		CREATE DATABASE \`$db\` CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
		CREATE USER '$user'@'%' IDENTIFIED BY '$pass';
		GRANT ALL PRIVILEGES ON \`$db\`.* TO '$user'@'%';
	SQL
	echo "created database $db owned by $user"
}

create_db nextcloud nextcloud "$NEXTCLOUD_DB_PASSWORD"
create_db authelia  authelia  "$AUTHELIA_DB_PASSWORD"
create_db kuma      kuma      "$KUMA_DB_PASSWORD"

sql <<<'FLUSH PRIVILEGES;'
