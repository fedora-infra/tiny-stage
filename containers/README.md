# tiny-stage on Podman

This directory is the Podman-based deployment path for tiny-stage. It is
additive in git: the existing Vagrant setup is not modified. At runtime the two
stacks are mutually exclusive, because both want ports 80/443 and the
`*.tinystage.test` names.

The target model is:

* **Shared infrastructure in Podman** — FreeIPA, Ipsilon, Fasjson, Noggin,
  test-auth, RabbitMQ, and Sendria.
* **Application code on the host** — managed by `supervisord`, not by this
  playbook.
* **One local ingress** — Traefik owns `127.0.0.1:80` and `127.0.0.1:443`.
  dnsmasq resolves `*.tinystage.test` to `tinystage_ingress_ip`.

## Prerequisites

On a Fedora host:

```bash
sudo dnf install -y podman ansible systemd-resolved
ansible-galaxy collection install -r requirements.yml
```

The playbook needs `sudo` for:

* installing the CA into the system trust store
* writing the systemd-resolved drop-in
* writing `/etc/sysctl.d/90-tinystage.conf` for unprivileged ports
* editing `/etc/hosts`

It uses rootless Podman everywhere else.

## Usage

Run from this directory so that `ansible.cfg` is picked up:

```bash
cd containers
ansible-playbook stack.yml
```

The playbook:

1. creates the `tinystage` Podman network (`10.89.42.0/24`)
2. generates a development CA and a wildcard certificate
3. saves and removes stale `*.tinystage.test` entries from `/etc/hosts`
4. starts dnsmasq and points systemd-resolved at it
5. starts a small nginx service as an ingress smoke test
6. starts Traefik with TLS passthrough for container services and TLS
   termination for host applications
7. builds and starts FreeIPA
8. joins Ipsilon to IPA and starts it under systemd
9. starts the auth applications container (Fasjson, Noggin, and test-auth),
   joins it to IPA, and registers test-auth with Ipsilon
10. registers any configured host applications with Ipsilon
11. starts RabbitMQ with the `fedoramessages` user and the `/` and `/fmn` vhosts
12. starts Sendria for local mail capture

The first FreeIPA start takes several minutes. The play waits for `ipactl
status` to become healthy and then creates the usual dummy users and groups.

## Verify

```bash
resolvectl query test.tinystage.test
curl --cacert ../data/ca/ca.crt https://test.tinystage.test/

resolvectl query ipa.tinystage.test
curl --cacert ../data/ipa/ca.crt https://ipa.tinystage.test/

resolvectl query ipsilon.tinystage.test
curl --cacert ../data/ipa/ca.crt https://ipsilon.tinystage.test/idp
curl --cacert ../data/ipa/ca.crt \
  https://ipsilon.tinystage.test/idp/openidc/.well-known/openid-configuration

curl --cacert ../data/ipa/ca.crt https://auth.tinystage.test/noggin/
curl --cacert ../data/ipa/ca.crt https://auth.tinystage.test/test-auth/
curl --cacert ../data/ipa/ca.crt https://fasjson.tinystage.test/fasjson/
```

Messaging and mail:

```bash
# RabbitMQ management, user fedoramessages / fedoramessages
curl http://tinystage.tinystage.test:15672/

# Sendria web UI
curl http://tinystage.tinystage.test:8080/

# Send a message to Sendria
python3 - <<'EOF'
import smtplib
from email.message import EmailMessage
m = EmailMessage()
m['From'] = 'test@tinystage.test'
m['To'] = 'dev@tinystage.test'
m['Subject'] = 'tinystage smtp test'
m.set_content('Hello from the Podman stack')
with smtplib.SMTP('tinystage.tinystage.test', 1025, timeout=10) as s:
    s.send_message(m)
EOF
```

AMQP clients on the host use:

```text
amqp://fedoramessages:fedoramessages@tinystage.tinystage.test
```

