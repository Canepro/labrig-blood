#!/usr/bin/env bash
# Installs the Blood release this repository is pinned to and makes it the default.
#
#   scripts/install-blood.sh
#
# The version comes from package.blood and the checksums from toolchain.sha256. Releases live in
# ${BLOOD_HOME:-~/.blood}/toolchains. The one in use before is kept for rollback, and any older
# release there is removed. Building also needs Clang 16 or newer and lld.
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
home=${BLOOD_HOME:-$HOME/.blood}
version=$(sed -n 's/^ *toolchain: "\(.*\)"$/\1/p' "$here/package.blood")
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) platform=linux-x86_64 ;;
  Linux-aarch64 | Linux-arm64) platform=linux-arm64 ;;
  Darwin-arm64) platform=macos-arm64 ;;
  *) echo "no Blood release for $(uname -s) $(uname -m)" >&2; exit 1 ;;
esac
archive=blood-$version-$platform.tar.gz
sum=$(awk -v name="$archive" '$2 == name { print $1 }' "$here/toolchain.sha256")
[ -n "$sum" ] || { echo "toolchain.sha256 has no checksum for $archive" >&2; exit 1; }

releases=$home/toolchains
if [ ! -x "$releases/v$version/blood" ]; then
  mkdir -p "$releases"
  work=$(mktemp -d "$releases/.install.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  curl -fsSL --retry 3 -o "$work/$archive" "https://github.com/anomalyco/blood/releases/download/v$version/$archive"
  if command -v sha256sum >/dev/null; then
    actual=$(sha256sum "$work/$archive" | cut -d' ' -f1)
  else
    actual=$(shasum -a 256 "$work/$archive" | cut -d' ' -f1)
  fi
  [ "$actual" = "$sum" ] || { echo "$archive has the checksum $actual, not $sum. Nothing was installed" >&2; exit 1; }
  mkdir "$work/unpacked"
  tar -xzf "$work/$archive" -C "$work/unpacked"
  blood=$(find "$work/unpacked" -maxdepth 2 -name blood -type f -print -quit)
  [ -n "$blood" ] || { echo "$archive holds no blood binary" >&2; exit 1; }
  # What an interrupted install left there has no compiler in it.
  rm -rf "${releases:?}/v$version"
  mv "$(dirname "$blood")" "$releases/v$version"
fi

previous=$(readlink "$home/default" 2>/dev/null || true)
previous=${previous##*/}
if [ "$previous" != "v$version" ]; then
  ln -sfn "toolchains/v$version" "$home/default"
  for old in "$releases"/v*; do
    case ${old##*/} in
      "v$version" | "$previous") ;;
      *) echo "removing ${old##*/}"; rm -rf "$old" ;;
    esac
  done
fi
mkdir -p "$home/bin"
ln -sfn ../default/blood "$home/bin/blood"

"$home/bin/blood" --version
case ":$PATH:" in
  *":$home/bin:"*) ;;
  *) echo "add it to your PATH: export PATH=\"$home/bin:\$PATH\"" ;;
esac
