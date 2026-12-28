# mGL Packages

**mGL Packages** is an independently maintained package repository for selected open-source software on supported Ubuntu and OpenWrt releases.

**Repository website and installation guide:** https://mirrors.mgl.xyz/

**APT endpoint:** https://mirrors.mgl.xyz/

The purpose is to make selected upstream software easier to install and maintain: mGL builds and publishes Debian packages with signed APT metadata for supported Ubuntu releases, and republishes signed APK feeds for selected OpenWrt packages. Users install and update software through the package manager native to their system.

This is **not** a full Ubuntu, Debian, or OpenWrt mirror and does not replace official distribution feeds. It is a curated third-party repository for the projects listed below. Ubuntu packages are built and indexed by mGL; the OpenWrt LuCI theme feed is built and signed by its upstream project, then republished by mGL.

## Supported platforms

- Ubuntu 24.04 LTS (Noble), amd64 and arm64
- Ubuntu 26.04 LTS (Resolute), amd64 and arm64
- OpenWrt 25.12+, APK v3, architecture-independent (`noarch`) LuCI theme package
- OpenWrt 25.12+, APK v3, `aarch64_cortex-a53` Nginx packages
- OpenWrt 24.10.x, legacy IPK/opkg, `aarch64_cortex-a53` Nginx packages

The installation instructions detect the Ubuntu codename and architecture automatically. Both amd64 and arm64 are supported for each listed suite.

## Projects

| Project | Upstream source | Build policy |
|---|---|---|
| Cockpit | https://github.com/cockpit-project/cockpit | Independent source checks, build, install/upgrade tests and release history |
| TunnelCraft (`tunnelcraft`) | https://github.com/mgl-xyz/tunnelcraft | Native amd64/arm64 Debian packages for Noble and Resolute; standalone installer remains available |
| OpenWrt App LuCI theme (`luci-theme-openwrt-app`) | https://github.com/mgl-cloud/openwrt-app | Import and republish the upstream signed OpenWrt 25.12+ APK feed; no rebuild in mGL Packages |
| Nginx (`nginx-ssl`) | https://nginx.org/ | Build Nginx 1.30.9 from upstream source using the official OpenWrt package recipe; publish APK and legacy IPK feeds for `aarch64_cortex-a53` |

Additional projects such as NUT can be added without changing the APT client configuration. Each project gets its own build workflow and release namespace; the shared publisher aggregates all .deb artifacts into the Ubuntu suite indexes.

## Add the repository

~~~bash
set -e

. /etc/os-release
CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"
ARCH="$(dpkg --print-architecture)"

case "$CODENAME" in
  noble|resolute) ;;
  *)
    echo "Unsupported Ubuntu release: ${CODENAME:-unknown}" >&2
    exit 1
    ;;
esac

case "$ARCH" in
  amd64|arm64) ;;
  *)
    echo "Unsupported architecture: $ARCH" >&2
    exit 1
    ;;
esac

sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://mirrors.mgl.xyz/mgl-archive-keyring.asc \
  -o /etc/apt/keyrings/mgl-archive-keyring.asc
sudo chmod 0644 /etc/apt/keyrings/mgl-archive-keyring.asc

sudo tee /etc/apt/sources.list.d/mgl-packages.sources >/dev/null <<EOF
Types: deb
URIs: https://mirrors.mgl.xyz/
Suites: $CODENAME
Components: main
Architectures: $ARCH
Signed-By: /etc/apt/keyrings/mgl-archive-keyring.asc
EOF

sudo apt update
~~~

The same command selects `noble` on Ubuntu 24.04 and `resolute` on Ubuntu 26.04. No manual suite substitution is required.

Then install the package you need, for example:

~~~bash
sudo apt install cockpit
~~~

TunnelCraft can be installed from the same configured source:

~~~bash
sudo apt update
sudo apt install tunnelcraft
~~~

Or use the standalone installer without configuring APT:

~~~bash
curl -fsSL https://mirrors.mgl.xyz/tunnelcraft/install.sh | sudo bash
~~~

