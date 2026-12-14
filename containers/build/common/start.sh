#!/bin/bash

set -e

# systemd does not inherit the container environment, so hand the values the
# first-boot service needs through a private file.
cat > /run/tinystage.env <<EOF
IPA_ADMIN_PASSWORD=${IPA_ADMIN_PASSWORD}
IPA_DOMAIN=${IPA_DOMAIN}
IPA_REALM=${IPA_REALM}
IPSILON_SOURCE_DIR=${IPSILON_SOURCE_DIR}
EOF
chmod 0600 /run/tinystage.env

exec /usr/sbin/init
