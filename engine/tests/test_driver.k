import "../core.k"
import "harness.k"
import "k:platform/all"
import "../sha1.k"
import "../bencode.k"
import "../metainfo.k"
import "../magnet.k"
import "../wire.k"
import "../extension.k"
import "../tracker.k"
import "../pieces.k"
import "../store.k"
import "../json.k"
import "../settings.k"
import "../session.k"
import "../platform.k"
import "../disk.k"
import "../driver.k"
import "scratch.k"
import "fixtures.k"

func seedOn(d, t, data) {
    let st = storeMemory(t)
    storeWrite(st, wideZero(), data, 0, binLen(data))
    let x = resultValue(sessionAddTorrent(driverSession(d), t, st))
    storeRecheck(st, xferPicker(x))
    xferRefresh(x)
    emit x
}

func pumpFor(a, b, tr, ms) {
    let c = platClock()
    while platNow(c) < ms {
        driverStep(a, 2)
        if b != 0 { driverStep(b, 2) }
        if tr != 0 { fxTrackerStep(tr) }
    }
    emit 0
}

func pumpUntilDone(a, b, tr, x, ms) {
    let c = platClock()
    while platNow(c) < ms && !xferComplete(x) {
        driverStep(a, 2)
        if b != 0 { driverStep(b, 2) }
        if tr != 0 { fxTrackerStep(tr) }
    }
    emit xferComplete(x)
}

func testHttp(s, dir) {
    let data = fxContent(200000, 1)
    let seed = fxDriver("standard", 1, 1)
    check(s, "listener", driverListenPort(seed) >= 20000)
    let tr = fxTracker(driverListenPort(seed))
    let t = fxTorrent(data, 32768, "payload", fxTrackerUrl(tr))
    let sx = seedOn(seed, t, data)
    let leech = fxDriver("download_only", 0, 2)
    checkInt(s, "no listener", driverListenPort(leech), 0)
    let root = scratchJoin(dir, "http")
    let st = resultValue(storeDisk(t, root, 0))
    let x = resultValue(sessionAddTorrent(driverSession(leech), t, st))
    check(s, "download completes", pumpUntilDone(leech, seed, tr, x, 20000))
    check(s, "bytes on disk", binEqual(resultValue(platReadFile(scratchJoin(root, "payload"), 300000)), data))
    check(s, "started announce", fxTrackerSaw(tr, "event=started"))
    checkWide(s, "no upload in download only", xferUploaded(x), lit("#0"))
    check(s, "seeder uploaded", wideGe(xferUploaded(sx), wide(200000)))
    pumpFor(leech, seed, tr, 100)
    check(s, "completed announce", fxTrackerSaw(tr, "event=completed"))
    xferPause(x)
    pumpFor(leech, seed, tr, 100)
    check(s, "stopped announce", fxTrackerSaw(tr, "event=stopped"))
    checkInt(s, "sockets released", driverSocketCount(leech), 0)
    checkInt(s, "peer saw disconnect", driverSocketCount(seed), 0)
    diskClose(st)
    driverClose(leech, 0)
    driverClose(seed, 0)
    fxTrackerClose(tr)
    emit 0
}

func testUdp(s) {
    let data = fxContent(50000, 2)
    let seed = fxDriver("standard", 1, 3)
    let tr = fxUdpTracker(driverListenPort(seed))
    let t = fxTorrent(data, 16384, "u", fxUdpUrl(tr))
    seedOn(seed, t, data)
    let leech = fxDriver("standard", 0, 4)
    let x = resultValue(sessionAddTorrent(driverSession(leech), t, storeMemory(t)))
    let c = platClock()
    while platNow(c) < 20000 && !xferComplete(x) {
        driverStep(leech, 2)
        driverStep(seed, 2)
        fxUdpStep(tr)
    }
    check(s, "udp tracker download", xferComplete(x))
    check(s, "udp announces", recGet(tr, 2) >= 2)
    check(s, "udp content", binEqual(storeMemoryFile(xferStore(x), 0), data))
    driverClose(leech, 0)
    driverClose(seed, 0)
    platSockClose(recGet(tr, 0))
    emit 0
}

func testMagnet(s) {
    let data = fxContent(60000, 3)
    let t = fxTorrent(data, 4096, "m", "")
    let seed = fxDriver("standard", 1, 5)
    seedOn(seed, t, data)
    let leech = fxDriver("standard", 0, 6)
    let m = resultValue(magnetParse(textCat3(torrentMagnet(t), "&x.pe=127.0.0.1:", toStr(driverListenPort(seed)))))
    let x = resultValue(sessionAddMagnet(driverSession(leech), m))
    let c = platClock()
    while platNow(c) < 10000 && xferTorrent(x) == 0 {
        driverStep(leech, 2)
        driverStep(seed, 2)
    }
    check(s, "magnet metadata", xferTorrent(x) != 0)
    if xferTorrent(x) != 0 {
        xferSetStore(x, storeMemory(xferTorrent(x)))
        check(s, "magnet download", pumpUntilDone(leech, seed, 0, x, 20000))
    }
    driverClose(leech, 0)
    driverClose(seed, 0)
    emit 0
}

