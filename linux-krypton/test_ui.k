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
import "canvas.k"
import "desktop.k"
import "ui.k"


// Suite: [0 name, 1 passed, 2 failed]
func suiteNew(name) {
    let s = recNew(3)
    recSet(s, 0, name)
    print(textCat("suite ", name))
    emit s
}

func check(s, label, cond) {
    if cond {
        recSet(s, 1, recGet(s, 1) + 1)
        emit 1
    }
    recSet(s, 2, recGet(s, 2) + 1)
    print(textCat("[FAIL] ", label))
    emit 0
}

func checkInt(s, label, actual, expected) {
    if actual == expected { emit check(s, label, 1) }
    emit check(s, `{label}: got {toStr(actual)}, want {toStr(expected)}`, 0)
}

func checkText(s, label, actual, expected) {
    if textEqual(actual, expected) { emit check(s, label, 1) }
    emit check(s, `{label}: got <{actual}>, want <{expected}>`, 0)
}

func checkWide(s, label, actual, expected) {
    emit checkText(s, label, wideText(actual), expected)
}

func checkHex(s, label, actual, expected) {
    if actual == 0 { emit check(s, `{label}: got nothing`, 0) }
    emit checkText(s, label, binHex(actual), expected)
}

func checkOk(s, label, r) {
    if resultOk(r) { emit check(s, label, 1) }
    emit check(s, `{label}: {resultError(r)}`, 0)
}

func checkErr(s, label, r, fragment) {
    if resultOk(r) { emit check(s, `{label}: unexpectedly succeeded`, 0) }
    if textFind(resultError(r), fragment, 0) < 0 {
        emit check(s, `{label}: got error <{resultError(r)}>, want <{fragment}>`, 0)
    }
    emit check(s, label, 1)
}

func suiteDone(s) {
    let passed = recGet(s, 1)
    let failed = recGet(s, 2)
    print(`{recGet(s, 0)}: {toStr(passed)} passed, {toStr(failed)} failed`)
    if failed > 0 || passed == 0 { exit(1) }
    print(textCat("[PASS] ", recGet(s, 0)))
    emit 0
}

// Drops the first byte. Lets tests spell numeric text without colliding
// with other numeric literals in the x86-64 backend's string table.
func lit(s) { emit textSlice(s, 1, len(s)) }

func wideOf(text) { emit parseValue(wideParse(text)) }

func patternBytes(n, seed) {
    let b = binZeroed(n)
    let i = 0
    while i < n {
        binPut(b, i, bitAnd(i * 31 + seed, 255))
        i += 1
    }
    emit b
}

func scratchJoin(dir, name) { emit textCat3(dir, "/", name) }

func scratchDir() {
    let base = environ("TMPDIR")
    if textEmpty(base) { base = "/tmp" }
    let dir = scratchJoin(base, textCat("orbit-test-", binHex(platRandom(8))))
    if platMkdir(dir, 448) < 0 {
        print("[FAIL] cannot create scratch directory")
        exit(1)
    }
    emit dir
}

func scratchRemove(path) {
    let kind = platLinkKind(path)
    if kind == 0 { emit 0 }
    if kind != 2 { emit platRemove(path) }
    let names = platList(path)
    let i = 0
    while names != 0 && i < vecLen(names) {
        scratchRemove(scratchJoin(path, vecAt(names, i)))
        i += 1
    }
    emit platRmdir(path)
}

// Waits until fd is ready and returns the event bits.
func scratchWait(fd, events) { emit platPollOne(fd, events, 2000) }
func fxContent(n, seed) {
    let b = binZeroed(n)
    let i = 0
    let x = seed
    while i < n {
        x = bitAnd(x * 75 + 74, 65535)
        binPut(b, i, shr(x, 8))
        i += 1
    }
    emit b
}

