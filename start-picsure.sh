#!/usr/bin/env bash

# A note to developers: if you use /usr/local/docker-config to refer to a place on the host file system
# 99 times out of 100 you are WRONG and you have just made a bug. Please:
# - Consider using $DOCKER_CONFIG_DIR instead
# - Challenge your own understanding of where files are located in docker and on the host file system and
# how that does or doesn't change the commands you run when inside Jenkins

DOCKER_CONFIG_DIR="${DOCKER_CONFIG_DIR:-/usr/local/docker-config}"
# Use this for file system checks. Use DOCKER_CONFIG_DIR for docker commands.
# Except for --env_file commands, which refer to the current file system, not the root fs
CURRENT_FS_DOCKER_CONFIG_DIR="${CURRENT_FS_DOCKER_CONFIG_DIR:-$DOCKER_CONFIG_DIR}"

if [ -f "$CURRENT_FS_DOCKER_CONFIG_DIR/setProxy.sh" ]; then
   . $CURRENT_FS_DOCKER_CONFIG_DIR/setProxy.sh
fi

# Optional services
[[ -d "$CURRENT_FS_DOCKER_CONFIG_DIR/hpds" ]] && INCLUDE_HPDS=true || INCLUDE_HPDS=false
echo "INCLUDE_HPDS=$INCLUDE_HPDS"
[[ -d "$CURRENT_FS_DOCKER_CONFIG_DIR/dictionary" ]] && INCLUDE_DICTIONARY=true || INCLUDE_DICTIONARY=false
echo "INCLUDE_DICTIONARY=$INCLUDE_DICTIONARY"
[[ -d "$CURRENT_FS_DOCKER_CONFIG_DIR/dictionary/dump" ]] && INCLUDE_AGG_DICT=true || INCLUDE_AGG_DICT=false
echo "INCLUDE_AGG_DICT=$INCLUDE_AGG_DICT"
[[ -d "$CURRENT_FS_DOCKER_CONFIG_DIR/passthru" ]] && INCLUDE_PASSTHRU=true || INCLUDE_PASSTHRU=false
echo "INCLUDE_PASSTHRU=$INCLUDE_PASSTHRU"
[[ -d "$CURRENT_FS_DOCKER_CONFIG_DIR/logging" ]] && INCLUDE_LOGGING=true || INCLUDE_LOGGING=false
echo "INCLUDE_LOGGING=$INCLUDE_LOGGING"
[[ -d "$CURRENT_FS_DOCKER_CONFIG_DIR/visualization" ]] && INCLUDE_VISUALIZATION=true || INCLUDE_VISUALIZATION=false
echo "INCLUDE_VISUALIZATION=$INCLUDE_VISUALIZATION"
[[ -d "$CURRENT_FS_DOCKER_CONFIG_DIR/gateway" ]] && INCLUDE_GATEWAY=true || INCLUDE_GATEWAY=false
echo "INCLUDE_GATEWAY=$INCLUDE_GATEWAY"
[[ -d "$CURRENT_FS_DOCKER_CONFIG_DIR/operations" ]] && INCLUDE_OPERATIONS=true || INCLUDE_OPERATIONS=false
echo "INCLUDE_OPERATIONS=$INCLUDE_OPERATIONS"
[[ -d "$CURRENT_FS_DOCKER_CONFIG_DIR/query" ]] && INCLUDE_QUERY=true || INCLUDE_QUERY=false
echo "INCLUDE_QUERY=$INCLUDE_QUERY"
[[ -f "$CURRENT_FS_DOCKER_CONFIG_DIR/mcp/mcp.env" ]] && INCLUDE_MCP=true || INCLUDE_MCP=false
echo "INCLUDE_MCP=$INCLUDE_MCP"
[[ -f "$CURRENT_FS_DOCKER_CONFIG_DIR/ai-service/ai-service.env" ]] && INCLUDE_AISERVICE=true || INCLUDE_AISERVICE=false
echo "INCLUDE_AISERVICE=$INCLUDE_AISERVICE"

# Docker Volumes
export PICSURE_BANNER_VOLUME="-v $DOCKER_CONFIG_DIR/httpd/banner_config.json:/usr/local/apache2/htdocs/picsureui/settings/banner_config.json"
export PSAMA_TRUSTSTORE_VOLUME="-v $DOCKER_CONFIG_DIR/psama/application.truststore:/usr/local/tomcat/conf/application.truststore"
if [ -f $DOCKER_CONFIG_DIR/httpd/custom_httpd_volumes ]; then
	export CUSTOM_HTTPD_VOLUMES=`cat $DOCKER_CONFIG_DIR/httpd/custom_httpd_volumes`
fi

# Optional: local AWS credentials for the AI service. Set AI_AWS_DIR to the HOST path of an .aws directory
# (docker resolves it on the host, like DOCKER_CONFIG_DIR). It is mounted read-write (SSO refreshes its token
# cache) at /home/app/.aws; put HOME=/home/app and AWS_PROFILE=<profile> in ai-service.env.
# Leave it unset on EC2, where the instance profile is used.
AI_AWS_VOLUME="${AI_AWS_DIR:+-v $AI_AWS_DIR:/home/app/.aws}"

