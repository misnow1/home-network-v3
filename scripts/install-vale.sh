#!/usr/bin/env bash
# Install the pinned Vale release, verified by checksum.
# Update VALE_VERSION and both checksums together, from the release checksums file.
set -euo pipefail

VALE_VERSION="3.33.1"

usage() {
  cat <<EOF
Usage: $(basename "$0") DEST_DIR

Installs vale ${VALE_VERSION} as DEST_DIR/vale.
EOF
}

[[ $# -eq 1 ]] || { usage >&2; exit 2; }
dest="$1"

if [[ -x "${dest}/vale" ]] && "${dest}/vale" --version | grep -qF "${VALE_VERSION}"; then
  exit 0
fi

case "$(uname -s)-$(uname -m)" in
  Linux-x86_64)
    asset="vale_${VALE_VERSION}_Linux_64-bit.tar.gz"
    sha256="72ea3b5b3fd73a06c036e30327feba0d0f90b76bb0921164be389f3feeea6bf1"
    ;;
  Linux-aarch64)
    asset="vale_${VALE_VERSION}_Linux_arm64.tar.gz"
    sha256="5b1f5264c0062dbeda43b1e8ed05d7217089082c1789117652f5804775eb0e7b"
    ;;
  *)
    echo "No pinned vale build for $(uname -s)-$(uname -m)" >&2
    exit 1
    ;;
esac

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

curl -fsSL -o "${tmp}/${asset}" \
  "https://github.com/errata-ai/vale/releases/download/v${VALE_VERSION}/${asset}"
echo "${sha256}  ${tmp}/${asset}" | sha256sum -c - >/dev/null
tar -xzf "${tmp}/${asset}" -C "${tmp}" vale
mkdir -p "${dest}"
install -m 0755 "${tmp}/vale" "${dest}/vale"
echo "Installed vale ${VALE_VERSION} in ${dest}"
