import "../engine/core.k"
import "../engine/sha1.k"
import "../engine/sha256.k"
import "../engine/bencode.k"
import "../engine/metainfo.k"
import "../engine/magnet.k"
import "../engine/wire.k"
import "../engine/extension.k"
import "../engine/tracker.k"
import "../engine/pex.k"
import "../engine/pieces.k"
import "../engine/store.k"
import "../engine/json.k"
import "../engine/settings.k"
import "../engine/session.k"
import "../engine/platform.k"
import "../engine/disk.k"
import "../engine/persist.k"
import "../engine/tls.k"
import "../engine/driver.k"
import "../engine/dht.k"
import "../engine/upnp.k"
import "../engine/discovery.k"
import "../engine/engine.k"
import "k:platform/all"
import "k:wayland"
import "k:kapsuleui/geometry"
import "k:kapsuleui/view"
import "k:kapsuleui/compositor"
import "k:socam_linux/events"
import "k:socam_linux/delegate"
import "k:socam_linux/app"
import "k:socam_linux/window"
import "canvas.k"
import "desktop.k"
import "ui.k"
import "window.k"

func fail(message) {
    printErr(textCat("Orbit: ", message))
    exit(1)
}

just run {
    platInit()
    let smoke = 0
    let sources = vecNew()
    let i = 0
    while i < argCount() {
        let a = arg(i)
        i += 1
        if textEqual(a, "--install-desktop") {
            let r = desktopInstall()
            if !resultOk(r) { fail(resultError(r)) }
            print("Installed Orbit desktop launcher for this user")
            exit(0)
        }
        if textEqual(a, "--make-default") {
            let r = desktopMakeDefault()
            if !resultOk(r) { fail(resultError(r)) }
            print("Orbit handles .torrent files and magnet links")
            exit(0)
        }
        if textEqual(a, "--smoke") { smoke = 1 }
        let s = desktopNormalize(a)
        if desktopSupported(s) { vecPush(sources, s) }
    }
    if smoke && textEmpty(platEnv("ORBIT_DATA_DIR")) { fail("--smoke requires an isolated ORBIT_DATA_DIR") }
    let act = activationStart(activationAddr(), sources)
    if act == -1 { exit(0) }
    let dataDir = persistDataDir()
    let lock = persistLock(dataDir)
    if !resultOk(lock) { fail(resultError(lock)) }
    let opts = engineOptions()
    if smoke || textEqual(platEnv("ORBIT_LOOPBACK_ONLY"), "1") { opts = engineTestOptions() }
    let u = uiNew(dataDir, persistDownloadDir(), opts, sources, wlFontLoad())
    uiSetActivation(u, act)
    let w = winOpen(u, 1260, 820, "Orbit — Krypton Torrent Client")
    if w == 0 {
        uiClose(u)
        fail("could not open a Wayland window")
    }
    let clock = platClock()
    let frames = 0
    let nextFrame = 0
    while !uiQuitting(u) && !winClosed(w) {
        let got = winPump(w, 0)
        while got { got = winPump(w, 0) }
        winRepeat(w)
        uiTick(u, 15)
        let now = platNow(clock)
        if winConfigured(w) && (uiDirty(u) || winConfigured(w) == 2) && now >= nextFrame {
            if uiDirty(u) { uiDraw(u) }
            winPresent(w)
            nextFrame = now + 30
            frames += 1
        }
        if smoke {
            if frames >= 3 && !textEqual(uiCoreState(u), "starting") {
                print("PASS: Linux native window rendered with the torrent core available")
                break
            }
            if now > 10000 { fail("smoke test timed out") }
            uiInvalidate(u)
        }
    }
    winClose(w)
    uiClose(u)
    platClose(resultValue(lock))
}
