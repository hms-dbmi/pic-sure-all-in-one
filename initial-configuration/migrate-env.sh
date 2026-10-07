#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOCKER_CONFIG_DIR="${DOCKER_CONFIG_DIR:-/usr/local/docker-config}"
TEMPLATE_DIR="${MIGRATION_TEMPLATE_DIR:-$SCRIPT_DIR/config}"
SUMMARY=""

note() {
  echo "==> $1"
  SUMMARY="${SUMMARY}  - $1
"
}

fail() {
  echo "ERROR: $1" >&2
  exit 2
}

is_placeholder() {
  case "$1" in
    __*__) return 0 ;;
    *) return 1 ;;
  esac
}

real_value() {
  local file=$1
  local key=$2
  local value

  value=$(sed -n "s/^${key}=//p" "$file" 2>/dev/null | tail -n 1 | tr -d '\r')
  [ -n "$value" ] || return 1
  is_placeholder "$value" && return 1
  printf '%s\n' "$value"
}

complete_env() {
  local file=$1
  shift

  [ -f "$file" ] || return 1
  if awk '!/^PICSURE_INTERNAL_TOKEN=/ && /^[^#]*__[A-Z_]+__/ { found = 1 } END { exit !found }' "$file"; then
    return 1
  fi

  local key
  for key in "$@"; do
    real_value "$file" "$key" >/dev/null || return 1
  done
}

shared_value() {
  local key=$1
  shift
  local resolved=""
  local file
  local value

  for file in "$@"; do
    value=$(real_value "$file" "$key") || continue
    if [ -n "$resolved" ] && [ "$resolved" != "$value" ]; then
      fail "$key differs between existing env files; reconcile manually, then rerun"
    fi
    resolved="$value"
  done

  printf '%s\n' "$resolved"
}

file_mode() {
  if stat -c '%a' "$1" >/dev/null 2>&1; then
    stat -c '%a' "$1"
  else
    stat -f '%Lp' "$1"
  fi
}

file_owner() {
  if stat -c '%u:%g' "$1" >/dev/null 2>&1; then
    stat -c '%u:%g' "$1"
  else
    stat -f '%u:%g' "$1"
  fi
}

# mktemp creates files as 0600 and mv keeps that mode, which strips read
# access from files that services read as other users (e.g. bind-mounted
# httpd-vhosts.conf). Restore the target's mode and ownership before the
# rename; fall back to 0644 for brand-new files.
replace_file() {
  local temp_file=$1
  local target=$2

  if [ -f "$target" ]; then
    chmod "$(file_mode "$target")" "$temp_file"
    chown "$(file_owner "$target")" "$temp_file" 2>/dev/null || true
  else
    chmod 644 "$temp_file"
  fi
  mv "$temp_file" "$target"
}

upsert_env() {
  local key=$1
  local value=$2
  local file=$3
  local temp_file
  local existing_count
  local existing_value

  mkdir -p "$(dirname "$file")"
  if [ ! -f "$file" ]; then
    : > "$file"
  fi
  existing_count=$(grep -c "^${key}=" "$file" || true)
  existing_value=$(sed -n "s/^${key}=//p" "$file" | head -n 1)
  if [ "$existing_count" = 1 ] && [ "$existing_value" = "$value" ]; then
    return 0
  fi
  temp_file=$(mktemp "${file}.tmp.XXXXXX")

  MIGRATION_ENV_VALUE="$value" awk -v key="$key" '
    BEGIN { found = 0; value = ENVIRON["MIGRATION_ENV_VALUE"] }
    index($0, key "=") == 1 {
      if (!found) {
        print key "=" value
        found = 1
      }
      next
    }
    { print }
    END {
      if (!found) print key "=" value
    }
  ' "$file" > "$temp_file"
  replace_file "$temp_file" "$file"
}

