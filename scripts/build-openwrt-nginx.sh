#!/usr/bin/env bash
set -euo pipefail

: "${FORMAT:?FORMAT must be apk or ipk}"
: "${OPENWRT_VERSION:?OPENWRT_VERSION is required}"
: "${PACKAGES_BRANCH:?PACKAGES_BRANCH is required}"
: "${PACKAGES_COMMIT:?PACKAGES_COMMIT is required}"
: "${SDK_URL:?SDK_URL is required}"
: "${SDK_SHA256:?SDK_SHA256 is required}"
: "${UTILITY_PACKAGE_URL:?UTILITY_PACKAGE_URL is required}"
: "${UTILITY_SHA256SUMS_URL:?UTILITY_SHA256SUMS_URL is required}"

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
# feeds update may leave a shallow clone at the branch tip. Fetch the exact
# pinned commit explicitly before checking it out; otherwise Git cannot read
# its tree even when the commit exists on the remote.
git -C feeds/packages fetch --no-tags --depth=1 origin "$PACKAGES_COMMIT"
git -C feeds/packages checkout --detach "$PACKAGES_COMMIT"

nginx_makefile="feeds/packages/net/nginx/Makefile"
test -s "$nginx_makefile" || {
  echo "::error::The official OpenWrt Nginx package recipe was not installed."
  exit 1
}
python3 "$GITHUB_WORKSPACE/scripts/patch-openwrt-nginx-makefile.py" "$nginx_makefile"

# Restore the official core PCRE2 package recipe omitted from the SDK source tree.
core_tag="v$OPENWRT_VERSION"
core_src="$work/openwrt-core"
git clone --depth 1 --filter=blob:none --sparse --branch "$core_tag" https://github.com/openwrt/openwrt.git "$core_src"
git -C "$core_src" sparse-checkout set package/libs/openssl package/libs/pcre2
mkdir -p package/libs
rm -rf package/libs/openssl package/libs/pcre2
cp -a "$core_src/package/libs/openssl" package/libs/
cp -a "$core_src/package/libs/pcre2" package/libs/

# Build only Nginx. The official nginx-ssl-util runtime package is fetched
# separately from the matching OpenWrt release feed and checksum-verified.
./scripts/feeds install nginx

make defconfig
sed -i -E \
  -e '/^CONFIG_ALL(_KMODS|_NONSHARED)?=/d' \
  -e '/^CONFIG_PACKAGE_kmod-[^=]+=/{s/=.*$/ is not set/; s/^CONFIG_PACKAGE_/# CONFIG_PACKAGE_/;}' \
  -e '/^CONFIG_OPENSSL_ENGINE(_BUILTIN)?=/d' \
  .config
cat >> .config <<'EOF'
# CONFIG_ALL is not set
# CONFIG_ALL_KMODS is not set
# CONFIG_ALL_NONSHARED is not set
# CONFIG_OPENSSL_ENGINE is not set
# CONFIG_OPENSSL_ENGINE_BUILTIN is not set
CONFIG_PACKAGE_nginx-ssl=y
CONFIG_PACKAGE_libpcre2=y
CONFIG_PACKAGE_libopenssl=y
CONFIG_PACKAGE_zlib=y
CONFIG_NGINX_HTTP_GZIP=y
CONFIG_NGINX_PCRE=y
CONFIG_NGINX_HTTP_V2=y
CONFIG_NGINX_HTTP_REAL_IP=y
CONFIG_NGINX_STUB_STATUS=y
EOF
set +o pipefail
yes "" 2>/dev/null | make CONFDEFAULT= oldconfig
set -o pipefail
if grep -Eq '^CONFIG_ALL(_KMODS|_NONSHARED)?=[ym]$' .config; then
  echo "::error::SDK all-package selections remain enabled."
  exit 1
fi
if grep -Eq '^CONFIG_OPENSSL_ENGINE(_BUILTIN)?=y$' .config; then
  echo "::error::OpenSSL engines must be disabled for the SDK staging build."
  exit 1
fi

make package/libs/zlib/compile -j2 V=s
make package/libs/pcre2/compile -j2 V=s
make package/libs/openssl/compile -j2 V=s
make package/feeds/packages/nginx/compile -j2 V=s

feed_dir="$(find bin/packages -mindepth 2 -maxdepth 2 -type d -name packages -print -quit)"
test -n "$feed_dir" || {
  echo "::error::SDK package output directory not found."
  exit 1
}
dest="$GITHUB_WORKSPACE/_site/openwrt/nginx/$FORMAT"
shopt -s nullglob
if [[ "$FORMAT" == apk ]]; then
  nginx_packages=("$feed_dir"/nginx-ssl-[0-9]*.apk)
else
  nginx_packages=("$feed_dir"/nginx-ssl_*.ipk)
fi
if [[ ${#nginx_packages[@]} -ne 1 ]]; then
  echo "::error::Expected exactly one built nginx-ssl package; found: ${nginx_packages[*]:-none}"
  find bin/packages -type f -name 'nginx-ssl*' -print >&2
  exit 1
fi
install -m 0644 "${nginx_packages[0]}" "$dest/"

# Resolve and verify the official OpenWrt nginx-ssl-util package checksum.
checksum_file="$work/openwrt-sha256sums"
curl --fail --location --retry 4 --retry-all-errors "$UTILITY_SHA256SUMS_URL" -o "$checksum_file"
utility_name="$(basename "$UTILITY_PACKAGE_URL")"
utility_checksum="$(awk -v wanted="*packages/$utility_name" '$2 == wanted { print $1 }' "$checksum_file")"
if [[ -z "$utility_checksum" ]]; then
  echo "::error::Official OpenWrt checksum file has no entry for $utility_name."
  exit 1
fi
utility_path="$dest/$utility_name"
curl --fail --location --retry 4 --retry-all-errors "$UTILITY_PACKAGE_URL" -o "$utility_path"
printf '%s  %s\n' "$utility_checksum" "$utility_path" | sha256sum --check --status || {
  echo "::error::Official nginx-ssl-util package SHA-256 mismatch."
  exit 1
}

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