func fxTorrent(data, plen, name, announce) {
    let pieces = binNew(20)
    let off = 0
    while off < binLen(data) {
        let n = min(plen, binLen(data) - off)
        binAppendBytes(pieces, sha1Range(data, off, n))
        off += n
    }
    let info = benDict()
    benSet(info, "name", benText(name))
    benSet(info, "piece length", benSmall(plen))
    benSet(info, "pieces", benStr(pieces))
    benSet(info, "length", benSmall(binLen(data)))
    let root = benDict()
    benSet(root, "info", info)
    if !textEmpty(announce) { benSet(root, "announce", benText(announce)) }
    emit resultValue(torrentParse(benEncode(root)))
}

func press(s, u, action, key) {
    uiDraw(u)
    let h = uiFindHit(u, action, key)
    if !check(s, textCat3("finds ", action, textCat(" ", key)), h != 0) { emit 0 }
    uiClick(u, uiHitX(h), uiHitY(h))
    uiTick(u, 0)
    uiRefresh(u)
    uiDraw(u)
    emit 1
}

func testDesktop(s, dir) {
    checkText(s, "file url", desktopNormalize("file:///tmp/Legal%20file.torrent"), "/tmp/Legal file.torrent")
    checkText(s, "localhost url", desktopNormalize("file://localhost/tmp/a+b.torrent"), "/tmp/a+b.torrent")
    checkText(s, "remote url", desktopNormalize("file://remote-host/tmp/file.torrent"), "")
    checkText(s, "magnet kept", desktopNormalize("magnet:?xt=urn:btih:abc"), "magnet:?xt=urn:btih:abc")
    check(s, "supported", desktopSupported("/a/b.TORRENT") && desktopSupported("HTTPS://x/y"))
    check(s, "unsupported", !desktopSupported("ftp://x/y.torrent") && !desktopSupported("/a/b.txt"))
    let e = resultValue(desktopEntry("/home/Test User/100%/orbit"))
    check(s, "exec line", textFind(e, "Exec=\"/home/Test User/100%%/orbit\" %U\n", 0) >= 0)
    check(s, "mime line", textFind(e, "MimeType=application/x-bittorrent;x-scheme-handler/magnet;", 0) >= 0)
    checkErr(s, "newline path", desktopEntry("/bad\npath"), "newlines")
    checkText(s, "escapes", resultValue(desktopExecPath("/a/\"$`\\b")), "\"/a/\\\\\"\\\\$\\\\`\\\\\\\\b\"")

    let r = desktopRun("echo", desktopArgs("hello", "", ""), 1)
    if checkOk(s, "runs a tool", r) { checkText(s, "tool output", resultValue(r), "hello\n") }
    checkErr(s, "failing tool", desktopRun("false", vecNew(), 1), "failed")
    checkErr(s, "missing tool", desktopRun("orbit-no-such-tool", vecNew(), 1), "not installed")
    checkOk(s, "detached tool", desktopRun("true", vecNew(), 0))

    let probe = platListen(platAddrLoopback(0))
    let a = platAddrLoopback(platLocalPort(probe))
    platSockClose(probe)
    let l = activationStart(a, vecNew())
    check(s, "activation listens", l >= 0)
    let srcs = vecNew()
    vecPush(srcs, "magnet:?xt=urn:btih:abc")
    vecPush(srcs, "/tmp/x.torrent")
    vecPush(srcs, "nonsense")
    checkInt(s, "second instance forwards", activationStart(a, srcs), -1)
    let got = activationPoll(l)
    checkInt(s, "forwarded count", vecLen(got), 2)
    if vecLen(got) == 2 { checkText(s, "forwarded path", vecAt(got, 1), "/tmp/x.torrent") }
    platSockClose(l)

    let w = scratchJoin(dir, "watch")
    platMkdirAll(scratchJoin(w, "sub"), 448)
    platWriteFile(scratchJoin(w, "a.torrent"), binFromText("x"), 384)
    platWriteFile(scratchJoin(w, "sub/b.torrent"), binFromText("x"), 384)
    platWriteFile(scratchJoin(w, "c.txt"), binFromText("x"), 384)
    checkInt(s, "watch files", vecLen(watchCollect(w, 0, vecNew())), 2)
    emit 0
}

