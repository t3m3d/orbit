import "../core.k"
import "harness.k"
import "../sha1.k"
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

func content(n, seed) {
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

func makeTorrent(data, plen, name) {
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
    benSet(root, "announce", benText("http://127.0.0.1:8000/announce"))
    emit resultValue(torrentParse(benEncode(root)))
}

func planFor(mode) {
    let p = prefsNew("/dl/Orbit")
    if !textEqual(mode, "offline") { prefsSetMode(p, mode, 1) }
    cfgSetBool(p, "incoming_connections_enabled", 1)
    emit prefsNetworkPlan(p)
}

func newSession(mode, seed) { emit sessionNew(peerIdFrom(patternBytes(12, seed)), planFor(mode)) }
func addr(port) { emit peerNew(addrParse("127.0.0.1"), port) }

func seeder(t, data, mode, seed) {
    let s = newSession(mode, seed)
    let st = storeMemory(t)
    storeWrite(st, wideZero(), data, 0, binLen(data))
    let x = resultValue(sessionAddTorrent(s, t, st))
    storeRecheck(st, xferPicker(x))
    xferRefresh(x)
    emit s
}

func leecher(t, mode, seed) {
    let s = newSession(mode, seed)
    sessionAddTorrent(s, t, storeMemory(t))
    emit s
}

func only(s) { emit vecAt(sessionTransfers(s), 0) }

// Loopback driver: links each dial from a to b.
func link(a, b, links) {
    let c = sessionNextDial(a)
    while c != 0 {
        connOpened(c)
        let hs = connTakeOutput(c)
        let d = sessionAccept(b, addr(50000), hs)
        if d == 0 {
            connDrop(c, "refused")
        } else {
            let l = recNew(2)
            recSet(l, 0, c)
            recSet(l, 1, d)
            vecPush(links, l)
        }
        c = sessionNextDial(a)
    }
    emit links
}

func pump(links) {
    let i = 0
    while i < vecLen(links) {
        let l = vecAt(links, i)
        let c = recGet(l, 0)
        let d = recGet(l, 1)
        connReceiveBytes(d, connTakeOutput(c))
        connReceiveBytes(c, connTakeOutput(d))
        if connClosed(c) && !connClosed(d) { connDrop(d, "eof") }
        if connClosed(d) && !connClosed(c) { connDrop(c, "eof") }
        i += 1
    }
    emit links
}


func run(a, b, links, start, steps, dt) {
    let now = start
    let i = 0
    while i < steps {
        now += dt
        sessionTick(a, now)
        sessionTick(b, now)
        link(a, b, links)
        pump(links)
        pump(links)
        i += 1
    }
    emit now
}

func drain(s) {
    let j = sessionNextAnnounce(s)
    while j != 0 {
        sessionAnnounceDone(j, errResult("none"))
        j = sessionNextAnnounce(s)
    }
    emit s
}

func testTransfer(s) {
    let data = content(150000, 1)
    let t = makeTorrent(data, 32768, "a")
    let seed = seeder(t, data, "standard", 1)
    let leech = leecher(t, "download_only", 2)
    let x = only(leech)
    checkText(s, "seeding status", xferStatus(only(seed)), "seeding")
    checkText(s, "downloading status", xferStatus(x), "downloading")
    sessionTick(leech, 10)
    let j = sessionNextAnnounce(leech)
    checkInt(s, "started event", jobEvent(j), eventStarted())
    let reply = replyNew()
    vecPush(replyPeers(reply), addr(6881))
    sessionAnnounceDone(j, okResult(reply))
    checkInt(s, "peer from tracker", xferCandidates(x), 1)
    let links = vecNew()
    let now = run(leech, seed, links, 10, 40, 100)
    check(s, "complete", xferComplete(x))
    check(s, "content", binEqual(storeMemoryFile(xferStore(x), 0), data))
    checkWide(s, "downloaded", xferDownloaded(x), lit("#150000"))
    checkWide(s, "uploaded", xferUploaded(only(seed)), lit("#150000"))
    checkText(s, "complete status", xferStatus(x), "complete")
    checkInt(s, "one peer", xferPeerCount(x), 1)
    j = sessionNextAnnounce(leech)
    check(s, "completed event", j != 0 && jobEvent(j) == eventCompleted())
    sessionAnnounceDone(j, okResult(replyNew()))
    xferPause(x)
    checkText(s, "paused", xferStatus(x), "paused")
    checkInt(s, "connections closed", vecLen(xferConns(x)), 0)
    j = sessionNextAnnounce(leech)
    check(s, "stopped event", j != 0 && jobEvent(j) == eventStopped())
    let blob = xferResumeState(x)
    let again = leecher(t, "standard", 3)
    checkOk(s, "restore", xferRestore(only(again), blob))
    check(s, "restored complete", xferComplete(only(again)))
    sessionTick(again, 10)
    j = sessionNextAnnounce(again)
    checkInt(s, "restore starts", jobEvent(j), eventStarted())
    check(s, "no completed on restore", sessionNextAnnounce(again) == 0)
    emit 0
}

func testUploadBlock(s) {
    let data = content(40000, 2)
    let t = makeTorrent(data, 16384, "b")
    let seed = seeder(t, data, "download_only", 1)
    let leech = leecher(t, "standard", 2)
    xferAddPeer(only(leech), addr(6881))
    let links = vecNew()
    run(leech, seed, links, 0, 30, 1000)
    checkWide(s, "nothing uploaded", xferUploaded(only(seed)), lit("#0"))
    checkWide(s, "nothing downloaded", xferDownloaded(only(leech)), lit("#0"))
    let d = recGet(vecAt(links, 0), 1)
    check(s, "stays choked", connAmChoking(d))

    let off = newSession("offline", 3)
    let x = resultValue(sessionAddTorrent(off, t, storeMemory(t)))
    xferAddPeer(x, addr(6881))
    sessionTick(off, 100)
    checkText(s, "offline status", xferStatus(x), "offline")
    check(s, "offline no dial", sessionNextDial(off) == 0 && sessionNextAnnounce(off) == 0)
    check(s, "offline no accept", sessionAccept(off, addr(1), handshakeEncode(torrentInfoHash(t), peerIdFrom(patternBytes(12, 9)), 0, 0)) == 0)
    emit 0
}

func testMagnet(s) {
    let data = content(70000, 3)
    let t = makeTorrent(data, 1024, "m")
    let seed = seeder(t, data, "standard", 1)
    let leech = newSession("standard", 2)
    let m = resultValue(magnetParse(textCat(torrentMagnet(t), "&x.pe=127.0.0.1:6881")))
    let x = resultValue(sessionAddMagnet(leech, m))
    checkText(s, "metadata status", xferStatus(x), "metadata")
    let links = vecNew()
    let now = run(leech, seed, links, 0, 20, 100)
    check(s, "metadata fetched", xferTorrent(x) != 0)
    checkInt(s, "tracker carried", vecLen(torrentTrackers(xferTorrent(x))), 1)
    checkWide(s, "waits for store", xferDownloaded(x), lit("#0"))
    xferSetStore(x, storeMemory(xferTorrent(x)))
    run(leech, seed, links, now, 80, 100)
    check(s, "magnet complete", xferComplete(x))
    check(s, "magnet content", binEqual(storeMemoryFile(xferStore(x), 0), data))
    checkErr(s, "duplicate", sessionAddMagnet(leech, m), "already added")
    emit 0
}

func testCorrupt(s) {
    let data = content(32768, 4)
    let t = makeTorrent(data, 16384, "c")
    let seed = seeder(t, data, "standard", 1)
    let f = storeMemoryFile(xferStore(only(seed)), 0)
    binPut(f, 0, bitXor(binAt(f, 0), 255))
    binPut(f, 16384, bitXor(binAt(f, 16384), 255))
    let leech = leecher(t, "standard", 2)
    let x = only(leech)
    xferAddPeer(x, addr(6881))
    let links = vecNew()
    let now = run(leech, seed, links, 0, 20, 100)
    checkInt(s, "hash failure", xferHashFailures(x), 1)
    checkInt(s, "peer dropped", vecLen(xferConns(x)), 0)
    checkInt(s, "availability cleared", pickerAvail(xferPicker(x), 0), 0)
    now = run(leech, seed, links, now, 40, 1000)
    checkInt(s, "retried", xferHashFailures(x), 2)
    now = run(leech, seed, links, now, 120, 1000)
    checkInt(s, "banned", xferHashFailures(x), 2)
    emit 0
}

func fakePeer(sess, x) {
    sessionTick(sess, 10)
    let c = sessionNextDial(sess)
    connOpened(c)
    connTakeOutput(c)
    connReceiveBytes(c, handshakeEncode(xferInfoHash(x), peerIdFrom(patternBytes(12, 77)), 0, 0))
    emit c
}

func testTimeouts(s) {
    let data = content(65536, 5)
    let t = makeTorrent(data, 16384, "d")
    let leech = leecher(t, "standard", 2)
    let x = only(leech)
    xferAddPeer(x, addr(6881))
    let c = fakePeer(leech, x)
    check(s, "ready", connReady(c))
    connReceiveBytes(c, wireBitfield(bitfieldFill(4)))
    check(s, "interested", connAmInterested(c))
    connReceiveBytes(c, wireSimple(msgUnchoke()))
    checkInt(s, "pipelined", connInFlight(c), 4)
    connReceiveBytes(c, wireSimple(msgChoke()))
    checkInt(s, "choke releases", connInFlight(c), 0)
    connReceiveBytes(c, wireSimple(msgUnchoke()))
    checkInt(s, "refilled", connInFlight(c), 4)
    sessionTick(leech, 50000)
    checkText(s, "request timeout", connError(c), "session: request timeout")
    checkInt(s, "released on close", connInFlight(c), 0)

    sessionTick(leech, 90000)
    let c2 = sessionNextDial(leech)
    check(s, "redial", c2 != 0)
    sessionTick(leech, 110000)
    checkText(s, "connect timeout", connError(c2), "session: connect timeout")

    let other = leecher(t, "standard", 3)
    xferAddPeer(only(other), addr(6881))
    let c3 = fakePeer(other, only(other))
    connReceiveBytes(c3, wireHave(99))
    checkText(s, "bad have", connError(c3), "session: bad have")

    let self = leecher(t, "standard", 4)
    xferAddPeer(only(self), addr(6881))
    sessionTick(self, 10)
    let c4 = sessionNextDial(self)
    connOpened(c4)
    connReceiveBytes(c4, connTakeOutput(c4))
    checkText(s, "self", connError(c4), "session: connected to self")

    let idle = leecher(t, "standard", 5)
    xferAddPeer(only(idle), addr(6881))
    let c5 = fakePeer(idle, only(idle))
    sessionTick(idle, 100000)
    checkInt(s, "keepalive", connOutPending(c5), 4)
    sessionTick(idle, 200000)
    checkText(s, "idle", connError(c5), "session: idle timeout")
    emit 0
}

func testLimits(s) {
    let data = content(262144, 6)
    let t = makeTorrent(data, 16384, "e")
    let seed = seeder(t, data, "standard", 1)
    let leech = leecher(t, "standard", 2)
    sessionSetLimits(leech, 32, 0)
    let x = only(leech)
    xferAddPeer(x, addr(6881))
    let links = vecNew()
    run(leech, seed, links, 0, 20, 100)
    let got = xferDownloaded(x)
    check(s, "rate limited", wideGt(got, wideZero()) && wideLe(got, wide(131072)))
    check(s, "meter", xferDownRate(x) > 0)

    let seed2 = seeder(t, data, "standard", 3)
    xferSetLimits(only(seed2), 0, 16)
    let leech2 = leecher(t, "standard", 4)
    xferAddPeer(only(leech2), addr(6881))
    run(leech2, seed2, vecNew(), 0, 20, 100)
    let up = xferUploaded(only(seed2))
    check(s, "upload limited", wideGt(up, wideZero()) && wideLe(up, wide(81920)))

    let q = newSession("standard", 5)
    sessionSetMaxActive(q, 1)
    let t2 = makeTorrent(content(1000, 7), 16384, "f")
    let a = resultValue(sessionAddTorrent(q, t, storeMemory(t)))
    let b = resultValue(sessionAddTorrent(q, t2, storeMemory(t2)))
    sessionTick(q, 10)
    check(s, "queued", !xferQueued(a) && xferQueued(b))
    checkText(s, "queued status", xferStatus(b), "queued")
    xferPause(a)
    sessionTick(q, 20)
    check(s, "dequeued", !xferQueued(b))
    xferResume(a)
    sessionTick(q, 30)
    check(s, "requeued", xferQueued(b))
    sessionSetMaxActive(q, 0)
    sessionTick(q, 40)
    check(s, "unlimited", !xferQueued(b))
    sessionRemove(q, a)
    checkInt(s, "removed", vecLen(sessionTransfers(q)), 1)
    drain(q)
    sessionShutdown(q)
    emit 0
}

func testStorageError(s) {
    let data = content(16384, 8)
    let t = makeTorrent(data, 16384, "g")
    let leech = leecher(t, "standard", 2)
    let x = only(leech)
    xferAddPeer(x, addr(6881))
    let c = fakePeer(leech, x)
    connReceiveBytes(c, wireBitfield(bitfieldFill(1)))
    connReceiveBytes(c, wireSimple(msgUnchoke()))
    connReceiveBytes(c, wirePiece(0, 0, data, 0, 100))
    checkText(s, "short block", connError(c), "session: wrong block length")
    let st = storeMemory(t)
    check(s, "out of range read", storeRead(st, wide(16000), 1000) == 0)
    checkText(s, "store error", storeError(st), "store: read out of range")
    xferSelectFiles(x, vecNew())
    check(s, "nothing selected", xferComplete(x))
    xferSelectFiles(x, vecPush(vecNew(), 0))
    check(s, "reselected", !xferComplete(x))
    emit 0
}

just run {
    let s = suiteNew("session")
    testTransfer(s)
    testUploadBlock(s)
    testMagnet(s)
    testCorrupt(s)
    testTimeouts(s)
    testLimits(s)
    testStorageError(s)
    suiteDone(s)
}