# Debug Ports
echo "This script sets debug ports if you set specific variables"
echo "Example: if you set HPDS_DEBUG_PORT=5005, it will expose 5005 on the hpds container"
echo "You will still have to manually edit the corrosponding .env file"
echo "So that Java knows to support remote debugging"
echo "Looking for ports in the following vars:"
echo "  HPDS_DEBUG_PORT, PSAMA_DEBUG_PORT, DICTIONARY_DEBUG_PORT"
echo "  AGGREGATE_DEBUG_PORT, PASSTHRU_DEBUG_PORT"
HPDS_DEBUG="${HPDS_DEBUG_PORT:+-p $HPDS_DEBUG_PORT:$HPDS_DEBUG_PORT }"
PSAMA_DEBUG="${PSAMA_DEBUG_PORT:+-p $PSAMA_DEBUG_PORT:$PSAMA_DEBUG_PORT }"
DICTIONARY_DEBUG="${DICTIONARY_DEBUG_PORT:+-p $DICTIONARY_DEBUG_PORT:$DICTIONARY_DEBUG_PORT }"
AGGREGATE_DEBUG="${AGGREGATE_DEBUG_PORT:+-p $AGGREGATE_DEBUG_PORT:$AGGREGATE_DEBUG_PORT }"
PASSTHRU_DEBUG="${PASSTHRU_DEBUG_PORT:+-p $PASSTHRU_DEBUG_PORT:$PASSTHRU_DEBUG_PORT }"


# Docker networks
# External network. Can talk to the internet
docker network inspect picsure >/dev/null 2>&1 || docker network create picsure
# Internal networks. Cannot talk to the internet
docker network inspect dictionary >/dev/null 2>&1 || docker network create --internal dictionary
docker network inspect hpds >/dev/null 2>&1 || docker network create --internal hpds


# Start Commands

# When logging is enabled, every Java service that uses pic-sure-logging-client
# (hpds, psama, dictionary-api) gets LOGGING_API_KEY and
# LOGGING_SERVICE_URL injected as individual -e flags sourced from logging.env.
# We deliberately do NOT pass logging.env as a second --env-file to those
# containers because it also contains PSL-only config (PORT, ENVIRONMENT, etc.)
# whose names collide with other frameworks (e.g. Spring Boot reads PORT).
# pic-sure-logging itself still gets the full file via --env-file.
if $INCLUDE_LOGGING; then
  set -a
  . "$CURRENT_FS_DOCKER_CONFIG_DIR/logging/logging.env"
  set +a
  LOGGING_ENVS="-e LOGGING_API_KEY=$LOGGING_API_KEY -e LOGGING_SERVICE_URL=$LOGGING_SERVICE_URL"
  if [[ -z "${LOGGING_API_KEY:-}" ]]; then
    echo "WARNING: Logging is enabled but LOGGING_API_KEY is empty in logging.env"
  fi
  if [[ -z "${LOGGING_SERVICE_URL:-}" ]]; then
    echo "WARNING: Logging is enabled but LOGGING_SERVICE_URL is empty in logging.env"
  fi
  docker stop pic-sure-logging && docker rm pic-sure-logging
  docker run --name=pic-sure-logging --restart always \
    --network=picsure \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/logging/logging.env \
    -v $DOCKER_CONFIG_DIR/log/logging-docker-logs/:/app/logs \
    -d hms-dbmi/pic-sure-logging:LATEST \
    || exit 2
else
  LOGGING_ENVS=""
  echo "Logging disabled (no $DOCKER_CONFIG_DIR/logging/ directory)"
fi


if $INCLUDE_HPDS; then
  docker stop hpds && docker rm hpds
  docker run --name=hpds --restart always --network=picsure --network=hpds \
    -v $DOCKER_CONFIG_DIR/hpds:/opt/local/hpds \
    -v $DOCKER_CONFIG_DIR/hpds/all:/opt/local/hpds/all \
    -v "$DOCKER_CONFIG_DIR"/log/hpds-logs/:/var/log/ \
    -v $DOCKER_CONFIG_DIR/hpds_csv/:/usr/local/docker-config/hpds_csv/ \
    $HPDS_DEBUG \
    -v $DOCKER_CONFIG_DIR/aws_uploads/:/gic_query_results/ \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/hpds/hpds.env \
    $LOGGING_ENVS \
    -d hms-dbmi/pic-sure-hpds:LATEST \
    || exit 2
fi

docker stop httpd && docker rm httpd
docker run --name=httpd --restart always --network=picsure \
    -v "$DOCKER_CONFIG_DIR"/log/httpd-docker-logs/:/app/logs/ \
    -v $DOCKER_CONFIG_DIR/httpd/cert:/usr/local/apache2/cert/ \
    -v $DOCKER_CONFIG_DIR/httpd/httpd-vhosts.conf:/usr/local/apache2/conf/extra/httpd-vhosts.conf \
    $CUSTOM_HTTPD_VOLUMES \
    -p 443:443 \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/httpd/httpd.env \
    $LOGGING_ENVS \
    -d hms-dbmi/pic-sure-frontend:LATEST \
    || exit 2
