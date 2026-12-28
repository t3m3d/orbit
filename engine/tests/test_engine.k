import "../core.k"
import "../sha1.k"
import "../sha256.k"
import "../bencode.k"
import "../metainfo.k"
import "../magnet.k"
import "../wire.k"
import "../extension.k"
import "../tracker.k"
import "../pex.k"
import "../pieces.k"
import "../store.k"
import "../json.k"
import "../settings.k"
import "../session.k"
import "../platform.k"
import "../disk.k"
import "../persist.k"
import "../tls.k"
import "../driver.k"
import "../dht.k"
import "../upnp.k"
import "../discovery.k"
import "harness.k"
import "k:platform/all"
import "../engine.k"
import "../bridge.k"
import "scratch.k"
import "fixtures.k"

func lastEvent(e, kind) {
    let found = 0
    let ev = engineNextEvent(e)
    while ev != 0 {
        if textEqual(eventKind(ev), kind) { found = ev }
        ev = engineNextEvent(e)
    }
    emit found
}

func eventOf(e, kind) {
    let ev = lastEvent(e, kind)
    if ev == 0 { emit "" }
    emit eventText(ev)
}

func settingsFor(dir, mode) {
    let p = prefsNew(scratchJoin(dir, "dl"))
    prefsSetMode(p, mode, 1)
    cfgSetBool(p, "dht_enabled", 0)
    cfgSetText(p, "default_share_policy", "seed")
    cfgSetInt(p, "default_seed_ratio_percent", 0)
    emit p
}

func requestFor(draft) {
    let q = cfgCopy(draft)
    jsnRemove(q, "total")
    let files = jsnGet(q, "files")
    jsnRemove(q, "files")
    let sel = jsnArray()
    let i = 0
    while i < jsnCount(files) {
        jsnPush(sel, jsnInt(i))
        i += 1
    }
    jsnSet(q, "selected_files", sel)
    emit q
}

func testOffline(s, dir) {
    let e = engineStart(scratchJoin(dir, "dl"), scratchJoin(dir, "off"), prefsNew(scratchJoin(dir, "dl")), engineTestOptions())
    check(s, "locked", lastEvent(e, "network_locked") != 0)
    check(s, "offline engine", !engineOnline(e))
    engineSetLimits(e, 1, 1)
    check(s, "limits ignored offline", engineNextEvent(e) == 0)
    enginePause(e, 1)
    check(s, "offline refuses", textFind(eventOf(e, "error"), "Offline mode", 0) >= 0)
    checkInt(s, "no rows", jsnCount(engineSnapshot(e)), 0)
    engineShutdown(e)
    check(s, "stopped", lastEvent(e, "stopped") != 0)
    emit 0
}

