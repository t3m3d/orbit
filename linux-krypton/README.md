# Orbit Krypton for Linux AArch64

This is Orbit’s isolated second Linux edition. It is a native AArch64 ELF
program written in Krypton. The window lifecycle uses `socam_linux`, the model
uses the platform-neutral `libobjk` runtime, and the software view tree and
pixel compositor use SmackUI. It has no Rust, C, C++, GTK, Qt, or shared Orbit
engine dependency. The existing Rust Linux build and the macOS app are not
changed by this edition.

The current v2 slice is a usable Wayland queue: it accepts magnet links,
`.torrent` paths, and HTTP(S) torrent URLs, extracts magnet display names and
info hashes, stores K-owned transfer records, persists the queue below
`$HOME/.local/share/orbit-krypton/state.txt`, and lets the user add, select,
pause, resume, announce, and relaunch transfers. Clicking a browser magnet or
torrent file starts the app through the desktop entry’s `%U` argument. The
pure Krypton transfer layer now includes SHA-1, bencode descriptor parsing and
info-hash calculation, tracker HTTP request/response handling, compact peer
extraction, peer handshakes, metadata extension assembly/validation, piece
request scheduling, piece SHA-1 verification, and binary file read/write
adapters. The announce path can fetch magnet metadata, schedule a peer piece
request, verify completed pieces, and persist a completed single-file payload.
No Rust transfer code is linked into this edition.

## Build on an AArch64 Linux host

The build must run with the matching AArch64 Krypton driver and stdlib checkout:

```sh
export KRYPTON_ROOT=/path/to/krypton
cd /path/to/orbit
"$KRYPTON_ROOT/bootstrap/kcc_driver_linux_aarch64" \
  --native linux-krypton/orbit.k \
  -o native/target/linux-krypton-aarch64/orbit-krypton
native/target/linux-krypton-aarch64/orbit-krypton --smoke
```

`--smoke` runs the K-owned model and transfer-protocol checks. To exercise the
tracker path for a magnet that contains an HTTP `tr=` parameter, pass it as:

```sh
native/target/linux-krypton-aarch64/orbit-krypton \
  --announce 'magnet:?xt=urn:btih:...&tr=http%3A%2F%2Ftracker.example%2Fannounce'
```

The smoke run is headless and validates magnet parsing, K-owned model creation,
pause/resume state, and persistence. To run the UI from a Wayland session:

```sh
native/target/linux-krypton-aarch64/orbit-krypton
```

To package the isolated edition, run the KryptScript builder from this
directory:

```sh
"$KRYPTON_ROOT/bootstrap/kcc_driver_linux_aarch64" \
  --native linux-krypton/build.ks \
  -o native/target/linux-krypton-build
native/target/linux-krypton-build
```

The package is `native/target/orbit-krypton-linux-aarch64.tar.gz`, with a
matching SHA-256 file. Install the binary and desktop entry into a user-owned
directory, then register the entry for the two supported browser routes:

```sh
install -Dm755 orbit-krypton "$HOME/.local/bin/orbit-krypton"
install -Dm644 orbit-krypton.desktop \
  "$HOME/.local/share/applications/orbit-krypton.desktop"
install -Dm644 orbit-krypton.png \
  "$HOME/.local/share/icons/hicolor/256x256/apps/orbit-krypton.png"
update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
xdg-mime default orbit-krypton.desktop x-scheme-handler/magnet
xdg-mime default orbit-krypton.desktop application/x-bittorrent
```

## Build from Apple Silicon with an AArch64 Linux container

The checked-in toolchain binaries are Linux AArch64 ELF files, so use an
arm64 Linux container or an AArch64 Linux host. Docker Desktop can run the
same target image:

```sh
docker run --rm --platform linux/arm64 \
  -v "$PWD:/orbit" -w /orbit ubuntu:24.04 \
  /bin/sh -lc 'export KRYPTON_ROOT=/orbit/../krypton; \
    "$KRYPTON_ROOT/bootstrap/kcc_driver_linux_aarch64" --native \
    linux-krypton/orbit.k -o native/target/linux-krypton-aarch64/orbit-krypton; \
    native/target/linux-krypton-aarch64/orbit-krypton --smoke'
```

The Wayland UI needs a real Wayland compositor. A headless container should
run `--smoke` only.
