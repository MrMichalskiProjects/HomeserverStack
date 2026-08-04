#!/bin/bash
# Runs once, on postgres' very first start (empty data dir). Only the two apps
# that cannot use MariaDB live here - everything else is in mariadb/. One role
# + one database each, owned by that role: an app can only see its own data.
# Since PG15 the `public` schema follows the database owner, so the owner can
# create tables in it without any extra GRANT.
#
# Passwords come from the root .env via the compose environment. Changing one
# later does NOT re-run this file - use ALTER ROLE (see docs/data.md).
set -euo pipefail

create_db() {
	local db="$1" role="$2" pass="$3"
	psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres \
		-v role="$role" -v pass="$pass" -v db="$db" <<-'SQL'
		CREATE ROLE :"role" LOGIN PASSWORD :'pass';
		CREATE DATABASE :"db" OWNER :"role";
		REVOKE ALL ON DATABASE :"db" FROM PUBLIC;
	SQL
	echo "created database $db owned by $role"
}

# invidious' role is 'kemal' upstream-wide (its docs, issues and support all
# assume it) - the odd one out on purpose
create_db invidious kemal "$INVIDIOUS_DB_PASSWORD"
create_db plik      plik  "$PLIK_DB_PASSWORD"

# The two databases initdb leaves behind are PUBLIC-connectable by default,
# which lets any app role in to read pg_database, pg_roles and pg_settings.
# Nothing here connects to them (admin work uses the superuser, which ignores
# ACLs). template0 already has datallowconn=false.
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres <<-'SQL'
	REVOKE CONNECT ON DATABASE postgres FROM PUBLIC;
	REVOKE CONNECT ON DATABASE template1 FROM PUBLIC;
SQL
echo "revoked PUBLIC connect on the default databases"