migrate_legacy_options() {
  if [ -n "${HPDS_OPTS:-}" ]; then
    upsert_env CATALINA_OPTS " $HPDS_OPTS" "$DOCKER_CONFIG_DIR/hpds/hpds.env"
    note "hpds/hpds.env: migrated CATALINA_OPTS"
  fi

  if [ -n "${PSAMA_OPTS:-}" ]; then
    upsert_env JAVA_OPTS "$PSAMA_OPTS" "$DOCKER_CONFIG_DIR/psama/psama.env"
    note "psama/psama.env: migrated JAVA_OPTS"
  fi
}

find_source_xml() {
  local live_xml="$DOCKER_CONFIG_DIR/wildfly/standalone.xml"
  local candidate
  local newest=""

  if [ -f "$live_xml" ]; then
    printf '%s\n' "$live_xml"
    return 0
  fi

  for candidate in "$DOCKER_CONFIG_DIR"/wildfly.retired-*/standalone.xml; do
    [ -f "$candidate" ] || continue
    newest="$candidate"
  done
  printf '%s\n' "$newest"
}

# Decode the five predefined XML entities in a value read from standalone.xml.
# Any other entity reference fails the run: the legacy configuration never
# wrote one, and passing it through would send an encoded value to MySQL.
decode_xml_entities() {
  local label=$1
  local encoded=$2

  printf '%s\n' "$encoded" | awk '
    BEGIN {
      entity["amp"] = "&"; entity["lt"] = "<"; entity["gt"] = ">"
      entity["quot"] = "\""; entity["apos"] = "\047"
    }
    {
      decoded = ""
      rest = $0
      while ((at = index(rest, "&")) > 0) {
        decoded = decoded substr(rest, 1, at - 1)
        rest = substr(rest, at)
        if (!match(rest, /^&[a-z]+;/)) exit 3
        name = substr(rest, 2, RLENGTH - 2)
        if (!(name in entity)) exit 3
        decoded = decoded entity[name]
        rest = substr(rest, RLENGTH + 1)
      }
      print decoded rest
    }
  ' || fail "$label contains an unsupported XML entity; set it explicitly in the service env file and rerun"
}

xml_prop() {
  local source_xml=$1
  local name=$2
  local value

  [ -n "$source_xml" ] || return 0
  value=$(sed -n "s/.*java:global\/${name}\" value=\"\([^\"]*\)\".*/\1/p" "$source_xml" | head -n 1)
  decode_xml_entities "$name" "$value"
}

# Read one field (connection-url, user-name, password) from the PicsureDS
# datasource of the AIO WildFly configuration and decode its XML entities.
xml_mysql_connection_value() {
  local source_xml=$1
  local field=$2
  local value

  value=$(awk -v field="$field" '
    /pool-name="PicsureDS"/ { in_picsure = 1 }
    in_picsure { xml = xml $0 "\n" }
    in_picsure && /<\/datasource>/ { exit }
    END {
      start = "<" field ">"
      finish = "</" field ">"
      begin = index(xml, start)
      if (!begin) exit
      xml = substr(xml, begin + length(start))
      end = index(xml, finish)
      if (!end) exit
      value = substr(xml, 1, end - 1)
      sub(/^[[:space:]]+/, "", value)
      sub(/[[:space:]]+$/, "", value)
      print value
    }
  ' "$source_xml")
  decode_xml_entities "PicsureDS $field" "$value"
}

# Resolve one Operations datasource setting into the variable named by key and
# record where it came from. An explicit operations.env value wins so a repair
# never undoes an operator's change; otherwise the PicsureDS field is read from
# WildFly; without any WildFly configuration the service default is written so
# the setting is explicit once the migration has run.
resolve_database_setting() {
  local operations_env=$1
  local key=$2
  local source_xml=$3
  local field=$4
  local service_default=$5
  local value

  if value=$(real_value "$operations_env" "$key"); then
    note "$key: reused from existing operations.env"
  elif [ -n "$source_xml" ]; then
    value=$(xml_mysql_connection_value "$source_xml" "$field") || exit $?
    valid_harvested_value "$value" || \
      fail "PicsureDS $field is missing or unresolved in the WildFly configuration"
    note "$key: harvested from WildFly configuration"
  else
    value=$service_default
    note "$key: set to the operations service default; no WildFly configuration found"
  fi

  if printf '%s' "$value" | grep -Eq '__[A-Z_]+__'; then
    fail "$key contains an unresolved template placeholder"
  fi
  case "$value" in
    *'${'*|*$'\n'*|*$'\r'*) fail "$key contains an unresolved expression or newline" ;;
  esac
  printf -v "$key" '%s' "$value"
}