func testCanvas(s, font) {
    let c = canvasNew(100, 40, font)
    let red = ink(colorRGB(200, 10, 20))
    canvasFill(c, -10, -10, 50, 30, red)
    checkInt(s, "fill", canvasPixel(c, 0, 0), red)
    checkInt(s, "pixel in native range", red, 200 + 10 * 256 + 20 * 65536)
    checkInt(s, "outside fill", canvasPixel(c, 45, 0), 0)
    let buf = getField(canvasSurface(c), "buf")
    check(s, "rgba order", bufGetByte(buf, 0) == 200 && bufGetByte(buf, 1) == 10 && bufGetByte(buf, 2) == 20)
    checkInt(s, "text end", canvasText(c, 0, 20, "abc", red, 100), 24)
    checkInt(s, "text clipped", canvasText(c, 0, 20, "abcdefgh", red, 32), 32)
    checkText(s, "glyphs", binText(canvasGlyphs("a · b…")), "a - b...")
    checkInt(s, "slashed zero", bufGetByte(font, 16 * 16 + 9), 126)
    check(s, "backslash glyph", bufGetByte(font, 60 * 16 + 4) != 0)
    checkInt(s, "key a", uiKeyChar(30, 0), 97)
    checkInt(s, "key A", uiKeyChar(30, 1), 65)
    checkInt(s, "key q", uiKeyChar(16, 0), 113)
    checkInt(s, "key z", uiKeyChar(44, 0), 122)
    checkInt(s, "key slash", uiKeyChar(53, 0), 47)
    checkInt(s, "key question", uiKeyChar(53, 1), 63)
    checkInt(s, "key colon", uiKeyChar(39, 1), 58)
    checkInt(s, "key 1", uiKeyChar(2, 0), 49)
    checkInt(s, "key backslash", uiKeyChar(43, 0), 92)
    checkInt(s, "key space", uiKeyChar(57, 0), 32)
    checkInt(s, "no char", uiKeyChar(28, 0), 0)
    emit 0
}

