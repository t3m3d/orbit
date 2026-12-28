# Orbit Krypton for Linux

The Krypton Linux app runs the engine in `engine/` inside a Socam Wayland
window and draws with KapsuleUI surfaces and Orbit's palette. It supports
x86-64 and AArch64.

Fresh profiles stay Offline until the user confirms Network Setup. The app
shares its settings, policies, and data directory with the Rust build.

## Build

From the repository root, with a Krypton checkout that has `k:platform`:

```sh
export KRYPTON_ROOT=/path/to/krypton
"$KRYPTON_ROOT/kr" linux-krypton/build.ks
"$KRYPTON_ROOT/kr" linux-krypton/build.ks --aarch64
```

The binary is `native/target/linux-krypton-<arch>/orbit-krypton`, and the
package is `native/target/orbit-krypton-linux-<arch>.tar.gz`.

## Run

```sh
native/target/linux-krypton-x86_64/orbit-krypton
native/target/linux-krypton-x86_64/orbit-krypton 'magnet:?xt=urn:btih:...'
native/target/linux-krypton-x86_64/orbit-krypton --install-desktop
native/target/linux-krypton-x86_64/orbit-krypton --make-default
```

A second launch forwards its magnet links and `.torrent` files to the running
instance. `--install-desktop` copies the binary to `~/.local/lib/orbit/orbit`
and writes a launcher for the current user.

`ORBIT_DATA_DIR` and `ORBIT_DOWNLOAD_DIR` override the default folders.
`ORBIT_LOOPBACK_ONLY=1` limits networking to localhost.

## Tests

The interface is tested headlessly by `linux-krypton/test_ui.k`:

```sh
"$KRYPTON_ROOT/kr" engine/test.ks ui
```

To check that a window opens on a Wayland compositor:

```sh
ORBIT_DATA_DIR="$(mktemp -d)" native/target/linux-krypton-x86_64/orbit-krypton --smoke
```

## Limits

- Keyboard input uses the US layout.
- Copy and paste need `wl-copy` and `wl-paste` from wl-clipboard.
- Paths are typed or pasted. There is no file picker or drag and drop.
- Closing the window quits Orbit. There is no tray icon.
