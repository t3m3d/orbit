module orbit_session

import "core.k"
import "sha1.k"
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

// Cooperative transfer session. It performs no I/O itself: a driver opens
// the connections it asks for, moves bytes in and out of each connection,
// and runs tracker announces. Time is milliseconds since the session began.

// ---------------------------------------------------------------------------
// Rate limits: [0 bytes per second, 1 tokens, 2 last refill]

func rateNew() {
    let r = recNew(3)
    emit r
}

func rateSetKib(r, kib) {
    let bps = 0
    if kib > 0 {
        if kib > 1000000 { kib = 1000000 }
        bps = kib * 1024
    }
    recSet(r, 0, bps)
    recSet(r, 1, 0)
    emit r
}

func rateRefill(r, now) {
    let bps = recGet(r, 0)
    let dt = now - recGet(r, 2)
    if dt <= 0 { emit r }
    recSet(r, 2, now)
    if bps == 0 { emit r }
    if dt > 1000 { dt = 1000 }
    let add = (bps / 1000) * dt + ((bps % 1000) * dt) / 1000
    let tokens = recGet(r, 1) + add
    let cap = bps
    if cap < 16384 { cap = 16384 }
    if tokens > cap { tokens = cap }
    recSet(r, 1, tokens)
    emit r
}

func rateOpen(r) { emit recGet(r, 0) == 0 || recGet(r, 1) > 0 }

func rateSpend(r, n) {
    if recGet(r, 0) > 0 { recSet(r, 1, recGet(r, 1) - n) }
    emit r
}

// Speed meter: [0 bytes this window, 1 window start, 2 last rate]
func meterNew() { emit recNew(3) }
func meterAdd(m, n) { emit recSet(m, 0, recGet(m, 0) + n) }
func meterTick(m, now) {
    let dt = now - recGet(m, 1)
    if dt >= 1000 {
        let b = recGet(m, 0)
        let rate = wideDiv(wideMul(wide(b), wide(1000)), wide(dt))
        recSet(m, 2, wideInt(wideMin(rate, wide(2000000000))))
        recSet(m, 0, 0)
        recSet(m, 1, now)
    }
    emit m
}
func meterRate(m) { emit recGet(m, 2) }

// ---------------------------------------------------------------------------
// Session

// Session: [0 peerId, 1 transfers, 2 network plan, 3 now, 4 down limit,
// 5 up limit, 6 max active, 7 next id, 8 dial queue, 9 announce queue,
// 10 listen port, 11 announce key, 12 max peers, 13 DHT port, 14 DHT nodes]
func sessionNew(peerId, plan) {
    let s = recNew(15)
    recSet(s, 14, vecNew())
    recSet(s, 0, peerId)
    recSet(s, 1, vecNew())
    recSet(s, 2, plan)
    recSet(s, 4, rateNew())
    recSet(s, 5, rateNew())
    recSet(s, 7, 1)
    recSet(s, 8, vecNew())
    recSet(s, 9, vecNew())
    recSet(s, 10, 6881)
    recSet(s, 11, binU32(peerId, 16))
    recSet(s, 12, 40)
    emit s
}

func sessionTransfers(s) { emit recGet(s, 1) }
func sessionPlan(s) { emit recGet(s, 2) }
func sessionOnline(s) { emit netPlanStart(recGet(s, 2)) }
func sessionUploadsAllowed(s) { emit sessionOnline(s) && !netPlanNoUpload(recGet(s, 2)) }
func sessionSetPort(s, port) { emit recSet(s, 10, port) }
func sessionSetMaxPeers(s, n) { emit recSet(s, 12, n) }
func sessionSetDhtPort(s, port) { emit recSet(s, 13, port) }
func sessionListenPort(s) { emit recGet(s, 10) }
func sessionNow(s) { emit recGet(s, 3) }

// DHT nodes learned from peers' port messages.
func sessionNextDhtNode(s) { emit vecRemoveAt(recGet(s, 14), 0) }

// Whether a transfer may use DHT and peer exchange. Magnets may use DHT
// before their metadata arrives; peer exchange waits for the metadata.
func xferDhtAllowed(x) {
    let s = recGet(x, 0)
    if !sessionOnline(s) || netPlanNoDht(recGet(s, 2)) { emit 0 }
    let t = recGet(x, 4)
    emit t == 0 || !torrentPrivate(t)
}
func xferPexAllowed(x) {
    let t = recGet(x, 4)
    emit sessionOnline(recGet(x, 0)) && t != 0 && !torrentPrivate(t)
}
func sessionSetMaxActive(s, n) { emit recSet(s, 6, n) }
func sessionSetLimits(s, downKib, upKib) {
    rateSetKib(recGet(s, 4), downKib)
    rateSetKib(recGet(s, 5), upKib)
    emit s
}

func sessionFind(s, infoHash) {
    let xs = recGet(s, 1)
    let i = 0
    while i < vecLen(xs) {
        let x = vecAt(xs, i)
        if binEqual(recGet(x, 2), infoHash) { emit x }
        i += 1
    }
    emit 0
}

// ---------------------------------------------------------------------------
// Transfer

// Transfer: [0 session, 1 id, 2 infoHash, 3 name, 4 torrent, 5 picker,
// 6 store, 7 trackers, 8 candidates, 9 conns, 10 paused, 11 queued,
// 12 error, 13 uploaded, 14 downloaded, 15 down limit, 16 up limit,
// 17 metadata fetch, 18 next rechoke, 19 complete, 20 down meter,
// 21 up meter, 22 metadata only, 23 rechoke rotation, 24 hash failures]
func xferNew(s, infoHash, name, trackers) {
    if sessionFind(s, infoHash) != 0 { emit errResult("session: transfer already added") }
    let x = recNew(25)
    recSet(x, 0, s)
    recSet(x, 1, recGet(s, 7))
    recSet(s, 7, recGet(s, 7) + 1)
    recSet(x, 2, infoHash)
    recSet(x, 3, name)
    let ts = vecNew()
    let i = 0
    while i < vecLen(trackers) {
        let url = vecAt(trackers, i)
        let u = urlParse(url)
        if resultOk(u) {
            let tr = recNew(6)
            recSet(tr, 0, url)
            recSet(tr, 1, resultValue(u))
            recSet(tr, 5, "")
            vecPush(ts, tr)
        }
        i += 1
    }
    recSet(x, 7, ts)
    recSet(x, 8, vecNew())
    recSet(x, 9, vecNew())
    recSet(x, 12, "")
    recSet(x, 13, wideZero())
    recSet(x, 14, wideZero())
    recSet(x, 15, rateNew())
    recSet(x, 16, rateNew())
    recSet(x, 20, meterNew())
    recSet(x, 21, meterNew())
    vecPush(recGet(s, 1), x)
    emit okResult(x)
}

