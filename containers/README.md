# tiny-stage on Podman

This directory is the Podman-based deployment path for tiny-stage. It is
additive: the existing Vagrant setup is untouched.

The target model is:

* **Shared infrastructure in Podman** — FreeIPA, Ipsilon, RabbitMQ, and the
  supporting auth services.
* **Application code on the host** — managed by `supervisord`, not by this
  playbook.
* **One local ingress** — Traefik owns `127.0.0.1:80` and `127.0.0.1:443`.
  dnsmasq resolves `*.tinystage.test` to loopback.

This is the right shape while application processes run on the developer's
host. The old Vagrant networking problem (routing from other VMs to containers)
does not apply.

## Prerequisites

On a Fedora host:

```bash
sudo dnf install -y podman ansible systemd-resolved
ansible-galaxy collection install -r requirements.yml
```

The playbook needs `sudo` for:

* installing the CA into the system trust store
* writing the systemd-resolved drop-in
* setting `net.ipv4.ip_unprivileged_port_start=80`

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
3. removes stale `*.tinystage.test` entries from `/etc/hosts` (a backup is
   written to `/etc/hosts.tinystage-backup`)
4. starts dnsmasq and points systemd-resolved at it
5. starts a small nginx service as an ingress smoke test
6. starts Traefik with TLS passthrough by SNI
7. builds and starts FreeIPA
8. joins Ipsilon to IPA and starts it under systemd
9. starts the auth applications container (Fasjson, Noggin, and test-auth),
   joins it to IPA, and registers test-auth with Ipsilon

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

Kerberos and GSSAPI work from the repository root, using the checked-in
`krb5.conf` and the IPA CA that the playbook places in
`synced_folders/ipa/ipa/ca.crt`:

```bash
KRB5_CONFIG=krb5.conf sh -c 'echo password | kinit admin@TINYSTAGE.TEST'
KRB5_CONFIG=krb5.conf curl --cacert data/ipa/ca.crt \
  -u : --negotiate https://ipsilon.tinystage.test/idp/
```

Container status:

```bash
podman ps --filter name=tinystage
```

## How routing works

Traefik uses a file provider. Routes live in
`data/traefik/dynamic/routes.yml` and are rendered from
`traefik_tcp_routes` in `vars.yml`:

```yaml
traefik_tcp_routes:
  - name: ipa
    host: "ipa.tinystage.test"
    backend: "tinystage-ipa:443"
```

TLS passthrough means Traefik does not terminate TLS. The client sees the
certificate from the backend, so the IPA CA (or the development CA for the
smoke-test service) is the only certificate authority that needs to be trusted.
Ipsilon runs systemd inside its container so that `ipa-client-install`, SSSD,
and the first-boot configuration can use the normal service management path.
Its configuration and state live under `../data/ipsilon`; the state directory
is owned by the container's `ipsilon` user, so use `podman unshare` if you need
to remove it from the host.

Names resolve as follows:

* host: `systemd-resolved` → dnsmasq on `127.0.0.1:8053` → `127.0.0.1`
* containers: Podman DNS resolves container names and `--hostname` values

## Adding a service

1. Put the container on the `tinystage` network.
2. Give it a stable container name or hostname.
3. If it serves HTTPS, add a TCP route to `traefik_tcp_routes` and re-run the
   playbook.
4. If it only serves HTTP, add an HTTP router to the dynamic template instead.

Application processes on the host should bind a high port (not 443) and be
routed by hostname through Traefik if they need OIDC callbacks on port 443.
`host.containers.internal` is the address Traefik uses to reach host services.

## Teardown

```bash
cd containers
ansible-playbook teardown.yml
```

This removes the containers, the Podman network, the resolved drop-in, the
development CA trust anchor, and the IPA CA trust anchor. It does **not**
delete `../data`, so the FreeIPA data and generated certificates survive a
teardown. It also does not restore `/etc/hosts`; the backup is at
`/etc/hosts.tinystage-backup` if the old Vagrant entries are needed again.

## Current status

Working:

* Podman network, dnsmasq, systemd-resolved integration
* Traefik with TLS passthrough
* development CA and host trust
* FreeIPA container with dummy data and CA export
* Ipsilon container joined to IPA, with GSSAPI, PAM, SSSD, OpenID, OpenIDC,
  and SAML2 enabled; its HTTP keytab and certificate are provisioned from IPA
* auth applications container:
  * Fasjson with GSSAPI, service delegation, its own keytab and certificate
  * Noggin with the Fedora Accounts theme
  * test-auth with automatic OIDC client registration against Ipsilon

Not migrated yet:

* RabbitMQ (with the `fedoramessages` user and vhost)
* Sendria
* host application routes