The APT package depends on `wireguard-tools`, installs a systemd service, and preserves its configuration and database when upgraded or removed. Project and Docker deployment documentation: https://github.com/mgl-xyz/tunnelcraft

Updates use the normal APT workflow:

~~~bash
sudo apt update
sudo apt upgrade
~~~

## Install and keep updates enabled

After adding the repository, install Cockpit with:

~~~bash
sudo apt update
sudo apt install cockpit
~~~

For future updates, keep `/etc/apt/sources.list.d/mgl-packages.sources` in place and run:

~~~bash
sudo apt update
sudo apt upgrade
~~~

The mGL source must remain enabled for APT to discover newer mGL Cockpit builds. Do not delete the source file after installation; otherwise the system will stop receiving Cockpit updates from this repository. Ubuntu's official repositories should remain enabled because they provide system dependencies.

### Upgrading an existing Cockpit installation

You normally do **not** need to uninstall the existing `cockpit` packages first. Add the mGL source, refresh package indexes, and inspect the candidates:

~~~bash
sudo apt update
apt policy cockpit cockpit-ws cockpit-bridge cockpit-system
sudo apt install cockpit
~~~

Confirm that the candidate versions come from `https://mirrors.mgl.xyz/`. APT can then upgrade the installed packages in place. If a component has no candidate from the mGL source, do not force-remove the existing installation; first check that the repository has published that package for your Ubuntu suite and architecture.

## Repository architecture

- Independent build workflows per project and Ubuntu suite.
- Upstream release checks run daily; unchanged versions are skipped.
- New releases are built, validated, installation-tested and upgrade-tested before publication.
- Each project/suite retains its two latest successful package releases.
- A single publisher aggregates all retained packages, generates independent noble/amd64, noble/arm64, resolute/amd64 and resolute/arm64 indexes, signs the metadata, and deploys the complete site atomically.
- Repository metadata is signed with the mGL APT archive key. The private key and passphrase remain in GitHub Actions secrets.

## Security and scope

- The repository does not replace or mirror Ubuntu system dependencies.
- No trusted=yes or global APT trust is required.
- Only packages built for the selected Ubuntu suite are indexed.
- This is an unofficial community repository; it is not affiliated with Ubuntu or the upstream projects.

## Development

The Ubuntu APT build-project catalog is maintained in packages.json. Each project declares its source repository, supported suites, architectures, retained release count and required core package names. The publisher downloads releases from each declared repository and validates those core packages without project-specific checks. To add an APT-built project:

1. Add its metadata to packages.json.
2. Add independent Noble and Resolute build workflows, each using a native amd64/arm64 matrix (or only the suites it supports).
3. Publish .deb files as GitHub Releases using tags of the form project-version-suite, for example nut-2.8.3-noble.
4. Trigger the Publish signed mGL APT repository workflow after publishing a release.

The APT publisher discovers releases from the catalog and does not need project-specific changes. The OpenWrt feed is handled separately: it imports the latest signed `luci-theme-v*` release from `mgl-cloud/openwrt-app` when that project publishes a new feed.

## OpenWrt package feeds