func testEngine(s, dir) {
    let data = fxContent(80000, 1)
    let seed = fxDriver("standard", 1, 1)
    let tr = fxTracker(driverListenPort(seed))
    let t = fxTorrent(data, 16384, "payload", fxTrackerUrl(tr))
    let st = storeMemory(t)
    storeWrite(st, wideZero(), data, 0, binLen(data))
    let sx = resultValue(sessionAddTorrent(driverSession(seed), t, st))
    storeRecheck(st, xferPicker(sx))
    xferRefresh(sx)
    let src = scratchJoin(dir, "payload.torrent")
    platWriteFile(src, torrentEncode(t), 384)

    let dataDir = scratchJoin(dir, "data")
    let p = settingsFor(dir, "standard")
    cfgSetBool(p, "auto_delete_torrent", 1)
    let e = engineStart(cfgText(p, "default_download_dir"), dataDir, p, engineTestOptions())
    check(s, "ready", lastEvent(e, "ready") != 0)
    check(s, "uploads allowed", !engineUploadsBlocked(e))

    let bad = scratchJoin(dir, "bad.torrent")
    platWriteFile(bad, binFromText("not a valid bencoded torrent"), 384)
    enginePreview(e, bad)
    check(s, "malformed preview", lastEvent(e, "preview_failed") != 0)

    enginePreview(e, src)
    let ev = lastEvent(e, "preview_ready")
    check(s, "preview", ev != 0)
    let draft = eventPayload(ev)
    checkText(s, "draft name", cfgText(draft, "name"), "payload")
    check(s, "draft deletes source", cfgBool(draft, "delete_source_when_complete"))
    let q = requestFor(draft)
    let none = cfgCopy(q)
    jsnSet(none, "selected_files", jsnArray())
    engineAdd(e, none)
    checkText(s, "empty selection", eventOf(e, "error"), "select at least one file before starting the transfer")
    engineAdd(e, q)
    checkText(s, "added", eventOf(e, "notice"), "Added payload")
    engineAdd(e, q)
    checkText(s, "duplicate", eventOf(e, "error"), "this torrent is already managed by Orbit")

    let completed = 0
    let c = platClock()
    while platNow(c) < 20000 && completed == 0 {
        engineStep(e, 2)
        driverStep(seed, 2)
        fxTrackerStep(tr)
        completed = lastEvent(e, "completion")
    }
    check(s, "completed", completed != 0)
    if completed != 0 { checkText(s, "completion text", jsnValue(eventPayload(completed)), "kept in Orbit · source .torrent deleted") }
    checkInt(s, "source deleted", platKind(src), 0)
    check(s, "file written", binEqual(resultValue(platReadFile(scratchJoin(dir, "dl/payload"), 100000)), data))
    let row = jsnItem(engineSnapshot(e), 0)
    let id = cfgInt(row, "id")
    checkText(s, "seeding", cfgText(row, "status"), "Seeding")
    check(s, "finished", cfgBool(row, "finished"))
    checkWide(s, "downloaded", cfgWide(row, "downloaded"), lit("#80000"))
    checkWide(s, "file progress", cfgWide(jsnItem(jsnGet(row, "files"), 0), "downloaded"), lit("#80000"))
    checkOk(s, "row encodes", jsnDecode(jsnEncode(row)))

    enginePause(e, id)
    checkText(s, "paused", eventOf(e, "notice"), "Transfer paused")
    engineResume(e, id)
    checkText(s, "resumed", eventOf(e, "notice"), "Transfer resumed")
    enginePause(e, 999)
    check(s, "missing id", lastEvent(e, "error") != 0)
    engineSetLimits(e, 0, 0)
    checkText(s, "limits", eventOf(e, "notice"), "Global speed limits updated")
    engineSetMaxActive(e, 2)
    checkText(s, "max active", eventOf(e, "notice"), "Download queue limited to 2 active transfers")
    engineUpdateFiles(e, id, vecPush(vecNew(), 0))
    checkText(s, "files", eventOf(e, "notice"), "File selection updated")
    enginePauseAll(e)
    checkText(s, "pause all", eventOf(e, "notice"), "Paused 1 transfers")
    engineResumeAll(e)
    checkText(s, "resume all", eventOf(e, "notice"), "Resumed 1 transfers")

    let pol = cfgCopy(jsnGet(row, "policy"))
    cfgSetText(pol, "share_policy", "stop_when_complete")
    engineUpdatePolicy(e, torrentInfoHashHex(t), pol)
    checkText(s, "policy", eventOf(e, "notice"), "Transfer policy updated")
    engineMaintain(e)
    check(s, "stop policy applied", lastEvent(e, "completion") != 0)
    engineResume(e, id)
    check(s, "resume blocked", lastEvent(e, "error") != 0)
    engineShutdown(e)

    e = engineStart(cfgText(p, "default_download_dir"), dataDir, p, engineTestOptions())
    let rows = engineSnapshot(e)
    checkInt(s, "restored", jsnCount(rows), 1)
    row = jsnItem(rows, 0)
    checkText(s, "restored complete", cfgText(row, "status"), "Complete")
    checkText(s, "restored state", cfgText(row, "state"), "paused")
    engineRemove(e, cfgInt(row, "id"), 1)
    checkText(s, "deleted", eventOf(e, "notice"), "Transfer and downloaded data deleted")
    checkInt(s, "data gone", platKind(scratchJoin(dir, "dl/payload")), 0)
    checkInt(s, "policy gone", jsnCount(enginePolicies(e)), 0)

    // Magnet preview.
    let magnet = textCat3(torrentMagnet(t), "&x.pe=127.0.0.1:", toStr(driverListenPort(seed)))
    enginePreview(e, magnet)
    ev = 0
    c = platClock()
    while platNow(c) < 10000 && ev == 0 {
        engineStep(e, 2)
        driverStep(seed, 2)
        fxTrackerStep(tr)
        ev = lastEvent(e, "preview_ready")
    }
    check(s, "magnet preview", ev != 0)
    checkInt(s, "preview not listed", jsnCount(engineSnapshot(e)), 0)
    if ev != 0 {
        q = requestFor(eventPayload(ev))
        cfgSetBool(q, "start_paused", 1)
        engineAdd(e, q)
        checkText(s, "magnet added", eventOf(e, "notice"), "Added payload")
        row = jsnItem(engineSnapshot(e), 0)
        checkText(s, "starts paused", cfgText(row, "status"), "Paused")
        engineRemove(e, cfgInt(row, "id"), 0)
        checkText(s, "forgot", eventOf(e, "notice"), "Transfer removed; downloaded files kept")
    }
    engineShutdown(e)
    driverClose(seed, 0)
    fxTrackerClose(tr)
    emit 0
}