valid_harvested_value() {
  local value=$1
  [ -n "$value" ] && ! is_placeholder "$value"
}

validate_substitution_value() {
  local name=$1
  local value=$2

  [ -n "$value" ] || fail "$name resolved to an empty value"
  is_placeholder "$value" && fail "$name resolved to an unsubstituted placeholder"
  case "$value" in
    *'|'*|*'&'*|*'\'*)
      fail "$name contains a character that is unsafe for environment-template substitution"
      ;;
  esac
}

# Print a backup path for the given file that does not exist yet, stamped with
# the current time so every run keeps its own copy beside any earlier backup.
unused_backup_path() {
  local file=$1
  local stamp
  local candidate
  local sequence=1

  stamp=$(date +%Y%m%d%H%M%S)
  candidate="${file}.pre-migration.${stamp}"
  while [ -e "$candidate" ]; do
    sequence=$((sequence + 1))
    candidate="${file}.pre-migration.${stamp}.${sequence}"
  done
  printf '%s\n' "$candidate"
}

install_env() {
  local subdirectory=$1
  local filename=$2
  shift 2
  local destination="$DOCKER_CONFIG_DIR/$subdirectory/$filename"
  local template="$TEMPLATE_DIR/$subdirectory/$filename"
  local backup
  local temp_file

  if complete_env "$destination" "$@"; then
    note "$subdirectory/$filename: already complete; left untouched"
    return 0
  fi

  [ -f "$template" ] || fail "migration template is missing: $template"
  mkdir -p "$(dirname "$destination")"
  if [ -f "$destination" ]; then
    backup=$(unused_backup_path "$destination")
    cp -p "$destination" "$backup"
    note "$subdirectory/$filename: backed up incomplete file to $(basename "$backup")"
  fi

  temp_file=$(mktemp "${destination}.migration.XXXXXX")
  sed \
    -e "s|__TOKEN_INTROSPECTION_TOKEN__|$TOKEN_INTROSPECTION_TOKEN|g" \
    -e "s|__LOGGING_API_KEY__|$LOGGING_API_KEY|g" \
    -e "s|__PICSURE_APPLICATION_TOKEN__|$PICSURE_APPLICATION_TOKEN|g" \
    -e "s|__QUERY_SERVICE_INTERNAL_TOKEN__|$QUERY_SERVICE_INTERNAL_TOKEN|g" \
    -e "s|__MCP_SERVICE_TOKEN__|$MCP_SERVICE_TOKEN|g" \
    -e "s|__AI_SERVICE_TOKEN__|$AI_SERVICE_TOKEN|g" \
    -e "s|__PICSURE_MYSQL_PASSWORD__|$PICSURE_MYSQL_PASSWORD|g" \
    -e "s|__AGGREGATE_OBFUSCATION_SALT__|$AGGREGATE_OBFUSCATION_SALT|g" \
    -e '/^PICSURE_INTERNAL_TOKEN=__PICSURE_INTERNAL_TOKEN__$/d' \
    "$template" > "$temp_file"
  replace_file "$temp_file" "$destination"
  complete_env "$destination" "$@" || fail "$subdirectory/$filename is incomplete after migration"
  note "$subdirectory/$filename: installed from current template"
}