mGL republishes the upstream [mgl-cloud/openwrt-app](https://github.com/mgl-cloud/openwrt-app) LuCI theme in two native package formats. The upstream project builds both formats; mGL mirrors the signed APK feed and publishes an opkg index for the legacy IPK package.

### OpenWrt 25.12+ (apk-tools v3)

The APK repository URL is:

`https://mirrors.mgl.xyz/openwrt/apk/`

Configure it on the router:

~~~sh
( set -eu
BASE_URL="https://mirrors.mgl.xyz/openwrt/apk"
mkdir -p /etc/apk/keys /etc/apk/repositories.d
wget -O /etc/apk/keys/openwrt-app-apk-public-key.pem "$BASE_URL/openwrt-app-apk-public-key.pem"
echo "$BASE_URL/packages.adb" > /etc/apk/repositories.d/mgl-openwrt-app.list
apk update
apk add luci-theme-openwrt-app
)
~~~

The APK package is architecture-independent (`noarch`). Keep the official OpenWrt feeds enabled because they provide the package dependencies. Do not bypass signature verification.

### Older opkg-based OpenWrt releases

The legacy IPK repository URL is:

`https://mirrors.mgl.xyz/openwrt/ipk/`

Add it to the router's opkg configuration:

~~~sh
( set -eu
echo "src/gz mgl-openwrt-app https://mirrors.mgl.xyz/openwrt/ipk" >> /etc/opkg/customfeeds.conf
opkg update
opkg install luci-theme-openwrt-app
)
~~~

The IPK feed contains the upstream `.ipk` package and generated `Packages` / `Packages.gz` indexes. Use APK only on OpenWrt 25.12+ systems configured for apk-tools v3, and use IPK only on older opkg-based systems. The two formats are not interchangeable.


### Nginx on OpenWrt

The mGL Nginx feed is independent of the LuCI theme feed. It uses the official OpenWrt Nginx package recipe and its utility package, with the upstream Nginx stable source version and SHA-256 pinned by mGL. The same pinned OpenWrt package recipe is used to build both formats; only the SDK determines whether the result is APK or IPK. Builds are not repeated for every OpenWrt point release.

The current feed packages Nginx 1.30.9, the latest upstream stable release at the time of this pin, and targets the OpenWrt package architecture `aarch64_cortex-a53`:

- APK feed: https://mirrors.mgl.xyz/openwrt/nginx/apk/
- IPK feed: https://mirrors.mgl.xyz/openwrt/nginx/ipk/

For OpenWrt 25.12+:

~~~sh
( set -eu
BASE_URL="https://mirrors.mgl.xyz/openwrt/nginx/apk"
mkdir -p /etc/apk/keys /etc/apk/repositories.d
wget -O /etc/apk/keys/mgl-nginx.rsa.pub "$BASE_URL/mgl-nginx.rsa.pub"
echo "$BASE_URL/packages.adb" > /etc/apk/repositories.d/mgl-nginx.list
apk update
apk add nginx-ssl
)
~~~

For OpenWrt 24.10.x (opkg):

~~~sh
( set -eu
echo "src/gz mgl-nginx https://mirrors.mgl.xyz/openwrt/nginx/ipk" >> /etc/opkg/customfeeds.conf
opkg update
opkg install nginx-ssl
)
~~~

The mGL feed publishes nginx-ssl built from upstream Nginx source and pairs it with the matching official OpenWrt nginx-ssl-util package. The utility package is not rebuilt by mGL; its archive is downloaded from the official release feed and checked against that feed's SHA-256 manifest. Official OpenWrt feeds provide runtime libraries, including OpenSSL, PCRE2, zlib, libuci, libubus and libubox; keep those feeds enabled. This build intentionally includes the SSL-enabled core server and standard built-in HTTP modules, but omits optional third-party dynamic modules such as Lua, GeoIP2, NJS and RTMP.

The APK packages and ADB index are signed with the mGL Nginx key; do not use --allow-untrusted. The legacy IPK feed uses the standard opkg Packages/Packages.gz index with per-package checksums over HTTPS; it does not currently publish a usign signature. The two formats are not interchangeable.

The Ubuntu APT repository does not currently publish a separate Nginx build. Continue using the Nginx package supplied and security-maintained by Ubuntu.

To enable the signed APK feed, configure the GitHub Actions secret `MGL_OPENWRT_APK_PRIVATE_KEY` with a long-lived RSA private key in PEM format. Generate one locally with `openssl genrsa -out mgl-nginx-private.pem 4096`, then upload it with `gh secret set MGL_OPENWRT_APK_PRIVATE_KEY --repo mgl-xyz/packages < mgl-nginx-private.pem`. Keep the private key out of Git and delete the local copy after confirming the secret was saved. The build workflow derives and publishes the matching public key.