func sessionAddTorrent(s, t, store) {
    let r = xferNew(s, torrentInfoHash(t), torrentName(t), torrentTrackers(t))
    if !resultOk(r) { emit r }
    let x = resultValue(r)
    xferAttach(x, t, store)
    emit r
}

func sessionAddMagnet(s, m) {
    let name = magnetName(m)
    if textEmpty(name) { name = magnetInfoHashHex(m) }
    let r = xferNew(s, magnetInfoHash(m), name, magnetTrackers(m))
    if !resultOk(r) { emit r }
    let x = resultValue(r)
    let peers = magnetPeers(m)
    let i = 0
    while i < vecLen(peers) {
        let p = peerParse(vecAt(peers, i))
        if p != 0 { xferAddPeer(x, p) }
        i += 1
    }
    emit r
}

func xferId(x) { emit recGet(x, 1) }
func xferInfoHash(x) { emit recGet(x, 2) }
func xferName(x) { emit recGet(x, 3) }
func xferTorrent(x) { emit recGet(x, 4) }
func xferPicker(x) { emit recGet(x, 5) }
func xferStore(x) { emit recGet(x, 6) }
func xferTrackers(x) { emit recGet(x, 7) }
func xferConns(x) { emit recGet(x, 9) }
func xferPaused(x) { emit recGet(x, 10) }
func xferQueued(x) { emit recGet(x, 11) }
func xferError(x) { emit recGet(x, 12) }
func xferUploaded(x) { emit recGet(x, 13) }
func xferDownloaded(x) { emit recGet(x, 14) }
func xferComplete(x) { emit recGet(x, 19) }
func xferDownRate(x) { emit meterRate(recGet(x, 20)) }
func xferUpRate(x) { emit meterRate(recGet(x, 21)) }
func xferHashFailures(x) { emit recGet(x, 24) }
func xferSetMetadataOnly(x, v) { emit recSet(x, 22, v) }
func xferSetLimits(x, downKib, upKib) {
    rateSetKib(recGet(x, 15), downKib)
    rateSetKib(recGet(x, 16), upKib)
    emit x
}

func xferRunning(x) {
    emit sessionOnline(recGet(x, 0)) && !recGet(x, 10) && !recGet(x, 11) && textEmpty(recGet(x, 12))
}

func xferStatus(x) {
    if !textEmpty(recGet(x, 12)) { emit "error" }
    if recGet(x, 10) { emit "paused" }
    if !sessionOnline(recGet(x, 0)) { emit "offline" }
    if recGet(x, 11) { emit "queued" }
    if recGet(x, 4) == 0 { emit "metadata" }
    if recGet(x, 19) {
        if sessionUploadsAllowed(recGet(x, 0)) { emit "seeding" }
        emit "complete"
    }
    emit "downloading"
}

func xferLeft(x) {
    let p = recGet(x, 5)
    if p == 0 { emit wideZero() }
    emit pickerLeftBytes(p)
}

func xferPeerCount(x) {
    let cs = recGet(x, 9)
    let n = 0
    let i = 0
    while i < vecLen(cs) {
        if recGet(vecAt(cs, i), 5) == 2 { n += 1 }
        i += 1
    }
    emit n
}

// Installs metadata. store may be 0 until the driver provides one.
func xferAttach(x, t, store) {
    let trackers = torrentTrackers(t)
    let ts = recGet(x, 7)
    let i = 0
    while i < vecLen(ts) {
        let url = recGet(vecAt(ts, i), 0)
        if !vecContainsText(trackers, url) { vecPush(trackers, url) }
        i += 1
    }
    recSet(x, 3, torrentName(t))
    recSet(x, 4, t)
    recSet(x, 5, pickerNew(t))
    recSet(x, 6, store)
    recSet(x, 17, 0)
    let cs = recGet(x, 9)
    i = vecLen(cs) - 1
    while i >= 0 {
        connAttach(vecAt(cs, i))
        i -= 1
    }
    xferRefresh(x)
    emit x
}

func xferSetStore(x, store) { emit recSet(x, 6, store) }

func xferRefresh(x) {
    let p = recGet(x, 5)
    if p == 0 { emit x }
    let was = recGet(x, 19)
    let now = pickerComplete(p)
    recSet(x, 19, now)
    if now && !was && !wideIsZero(recGet(x, 14)) && xferRunning(x) {
        xferAnnounceAll(x, eventCompleted())
    }
    emit x
}

func xferSelectFiles(x, selected) {
    let p = recGet(x, 5)
    if p == 0 { emit x }
    pickerSelectFiles(p, selected)
    let cs = recGet(x, 9)
    let i = 0
    while i < vecLen(cs) {
        let c = vecAt(cs, i)
        connCancelDropped(c)
        connUpdateInterest(c)
        i += 1
    }
    emit xferRefresh(x)
}

func xferResumeState(x) {
    let p = recGet(x, 5)
    if p == 0 { emit 0 }
    emit resumeEncode(p, recGet(x, 13), recGet(x, 14))
}

func xferRestore(x, blob) {
    let p = recGet(x, 5)
    if p == 0 { emit errResult("session: no metadata to restore") }
    let r = resumeApply(p, blob)
    if !resultOk(r) { emit r }
    recSet(x, 13, recGet(resultValue(r), 0))
    recSet(x, 14, recGet(resultValue(r), 1))
    recSet(x, 19, pickerComplete(p))
    emit r
}