migrate_gateway_open_access() {
  local gateway_env=$1
  local psama_env="$DOCKER_CONFIG_DIR/psama/psama.env"
  local open_access=false

  [ -f "$gateway_env" ] || return 0
  if [ -f "$psama_env" ]; then
    open_access=$(sed -n 's/^OPEN_IDP_PROVIDER_IS_ENABLED=//p' "$psama_env" | head -n 1)
  fi
  case "$open_access" in
    true|false) ;;
    *) open_access=false ;;
  esac

  upsert_env GATEWAY_OPEN_ACCESS_ENABLED "$open_access" "$gateway_env"
  note "gateway/gateway.env: open access set to $open_access to match psama.env"
}

# Add the MCP service settings to gateway.env and keep its token in step with
# mcp.env. An existing file is updated key by key so operator edits survive;
# mcp.env is installed from the template only when it does not exist yet.
# Expects MCP_SERVICE_TOKEN to be resolved already.
migrate_mcp_envs() {
  local gateway_env=$1
  local mcp_env=$2
  shift 2
  local mcp_service_url

  mcp_service_url=$(real_value "$gateway_env" MCP_SERVICE_URL) || mcp_service_url=http://pic-sure-mcp:8080
  upsert_env MCP_SERVICE_URL "$mcp_service_url" "$gateway_env"
  upsert_env MCP_SERVICE_TOKEN "$MCP_SERVICE_TOKEN" "$gateway_env"
  note "gateway/gateway.env: MCP service URL and token synchronized"

  if [ -f "$mcp_env" ]; then
    upsert_env MCP_SERVICE_TOKEN "$MCP_SERVICE_TOKEN" "$mcp_env"
    note "mcp/mcp.env: MCP service token synchronized"
    complete_env "$mcp_env" "$@" || \
      fail "mcp/mcp.env needs a real value for each of $* and no template placeholders; set them and rerun"
  else
    install_env mcp mcp.env "$@"
  fi
}

# Keep AI_SERVICE_TOKEN in step between gateway.env and ai-service.env. The gateway
# checks it on pic-sure-ai-service's /mcp calls; the AI service sends it. An env file
# that exists is updated key by key so operator edits survive; ai-service.env is
# optional, since not every site runs the assistant.
# Expects AI_SERVICE_TOKEN to be resolved already.
migrate_ai_service_token() {
  local gateway_env=$1
  local ai_env=$2

  upsert_env AI_SERVICE_TOKEN "$AI_SERVICE_TOKEN" "$gateway_env"
  note "gateway/gateway.env: AI service token synchronized"
  if [ -f "$ai_env" ]; then
    upsert_env AI_SERVICE_TOKEN "$AI_SERVICE_TOKEN" "$ai_env"
    note "ai-service/ai-service.env: AI service token synchronized"
  fi
}

# Seed the AI Assistant tab from mcp.env. VITE_MCP_URL always mirrors
# MCP_ADAPTER_BASE_URL so the two never drift; VITE_MCP_CONNECT is added only when
# absent so an operator's false survives. The frontend reads both at build time.
migrate_httpd_mcp_flags() {
  local httpd_env="$DOCKER_CONFIG_DIR/httpd/httpd.env"
  local mcp_env="$DOCKER_CONFIG_DIR/mcp/mcp.env"
  local base_url

  [ -f "$httpd_env" ] || return 0
  base_url=$(real_value "$mcp_env" MCP_ADAPTER_BASE_URL) || return 0

  upsert_env VITE_MCP_URL "${base_url%/}/picsure/mcp" "$httpd_env"
  if ! grep -q '^VITE_MCP_CONNECT=' "$httpd_env"; then
    upsert_env VITE_MCP_CONNECT true "$httpd_env"
  fi
  note "httpd/httpd.env: AI Assistant tab points at ${base_url%/}/picsure/mcp; takes effect at the next frontend build"
}

