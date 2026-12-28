#!/usr/bin/env bash
set -euo pipefail

: "${FORMAT:?FORMAT must be apk or ipk}"
: "${OPENWRT_VERSION:?OPENWRT_VERSION is required}"
: "${PACKAGES_BRANCH:?PACKAGES_BRANCH is required}"
: "${PACKAGES_COMMIT:?PACKAGES_COMMIT is required}"
: "${SDK_URL:?SDK_URL is required}"
: "${SDK_SHA256:?SDK_SHA256 is required}"

case "$FORMAT" in
  apk|ipk) ;;
  *) echo "Unsupported package format: $FORMAT" >&2; exit 2 ;;
esac

if [[ "$FORMAT" == apk && -z "${MGL_OPENWRT_APK_PRIVATE_KEY:-}" ]]; then
  echo "::error::Configure the MGL_OPENWRT_APK_PRIVATE_KEY Actions secret before building the signed APK feed."
  exit 1
fi

work="$RUNNER_TEMP/nginx-openwrt"
mkdir -p "$work" "$GITHUB_WORKSPACE/_site/openwrt/nginx/$FORMAT"
archive="$work/$(basename "$SDK_URL")"

curl --fail --location --retry 4 --retry-all-errors "$SDK_URL" -o "$archive"
printf '%s  %s\n' "$SDK_SHA256" "$archive" | sha256sum --check --status || {
  echo "::error::OpenWrt SDK SHA-256 mismatch."
  exit 1
}

tar --zstd -xf "$archive" -C "$work"
sdk="$(find "$work" -mindepth 1 -maxdepth 1 -type d -name 'openwrt-sdk-*' -print -quit)"
test -n "$sdk" && test -x "$sdk/scripts/feeds"

cd "$sdk"
grep -vE '^src-git[[:space:]]+packages[[:space:]]' feeds.conf.default > feeds.conf
printf 'src-git packages https://github.com/openwrt/packages.git;%s\n' "$PACKAGES_BRANCH" >> feeds.conf
./scripts/feeds update packages
git -C feeds/packages checkout --detach "$PACKAGES_COMMIT"

nginx_makefile="feeds/packages/net/nginx/Makefile"
test -s "$nginx_makefile" || {
  echo "::error::The official OpenWrt Nginx package recipe was not installed."
  exit 1
}
python3 "$GITHUB_WORKSPACE/scripts/patch-openwrt-nginx-makefile.py" "$nginx_makefile"

# Install only the pruned SSL server recipe and its small utility package.
./scripts/feeds install nginx nginx-util

# Create the SDK's target-specific baseline config.
make defconfig

# Disable SDK umbrella selections and unrelated kernel modules.
sed -i -E -e '/^CONFIG_ALL(_KMODS|_NONSHARED)?=/d' -e '/^CONFIG_PACKAGE_kmod-[^=]+=/{s/=.*$/ is not set/; s/^CONFIG_PACKAGE_/# CONFIG_PACKAGE_/;}' .config
cat >> .config <<'EOF'
# CONFIG_ALL is not set
# CONFIG_ALL_KMODS is not set
# CONFIG_ALL_NONSHARED is not set
CONFIG_PACKAGE_nginx-ssl=y
CONFIG_PACKAGE_nginx-ssl-util=y
CONFIG_NGINX_PCRE=y
CONFIG_NGINX_HTTP_V2=y
CONFIG_NGINX_HTTP_REAL_IP=y
CONFIG_NGINX_STUB_STATUS=y
EOF
set +o pipefail
yes "" | make oldconfig
set -o pipefail

if grep -Eq '^CONFIG_ALL(_KMODS|_NONSHARED)?=[ym]
  echo "::error::SDK full-package selections were not disabled."
  exit 1
fi
if grep -Eq '^CONFIG_PACKAGE_kmod-[^=]+=[ym]$' .config; then
  echo "::error::Unexpected kernel module package selection remains in the SDK config."
  exit 1
fi
if grep -Eq '^CONFIG_PACKAGE_nginx-(full|mod-[^=]+)=y$' .config; then
  echo "::error::Unexpected optional nginx-full or nginx-mod package selected."
  grep -E '^CONFIG_PACKAGE_nginx-(full|mod-[^=]+)=y$' .config
  exit 1
fi

make package/feeds/packages/nginx/compile -j2 V=s
make package/feeds/packages/nginx-util/compile -j2 V=s

feed_dir="$(find bin/packages -mindepth 2 -maxdepth 2 -type d -name packages -print -quit)"
test -n "$feed_dir" || {
  echo "::error::SDK package output directory not found."
  exit 1
}
dest="$GITHUB_WORKSPACE/_site/openwrt/nginx/$FORMAT"
shopt -s nullglob
if [[ "$FORMAT" == apk ]]; then
  packages=("$feed_dir"/nginx-ssl-[0-9]*.apk "$feed_dir"/nginx-ssl-util-[0-9]*.apk)
else
  packages=("$feed_dir"/nginx-ssl_*.ipk "$feed_dir"/nginx-ssl-util_*.ipk)
