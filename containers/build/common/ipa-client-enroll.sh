#!/bin/bash

set -e

ipa-client-install \
    --domain "${IPA_DOMAIN}" \
    --realm "${IPA_REALM}" \
    --server "ipa.${IPA_DOMAIN}" \
    -p admin \
    -w "${IPA_ADMIN_PASSWORD}" \
    --no-ssh \
    --no-sshd \
    --no-sudo \
    --no-nisdomain \
    --no-ntp \
    --no-dns-sshfp \
    -U \
    --force-join

# SSSD's back end runs as the sssd user and must be able to read the host
# keytab.
chown root:sssd /etc/krb5.keytab
chmod 0640 /etc/krb5.keytab

systemctl enable sssd.service
systemctl restart sssd.service || true