migrate_service_envs() {
  local gateway_env="$DOCKER_CONFIG_DIR/gateway/gateway.env"
  local operations_env="$DOCKER_CONFIG_DIR/operations/operations.env"
  local query_env="$DOCKER_CONFIG_DIR/query/query.env"
  local logging_env="$DOCKER_CONFIG_DIR/logging/logging.env"
  local mcp_env="$DOCKER_CONFIG_DIR/mcp/mcp.env"
  local ai_env="$DOCKER_CONFIG_DIR/ai-service/ai-service.env"
  local gateway_keys="TOKEN_INTROSPECTION_TOKEN LOGGING_API_KEY PICSURE_APPLICATION_TOKEN QUERY_SERVICE_INTERNAL_TOKEN"
  local operations_keys="SPRING_DATASOURCE_PASSWORD QUERY_SERVICE_INTERNAL_TOKEN PICSURE_APPLICATION_TOKEN LOGGING_API_KEY LOGGING_SERVICE_URL"
  local query_keys="QUERY_SERVICE_INTERNAL_TOKEN AGGREGATE_OBFUSCATION_SALT PICSURE_APPLICATION_TOKEN"
  local mcp_keys="PICSURE_GATEWAY_URL MCP_SERVICE_TOKEN MCP_ADAPTER_BASE_URL"
  local source_xml
  local harvested_value
  local need_install=false

  source_xml=$(find_source_xml)

  resolve_database_setting "$operations_env" SPRING_DATASOURCE_URL "$source_xml" connection-url \
    'jdbc:mysql://picsure-db:3306/picsure?useUnicode=true&characterEncoding=UTF-8&autoReconnect=true&autoReconnectForPools=true&serverTimezone=UTC'
  resolve_database_setting "$operations_env" SPRING_DATASOURCE_USERNAME "$source_xml" user-name picsure
  case "$SPRING_DATASOURCE_URL" in
    jdbc:mysql*://?*) ;;
    *) fail "SPRING_DATASOURCE_URL must be a resolved MySQL JDBC URL" ;;
  esac

  QUERY_SERVICE_INTERNAL_TOKEN=$(shared_value QUERY_SERVICE_INTERNAL_TOKEN \
    "$gateway_env" "$operations_env" "$query_env")
  PICSURE_APPLICATION_TOKEN=$(shared_value PICSURE_APPLICATION_TOKEN \
    "$gateway_env" "$operations_env" "$query_env")
  LOGGING_API_KEY=$(shared_value LOGGING_API_KEY "$gateway_env" "$operations_env" "$logging_env")
  MCP_SERVICE_TOKEN=$(shared_value MCP_SERVICE_TOKEN "$gateway_env" "$mcp_env")
  if [ -z "$MCP_SERVICE_TOKEN" ]; then
    MCP_SERVICE_TOKEN=$(openssl rand -hex 32)
    note "MCP_SERVICE_TOKEN: generated"
  else
    note "MCP_SERVICE_TOKEN: reused from existing env files"
  fi
  validate_substitution_value MCP_SERVICE_TOKEN "$MCP_SERVICE_TOKEN"

  AI_SERVICE_TOKEN=$(shared_value AI_SERVICE_TOKEN "$gateway_env" "$ai_env")
  if [ -z "$AI_SERVICE_TOKEN" ]; then
    AI_SERVICE_TOKEN=$(openssl rand -hex 32)
    note "AI_SERVICE_TOKEN: generated"
  else
    note "AI_SERVICE_TOKEN: reused from existing env files"
  fi
  validate_substitution_value AI_SERVICE_TOKEN "$AI_SERVICE_TOKEN"

  # shellcheck disable=SC2086
  complete_env "$gateway_env" $gateway_keys || need_install=true
  # shellcheck disable=SC2086
  complete_env "$operations_env" $operations_keys || need_install=true
  # shellcheck disable=SC2086
  complete_env "$query_env" $query_keys || need_install=true

  TOKEN_INTROSPECTION_TOKEN=""
  PICSURE_MYSQL_PASSWORD=""
  AGGREGATE_OBFUSCATION_SALT=""

  if [ "$need_install" = true ]; then
    if TOKEN_INTROSPECTION_TOKEN=$(real_value "$gateway_env" TOKEN_INTROSPECTION_TOKEN); then
      note "TOKEN_INTROSPECTION_TOKEN: reused from existing gateway.env"
    else
      [ -n "$source_xml" ] || fail "required migration values are missing and no WildFly standalone.xml was found"
      harvested_value=$(xml_prop "$source_xml" token_introspection_token)
      valid_harvested_value "$harvested_value" || \
        fail "token_introspection_token is missing or unresolved in the WildFly configuration"
      TOKEN_INTROSPECTION_TOKEN="$harvested_value"
      note "TOKEN_INTROSPECTION_TOKEN: harvested from WildFly configuration"
    fi

    if PICSURE_MYSQL_PASSWORD=$(real_value "$operations_env" SPRING_DATASOURCE_PASSWORD); then
      note "PIC-SURE database password: reused from existing operations.env"
    else
      [ -n "$source_xml" ] || fail "required migration values are missing and no WildFly standalone.xml was found"
      harvested_value=$(xml_mysql_connection_value "$source_xml" password) || exit $?
      valid_harvested_value "$harvested_value" || \
        fail "PicsureDS password is missing or unresolved in the WildFly configuration"
      PICSURE_MYSQL_PASSWORD="$harvested_value"
      note "PIC-SURE database password: harvested from WildFly configuration"
    fi

    if [ -z "$QUERY_SERVICE_INTERNAL_TOKEN" ]; then
      QUERY_SERVICE_INTERNAL_TOKEN=$(openssl rand -hex 32)
      note "QUERY_SERVICE_INTERNAL_TOKEN: generated"
    else
      note "QUERY_SERVICE_INTERNAL_TOKEN: reused from existing env files"
    fi

    if [ -z "$PICSURE_APPLICATION_TOKEN" ]; then
      PICSURE_APPLICATION_TOKEN=$(openssl rand -hex 32)
      note "PICSURE_APPLICATION_TOKEN: generated"
    else
      note "PICSURE_APPLICATION_TOKEN: reused from existing env files"
    fi

    if AGGREGATE_OBFUSCATION_SALT=$(real_value "$query_env" AGGREGATE_OBFUSCATION_SALT); then
      note "AGGREGATE_OBFUSCATION_SALT: reused from existing query.env"
    else
      AGGREGATE_OBFUSCATION_SALT=$(openssl rand -hex 16)
      note "AGGREGATE_OBFUSCATION_SALT: generated"
    fi
  fi

  if [ -z "$LOGGING_API_KEY" ]; then
    harvested_value=$(xml_prop "$source_xml" logging_api_key)
    if valid_harvested_value "$harvested_value"; then
      LOGGING_API_KEY="$harvested_value"
      note "LOGGING_API_KEY: harvested from WildFly configuration"
    else
      LOGGING_API_KEY=$(openssl rand -hex 32)
      note "LOGGING_API_KEY: generated because no configured key was found"
    fi
  else
    note "LOGGING_API_KEY: reused from existing env files"
  fi

  if [ "$need_install" = true ]; then
    validate_substitution_value TOKEN_INTROSPECTION_TOKEN "$TOKEN_INTROSPECTION_TOKEN"
    validate_substitution_value PICSURE_MYSQL_PASSWORD "$PICSURE_MYSQL_PASSWORD"
    validate_substitution_value LOGGING_API_KEY "$LOGGING_API_KEY"
    validate_substitution_value QUERY_SERVICE_INTERNAL_TOKEN "$QUERY_SERVICE_INTERNAL_TOKEN"
    validate_substitution_value PICSURE_APPLICATION_TOKEN "$PICSURE_APPLICATION_TOKEN"
    validate_substitution_value AGGREGATE_OBFUSCATION_SALT "$AGGREGATE_OBFUSCATION_SALT"

    # shellcheck disable=SC2086
    install_env gateway gateway.env $gateway_keys
    # shellcheck disable=SC2086
    install_env operations operations.env $operations_keys
    # shellcheck disable=SC2086
    install_env query query.env $query_keys
  else
    note "gateway/operations/query env files are already complete"
  fi

  # shellcheck disable=SC2086
  migrate_mcp_envs "$gateway_env" "$mcp_env" $mcp_keys
  migrate_ai_service_token "$gateway_env" "$ai_env"

  upsert_env SPRING_DATASOURCE_URL "$SPRING_DATASOURCE_URL" "$operations_env"
  upsert_env SPRING_DATASOURCE_USERNAME "$SPRING_DATASOURCE_USERNAME" "$operations_env"

  migrate_gateway_open_access "$gateway_env"

  if [ -f "$logging_env" ]; then
    upsert_env LOGGING_API_KEY "$LOGGING_API_KEY" "$logging_env"
    note "logging/logging.env: logging key synchronized"
  fi
  upsert_env LOGGING_SERVICE_URL http://pic-sure-logging "$operations_env"
  note "operations/operations.env: logging URL synchronized"
}