func xferFail(x, message) {
    recSet(x, 12, message)
    xferStop(x)
    emit x
}

func xferStop(x) {
    let cs = recGet(x, 9)
    while vecLen(cs) > 0 { connClose(vecAt(cs, vecLen(cs) - 1), "stopped", 0) }
    xferAnnounceAll(x, eventStopped())
    recSet(recGet(x, 20), 2, 0)
    recSet(recGet(x, 21), 2, 0)
    emit x
}

func xferPause(x) {
    if recGet(x, 10) { emit x }
    recSet(x, 10, 1)
    recSet(x, 11, 0)
    emit xferStop(x)
}

func xferResume(x) {
    recSet(x, 10, 0)
    recSet(x, 12, "")
    emit x
}

func sessionRemove(s, x) {
    xferStop(x)
    let xs = recGet(s, 1)
    let i = 0
    while i < vecLen(xs) {
        if recSame(vecAt(xs, i), x) {
            vecRemoveAt(xs, i)
            emit s
        }
        i += 1
    }
    emit s
}

// ---------------------------------------------------------------------------
// Peer candidates: [0 peer, 1 state, 2 retry at, 3 failures]
// State 0 idle, 1 connected, 2 banned.

func xferAddPeer(x, p) {
    if !peerUsable(p) { emit 0 }
    let cs = recGet(x, 8)
    let i = 0
    while i < vecLen(cs) {
        let c = vecAt(cs, i)
        if peerEqual(recGet(c, 0), p) { emit c }
        i += 1
    }
    if vecLen(cs) >= 1000 { emit 0 }
    let c = recNew(4)
    recSet(c, 0, p)
    vecPush(cs, c)
    emit c
}

func xferCandidates(x) { emit vecLen(recGet(x, 8)) }

// ---------------------------------------------------------------------------
// Trackers: [0 url, 1 parsed url, 2 next at, 3 started, 4 busy, 5 error]

func trackerUrl(tr) { emit recGet(tr, 0) }
func trackerParsed(tr) { emit recGet(tr, 1) }
func trackerError(tr) { emit recGet(tr, 5) }

// Announce job: [0 transfer, 1 tracker, 2 announce parameters, 3 event]
func jobTracker(j) { emit recGet(j, 1) }
func jobAnnounce(j) { emit recGet(j, 2) }
func jobEvent(j) { emit recGet(j, 3) }

func xferQueueAnnounce(x, tr, event) {
    let s = recGet(x, 0)
    let a = announceNew(recGet(x, 2), recGet(s, 0), recGet(s, 10))
    announceSetStats(a, recGet(x, 13), recGet(x, 14), xferLeft(x))
    announceSetEvent(a, event)
    announceSetKey(a, recGet(s, 11))
    if event == eventStopped() { announceSetNumwant(a, 0) }
    let j = recNew(4)
    recSet(j, 0, x)
    recSet(j, 1, tr)
    recSet(j, 2, a)
    recSet(j, 3, event)
    recSet(tr, 4, 1)
    vecPush(recGet(s, 9), j)
    emit j
}

func xferAnnounceAll(x, event) {
    if !sessionOnline(recGet(x, 0)) { emit x }
    let ts = recGet(x, 7)
    let i = 0
    while i < vecLen(ts) {
        let tr = vecAt(ts, i)
        if recGet(tr, 3) {
            xferQueueAnnounce(x, tr, event)
            if event == eventStopped() {
                recSet(tr, 3, 0)
                recSet(tr, 2, 0)
            }
        }
        i += 1
    }
    emit x
}

func xferTickTrackers(x, now) {
    let ts = recGet(x, 7)
    let i = 0
    while i < vecLen(ts) {
        let tr = vecAt(ts, i)
        if !recGet(tr, 4) && now >= recGet(tr, 2) {
            let event = eventNone()
            if !recGet(tr, 3) { event = eventStarted() }
            xferQueueAnnounce(x, tr, event)
        }
        i += 1
    }
    emit x
}

func sessionNextAnnounce(s) { emit vecRemoveAt(recGet(s, 9), 0) }

// Reports the outcome of an announce job. result is a tracker reply result.
func sessionAnnounceDone(j, result) {
    let x = recGet(j, 0)
    let tr = recGet(j, 1)
    let s = recGet(x, 0)
    let now = recGet(s, 3)
    recSet(tr, 4, 0)
    if recGet(j, 3) == eventStopped() { emit x }
    if resultOk(result) {
        let reply = resultValue(result)
        recSet(tr, 5, "")
        recSet(tr, 3, 1)
        recSet(tr, 2, now + replyInterval(reply) * 1000)
        let peers = replyPeers(reply)
        let i = 0
        while i < vecLen(peers) {
            xferAddPeer(x, vecAt(peers, i))
            i += 1
        }
        if !xferRunning(x) { xferAnnounceAll(x, eventStopped()) }
    } else {
        recSet(tr, 5, resultError(result))
        recSet(tr, 2, now + 60000)
    }
    emit x
}

// ---------------------------------------------------------------------------
// Connections

