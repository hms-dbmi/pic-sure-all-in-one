#!/usr/bin/env bash
#
# Stops an install that would delete or share another environment's data.
#
# Usage: check-existing-install.sh <docker_config_dir> <mysql_config_dir>
#
# Exits 0 when the directories hold no PIC-SURE data, or when the running picsure-db container
# already uses <mysql_config_dir>, which is a rerun that keeps its data. Exits 1 and says what to
# do when picsure-db is running from another directory, or when it is not running and either
# directory holds a MySQL data directory, a Jenkins home or an HPDS store.

docker_config_dir="$1"
mysql_config_dir="$2"

real_path() {
  (cd "$1" 2>/dev/null && pwd -P) || echo "$1"
}

if docker ps --format '{{.Names}}' 2>/dev/null | grep -qx 'picsure-db'; then
  running_dir="$(docker inspect picsure-db \
    --format '{{range .Mounts}}{{if eq .Destination "/var/lib/mysql"}}{{.Source}}{{end}}{{end}}')"
  if [ "$(real_path "$running_dir")" = "$(real_path "$mysql_config_dir")" ]; then
    exit 0
  fi
  echo "ERROR: picsure-db is already running with its data in $running_dir." >&2
  echo "This install needs its own database in $mysql_config_dir. Stop the other environment with" >&2
  echo "stop-picsure.sh, remove its database container with 'docker rm -f picsure-db', then rerun" >&2
  echo "this install. Removing the container keeps the data in $running_dir." >&2
  exit 1
fi

for existing in \
  "$mysql_config_dir/ibdata1" \
  "$docker_config_dir/jenkins_home/config.xml" \
  "$docker_config_dir/hpds/allObservationsStore.javabin"; do
  if [ -e "$existing" ]; then
    echo "ERROR: $docker_config_dir already holds a PIC-SURE install ($existing)." >&2
    echo "A fresh install deletes everything in that directory. Use a new directory, or start the" >&2
    echo "picsure-db container if you meant to rerun the install on this one." >&2
    exit 1
  fi
done
