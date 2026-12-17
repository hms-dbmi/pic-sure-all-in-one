#!/usr/bin/env bash
#
# Replaces the httpd certificate files with a new self-signed pair for one host name.
#
# Usage: create-self-signed-cert.sh <cert_dir> [host_name]
#
# Writes server.key, server.crt and server.chain, valid for 825 days. The host name defaults to
# localhost. Replace the files with the Configure SSL Certificates job on a real deployment.
set -e

cert_dir="$1"
host_name="${2:-localhost}"

openssl req -x509 -newkey rsa:2048 -nodes -days 825 \
  -keyout "$cert_dir/server.key" -out "$cert_dir/server.crt" \
  -subj "/CN=$host_name" -addext "subjectAltName=DNS:$host_name" 2>/dev/null
cp "$cert_dir/server.crt" "$cert_dir/server.chain"
chmod 600 "$cert_dir/server.key"