// Conn: [0 transfer, 1 candidate, 2 peer, 3 stream, 4 output, 5 state,
// 6 bits, 7 am choking, 8 am interested, 9 peer choking, 10 peer interested,
// 11 requests, 12 extension, 13 last recv, 14 last send, 15 created,
// 16 metadata requests, 17 uploads, 18 error, 19 incoming, 20 window bytes,
// 21 last progress, 22 early bitfield, 23 early haves, 24 remote id,
// 25 metadata refused, 26 driver handle, 27 output offset, 28 next PEX send,
// 29 last PEX receive, 30 PEX received, 31 remote DHT]
// State 0 dialing, 1 handshake, 2 ready, 3 closed.
func connNew(x, cand, peer, incoming) {
    let now = recGet(recGet(x, 0), 3)
    let c = recNew(32)
    recSet(c, 0, x)
    recSet(c, 1, cand)
    recSet(c, 2, peer)
    recSet(c, 3, streamNew())
    recSet(c, 4, binNew(1024))
    recSet(c, 7, 1)
    recSet(c, 9, 1)
    recSet(c, 11, vecNew())
    recSet(c, 13, now)
    recSet(c, 14, now)
    recSet(c, 15, now)
    recSet(c, 16, vecNew())
    recSet(c, 17, vecNew())
    recSet(c, 18, "")
    recSet(c, 19, incoming)
    recSet(c, 21, now)
    recSet(c, 23, vecNew())
    let t = recGet(x, 4)
    if t != 0 { recSet(c, 6, bitfieldNew(torrentPieceCount(t))) }
    vecPush(recGet(x, 9), c)
    emit c
}

func connTransfer(c) { emit recGet(c, 0) }
func connPeer(c) { emit recGet(c, 2) }
func connClosed(c) { emit recGet(c, 5) == 3 }
func connReady(c) { emit recGet(c, 5) == 2 }
func connError(c) { emit recGet(c, 18) }
func connHandle(c) { emit recGet(c, 26) }
func connSetHandle(c, h) { emit recSet(c, 26, h) }
func connAmChoking(c) { emit recGet(c, 7) }
func connAmInterested(c) { emit recGet(c, 8) }
func connInFlight(c) { emit vecLen(recGet(c, 11)) }

func connSend(c, bytes) {
    if recGet(c, 5) == 3 { emit c }
    binAppendBytes(recGet(c, 4), bytes)
    recSet(c, 14, recGet(recGet(recGet(c, 0), 0), 3))
    emit c
}

func connOutPending(c) { emit binLen(recGet(c, 4)) - recGet(c, 27) }
func connOutData(c) { emit binData(recGet(c, 4)) }
func connOutOffset(c) { emit recGet(c, 27) }

func connOutConsume(c, n) {
    let out = recGet(c, 4)
    let off = recGet(c, 27) + n
    if off >= binLen(out) {
        recSet(out, 0, 0)
        off = 0
    }
    recSet(c, 27, off)
    emit c
}

func connTakeOutput(c) {
    let n = connOutPending(c)
    let b = binSlice(recGet(c, 4), recGet(c, 27), n)
    connOutConsume(c, n)
    emit b
}

func connHandshake(c) {
    let x = recGet(c, 0)
    let s = recGet(x, 0)
    emit handshakeEncode(recGet(x, 2), recGet(s, 0), 1, xferDhtAllowed(x))
}

// The driver calls this once an outgoing connection is open.
func connOpened(c) {
    if recGet(c, 5) != 0 { emit c }
    recSet(c, 5, 1)
    recSet(c, 15, recGet(recGet(recGet(c, 0), 0), 3))
    emit connSend(c, connHandshake(c))
}

// Accepts an incoming connection whose first 68 bytes are handshake.
func sessionAccept(s, peer, handshake) {
    if !sessionOnline(s) || netPlanPortStart(recGet(s, 2)) == 0 { emit 0 }
    let r = handshakeDecode(handshake)
    if !resultOk(r) { emit 0 }
    let x = sessionFind(s, handshakeInfoHash(resultValue(r)))
    if x == 0 || !xferRunning(x) { emit 0 }
    if vecLen(recGet(x, 9)) >= recGet(s, 12) { emit 0 }
    let c = connNew(x, 0, peer, 1)
    recSet(c, 5, 1)
    connSend(c, connHandshake(c))
    connReceive(c, binData(handshake), 0, binLen(handshake))
    emit c
}

func sessionNextDial(s) {
    while vecLen(recGet(s, 8)) > 0 {
        let c = vecRemoveAt(recGet(s, 8), 0)
        if recGet(c, 5) == 0 { emit c }
    }
    emit 0
}

func connReleaseRequests(c) {
    let x = recGet(c, 0)
    let p = recGet(x, 5)
    let reqs = recGet(c, 11)
    while vecLen(reqs) > 0 {
        let r = vecPop(reqs)
        if p != 0 { pickerRelease(p, r) }
    }
    emit c
}

// Closes a connection. failure counts against the peer's retry budget.
func connClose(c, reason, failure) {
    if recGet(c, 5) == 3 { emit c }
    let x = recGet(c, 0)
    let s = recGet(x, 0)
    let wasReady = recGet(c, 5) == 2
    recSet(c, 5, 3)
    recSet(c, 18, reason)
    connReleaseRequests(c)
    let f = recGet(x, 17)
    let mr = recGet(c, 16)
    while vecLen(mr) > 0 {
        let piece = vecPop(mr)
        if f != 0 { metaFetchRelease(f, piece) }
    }
    let p = recGet(x, 5)
    if wasReady && p != 0 && recGet(c, 6) != 0 { pickerPeerBits(p, recGet(c, 6), -1) }
    let cand = recGet(c, 1)
    if cand != 0 && recGet(cand, 1) != 2 {
        recSet(cand, 1, 0)
        if failure {
            let n = recGet(cand, 3) + 1
            recSet(cand, 3, n)
            let wait = 30000
            let k = 1
            while k < n && wait < 600000 {
                wait = wait * 2
                k += 1
            }
            recSet(cand, 2, recGet(s, 3) + wait)
            if n >= 6 { recSet(cand, 1, 2) }
        }
    }
    let cs = recGet(x, 9)
    let i = 0
    while i < vecLen(cs) {
        if recSame(vecAt(cs, i), c) {
            vecRemoveAt(cs, i)
            break
        }
        i += 1
    }
    emit c
}

func connDrop(c, reason) { emit connClose(c, reason, 1) }

func connBan(c, reason) {
    let cand = recGet(c, 1)
    if cand != 0 { recSet(cand, 1, 2) }
    emit connClose(c, reason, 1)
}