docker restart httpd

docker stop psama && docker rm psama
docker run --name=psama --restart always \
  --network=picsure \
  --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/psama/psama.env \
  $LOGGING_ENVS \
  -v $DOCKER_CONFIG_DIR/log/psama-docker-logs/:/var/log/ \
  $PSAMA_DEBUG \
  $PSAMA_TRUSTSTORE_VOLUME \
  -d hms-dbmi/psama:LATEST \
  || exit 2


# WildFly is no longer part of the all-in-one (the rewrite's gateway + services replaced it).
# Remove a leftover container from an older deployment so it cannot keep serving legacy paths.
docker stop wildfly 2>/dev/null; docker rm wildfly 2>/dev/null || true

if $INCLUDE_OPERATIONS; then
  docker stop pic-sure-operations-service && docker rm pic-sure-operations-service
  docker run --name=pic-sure-operations-service --restart always --network=picsure \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/operations/operations.env \
    -d hms-dbmi/pic-sure-operations-service:LATEST \
    || exit 2
fi

if $INCLUDE_QUERY; then
  docker stop pic-sure-hpds-query-service && docker rm pic-sure-hpds-query-service
  docker run --name=pic-sure-hpds-query-service --restart always --network=picsure \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/query/query.env \
    -d hms-dbmi/pic-sure-hpds-query-service:LATEST \
    || exit 2
fi

if $INCLUDE_GATEWAY; then
  docker stop gateway && docker rm gateway
  docker run --name=gateway --restart always --network=picsure \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/gateway/gateway.env \
    -d hms-dbmi/pic-sure-gateway:LATEST \
    || exit 2
fi

if $INCLUDE_DICTIONARY; then
  docker start dictionary-db
  docker stop dictionary-api && docker rm dictionary-api
  docker run --name dictionary-api --restart always \
   --network=picsure --network=dictionary \
   $DICTIONARY_DEBUG \
    -v $DOCKER_CONFIG_DIR/log/dictionary-docker-logs/:/var/log/ \
   --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/dictionary/dictionary.env \
   $LOGGING_ENVS \
   -d avillach/dictionary-api:latest \
   || exit 2
fi

if $INCLUDE_AGG_DICT; then
  docker stop dictionary-dump && docker rm dictionary-dump
  docker run --name dictionary-dump --restart always \
    --network=dictionary \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/dictionary/dictionary.env \
    $AGGREGATE_DEBUG \
    -v $DOCKER_CONFIG_DIR/log/agg-dict-docker-logs/:/var/log/ \
    -v $DOCKER_CONFIG_DIR/dictionary/dump/application.properties:/application.properties \
    -d avillach/dictionary-dump:latest \
   || exit 2
fi

if $INCLUDE_PASSTHRU; then
  docker stop passthru && docker rm passthru
  docker run --restart always --name passthru --network picsure --network dictionary \
    -v $DOCKER_CONFIG_DIR/passthru/application.properties:/application.properties \
    -v $DOCKER_CONFIG_DIR/log/passthru-docker-logs/:/var/log/ \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/passthru/passthru.env \
    $PASSTHRU_DEBUG \
    -d hms-dbmi/pic-sure-passthru:LATEST \
    || exit 2
fi

if $INCLUDE_VISUALIZATION; then
  docker stop visualization && docker rm visualization
  docker run --restart always --name visualization --network picsure \
    -v $DOCKER_CONFIG_DIR/log/visualization-docker-logs/:/var/log/ \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/visualization/visualization.env \
    $LOGGING_ENVS \
    -d hms-dbmi/pic-sure-visualization:LATEST \
    || exit 2
fi

if $INCLUDE_MCP && ! docker image inspect hms-dbmi/pic-sure-mcp:LATEST >/dev/null 2>&1; then
  echo "MCP is configured but the hms-dbmi/pic-sure-mcp:LATEST image has not been built; pic-sure-mcp not started. Running PIC-SURE Pipeline builds the image"
elif $INCLUDE_MCP; then
  docker stop pic-sure-mcp && docker rm pic-sure-mcp
  docker run --name=pic-sure-mcp --restart always --network=picsure \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/mcp/mcp.env \
    $LOGGING_ENVS \
    -d hms-dbmi/pic-sure-mcp:LATEST \
    || exit 2
fi

if $INCLUDE_AISERVICE && ! docker image inspect hms-dbmi/pic-sure-ai-service:LATEST >/dev/null 2>&1; then
  echo "AI service is configured but the hms-dbmi/pic-sure-ai-service:LATEST image has not been built; pic-sure-ai-service not started. Running PIC-SURE Pipeline builds the image"
elif $INCLUDE_AISERVICE; then
  docker stop pic-sure-ai-service && docker rm pic-sure-ai-service
  docker run --name=pic-sure-ai-service --restart always --network=picsure \
    --env-file $CURRENT_FS_DOCKER_CONFIG_DIR/ai-service/ai-service.env \
    $AI_AWS_VOLUME \
    $LOGGING_ENVS \
    -d hms-dbmi/pic-sure-ai-service:LATEST \
    || exit 2
fi