fi
if [[ ${#packages[@]} -ne 2 ]]; then
  echo "::error::Expected exactly nginx-ssl and nginx-ssl-util; found: ${packages[*]:-none}"
  find bin/packages -type f \( -name 'nginx-ssl*' -o -name 'nginx-util*' \) -print >&2
  exit 1
fi
for package in "${packages[@]}"; do
  install -m 0644 "$package" "$dest/"
done

if [[ "$FORMAT" == apk ]]; then
  key="$work/mgl-nginx-private.pem"
  printf '%s\n' "$MGL_OPENWRT_APK_PRIVATE_KEY" > "$key"
  chmod 0600 "$key"
  apk_bin="$sdk/staging_dir/host/bin/apk"
  test -x "$apk_bin" || {
    echo "::error::SDK apk-tools binary is missing."
    exit 1
  }

  keydir="$work/keys"
  mkdir -m 0700 "$keydir"
  openssl rsa -in "$key" -pubout -out "$keydir/mgl-nginx.rsa.pub"
  install -m 0644 "$keydir/mgl-nginx.rsa.pub" "$dest/mgl-nginx.rsa.pub"

  for package in "$dest"/*.apk; do
    "$apk_bin" --allow-untrusted adbsign --sign-key "$key" --reset-signatures "$package"
    "$apk_bin" --keys-dir "$keydir" verify "$package"
  done
  (
    cd "$dest"
    "$apk_bin" --keys-dir "$keydir" mkndx --output packages.adb ./*.apk
    "$apk_bin" --allow-untrusted adbsign --sign-key "$key" --reset-signatures packages.adb
    "$apk_bin" --keys-dir "$keydir" verify packages.adb
  )
  rm -f "$key"
else
  python3 "$GITHUB_WORKSPACE/scripts/index-openwrt-ipk.py" \
    --directory "$dest" --architecture aarch64_cortex-a53
  python3 "$GITHUB_WORKSPACE/scripts/validate-openwrt-ipk.py" "$dest"
fi

if [[ "$FORMAT" == apk ]]; then
  test -s "$dest/packages.adb"
  test -s "$dest/mgl-nginx.rsa.pub"
fi

printf 'Built Nginx 1.30.9 (%s) for OpenWrt package architecture aarch64_cortex-a53\n' "$FORMAT"
 .config; then
  echo "::error::SDK full-package selections were not disabled."
  exit 1
fi
if grep -Eq '^CONFIG_PACKAGE_kmod-[^=]+=[ym]$' .config; then
  echo "::error::Unexpected kernel module package selection remains in the SDK config."
  exit 1
fi
if grep -Eq '^CONFIG_PACKAGE_nginx-(full|mod-[^=]+)=y$' .config; then
  echo "::error::Unexpected optional nginx-full or nginx-mod package selected."
  grep -E '^CONFIG_PACKAGE_nginx-(full|mod-[^=]+)=y$' .config
  exit 1
fi

make package/feeds/packages/nginx/compile -j2 V=s
make package/feeds/packages/nginx-util/compile -j2 V=s

feed_dir="$(find bin/packages -mindepth 2 -maxdepth 2 -type d -name packages -print -quit)"
test -n "$feed_dir" || {
  echo "::error::SDK package output directory not found."
  exit 1
}
dest="$GITHUB_WORKSPACE/_site/openwrt/nginx/$FORMAT"
shopt -s nullglob
if [[ "$FORMAT" == apk ]]; then
  packages=("$feed_dir"/nginx-ssl-[0-9]*.apk "$feed_dir"/nginx-ssl-util-[0-9]*.apk)
else
  packages=("$feed_dir"/nginx-ssl_*.ipk "$feed_dir"/nginx-ssl-util_*.ipk)
fi
if [[ ${#packages[@]} -ne 2 ]]; then
  echo "::error::Expected exactly nginx-ssl and nginx-ssl-util; found: ${packages[*]:-none}"
  find bin/packages -type f \( -name 'nginx-ssl*' -o -name 'nginx-util*' \) -print >&2
  exit 1
fi
for package in "${packages[@]}"; do
  install -m 0644 "$package" "$dest/"
done

if [[ "$FORMAT" == apk ]]; then
  key="$work/mgl-nginx-private.pem"
  printf '%s\n' "$MGL_OPENWRT_APK_PRIVATE_KEY" > "$key"
  chmod 0600 "$key"
  apk_bin="$sdk/staging_dir/host/bin/apk"
  test -x "$apk_bin" || {
    echo "::error::SDK apk-tools binary is missing."
    exit 1
  }

  keydir="$work/keys"
  mkdir -m 0700 "$keydir"
  openssl rsa -in "$key" -pubout -out "$keydir/mgl-nginx.rsa.pub"
  install -m 0644 "$keydir/mgl-nginx.rsa.pub" "$dest/mgl-nginx.rsa.pub"

  for package in "$dest"/*.apk; do
    "$apk_bin" --allow-untrusted adbsign --sign-key "$key" --reset-signatures "$package"
    "$apk_bin" --keys-dir "$keydir" verify "$package"
  done
  (
    cd "$dest"
    "$apk_bin" --keys-dir "$keydir" mkndx --output packages.adb ./*.apk
    "$apk_bin" --allow-untrusted adbsign --sign-key "$key" --reset-signatures packages.adb
    "$apk_bin" --keys-dir "$keydir" verify packages.adb
  )
  rm -f "$key"
else
  python3 "$GITHUB_WORKSPACE/scripts/index-openwrt-ipk.py" \
    --directory "$dest" --architecture aarch64_cortex-a53
  python3 "$GITHUB_WORKSPACE/scripts/validate-openwrt-ipk.py" "$dest"
fi

if [[ "$FORMAT" == apk ]]; then
  test -s "$dest/packages.adb"
  test -s "$dest/mgl-nginx.rsa.pub"
fi

printf 'Built Nginx 1.30.9 (%s) for OpenWrt package architecture aarch64_cortex-a53\n' "$FORMAT"