func connReceive(c, src, off, count) {
    let state = recGet(c, 5)
    if state == 0 || state == 3 || count <= 0 { emit c }
    let x = recGet(c, 0)
    let s = recGet(x, 0)
    recSet(c, 13, recGet(s, 3))
    let st = recGet(c, 3)
    streamFeed(st, src, off, count)
    if state == 1 {
        let hs = streamTake(st, 68)
        if hs == 0 { emit c }
        connOnHandshake(c, hs)
    }
    while recGet(c, 5) == 2 {
        let m = streamNext(st)
        if m == 0 {
            if streamFailed(st) { connDrop(c, streamError(st)) }
            break
        }
        connOnMessage(c, m)
    }
    if recGet(c, 5) == 2 { connFill(c) }
    emit c
}

func connReceiveBytes(c, b) { emit connReceive(c, binData(b), 0, binLen(b)) }

func connOnHandshake(c, hs) {
    let x = recGet(c, 0)
    let s = recGet(x, 0)
    let r = handshakeDecode(hs)
    if !resultOk(r) { emit connBan(c, resultError(r)) }
    let h = resultValue(r)
    if !binEqual(handshakeInfoHash(h), recGet(x, 2)) { emit connBan(c, "session: wrong info hash") }
    let id = handshakePeerId(h)
    if binEqual(id, recGet(s, 0)) { emit connBan(c, "session: connected to self") }
    let cs = recGet(x, 9)
    let i = 0
    while i < vecLen(cs) {
        let o = vecAt(cs, i)
        if !recSame(o, c) && recGet(o, 24) != 0 && binEqual(recGet(o, 24), id) { emit connDrop(c, "session: duplicate peer") }
        i += 1
    }
    recSet(c, 24, id)
    recSet(c, 5, 2)
    let t = recGet(x, 4)
    if handshakeExtensions(h) {
        let size = 0
        if t != 0 { size = binLen(torrentInfoBytes(t)) }
        let port = 0
        if netPlanPortStart(recGet(s, 2)) > 0 { port = recGet(s, 10) }
        connSend(c, extHandshakeEncodePort(size, xferPexAllowed(x), port))
    }
    let p = recGet(x, 5)
    if p != 0 && pickerHaveCount(p) > 0 { connSend(c, wireBitfield(pickerHave(p))) }
    if handshakeDht(h) && xferDhtAllowed(x) {
        recSet(c, 31, 1)
        if recGet(s, 13) > 0 { connSend(c, wirePort(recGet(s, 13))) }
    }
    emit c
}

// Applies bitfield and have messages received before metadata arrived.
func connAttach(c) {
    let x = recGet(c, 0)
    let t = recGet(x, 4)
    let p = recGet(x, 5)
    let n = torrentPieceCount(t)
    let bits = bitfieldNew(n)
    let early = recGet(c, 22)
    if early != 0 {
        if !bitfieldValid(early, n) { emit connBan(c, "session: bad bitfield") }
        bits = early
        recSet(c, 22, 0)
    }
    let haves = recGet(c, 23)
    let i = 0
    while i < vecLen(haves) {
        let idx = vecAt(haves, i)
        if idx >= n { emit connBan(c, "session: bad have") }
        bitfieldSet(bits, idx)
        i += 1
    }
    recSet(c, 23, vecNew())
    recSet(c, 6, bits)
    recSet(c, 16, vecNew())
    if recGet(c, 5) == 2 {
        pickerPeerBits(p, bits, 1)
        if recGet(c, 12) != 0 && xferPexAllowed(x) {
            let m = benDict()
            benSet(m, "ut_pex", benSmall(localPexId()))
            let d = benDict()
            benSet(d, "m", m)
            connSend(c, wireExtended(0, benEncode(d)))
        }
        connUpdateInterest(c)
    }
    emit c
}

func connUpdateInterest(c) {
    if recGet(c, 5) != 2 { emit c }
    let x = recGet(c, 0)
    let p = recGet(x, 5)
    if p == 0 || recGet(x, 22) { emit c }
    let want = 0
    if !recGet(x, 19) { want = pickerPeerUseful(p, recGet(c, 6)) }
    if want && !recGet(c, 8) {
        recSet(c, 8, 1)
        connSend(c, wireSimple(msgInterested()))
    } else if !want && recGet(c, 8) {
        recSet(c, 8, 0)
        connSend(c, wireSimple(msgNotInterested()))
    }
    emit c
}

func connOnMessage(c, m) {
    let x = recGet(c, 0)
    let s = recGet(x, 0)
    let t = recGet(x, 4)
    let p = recGet(x, 5)
    let id = msgId(m)
    let now = recGet(s, 3)
    if id == msgKeepAlive() { emit c }
    if id == msgPort() {
        let nodes = recGet(s, 14)
        if recGet(c, 31) && xferDhtAllowed(x) && msgIndex(m) > 0 && vecLen(nodes) < 64 {
            vecPush(nodes, peerNew(peerAddr(recGet(c, 2)), msgIndex(m)))
        }
        emit c
    }
    if id == msgChoke() {
        recSet(c, 9, 1)
        emit connReleaseRequests(c)
    }
    if id == msgUnchoke() {
        recSet(c, 9, 0)
        recSet(c, 21, now)
        emit c
    }
    if id == msgInterested() {
        recSet(c, 10, 1)
        if sessionUploadsAllowed(s) && t != 0 && xferUnchoked(x) < 4 { connUnchoke(c) }
        emit c
    }
    if id == msgNotInterested() {
        recSet(c, 10, 0)
        recSet(c, 17, vecNew())
        emit c
    }
    if id == msgHave() {
        let idx = msgIndex(m)
        if t == 0 {
            if vecLen(recGet(c, 23)) < 100000 { vecPush(recGet(c, 23), idx) }
            emit c
        }
        if idx >= torrentPieceCount(t) { emit connBan(c, "session: bad have") }
        let bits = recGet(c, 6)
        if !bitfieldHas(bits, idx) {
            bitfieldSet(bits, idx)
            pickerAvailAdd(p, idx, 1)
            if !recGet(c, 8) && pickerWants(p, idx) { connUpdateInterest(c) }
        }
        emit c
    }
    if id == msgBitfield() {
        let bits = msgPayload(m)
        if t == 0 {
            recSet(c, 22, bits)
            emit c
        }
        if !bitfieldValid(bits, torrentPieceCount(t)) { emit connBan(c, "session: bad bitfield") }
        pickerPeerBits(p, recGet(c, 6), -1)
        recSet(c, 6, bits)
        pickerPeerBits(p, bits, 1)
        emit connUpdateInterest(c)
    }
    if id == msgPiece() { emit connOnPiece(c, m) }
    if id == msgRequest() { emit connOnRequest(c, m) }
    if id == msgCancel() {
        let ups = recGet(c, 17)
        let i = 0
        while i < vecLen(ups) {
            let u = vecAt(ups, i)
            if reqIndex(u) == msgIndex(m) && reqBegin(u) == msgBegin(m) && reqLength(u) == msgLength(m) {
                vecRemoveAt(ups, i)
                break
            }
            i += 1
        }
        emit c
    }
    if id == msgExtended() { emit connOnExtended(c, m) }
    emit c
}

