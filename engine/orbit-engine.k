import "core.k"
import "sha1.k"
import "sha256.k"
import "bencode.k"
import "metainfo.k"
import "magnet.k"
import "wire.k"
import "extension.k"
import "tracker.k"
import "pex.k"
import "pieces.k"
import "store.k"
import "json.k"
import "settings.k"
import "session.k"
import "platform.k"
import "disk.k"
import "persist.k"
import "tls.k"
import "driver.k"
import "dht.k"
import "upnp.k"
import "discovery.k"
import "engine.k"
import "bridge.k"
import "k:platform/all"

// orbit-engine <state-file>
// Reads JSON commands from stdin and writes state snapshots to state-file.

func fail(message) {
    printErr(message)
    exit(1)
}

func writeState(path, bytes) {
    let tmp = textCat(path, ".next")
    platRemove(tmp)
    let fd = platOpenNew(tmp, 384)
    if fd < 0 { fail(textCat("cannot write ", tmp)) }
    let rc = platWriteAll(fd, bytes)
    platClose(fd)
    if rc >= 0 { rc = platRename(tmp, path) }
    if rc < 0 { fail(textCat("cannot write ", path)) }
    emit 0
}

just run {
    platInit()
    if argCount() < 1 { fail("missing private state-file path") }
    let statePath = arg(0)
    let dataDir = persistDataDir()
    let lock = persistLock(dataDir)
    if !resultOk(lock) { fail(resultError(lock)) }
    let opts = engineOptions()
    if textEqual(platEnv("ORBIT_LOOPBACK_ONLY"), "1") { opts = engineTestOptions() }
    let r = bridgeNew(dataDir, persistDownloadDir(), opts)
    if !resultOk(r) { fail(resultError(r)) }
    let b = resultValue(r)
    let rd = bridgeReader()
    let buf = bufNew(65536)
    let clock = platClock()
    let next = 0
    while bridgeRunning(b) {
        let ready = platPollOne(0, platIn(), 0)
        if ready > 0 {
            let n = platRead(0, buf, 0, 65536)
            if n == 0 || (n < 0 && !platRetry(n)) {
                recSet(b, 8, 0)
            } else if n > 0 && !bridgeFeed(b, rd, buf, n) {
                recSet(b, 8, 0)
            }
        }
        bridgeStep(b, 20)
        let now = platNow(clock)
        if now >= next {
            next = now + 150
            writeState(statePath, jsnEncode(bridgeState(b)))
            if !engineOnline(bridgeEngine(b)) { platCollect() }
        }
    }
    bridgeClose(b)
    platClose(resultValue(lock))
}
