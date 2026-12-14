#!/bin/bash

set -e

mkdir -p /run/fasjson/ccaches /var/log/noggin
chown -R apache:apache /run/fasjson /var/log/noggin
chmod 0770 /run/fasjson /run/fasjson/ccaches

# The keytab is bind-mounted from the host and needs to be readable by the
# Apache user for GSSAPI.
chown apache:apache /conf/fasjson.keytab
chmod 0640 /conf/fasjson.keytab
if [ ! -s /run/fasjson/session.key ]; then
    head -c 32 /dev/urandom > /run/fasjson/session.key
fi
chown apache:apache /run/fasjson/session.key
chmod 0600 /run/fasjson/session.key

if [ ! -f /etc/ipa/default.conf ]; then
    /usr/local/bin/ipa-client-enroll.sh
fi

# oidc-register uses httplib2, which does not read the system CA bundle.
# Append the IPA CA on every boot so host application registration keeps
# working even when the client secrets file already exists.
/opt/oidc-register/bin/python - <<'PY'
import pathlib
import httplib2

ca = pathlib.Path("/etc/ipa/ca.crt").read_text()
cacerts = pathlib.Path(httplib2.__file__).parent / "cacerts.txt"
text = cacerts.read_text()
if ca not in text:
    cacerts.write_text(text + ca)
PY

if [ ! -f /conf/test-auth.client_secrets.json ]; then
    for attempt in $(seq 1 12); do
        if /opt/oidc-register/bin/oidc-register \
            --debug \
            --output-file /conf/test-auth.client_secrets.json \
            https://ipsilon.tinystage.test/idp/openidc/ \
            https://auth.tinystage.test/test-auth/oidc/oidc_callback; then
            break
        fi
        if [ "${attempt}" -eq 12 ]; then
            echo "OIDC registration failed" >&2
            exit 1
        fi
        sleep 5
    done
fi

chown apache:apache /conf/test-auth.client_secrets.json
chmod 0640 /conf/test-auth.client_secrets.json