func connOnPiece(c, m) {
    let x = recGet(c, 0)
    let s = recGet(x, 0)
    let p = recGet(x, 5)
    if p == 0 { emit c }
    let idx = msgIndex(m)
    let begin = msgBegin(m)
    let reqs = recGet(c, 11)
    let found = -1
    let i = 0
    while i < vecLen(reqs) {
        let r = vecAt(reqs, i)
        if reqIndex(r) == idx && reqBegin(r) == begin {
            found = i
            break
        }
        i += 1
    }
    if found < 0 { emit c }
    let req = vecRemoveAt(reqs, found)
    let data = msgPayload(m)
    if binLen(data) != reqLength(req) {
        pickerRelease(p, req)
        emit connBan(c, "session: wrong block length")
    }
    let n = binLen(data)
    recSet(c, 20, recGet(c, 20) + n)
    recSet(c, 21, recGet(s, 3))
    meterAdd(recGet(x, 20), n)
    recSet(x, 14, wideAdd(recGet(x, 14), wide(n)))
    let res = pickerAccept(p, idx, begin, data)
    if res == 0 { pickerRelease(p, req) }
    if res < 0 {
        recSet(x, 24, recGet(x, 24) + 1)
        let cs = recGet(x, 9)
        let k = 0
        while k < vecLen(cs) {
            connCancelDropped(vecAt(cs, k))
            k += 1
        }
        let cand = recGet(c, 1)
        if cand != 0 && recGet(cand, 3) >= 1 { emit connBan(c, "session: repeated bad piece") }
        emit connDrop(c, "session: bad piece")
    }
    if res == 2 { xferStorePiece(x, idx) }
    emit c
}

func xferStorePiece(x, idx) {
    let p = recGet(x, 5)
    let store = recGet(x, 6)
    if store == 0 || !storeWritePiece(store, idx, pickerPieceData(p, idx)) {
        pickerDrop(p, idx)
        let why = "session: no storage"
        if store != 0 { why = storeError(store) }
        emit xferFail(x, why)
    }
    pickerMarkHave(p, idx)
    xferRefresh(x)
    let cs = recGet(x, 9)
    let i = 0
    while i < vecLen(cs) {
        let c = vecAt(cs, i)
        if recGet(c, 5) == 2 {
            if !bitfieldHas(recGet(c, 6), idx) { connSend(c, wireHave(idx)) }
            connCancelDropped(c)
            if recGet(x, 19) || recGet(c, 8) { connUpdateInterest(c) }
        }
        i += 1
    }
    emit x
}

func connCancelDropped(c) {
    let p = recGet(recGet(c, 0), 5)
    let reqs = recGet(c, 11)
    let i = vecLen(reqs) - 1
    while i >= 0 {
        let r = vecAt(reqs, i)
        if pickerFindActive(p, reqIndex(r)) < 0 {
            vecRemoveAt(reqs, i)
            if !pickerHas(p, reqIndex(r)) { connSend(c, wireCancel(reqIndex(r), reqBegin(r), reqLength(r))) }
        }
        i -= 1
    }
    emit c
}

func connOnRequest(c, m) {
    let x = recGet(c, 0)
    let s = recGet(x, 0)
    let t = recGet(x, 4)
    if t == 0 || !sessionUploadsAllowed(s) || recGet(c, 7) { emit c }
    let idx = msgIndex(m)
    if idx >= torrentPieceCount(t) || !pickerHas(recGet(x, 5), idx) { emit connDrop(c, "session: request for missing piece") }
    if msgBegin(m) + msgLength(m) > torrentPieceSize(t, idx) { emit connDrop(c, "session: request out of range") }
    let ups = recGet(c, 17)
    if vecLen(ups) < 250 { vecPush(ups, blockReq(idx, msgBegin(m), msgLength(m))) }
    emit c
}

func connOnPex(c, payload) {
    let x = recGet(c, 0)
    if !xferPexAllowed(x) || recGet(c, 12) == 0 { emit c }
    let now = recGet(recGet(x, 0), 3)
    if recGet(c, 30) && now - recGet(c, 29) < 30000 { emit c }
    recSet(c, 30, 1)
    recSet(c, 29, now)
    let peers = pexDecode(payload)
    if peers == 0 { emit connDrop(c, "session: bad peer exchange") }
    let i = 0
    while i < vecLen(peers) {
        xferAddPeer(x, vecAt(peers, i))
        i += 1
    }
    emit c
}

// The address other peers can dial for c, or 0.
func connDialable(c) {
    let p = recGet(c, 2)
    if !recGet(c, 19) { emit p }
    let e = recGet(c, 12)
    if e == 0 || extPort(e) == 0 { emit 0 }
    emit peerNew(peerAddr(p), extPort(e))
}