Kerberos and GSSAPI work from the repository root, using the checked-in
`krb5.conf` and the IPA CA that the playbook places in
`synced_folders/ipa/ipa/ca.crt`:

```bash
KRB5_CONFIG=krb5.conf sh -c 'echo password | kinit admin@TINYSTAGE.TEST'
KRB5_CONFIG=krb5.conf curl --cacert data/ipa/ca.crt \
  -u : --negotiate https://fasjson.tinystage.test/fasjson/v1/me/
```

## Host applications

Host applications under `supervisord` get a Traefik HTTP route and TLS
termination from the development wildcard certificate. Add them to
`tinystage_apps`:

```yaml
tinystage_apps:
  - name: myapp
    host: myapp.tinystage.test
    port: 5000
    scheme: http
    redirect_path: oidc/oidc_callback
```

The app should bind `0.0.0.0:5000` (or another host port), not 443. Traefik
reaches it through `host.containers.internal`. The OIDC client secrets are
written to `../data/host-apps/<name>.json`.

## How routing works

Traefik uses a file provider. Routes live in
`data/traefik/dynamic/routes.yml` and are rendered from `traefik_tcp_routes`
and `tinystage_apps` in `vars.yml`.

Container services such as IPA, Ipsilon, Fasjson, Noggin, and test-auth use
TCP routers with TLS passthrough by SNI. The client sees the IPA-issued
certificate from the backend, so the IPA CA remains the trust anchor.

Host applications use HTTP routers on `websecure` with TLS termination. Traefik
presents the development wildcard certificate for `*.tinystage.test` and
forwards to `host.containers.internal:<port>`.

Names resolve as follows:

* host: `systemd-resolved` → dnsmasq on `tinystage_ingress_ip:8053` →
  `tinystage_ingress_ip`
* containers: Podman DNS resolves container names, hostnames, and network
  aliases

## Off-host access

The default is host-only. To make the stack reachable from another machine,
set `tinystage_ingress_ip` to a routable address and open the required ports in
the firewall. dnsmasq will answer with that address, and Traefik, RabbitMQ, and
Sendria will bind to it.

## Ipsilon source mode

To edit Ipsilon source without rebuilding its image:

```bash
ansible-playbook stack.yml -e ipsilon_source_dir=/path/to/ipsilon
```

The source is mounted at `/src/ipsilon` and added to the WSGI search path.
Restart Apache after edits:

```bash
podman exec tinystage-ipsilon systemctl restart httpd
```

## Adding a container service

1. Put the container on the `tinystage` network.
2. Give it a stable container name or hostname.
3. If it serves HTTPS, add a TCP route to `traefik_tcp_routes`.
4. If it serves HTTP, add an HTTP router to the dynamic template.

## Teardown

```bash
cd containers
ansible-playbook teardown.yml
```

This removes the containers, the Podman network, the sysctl drop-in, the
resolved drop-in, and both CA trust anchors. It restores the `/etc/hosts`
entries that were removed and keeps the original backup at
`/etc/hosts.tinystage-backup`.

It does **not** delete `../data`, so FreeIPA data, generated certificates, and
OIDC client secrets survive a teardown. Use `podman unshare` to remove
container-owned data directories if you want a full reset.

## Current status

Working:

* Podman network, dnsmasq, systemd-resolved integration
* Traefik with TLS passthrough for containers and TLS termination for host apps
* development CA, IPA CA, and host trust
* FreeIPA container with dummy data and CA export
* Ipsilon container joined to IPA, with GSSAPI, PAM, SSSD, OpenID, OpenIDC,
  and SAML2 enabled
* auth applications container:
  * Fasjson with GSSAPI, service delegation, its own keytab and certificate
  * Noggin with the Fedora Accounts theme
  * test-auth with automatic OIDC client registration against Ipsilon
* host application routes and OIDC client registration
* RabbitMQ with the `fedoramessages` user, `/` and `/fmn` vhosts, and the
  management interface
* Sendria for local SMTP capture

Not migrated yet:

* the `fedora-messaging-logger` helper service (optional)