func testUi(s, dir, font) {
    let data = scratchJoin(dir, "data")
    let dl = scratchJoin(dir, "dl")
    let t = fxTorrent(fxContent(20000, 4), 16384, "sample", "")
    let src = scratchJoin(dir, "sample.torrent")
    platWriteFile(src, torrentEncode(t), 384)

    let u = uiNew(data, dl, engineTestOptions(), vecPush(vecNew(), src), font)
    uiResize(u, 1260, 820)
    uiTick(u, 0)
    checkText(s, "setup shown", uiModal(u), "setup")
    checkText(s, "starts locked", uiCoreState(u), "locked")
    check(s, "offline until consent", !engineOnline(uiEngine(u)))
    uiDraw(u)
    checkInt(s, "sidebar color", canvasPixel(uiCanvas(u), 5, 400), uiInk(u, 1))
    check(s, "modal blocks chrome", uiFindHit(u, "settings", "") == 0)
    press(s, u, "mode", "network_mode")
    checkText(s, "mode cycles", cfgText(uiEditor(u), "network_mode"), "download_only")
    check(s, "still offline", !engineOnline(uiEngine(u)))
    press(s, u, "save", "")
    uiTick(u, 0)
    checkText(s, "online after consent", uiCoreState(u), "online")
    check(s, "download only", engineUploadsBlocked(uiEngine(u)))
    checkText(s, "startup source previewed", uiModal(u), "preview")
    checkInt(s, "settings saved", platKind(prefsPath(data)), 1)

    press(s, u, "all", "selected")
    press(s, u, "toggle", "start_paused")
    press(s, u, "field", "download_limit_kib")
    uiKey(u, 2)
    uiKey(u, 3)
    checkInt(s, "typed number", cfgInt(uiDraft(u), "download_limit_kib"), 12)
    uiKey(u, 14)
    checkInt(s, "backspace", cfgInt(uiDraft(u), "download_limit_kib"), 1)
    uiKey(u, 1)
    press(s, u, "add", "")
    checkText(s, "added", uiNotice(u), "Added sample")
    checkInt(s, "one row", jsnCount(uiRows(u)), 1)
    checkText(s, "paused row", cfgText(jsnItem(uiRows(u), 0), "status"), "Paused")

    press(s, u, "resume", "")
    checkText(s, "resumed", uiNotice(u), "Transfer resumed")
    press(s, u, "pause", "")
    checkText(s, "paused", uiNotice(u), "Transfer paused")
    press(s, u, "turtle", "")
    checkText(s, "turtle", uiNotice(u), "Global speed limits updated")
    press(s, u, "resume_all", "")
    press(s, u, "pause_all", "")
    checkText(s, "pause all", uiNotice(u), "Paused 1 transfers")

    press(s, u, "field", "search")
    uiType(u, "zzz")
    checkInt(s, "search hides", vecLen(uiVisible(u)), 0)
    uiSetMods(u, 4)
    uiKey(u, 22)
    uiSetMods(u, 0)
    uiType(u, "SAMP")
    checkInt(s, "search finds", vecLen(uiVisible(u)), 1)
    uiKey(u, 1)
    press(s, u, "sort", "")

    press(s, u, "field", "tag")
    uiType(u, "linux")
    uiScroll(u, 200)
    press(s, u, "policy", "")
    checkText(s, "policy applied", uiNotice(u), "Transfer policy updated")
    checkText(s, "tag saved", cfgText(jsnGet(jsnItem(uiRows(u), 0), "policy"), "tag"), "linux")
    uiScroll(u, 400)
    press(s, u, "files", "")
    checkText(s, "files applied", uiNotice(u), "File selection updated")
    uiScroll(u, -100000)

    uiResize(u, 900, 620)
    uiDraw(u)
    checkInt(s, "resized", canvasWidth(uiCanvas(u)), 900)
    press(s, u, "settings", "")
    press(s, u, "toggle", "dht_enabled")
    press(s, u, "save", "")
    checkText(s, "settings applied", uiNotice(u), "Settings saved and applied")
    check(s, "dht off", !cfgBool(uiSettings(u), "dht_enabled"))
    checkInt(s, "row restored", jsnCount(uiRows(u)), 1)
    press(s, u, "about", "")
    uiKey(u, 1)
    checkText(s, "escape closes", uiModal(u), "")

    press(s, u, "field", "source")
    uiType(u, "ftp://nope")
    uiKey(u, 28)
    check(s, "bad source", textFind(uiError(u), "Orbit accepts", 0) == 0)
    press(s, u, "remove", "")
    checkText(s, "remove prompt", uiModal(u), "remove")
    press(s, u, "forget", "")
    checkInt(s, "removed", jsnCount(uiRows(u)), 0)

    // Watch folder
    let w = scratchJoin(dir, "w2")
    platMkdir(w, 448)
    platWriteFile(scratchJoin(w, "s.torrent"), torrentEncode(t), 384)
    cfgSetBool(uiSettings(u), "watch_enabled", 1)
    cfgSetText(uiSettings(u), "watch_folder", w)
    uiTick(u, 0)
    uiTick(u, 0)
    checkText(s, "watch preview", uiModal(u), "preview")
    press(s, u, "cancel", "")
    recSet(u, 31, 0)
    uiTick(u, 0)
    checkText(s, "watch seen once", uiModal(u), "")

    press(s, u, "quit", "")
    check(s, "quits", uiQuitting(u))
    uiClose(u)
    emit 0
}

just run {
    platInit()
    let s = suiteNew("ui")
    let dir = scratchDir()
    let font = canvasFont()
    testDesktop(s, dir)
    testCanvas(s, font)
    testUi(s, dir, font)
    scratchRemove(dir)
    suiteDone(s)
}