migrate_actuator_exposure() {
  local relative_path
  local env_file

  for relative_path in \
    psama/psama.env \
    hpds/hpds.env \
    dictionary/dictionary.env \
    visualization/visualization.env \
    logging/logging.env; do
    env_file="$DOCKER_CONFIG_DIR/$relative_path"
    if [ ! -f "$env_file" ]; then
      note "$relative_path: not present; actuator migration skipped"
    elif grep -q '^PICSURE_ACTUATOR_EXPOSURE=' "$env_file"; then
      note "$relative_path: actuator exposure already configured"
    else
      upsert_env PICSURE_ACTUATOR_EXPOSURE health "$env_file"
      note "$relative_path: actuator health exposure added"
    fi
  done
}

migrate_hpds_dictionary_url() {
  local hpds_env="$DOCKER_CONFIG_DIR/hpds/hpds.env"

  if [ ! -f "$hpds_env" ]; then
    note "hpds/hpds.env: not present; dictionary URL migration skipped"
  elif real_value "$hpds_env" DICTIONARY_URL >/dev/null; then
    note "hpds/hpds.env: dictionary URL already configured"
  else
    upsert_env DICTIONARY_URL http://dictionary-api "$hpds_env"
    note "hpds/hpds.env: dictionary URL added"
  fi
}