func testFailures(s) {
    let data = fxContent(16384, 4)
    let tr = fxTracker(0)
    recSet(tr, 4, 1)
    let t = fxTorrent(data, 16384, "f", fxTrackerUrl(tr))
    let d = fxDriver("standard", 0, 7)
    let x = resultValue(sessionAddTorrent(driverSession(d), t, storeMemory(t)))
    pumpFor(d, 0, tr, 150)
    checkText(s, "tracker failure", trackerError(vecAt(xferTrackers(x), 0)), "tracker: nope")

    // A refused peer is dropped.
    let dead = platListen(platAddrLoopback(0))
    let port = platLocalPort(dead)
    platSockClose(dead)
    xferAddPeer(x, fxPeer(port))
    pumpFor(d, 0, tr, 100)
    checkInt(s, "refused peer dropped", vecLen(xferConns(x)), 0)
    checkInt(s, "refused socket closed", driverSocketCount(d), 0)

    // A peer that accepts and closes.
    let l = platListen(platAddrLoopback(0))
    xferAddPeer(x, fxPeer(platLocalPort(l)))
    pumpFor(d, 0, tr, 50)
    let fd = platAccept(l, platAddrNew())
    check(s, "peer connected", fd >= 0)
    checkInt(s, "one socket", driverSocketCount(d), 1)
    platSockClose(fd)
    pumpFor(d, 0, tr, 50)
    checkInt(s, "disconnect noticed", driverSocketCount(d), 0)
    platSockClose(l)

    // Non-loopback addresses are refused in loopback mode.
    xferAddPeer(x, peerNew(addrParse("192.0.2.1"), 6881))
    pumpFor(d, 0, tr, 20)
    checkInt(s, "outside address refused", driverSocketCount(d), 0)
    driverClose(d, 0)
    fxTrackerClose(tr)

    let t2 = fxTorrent(data, 16384, "g", "https://127.0.0.1:443/announce")
    d = fxDriver("standard", 0, 8)
    x = resultValue(sessionAddTorrent(driverSession(d), t2, storeMemory(t2)))
    pumpFor(d, 0, 0, 20)
    checkText(s, "https unsupported", trackerError(vecAt(xferTrackers(x), 0)), "http: unsupported scheme https")
    driverClose(d, 0)

    let slow = fxTracker(0)
    recSet(slow, 4, 2)
    d = fxDriver("standard", 0, 9)
    let u = resultValue(urlParse(fxTrackerUrl(slow)))
    let h = driverFetch(d, u, binFromText("GET / HTTP/1.1\r\n\r\n"), 1000, 100)
    pumpFor(d, 0, slow, 200)
    check(s, "fetch timed out", httpxDone(h))
    if httpxDone(h) { checkErr(s, "timeout error", httpxResult(h), "timed out") }
    recSet(slow, 4, 0)
    h = driverFetch(d, u, binFromText("GET / HTTP/1.1\r\n\r\n"), 10, 2000)
    pumpFor(d, 0, slow, 100)
    check(s, "oversized fetch done", httpxDone(h))
    if httpxDone(h) { checkErr(s, "oversized fetch", httpxResult(h), "too large") }
    driverClose(d, 0)
    fxTrackerClose(slow)
    emit 0
}

func testOffline(s) {
    let tr = fxTracker(0)
    let t = fxTorrent(fxContent(1000, 5), 16384, "o", fxTrackerUrl(tr))
    let d = fxDriver("offline", 1, 10)
    checkInt(s, "offline no listener", driverListenPort(d), 0)
    let x = resultValue(sessionAddTorrent(driverSession(d), t, storeMemory(t)))
    xferAddPeer(x, fxPeer(platLocalPort(recGet(tr, 0))))
    let h = driverFetch(d, resultValue(urlParse(fxTrackerUrl(tr))), binFromText("GET / HTTP/1.1\r\n\r\n"), 1000, 1000)
    checkErr(s, "offline fetch", httpxResult(h), "offline")
    pumpFor(d, 0, tr, 50)
    checkInt(s, "offline sends nothing", vecLen(fxTrackerRequests(tr)) + vecLen(recGet(tr, 3)), 0)
    checkInt(s, "offline no sockets", driverSocketCount(d), 0)
    driverClose(d, 100)
    fxTrackerClose(tr)
    emit 0
}

func testBadIncoming(s) {
    let d = fxDriver("standard", 1, 11)
    let c = platConnect(platAddrLoopback(driverListenPort(d)))
    scratchWait(c, platOut())
    let junk = binZeroed(68)
    platSend(c, binData(junk), 0, 68)
    pumpFor(d, 0, 0, 50)
    let buf = bufNew(16)
    check(s, "bad handshake closed", platRecv(c, buf, 0, 16) <= 0 && driverSocketCount(d) == 0)
    platSockClose(c)
    driverClose(d, 0)
    emit 0
}

just run {
    platInit()
    let s = suiteNew("driver")
    let dir = scratchDir()
    testHttp(s, dir)
    testUdp(s)
    testMagnet(s)
    testFailures(s)
    testOffline(s)
    testBadIncoming(s)
    scratchRemove(dir)
    suiteDone(s)
}
