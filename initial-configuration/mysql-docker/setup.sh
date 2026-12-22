#!/usr/bin/env bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PARENT_DIR="$(dirname "$SCRIPT_DIR")"

sed_inplace() {
  if sed --version 2>/dev/null | grep -q "GNU sed"; then
    sed -i "$@"
  else
    sed -i '' "$@"
  fi
}

generate-random() {
  cat /dev/urandom | tr -dc _A-Z-a-z-0-9 | head -c${1:-24}
}

if [ -z "$(docker ps --format '{{.Names}}' | grep -x picsure-db)" ]; then
  "$PARENT_DIR/check-existing-install.sh" "$DOCKER_CONFIG_DIR" "$MYSQL_CONFIG_DIR"

  echo "Cleaning up old configs"
  rm -rf "${DOCKER_CONFIG_DIR:?}"/*
  cp -r config/* "$DOCKER_CONFIG_DIR"/

  echo "Starting mysql server"

  echo "Configuring mysql-docker/.env"
  rm -f mysql-docker/.env
  ROOT_PASS=$(generate-random)
  # shellcheck disable=SC2129
  echo "PICSURE_DB_ROOT_PASS=$ROOT_PASS" >> mysql-docker/.env
  echo "PICSURE_DB_PASS=$ROOT_PASS" >> mysql-docker/.env
  echo "PICSURE_DB_DATABASE=ignore" >> mysql-docker/.env
  echo "PICSURE_DB_USER=ignore" >> mysql-docker/.env
  echo "DOCKER_CONFIG_DIR=$DOCKER_CONFIG_DIR" >> mysql-docker/.env

  echo "Configuring .my.cnf"
  # shellcheck disable=SC2129
  touch "$DOCKER_CONFIG_DIR"/.my.cnf
  echo "[mysql]" >> "$DOCKER_CONFIG_DIR"/.my.cnf
  echo "user=root" >> "$DOCKER_CONFIG_DIR"/.my.cnf
  echo "password=\"$ROOT_PASS\"" >> "$DOCKER_CONFIG_DIR"/.my.cnf
  echo "host=picsure-db" >> "$DOCKER_CONFIG_DIR"/.my.cnf
  echo "port=3306" >> "$DOCKER_CONFIG_DIR"/.my.cnf
  echo "Waiting for MySQL to become healthy..."

  cd mysql-docker
  docker compose up -d

  SECONDS=0
  TIMEOUT=180
  while [ $SECONDS -lt $TIMEOUT ]; do
      HEALTH=$(docker inspect --format='{{.State.Health.Status}}' picsure-db)
      if [ "$HEALTH" = "healthy" ]; then
          echo "MySQL is up and healthy."
          break
      fi
      echo "Waiting for MySQL to become healthy..."
      sleep 10
  done

  if [ "$HEALTH" != "healthy" ]; then
      echo "MySQL did not become healthy within $TIMEOUT seconds."
      exit 1
  fi

  echo "MYSQL_CONFIG_DIR $MYSQL_CONFIG_DIR"
  echo "DOCKER_CONFIG_DIR $DOCKER_CONFIG_DIR"
  cp "$DOCKER_CONFIG_DIR"/.my.cnf "$MYSQL_CONFIG_DIR"/.my.cnf
  docker cp "$MYSQL_CONFIG_DIR"/.my.cnf picsure-db:/root/.my.cnf

  docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "CREATE DATABASE picsure;"
  docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "CREATE DATABASE auth;"

  AIRFLOW_PASS=$(generate-random)
  sed_inplace s/__AIRFLOW_MYSQL_PASSWORD__/$AIRFLOW_PASS/g "$DOCKER_CONFIG_DIR/flyway/auth/flyway-auth.conf"
  sed_inplace s/__AIRFLOW_MYSQL_PASSWORD__/$AIRFLOW_PASS/g "$DOCKER_CONFIG_DIR/flyway/auth/sql.properties"
  sed_inplace s/__AIRFLOW_MYSQL_PASSWORD__/$AIRFLOW_PASS/g "$DOCKER_CONFIG_DIR/flyway/picsure/flyway-picsure.conf"
  sed_inplace s/__AIRFLOW_MYSQL_PASSWORD__/$AIRFLOW_PASS/g "$DOCKER_CONFIG_DIR/flyway/picsure/sql.properties"
  docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "CREATE USER 'airflow'@'%' IDENTIFIED BY '$AIRFLOW_PASS';";
  docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "GRANT ALL PRIVILEGES ON auth.* TO 'airflow'@'%';FLUSH PRIVILEGES;";
  docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "GRANT ALL PRIVILEGES ON picsure.* TO 'airflow'@'%';FLUSH PRIVILEGES;";

  PICSURE_PASS=$(generate-random)
  OPS_ENV="$DOCKER_CONFIG_DIR/operations/operations.env"
  if [ ! -f "$OPS_ENV" ]; then
    echo "ERROR: operations environment template is missing: $OPS_ENV" >&2
    exit 2
  fi
  if ! grep -q '^SPRING_DATASOURCE_PASSWORD=__PICSURE_MYSQL_PASSWORD__$' "$OPS_ENV"; then
    echo "ERROR: operations database password placeholder is missing from $OPS_ENV" >&2
    exit 2
  fi
  sed_inplace "s|^SPRING_DATASOURCE_PASSWORD=__PICSURE_MYSQL_PASSWORD__$|SPRING_DATASOURCE_PASSWORD=$PICSURE_PASS|" "$OPS_ENV"
  docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "CREATE USER 'picsure'@'%' IDENTIFIED BY '$PICSURE_PASS';";
  docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "GRANT ALL PRIVILEGES ON picsure.* to 'picsure'@'%';FLUSH PRIVILEGES";

  AUTH_PASS=$(generate-random)
  sed_inplace s/__AUTH_MYSQL_PASSWORD__/$AUTH_PASS/g "$DOCKER_CONFIG_DIR/psama/psama.env"
  docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "CREATE USER 'auth'@'%' IDENTIFIED BY '$AUTH_PASS';";
  docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "GRANT ALL PRIVILEGES ON auth.* to 'auth'@'%';FLUSH PRIVILEGES;";

  cd "$PARENT_DIR"
else
  echo "You are already running a docker container named picsure-db. If you want to remove it, do so manually"
  echo "Don't forget to rm the $DOCKER_CONFIG_DIR/picsure-db volume too"

  # The branch above is what normally renders the operations datasource password, so
  # on this path operations.env can still hold the template placeholder - which starts
  # operations-service with a password no MySQL user has.
  OPS_ENV="$DOCKER_CONFIG_DIR/operations/operations.env"
  if [ -f "$OPS_ENV" ] && grep -q '^SPRING_DATASOURCE_PASSWORD=__PICSURE_MYSQL_PASSWORD__$' "$OPS_ENV"; then
    ROOT_PASS=$(sed -n 's/^PICSURE_DB_ROOT_PASS=//p' mysql-docker/.env 2>/dev/null | head -n 1)
    if [ -z "$ROOT_PASS" ]; then
      echo "ERROR: operations.env still holds the database password placeholder, and the" >&2
      echo "picsure-db root password could not be read from mysql-docker/.env." >&2
      echo "Set SPRING_DATASOURCE_PASSWORD to match the picsure MySQL user by hand, or" >&2
      echo "remove the picsure-db container and rerun this script." >&2
      exit 2
    fi
    PICSURE_PASS=$(generate-random)
    docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "CREATE USER IF NOT EXISTS 'picsure'@'%' IDENTIFIED BY '$PICSURE_PASS';";
    docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "ALTER USER 'picsure'@'%' IDENTIFIED BY '$PICSURE_PASS';";
    docker exec -t picsure-db mysql -u root -p$ROOT_PASS -e "GRANT ALL PRIVILEGES ON picsure.* to 'picsure'@'%';FLUSH PRIVILEGES;";
    sed_inplace "s|^SPRING_DATASOURCE_PASSWORD=__PICSURE_MYSQL_PASSWORD__$|SPRING_DATASOURCE_PASSWORD=$PICSURE_PASS|" "$OPS_ENV"
    echo "Rendered the operations-service database password against the existing picsure-db."
  fi
fi
