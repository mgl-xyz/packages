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

The installation instructions detect the Ubuntu codename and architecture automatically. Both amd64 and arm64 are supported for each listed suite.

## Projects

| Project | Upstream source | Build policy |
|---|---|---|
| Cockpit | https://github.com/cockpit-project/cockpit | Independent source checks, build, install/upgrade tests and release history |
| OpenWrt App LuCI theme (`luci-theme-openwrt-app`) | https://github.com/mgl-cloud/openwrt-app | Import and republish the upstream signed OpenWrt 25.12+ APK feed; no rebuild in mGL Packages |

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

The Ubuntu APT build-project catalog is maintained in packages.json. To add an APT-built project:

1. Add its metadata to packages.json.
2. Add independent Noble and Resolute build workflows, each using a native amd64/arm64 matrix (or only the suites it supports).
3. Publish .deb files as GitHub Releases using tags of the form project-version-suite, for example nut-2.8.3-noble.
4. Trigger the Publish signed mGL APT repository workflow after publishing a release.

The APT publisher discovers releases from the catalog and does not need project-specific changes. The OpenWrt feed is handled separately: it imports the latest signed `luci-theme-v*` release from `mgl-cloud/openwrt-app` when that project publishes a new feed.

## OpenWrt 25.12+ APK feed

The OpenWrt feed distributes the signed, architecture-independent LuCI theme package built by [mgl-cloud/openwrt-app](https://github.com/mgl-cloud/openwrt-app). mGL Packages does not rebuild the package; it imports the upstream signed feed and publishes it at a stable URL.

OpenWrt 25.12+ uses `apk` (apk-tools v3). Add the mGL signing key and feed on the router:

~~~sh
set -eu

BASE_URL="https://mirrors.mgl.xyz/openwrt/25.12/noarch/base"
KEY_URL="$BASE_URL/openwrt-app-apk-public-key.pem"
FEED_URL="$BASE_URL/packages.adb"

mkdir -p /etc/apk/keys /etc/apk/repositories.d
wget -O /etc/apk/keys/openwrt-app-apk-public-key.pem "$KEY_URL"
echo "$FEED_URL" > /etc/apk/repositories.d/mgl-openwrt-app.list

apk update
apk add luci-theme-openwrt-app
~~~

The package is marked `noarch`, so the same feed serves supported OpenWrt 25.12+ targets. Keep the official OpenWrt feeds enabled; they provide the package dependencies. The mGL feed contains the LuCI theme package only and does not replace the official feeds.

To update the theme later:

~~~sh
apk update
apk upgrade luci-theme-openwrt-app
~~~

The public key is installed before adding the feed, allowing APK to verify the signed index and package. Do not bypass signature verification with `--allow-untrusted`.