migrate_internal_token() {
  local relative_path
  local env_file
  local token=""
  local value=""
  local holders=""
  local mismatch=false
  local present=""

  for relative_path in \
    hpds/hpds.env \
    dictionary/dictionary.env \
    query/query.env \
    visualization/visualization.env; do
    if [ -f "$DOCKER_CONFIG_DIR/$relative_path" ]; then
      present="$present $relative_path"
    fi
  done

  if [ -z "$present" ]; then
    note "PICSURE_INTERNAL_TOKEN: no hpds, dictionary, query or visualization env file present; skipped"
    return 0
  fi

  for relative_path in $present; do
    value=$(real_value "$DOCKER_CONFIG_DIR/$relative_path" PICSURE_INTERNAL_TOKEN) || continue
    holders="$holders $relative_path"
    if [ -z "$token" ]; then
      token=$value
    elif [ "$value" != "$token" ]; then
      mismatch=true
    fi
  done
  value=""

  if [ "$mismatch" = true ]; then
    token=$(openssl rand -hex 32)
    note "PICSURE_INTERNAL_TOKEN: differed among the env files that hold one:$holders; generated a new one"
  elif [ -z "$token" ]; then
    token=$(openssl rand -hex 32)
    note "PICSURE_INTERNAL_TOKEN: generated"
  else
    note "PICSURE_INTERNAL_TOKEN: reused from existing env files"
  fi

  for relative_path in $present; do
    env_file="$DOCKER_CONFIG_DIR/$relative_path"
    upsert_env PICSURE_INTERNAL_TOKEN "$token" "$env_file"
    note "$relative_path: internal token synchronized"
  done
}

