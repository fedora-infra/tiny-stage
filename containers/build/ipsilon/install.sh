#!/bin/bash

set -e

# Ipsilon's state directory is owned by the ipsilon user. The image symlinks
# /var/lib/ipsilon to the persistent /data volume.
mkdir -p /var/lib/ipsilon/idp
chown ipsilon:ipsilon /var/lib/ipsilon/idp

# The Apache include is created by ipsilon-server-install, but it lives in the
# container layer. Recreate it on every boot.
ln -sf /etc/ipsilon/idp/idp.conf /etc/httpd/conf.d/ipsilon-idp.conf

configure_source_path() {
    if [ -f /etc/ipsilon/idp/idp.conf ]; then
        if [ -n "${IPSILON_SOURCE_DIR}" ]; then
            if ! grep -q 'python-path=/src/ipsilon' /etc/ipsilon/idp/idp.conf; then
                sed -i 's|WSGIDaemonProcess idp |WSGIDaemonProcess idp python-path=/src/ipsilon |' \
                    /etc/ipsilon/idp/idp.conf
            fi
        else
            sed -i 's| python-path=/src/ipsilon||g' /etc/ipsilon/idp/idp.conf
        fi
    fi
}

configure_source_path

if [ -f /conf/.configured ] && [ -f /etc/ipa/default.conf ]; then
    systemctl restart httpd.service 2>/dev/null || true
    exit 0
fi

if [ -z "${IPA_ADMIN_PASSWORD}" ]; then
    echo "IPA_ADMIN_PASSWORD must be set" >&2
    exit 1
fi
if [ -z "${IPA_DOMAIN}" ]; then
    echo "IPA_DOMAIN must be set" >&2
    exit 1
fi
if [ -z "${IPA_REALM}" ]; then
    echo "IPA_REALM must be set" >&2
    exit 1
fi

if [ ! -f /etc/ipa/default.conf ]; then
    /usr/local/bin/ipa-client-enroll.sh
fi

if [ ! -f /conf/.configured ]; then
    echo "${IPA_ADMIN_PASSWORD}" | kinit "admin@${IPA_REALM}"

    if [ -f /etc/ipsilon/ipsilon-server-install-options ]; then
        install_options="$(cat /etc/ipsilon/ipsilon-server-install-options)"
    else
        install_options="
            --ipa=yes
            --secure yes
            --server-debugging
            --admin-user=admin
            --openidc=yes
            --openid=yes
            --saml2=yes
            --gssapi=yes
            --gssapi-httpd-keytab=/etc/httpd/conf/ipsilon.keytab
            --pam=yes
            --info-sssd=yes
        "
    fi

    ipsilon-server-install ${install_options}

    configure_source_path

    # Activate the Fedora theme, matching the Vagrant installation.
    if ! grep -q '^theme_dir' /etc/ipsilon/idp/ipsilon.conf; then
        sed -i '/^template_dir/a theme_dir = "/usr/share/ipsilon/themes/Fedora"' \
            /etc/ipsilon/idp/ipsilon.conf
    fi

    kdestroy -A
    touch /conf/.configured
fi

systemctl restart httpd.service