func connSendPex(c, now) {
    let x = recGet(c, 0)
    let e = recGet(c, 12)
    if e == 0 || extPexId(e) == 0 || !xferPexAllowed(x) { emit c }
    recSet(c, 28, now + 60000)
    let cs = recGet(x, 9)
    let peers = vecNew()
    let i = 0
    while i < vecLen(cs) && vecLen(peers) < pexMaxPeers() {
        let o = vecAt(cs, i)
        i += 1
        if recSame(o, c) || recGet(o, 5) != 2 { continue }
        let p = connDialable(o)
        if p != 0 { vecPush(peers, p) }
    }
    if vecLen(peers) > 0 { connSend(c, pexEncode(extPexId(e), peers)) }
    emit c
}

func connOnExtended(c, m) {
    let x = recGet(c, 0)
    let extId = msgIndex(m)
    if extId == 0 {
        let r = extHandshakeDecode(msgPayload(m))
        if !resultOk(r) { emit connDrop(c, resultError(r)) }
        let e = resultValue(r)
        let old = recGet(c, 12)
        if old != 0 {
            // Later handshakes only update the fields they carry.
            let k = 0
            while k < 6 {
                if k != 4 && recGet(e, k) == 0 { recSet(e, k, recGet(old, k)) }
                k += 1
            }
            if textEmpty(extClient(e)) { recSet(e, 4, extClient(old)) }
        }
        recSet(c, 12, e)
        if recGet(x, 4) == 0 && recGet(x, 17) == 0 && extMetadataId(e) > 0 && extMetadataSize(e) > 0 {
            recSet(x, 17, metaFetchNew(recGet(x, 2), extMetadataSize(e)))
        }
        emit c
    }
    if extId == localPexId() { emit connOnPex(c, msgPayload(m)) }
    if extId != localMetadataId() { emit c }
    let e = recGet(c, 12)
    if e == 0 || extMetadataId(e) == 0 { emit c }
    let r = metadataDecode(msgPayload(m))
    if !resultOk(r) { emit connDrop(c, resultError(r)) }
    let mm = resultValue(r)
    let t = recGet(x, 4)
    if metaMsgKind(mm) == 0 {
        if t == 0 { emit connSend(c, metadataReject(extMetadataId(e), metaMsgPiece(mm))) }
        emit connSend(c, metadataServe(extMetadataId(e), torrentInfoBytes(t), metaMsgPiece(mm)))
    }
    let f = recGet(x, 17)
    if f == 0 { emit c }
    let mr = recGet(c, 16)
    let i = 0
    let mine = 0
    while i < vecLen(mr) {
        if vecAt(mr, i) == metaMsgPiece(mm) {
            vecRemoveAt(mr, i)
            mine = 1
            break
        }
        i += 1
    }
    if !mine { emit c }
    recSet(c, 21, recGet(recGet(x, 0), 3))
    if metaMsgKind(mm) == 2 { recSet(c, 25, 1) }
    if !metaFetchAccept(f, mm) { metaFetchRelease(f, metaMsgPiece(mm)) }
    if metaFetchDone(f) {
        let parsed = torrentParseInfo(metaFetchData(f))
        if !resultOk(parsed) { emit xferFail(x, resultError(parsed)) }
        xferAttach(x, resultValue(parsed), 0)
    } else if metaFetchFailed(f) {
        recSet(x, 17, 0)
        let cs = recGet(x, 9)
        let k = 0
        while k < vecLen(cs) {
            recSet(vecAt(cs, k), 16, vecNew())
            k += 1
        }
        emit connBan(c, "session: bad metadata")
    }
    emit c
}

// Queues more requests while the pipeline and rate limits allow.
func connFill(c) {
    if recGet(c, 5) != 2 { emit c }
    let x = recGet(c, 0)
    let s = recGet(x, 0)
    let now = recGet(s, 3)
    if recGet(x, 4) == 0 {
        let e = recGet(c, 12)
        if e == 0 || recGet(c, 25) || extMetadataId(e) == 0 || extMetadataSize(e) == 0 { emit c }
        let f = recGet(x, 17)
        if f == 0 {
            f = metaFetchNew(recGet(x, 2), extMetadataSize(e))
            recSet(x, 17, f)
        }
        if metaFetchTotal(f) != extMetadataSize(e) { emit c }
        let mr = recGet(c, 16)
        if vecLen(mr) == 0 { recSet(c, 21, now) }
        while vecLen(mr) < 4 {
            let piece = metaFetchNext(f)
            if piece < 0 { break }
            vecPush(mr, piece)
            connSend(c, metadataRequest(extMetadataId(e), piece))
        }
        emit c
    }
    if recGet(c, 9) || !recGet(c, 8) || recGet(x, 6) == 0 || recGet(x, 22) { emit c }
    let depth = 16
    let e = recGet(c, 12)
    if e != 0 && extReqq(e) > 0 && extReqq(e) < depth { depth = extReqq(e) }
    let reqs = recGet(c, 11)
    if vecLen(reqs) == 0 { recSet(c, 21, now) }
    let gl = recGet(s, 4)
    let xl = recGet(x, 15)
    while vecLen(reqs) < depth && rateOpen(gl) && rateOpen(xl) {
        let r = pickerNext(recGet(x, 5), recGet(c, 6))
        if r == 0 { break }
        vecPush(reqs, r)
        rateSpend(gl, reqLength(r))
        rateSpend(xl, reqLength(r))
        connSend(c, wireRequest(reqIndex(r), reqBegin(r), reqLength(r)))
    }
    emit c
}

func connServe(c) {
    let x = recGet(c, 0)
    let s = recGet(x, 0)
    let ups = recGet(c, 17)
    if vecLen(ups) == 0 { emit c }
    if !sessionUploadsAllowed(s) || recGet(c, 7) {
        recSet(c, 17, vecNew())
        emit c
    }
    let store = recGet(x, 6)
    if store == 0 { emit c }
    let t = recGet(x, 4)
    let gl = recGet(s, 5)
    let xl = recGet(x, 16)
    while vecLen(ups) > 0 && connOutPending(c) < 131072 && rateOpen(gl) && rateOpen(xl) {
        let u = vecRemoveAt(ups, 0)
        let n = reqLength(u)
        let pos = wideAdd(torrentPieceOffset(t, reqIndex(u)), wide(reqBegin(u)))
        let data = storeRead(store, pos, n)
        if data == 0 { emit xferFail(x, storeError(store)) }
        connSend(c, wirePiece(reqIndex(u), reqBegin(u), data, 0, n))
        rateSpend(gl, n)
        rateSpend(xl, n)
        meterAdd(recGet(x, 21), n)
        recSet(x, 13, wideAdd(recGet(x, 13), wide(n)))
    }
    emit c
}