func testHttpPreview(s, dir) {
    let t = fxTorrent(fxContent(1000, 2), 16384, "web", "")
    let body = torrentEncode(t)
    let l = platListen(platAddrLoopback(0))
    let p = settingsFor(dir, "download_only")
    let e = engineStart(cfgText(p, "default_download_dir"), scratchJoin(dir, "web"), p, engineTestOptions())
    check(s, "download only blocks", engineUploadsBlocked(e))
    enginePreview(e, textCat3("http://127.0.0.1:", toStr(platLocalPort(l)), "/a.torrent"))
    let ev = 0
    let buf = bufNew(4096)
    let c = platClock()
    while platNow(c) < 5000 && ev == 0 {
        engineStep(e, 2)
        let fd = platAccept(l, platAddrNew())
        if fd >= 0 {
            engineStep(e, 5)
            platRecv(fd, buf, 0, 4096)
            let out = binFromText(textCat3("HTTP/1.1 200 OK\r\nContent-Length: ", toStr(binLen(body)), "\r\n\r\n"))
            binAppendBytes(out, body)
            platSend(fd, binData(out), 0, binLen(out))
            platSockClose(fd)
        }
        ev = lastEvent(e, "preview_ready")
    }
    check(s, "http preview", ev != 0)
    engineShutdown(e)
    platSockClose(l)

    let broken = scratchJoin(dir, "broken")
    platMkdir(broken, 448)
    platWriteFile(policiesPath(broken), binFromText("[]"), 384)
    p = settingsFor(dir, "standard")
    e = engineStart(cfgText(p, "default_download_dir"), broken, p, engineTestOptions())
    check(s, "broken policies block uploads", engineUploadsBlocked(e))
    engineShutdown(e)
    emit 0
}

func send(b, text) {
    let rd = bridgeReader()
    let line = binFromText(textCat(text, "\n"))
    bridgeFeed(b, rd, binData(line), binLen(line))
    emit bridgeState(b)
}

func testBridge(s, dir) {
    let dataDir = scratchJoin(dir, "bridge")
    let dl = scratchJoin(dir, "bdl")
    let b = resultValue(bridgeNew(dataDir, dl, engineTestOptions()))
    let st = bridgeState(b)
    checkInt(s, "protocol", cfgInt(st, "protocol"), 1)
    checkText(s, "offline status", cfgText(st, "status"), "Offline — torrent networking is off")
    check(s, "no error", jsnIsNull(jsnGet(st, "error")))
    st = send(b, "{\"action\":\"preview\",\"source\":\"/x.torrent\"}")
    checkText(s, "offline preview", cfgText(st, "error"), "Choose Download Only or Standard before importing a torrent.")
    st = send(b, "{\"action\":\"pause_all\",\"extra\":1}")
    checkText(s, "unknown field", cfgText(st, "error"), "unknown field extra")
    st = send(b, "nope")
    check(s, "bad json", cfgHas(st, "error"))
    st = send(b, textCat3("{\"action\":\"configure\",\"mode\":\"download_only\",\"destination\":\"", dl, "\",\"dht\":false,\"remember\":true,\"down_kib\":0,\"up_kib\":0}"))
    check(s, "configured", jsnIsNull(jsnGet(st, "error")))
    checkText(s, "download only status", cfgText(st, "status"), "Download Only — piece uploads blocked")
    checkText(s, "remembered", cfgText(jsnGet(st, "settings"), "startup_network_policy"), "remember_choice")

    let t = fxTorrent(fxContent(1000, 3), 16384, "b", "")
    let src = scratchJoin(dir, "b.torrent")
    platWriteFile(src, torrentEncode(t), 384)
    st = send(b, "{\"action\":\"preview\",\"source\":\"ftp://x\"}")
    check(s, "unsupported source", cfgHas(st, "error"))
    st = send(b, textCat3("{\"action\":\"preview\",\"source\":\"", src, "\"}"))
    let draft = jsnGet(st, "preview")
    check(s, "bridge preview", jsnIsObject(draft))
    let q = requestFor(draft)
    cfgSetBool(q, "start_paused", 1)
    let cmd = jsnObject()
    jsnSet(cmd, "action", jsnStr("add"))
    jsnSet(cmd, "request", q)
    st = send(b, binText(jsnEncode(cmd)))
    check(s, "bridge add", jsnIsNull(jsnGet(st, "error")) && jsnIsNull(jsnGet(st, "preview")))
    checkInt(s, "bridge row", jsnCount(jsnGet(st, "torrents")), 1)
    let id = cfgInt(jsnItem(jsnGet(st, "torrents"), 0), "id")
    st = send(b, textCat3("{\"action\":\"resume\",\"id\":", toStr(id), "}"))
    checkText(s, "bridge resume", cfgText(st, "status"), "Transfer resumed")
    st = send(b, textCat3("{\"action\":\"forget\",\"id\":", toStr(id), "}"))
    checkInt(s, "bridge forget", jsnCount(jsnGet(st, "torrents")), 0)
    st = send(b, "{\"action\":\"dismiss_preview\"}")
    check(s, "dismiss", jsnIsNull(jsnGet(st, "error")))
    send(b, "{\"action\":\"shutdown\"}")
    check(s, "shutdown", !bridgeRunning(b))
    bridgeClose(b)
    b = resultValue(bridgeNew(dataDir, dl, engineTestOptions()))
    checkText(s, "choice remembered", cfgText(bridgeState(b), "status"), "Download Only — piece uploads blocked")
    bridgeClose(b)
    emit 0
}

just run {
    platInit()
    let s = suiteNew("engine")
    let dir = scratchDir()
    testOffline(s, dir)
    testEngine(s, dir)
    testHttpPreview(s, dir)
    testBridge(s, dir)
    scratchRemove(dir)
    suiteDone(s)
}
