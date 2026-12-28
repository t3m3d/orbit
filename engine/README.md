# Orbit engine

The Krypton BitTorrent engine that will replace the Rust engine in `native/`.
The Rust engine stays in use until this one reaches parity.

## Modules

| File | Contents |
|---|---|
| `core.k` | Records, byte buffers, vectors, bytewise text helpers, hex and base32, wide integers, results |
| `sha1.k` | SHA-1 |
| `bencode.k` | Strict bencode decoding and canonical encoding |
| `metainfo.k` | v1 `.torrent` and bare info-dictionary parsing |
| `magnet.k` | Magnet link parsing and building, percent encoding |
| `wire.k` | Peer handshake, message encoding, stream decoding, bitfields |
| `extension.k` | BEP 10 extension handshake and BEP 9 metadata exchange |
| `tracker.k` | Tracker URLs, peer addresses, HTTP announces, and UDP tracker packets |
| `pieces.k` | Piece selection, block assembly, file layout, and resume state |
| `json.k` | JSON reading and writing |
| `sha256.k` | SHA-256 for source `.torrent` fingerprints |
| `settings.k` | Settings, consent, network plans, transfer policies, completion rules, and storage preflight |
| `store.k` | Piece storage interface with an in-memory backend |
| `session.k` | Cooperative multi-peer transfer session |
| `driver.k` | Non-blocking socket driver for peers and HTTP and UDP trackers |
| `persist.k` | Settings, policies, data-directory lock, and session database on disk |
| `disk.k` | Disk-backed piece storage with symlink and overwrite protection |
| `pex.k` | BEP 11 peer exchange messages |
| `dht.k` | BEP 5 mainline DHT |
| `upnp.k` | UPnP gateway discovery and port mapping messages |
| `discovery.k` | Runs DHT and UPnP in the driver loop |
| `tls.k` | Verified HTTPS connections through the system `openssl` program |
| `engine.k` | Engine commands, events, and transfer snapshots |
| `bridge.k` | The `orbit-engine` JSON command and state protocol |
| `orbit-engine.k` | Bridge process entry point: `orbit-engine <state-file>` |
| `platform.k` | Files, sockets, polling, name lookup, clocks, and randomness over `k:platform` |

## Conventions

- Engine records are mutable slot arrays. Use the named accessors. Test for a missing record with `== 0` and compare identity with `recSame`.
- File lengths and torrent offsets are wide integers. Combine them only with the `wide*` functions. Buffer lengths, buffer offsets, and bencode ranges are native integers.
- Compare text with `textEqual`. Krypton's `==` treats `"01"` and `"1"` as equal.
- Fallible parsers return a result. Check `resultOk` and read `resultValue` or `resultError`.
- Krypton follows imports only one level deep, so each program lists every engine module it uses, with `core.k` first.
- Programs that use `platform.k` also import `k:platform/all`.

## Toolchain

The engine needs a Krypton checkout with the `k:platform` modules, the `linuxSyscall` primitive, and the tracing `gcCollect`. These are native Linux x86-64 and AArch64 only for now.

## Tests

From the repository root:

```sh
export KRYPTON_ROOT=/path/to/krypton
"$KRYPTON_ROOT/kr" engine/test.ks
"$KRYPTON_ROOT/kr" engine/test.ks --aarch64
"$KRYPTON_ROOT/kr" engine/test.ks bencode
```

Output goes to `native/target/engine-tests-<arch>/`. Tests use offline data, temporary directories, and localhost sockets.