migrate_httpd_routes() {
  local httpd_dir="$DOCKER_CONFIG_DIR/httpd"
  local config_file
  local temp_file
  local changed=false

  if [ ! -d "$httpd_dir" ]; then
    note "httpd: configuration directory not present; route migration skipped"
    return 0
  fi

  while IFS= read -r config_file; do
    if grep -q 'http://wildfly:8080/pic-sure-api-2/PICSURE/' "$config_file"; then
      temp_file=$(mktemp "${config_file}.migration.XXXXXX")
      sed 's|http://wildfly:8080/pic-sure-api-2/PICSURE/|http://gateway:8080/|g' \
        "$config_file" > "$temp_file"
      replace_file "$temp_file" "$config_file"
      note "httpd/$(basename "$config_file"): prepared gateway routing for the next restart"
      changed=true
    fi
  done < <(find "$httpd_dir" -type f -name '*.conf' -print | sort)

  # Repair configs that a previous run of this script left owner-only
  # (mktemp+mv made them 0600); httpd reads them as a different user.
  while IFS= read -r config_file; do
    chmod 644 "$config_file"
    note "httpd/$(basename "$config_file"): restored world-readable permissions"
    changed=true
  done < <(find "$httpd_dir" -type f -name '*.conf' ! -perm -004 -print | sort)

  if find "$httpd_dir" -type f -name '*.conf' -exec grep -l 'wildfly:8080' {} + 2>/dev/null | grep -q .; then
    fail "unrecognized WildFly references remain in active HTTPD *.conf files"
  fi

  if [ "$changed" = false ]; then
    note "httpd: active configuration already routes away from WildFly"
  fi
}

migrate_email_templates() {
  local source_dir="$DOCKER_CONFIG_DIR/wildfly/emailTemplates"
  local destination_dir="$DOCKER_CONFIG_DIR/psama/emailTemplates"

  if [ ! -d "$source_dir" ] || ! find "$source_dir" -mindepth 1 -maxdepth 1 -print | grep -q .; then
    note "emailTemplates: no legacy WildFly templates to copy"
    return 0
  fi

  if [ -d "$destination_dir" ] && find "$destination_dir" -mindepth 1 -maxdepth 1 -print | grep -q .; then
    note "emailTemplates: PSAMA destination already populated; left untouched"
    return 0
  fi

  mkdir -p "$destination_dir"
  cp -R "$source_dir/." "$destination_dir/"
  note "emailTemplates: copied legacy WildFly templates to PSAMA; source retained"
}

[ -d "$DOCKER_CONFIG_DIR" ] || fail "DOCKER_CONFIG_DIR '$DOCKER_CONFIG_DIR' is not a directory"
[ -d "$TEMPLATE_DIR" ] || fail "migration template directory '$TEMPLATE_DIR' is not a directory"

migrate_legacy_options
migrate_service_envs
migrate_httpd_mcp_flags
migrate_actuator_exposure
migrate_hpds_dictionary_url
migrate_httpd_routes
migrate_email_templates
migrate_internal_token

echo ""
echo "================ migration summary ================"
if [ -n "$SUMMARY" ]; then
  printf '%s' "$SUMMARY"
else
  echo "  - No applicable environment changes"
fi
echo "==================================================="
echo "Next: run 'PIC-SURE Database Migrations', then 'PIC-SURE Pipeline' to perform the restart cutover."
