#!/bin/zsh
# Builds hush_backend/libtinyasr.dylib: the runtime of the TinyASR model (github.com/dkaraush/tinyasr,
# Apache-2.0, Rust without dependencies), pinned to a commit. Without this library Hush does not offer
# the model. bundle.sh ships and signs it with the rest of hush_backend.
#
# Needs rustup: the crate uses the 2024 edition (Rust 1.85 or later), so the toolchain is pinned too.
set -euo pipefail
cd "${0:A:h}/.."
REPO=${PWD:h}

COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
RUST=1.101.0
MIN_MACOS=$(sed -n 's/.*<key>LSMinimumSystemVersion<\/key><string>\([0-9]*\).*/\1/p' Resources/Info.plist)

SRC=vendor/tinyasr
if [[ $(git -C $SRC rev-parse HEAD 2>/dev/null) != $COMMIT ]]; then
  rm -rf $SRC
  # The repository also carries 1.3 GB of models: fetch this commit's sources only.
  git init --quiet $SRC
  git -C $SRC sparse-checkout set --no-cone /Cargo.toml /LICENSE /src/ /include/
  git -C $SRC fetch --quiet --depth 1 --filter=blob:none https://github.com/dkaraush/tinyasr.git $COMMIT
  git -C $SRC checkout --quiet FETCH_HEAD
fi

rustup toolchain install $RUST --profile minimal >/dev/null 2>&1
MACOSX_DEPLOYMENT_TARGET=$MIN_MACOS.0 cargo +$RUST rustc --quiet --release --manifest-path $SRC/Cargo.toml \
  --features c-api --lib --crate-type cdylib
OUT="$REPO/hush_backend/libtinyasr.dylib"
cp $SRC/target/release/libtinyasr.dylib "$OUT"
install_name_tool -id @loader_path/libtinyasr.dylib "$OUT"
cp $SRC/LICENSE "$REPO/hush_backend/LICENSE-tinyasr.txt"  # Apache-2.0: a copy goes with the library
echo "built $OUT"