func connUnchoke(c) {
    if recGet(c, 7) {
        recSet(c, 7, 0)
        connSend(c, wireSimple(msgUnchoke()))
    }
    emit c
}

func connChoke(c) {
    if !recGet(c, 7) {
        recSet(c, 7, 1)
        recSet(c, 17, vecNew())
        connSend(c, wireSimple(msgChoke()))
    }
    emit c
}

func xferUnchoked(x) {
    let cs = recGet(x, 9)
    let n = 0
    let i = 0
    while i < vecLen(cs) {
        if !recGet(vecAt(cs, i), 7) { n += 1 }
        i += 1
    }
    emit n
}

// Unchokes the three peers that sent the most plus one rotating peer.
func xferRechoke(x) {
    let s = recGet(x, 0)
    let cs = recGet(x, 9)
    let n = vecLen(cs)
    let chosen = vecNew()
    if sessionUploadsAllowed(s) && recGet(x, 4) != 0 && n > 0 {
        let rot = recGet(x, 23) + 1
        recSet(x, 23, rot)
        let k = 0
        while k < 3 {
            let best = 0
            let i = 0
            while i < n {
                let c = vecAt(cs, (i + rot) % n)
                i += 1
                if recGet(c, 5) != 2 || !recGet(c, 10) || connListed(chosen, c) { continue }
                if best == 0 || recGet(c, 20) > recGet(best, 20) { best = c }
            }
            if best == 0 { break }
            vecPush(chosen, best)
            k += 1
        }
        let i = 0
        while i < n {
            let c = vecAt(cs, (i + rot * 7) % n)
            i += 1
            if recGet(c, 5) == 2 && recGet(c, 10) && !connListed(chosen, c) {
                vecPush(chosen, c)
                break
            }
        }
    }
    let i = 0
    while i < n {
        let c = vecAt(cs, i)
        recSet(c, 20, 0)
        if connListed(chosen, c) { connUnchoke(c) } else { connChoke(c) }
        i += 1
    }
    emit x
}

func connListed(v, c) {
    let i = 0
    while i < vecLen(v) {
        if recSame(vecAt(v, i), c) { emit 1 }
        i += 1
    }
    emit 0
}

func connTick(c, now) {
    let state = recGet(c, 5)
    if state < 2 {
        if now - recGet(c, 15) > 15000 { connDrop(c, "session: connect timeout") }
        emit c
    }
    if now - recGet(c, 13) > 150000 { emit connDrop(c, "session: idle timeout") }
    let waiting = vecLen(recGet(c, 11)) > 0 || vecLen(recGet(c, 16)) > 0
    if waiting && now - recGet(c, 21) > 45000 { emit connDrop(c, "session: request timeout") }
    connFill(c)
    connServe(c)
    if recGet(c, 5) == 2 && now >= recGet(c, 28) { connSendPex(c, now) }
    if recGet(c, 5) == 2 && now - recGet(c, 14) > 90000 { connSend(c, wireKeepAlive()) }
    emit c
}

func xferDial(x, now) {
    let s = recGet(x, 0)
    let cs = recGet(x, 9)
    let cands = recGet(x, 8)
    if recGet(x, 19) && !sessionUploadsAllowed(s) { emit x }
    let i = 0
    while i < vecLen(cands) && vecLen(cs) < recGet(s, 12) {
        let cand = vecAt(cands, i)
        i += 1
        if recGet(cand, 1) != 0 || now < recGet(cand, 2) { continue }
        recSet(cand, 1, 1)
        vecPush(recGet(s, 8), connNew(x, cand, recGet(cand, 0), 0))
    }
    emit x
}

func sessionQueue(s) {
    let xs = recGet(s, 1)
    let max = recGet(s, 6)
    let active = 0
    let i = 0
    while i < vecLen(xs) {
        let x = vecAt(xs, i)
        i += 1
        if recGet(x, 10) || recGet(x, 19) || recGet(x, 22) || !textEmpty(recGet(x, 12)) {
            recSet(x, 11, 0)
            continue
        }
        active += 1
        if max > 0 && active > max {
            if !recGet(x, 11) {
                recSet(x, 11, 1)
                xferStop(x)
            }
        } else {
            recSet(x, 11, 0)
        }
    }
    emit s
}

func sessionTick(s, now) {
    recSet(s, 3, now)
    rateRefill(recGet(s, 4), now)
    rateRefill(recGet(s, 5), now)
    sessionQueue(s)
    let xs = recGet(s, 1)
    let i = 0
    while i < vecLen(xs) {
        let x = vecAt(xs, i)
        i += 1
        rateRefill(recGet(x, 15), now)
        rateRefill(recGet(x, 16), now)
        meterTick(recGet(x, 20), now)
        meterTick(recGet(x, 21), now)
        if !xferRunning(x) { continue }
        xferTickTrackers(x, now)
        xferDial(x, now)
        let cs = recGet(x, 9)
        let k = vecLen(cs) - 1
        while k >= 0 {
            if k < vecLen(cs) { connTick(vecAt(cs, k), now) }
            k -= 1
        }
        if now >= recGet(x, 18) {
            recSet(x, 18, now + 10000)
            xferRechoke(x)
        }
    }
    emit s
}

func sessionShutdown(s) {
    let xs = recGet(s, 1)
    let i = 0
    while i < vecLen(xs) {
        xferStop(vecAt(xs, i))
        i += 1
    }
    emit s
}
