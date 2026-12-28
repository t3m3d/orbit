module orbit_driver

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"
import "magnet.k"
import "wire.k"
import "extension.k"
import "tracker.k"
import "pieces.k"
import "store.k"
import "json.k"
import "settings.k"
import "session.k"
import "platform.k"
import "tls.k"

// Connects a session to real sockets. driverStep runs one pass of the loop
// and waits at most the given time for socket activity.

// Driver: [0 session, 1 clock, 2 sockets, 3 listener fd, 4 pending accepts,
// 5 announces, 6 poll set, 7 poll capacity, 8 scratch, 9 loopback only,
// 10 dns server, 11 last collect, 12 bytes moved, 13 listen error,
// 14 http fetches, 15 closed, 16 hooks, 17 TLS CA file]
func driverNew(s) {
    platInit()
    let d = recNew(18)
    recSet(d, 17, "")
    recSet(d, 0, s)
    recSet(d, 1, platClock())
    recSet(d, 2, vecNew())
    recSet(d, 3, -1)
    recSet(d, 4, vecNew())
    recSet(d, 5, vecNew())
    recSet(d, 6, platPollNew(64))
    recSet(d, 7, 64)
    recSet(d, 8, bufNew(65536))
    recSet(d, 13, "")
    recSet(d, 14, vecNew())
    recSet(d, 16, vecNew())
    emit d
}

func driverSession(d) { emit recGet(d, 0) }
func driverNow(d) { emit platNow(recGet(d, 1)) }
func driverListenError(d) { emit recGet(d, 13) }
func driverSocketCount(d) { emit vecLen(recGet(d, 2)) }
func driverAnnounceCount(d) { emit vecLen(recGet(d, 5)) }
func driverListenPort(d) {
    if recGet(d, 3) < 0 { emit 0 }
    emit platLocalPort(recGet(d, 3))
}

// Restricts every connection and lookup to loopback addresses.
func driverLoopbackOnly(d) { emit recSet(d, 9, 1) }
func driverIsLoopbackOnly(d) { emit recGet(d, 9) }
func driverScratch(d) { emit recGet(d, 8) }
func driverSetDns(d, server) { emit recSet(d, 10, server) }
// Verifies HTTPS peers against this CA file instead of the system store.
func driverSetCaFile(d, path) { emit recSet(d, 17, path) }

func driverIsLoopback(a) {
    let ip = platAddrIp(a)
    if binLen(ip) == 4 { emit binAt(ip, 0) == 127 }
    let i = 0
    while i < 15 {
        if binAt(ip, i) != 0 { emit 0 }
        i += 1
    }
    emit binAt(ip, 15) == 1
}
func driverAllowed(d, a) { emit !recGet(d, 9) || driverIsLoopback(a) }

// Opens the incoming listener when the network plan allows one.
func driverStart(d) {
    let s = recGet(d, 0)
    let plan = sessionPlan(s)
    if !sessionOnline(s) || netPlanPortStart(plan) == 0 { emit 0 }
    let port = netPlanPortStart(plan)
    let last = 0
    while port < netPlanPortEnd(plan) {
        let a = platAddrAny(4, port)
        if recGet(d, 9) { a = platAddrLoopback(port) }
        let fd = platListen(a)
        if fd >= 0 {
            recSet(d, 3, fd)
            sessionSetPort(s, port)
            emit port
        }
        last = fd
        port += 1
    }
    recSet(d, 13, textCat("cannot listen: ", platErrText(last)))
    emit 0
}

func driverLookup(d, host, port) {
    let lit = platAddrParse(host, port)
    let family = 4
    if lit != 0 { family = platAddrFamily(lit) }
    if recGet(d, 10) != 0 { emit platLookupAt(host, family, port, 10000, recGet(d, 10)) }
    if recGet(d, 9) && lit == 0 { emit errResult("lookup refused: loopback only") }
    emit platLookup(host, family, port, 10000)
}

// ---------------------------------------------------------------------------
// Peer sockets: [0 conn, 1 fd, 2 connecting]

func driverDial(d) {
    let s = recGet(d, 0)
    let c = sessionNextDial(s)
    while c != 0 {
        let p = connPeer(c)
        let a = platAddr(peerAddr(p), peerPort(p))
        if a == 0 || !driverAllowed(d, a) {
            connBan(c, "driver: address not allowed")
        } else {
            let fd = platConnect(a)
            if fd < 0 {
                connDrop(c, textCat("driver: ", platErrText(fd)))
            } else {
                driverTrack(d, c, fd, 1)
            }
        }
        c = sessionNextDial(s)
    }
    emit 0
}

func driverTrack(d, c, fd, connecting) {
    let k = recNew(3)
    recSet(k, 0, c)
    recSet(k, 1, fd)
    recSet(k, 2, connecting)
    connSetHandle(c, k)
    vecPush(recGet(d, 2), k)
    emit k
}

func driverFlush(d, k) {
    let c = recGet(k, 0)
    let fd = recGet(k, 1)
    while !connClosed(c) && connOutPending(c) > 0 {
        let n = platSend(fd, connOutData(c), connOutOffset(c), connOutPending(c))
        if n < 0 {
            if !platRetry(n) { connDrop(c, textCat("driver: ", platErrText(n))) }
            break
        }
        connOutConsume(c, n)
        recSet(d, 12, recGet(d, 12) + n)
    }
    emit 0
}

func driverService(d, k, ready) {
    let c = recGet(k, 0)
    let fd = recGet(k, 1)
    if connClosed(c) { emit 0 }
    if recGet(k, 2) {
        if ready == 0 { emit 0 }
        let rc = platConnected(fd)
        if rc < 0 {
            connDrop(c, textCat("driver: ", platErrText(rc)))
            emit 0
        }
        recSet(k, 2, 0)
        connOpened(c)
    }
    if bitAnd(ready, platIn() + platErr() + platHup()) != 0 {
        let buf = recGet(d, 8)
        let rounds = 0
        while rounds < 8 && !connClosed(c) {
            let n = platRecv(fd, buf, 0, 65536)
            if n < 0 {
                if !platRetry(n) { connDrop(c, textCat("driver: ", platErrText(n))) }
                break
            }
            if n == 0 {
                connDrop(c, "driver: connection closed")
                break
            }
            recSet(d, 12, recGet(d, 12) + n)
            connReceive(c, buf, 0, n)
            rounds += 1
        }
    }
    driverFlush(d, k)
    emit 0
}

// ---------------------------------------------------------------------------
// Incoming: [0 fd, 1 peer, 2 buffer, 3 started]

func driverAccept(d) {
    let l = recGet(d, 3)
    if l < 0 { emit 0 }
    let pend = recGet(d, 4)
    let rounds = 0
    while rounds < 16 {
        let a = platAddrNew()
        let fd = platAccept(l, a)
        if fd < 0 { break }
        rounds += 1
        if vecLen(pend) >= 32 || !driverAllowed(d, a) {
            platSockClose(fd)
            continue
        }
        let p = recNew(4)
        recSet(p, 0, fd)
        recSet(p, 1, peerNew(platAddrIp(a), platAddrPort(a)))
        recSet(p, 2, binNew(68))
        recSet(p, 3, driverNow(d))
        vecPush(pend, p)
    }
    emit 0
}

// Returns 1 while the pending connection is still waiting.
func driverHandshake(d, p) {
    let fd = recGet(p, 0)
    let b = recGet(p, 2)
    let buf = recGet(d, 8)
    let n = platRecv(fd, buf, 0, 68 - binLen(b))
    if n < 0 && platRetry(n) {
        if driverNow(d) - recGet(p, 3) < 10000 { emit 1 }
        platSockClose(fd)
        emit 0
    }
    if n <= 0 {
        platSockClose(fd)
        emit 0
    }
    binAppendRaw(b, buf, 0, n)
    if binLen(b) < 68 { emit 1 }
    let c = sessionAccept(recGet(d, 0), recGet(p, 1), b)
    if c == 0 || connClosed(c) {
        platSockClose(fd)
        emit 0
    }
    driverFlush(d, driverTrack(d, c, fd, 0))
    emit 0
}

// ---------------------------------------------------------------------------
// HTTP exchanges: [0 url, 1 request, 2 state, 3 lookup, 4 fd, 5 sent,
// 6 response, 7 deadline, 8 result, 9 max bytes, 10 TLS child]
// State 0 resolving, 1 connecting, 2 exchanging, 3 done.

func httpxNew(d, url, request, maxBytes, timeoutMs) {
    let h = recNew(11)
    recSet(h, 0, url)
    recSet(h, 1, request)
    recSet(h, 4, -1)
    recSet(h, 6, binNew(4096))
    recSet(h, 7, driverNow(d) + timeoutMs)
    recSet(h, 9, maxBytes)
    if !sessionOnline(recGet(d, 0)) { emit httpxFinish(h, errResult("http: offline")) }
    let scheme = urlScheme(url)
    if textEqual(scheme, "https") {
        if textEmpty(tlsProgram()) { emit httpxFinish(h, errResult("https: openssl is not installed")) }
    } else if !textEqual(scheme, "http") { emit httpxFinish(h, errResult(textCat("http: unsupported scheme ", scheme))) }
    let r = driverLookup(d, urlHost(url), urlPort(url))
    if !resultOk(r) { emit httpxFinish(h, r) }
    recSet(h, 3, resultValue(r))
    emit h
}

func httpxUrl(h) { emit recGet(h, 0) }
func httpxDone(h) { emit recGet(h, 2) == 3 }
func httpxResult(h) { emit recGet(h, 8) }

func httpxFinish(h, result) {
    if recGet(h, 3) != 0 {
        platLookupClose(recGet(h, 3))
        recSet(h, 3, 0)
    }
    if recGet(h, 10) != 0 {
        platChildStop(recGet(h, 10))
        recSet(h, 10, 0)
        recSet(h, 4, -1)
    }
    if recGet(h, 4) >= 0 {
        platSockClose(recGet(h, 4))
        recSet(h, 4, -1)
    }
    recSet(h, 8, result)
    recSet(h, 2, 3)
    emit h
}

func httpxFd(h) {
    if recGet(h, 2) == 0 { emit platLookupFd(recGet(h, 3)) }
    emit recGet(h, 4)
}
func httpxEvents(h) {
    let st = recGet(h, 2)
    if st == 1 { emit platOut() }
    if st == 2 && recGet(h, 5) < binLen(recGet(h, 1)) { emit platIn() + platOut() }
    emit platIn()
}

func httpxStep(d, h, ready) {
    let st = recGet(h, 2)
    if st == 3 { emit h }
    if driverNow(d) >= recGet(h, 7) { emit httpxFinish(h, errResult("http: timed out")) }
    if st == 0 {
        let l = recGet(h, 3)
        let r = platLookupPoll(l)
        if r == 0 { emit h }
        if r < 0 { emit httpxFinish(h, errResult(textCat("lookup failed: ", platErrText(r)))) }
        if platLookupCount(l) == 0 { emit httpxFinish(h, errResult("lookup failed: no address")) }
        let a = platLookupAddr(l, 0)
        platLookupClose(l)
        recSet(h, 3, 0)
        if !driverAllowed(d, a) { emit httpxFinish(h, errResult("http: address not allowed")) }
        let url = recGet(h, 0)
        if textEqual(urlScheme(url), "https") {
            let t = tlsStart(urlHost(url), a, recGet(d, 17))
            if !resultOk(t) { emit httpxFinish(h, t) }
            recSet(h, 10, resultValue(t))
            recSet(h, 4, platChildFd(resultValue(t)))
            recSet(h, 2, 2)
            emit h
        }
        let fd = platConnect(a)
        if fd < 0 { emit httpxFinish(h, errResult(textCat("http: ", platErrText(fd)))) }
        recSet(h, 4, fd)
        recSet(h, 2, 1)
        emit h
    }
    let fd = recGet(h, 4)
    if st == 1 {
        if ready == 0 { emit h }
        let rc = platConnected(fd)
        if rc < 0 { emit httpxFinish(h, errResult(textCat("http: ", platErrText(rc)))) }
        recSet(h, 2, 2)
    }
    let req = recGet(h, 1)
    let sent = recGet(h, 5)
    if sent < binLen(req) {
        let n = platSend(fd, binData(req), sent, binLen(req) - sent)
        if n < 0 {
            if platRetry(n) { emit h }
            if recGet(h, 10) != 0 { emit httpxFinish(h, errResult("https: TLS connection failed")) }
            emit httpxFinish(h, errResult(textCat("http: ", platErrText(n))))
        }
        recSet(h, 5, sent + n)
    }
    let resp = recGet(h, 6)
    let buf = recGet(d, 8)
    let eof = 0
    let got = 0
    while 1 {
        let n = platRecv(fd, buf, 0, 65536)
        if n < 0 {
            if platRetry(n) { break }
            if recGet(h, 10) != 0 {
                if binLen(resp) == 0 { emit httpxFinish(h, errResult("https: TLS connection failed")) }
                eof = 1
                break
            }
            emit httpxFinish(h, errResult(textCat("http: ", platErrText(n))))
        }
        if n == 0 {
            eof = 1
            break
        }
        got += n
        binAppendRaw(resp, buf, 0, n)
        if binLen(resp) > recGet(h, 9) { emit httpxFinish(h, errResult("http: response too large")) }
    }
    if got == 0 && !eof { emit h }
    if eof && binLen(resp) == 0 && recGet(h, 10) != 0 { emit httpxFinish(h, errResult("https: TLS connection failed")) }
    let state = httpCompleteMax(resp, eof, recGet(h, 9))
    if state == 0 { emit h }
    if state < 0 { emit httpxFinish(h, errResult("http: incomplete or malformed response")) }
    emit httpxFinish(h, okResult(resp))
}

// ---------------------------------------------------------------------------
// Announces: [0 job, 1 http exchange, 2 udp exchange]

// UDP exchange: [0 url, 1 state, 2 lookup, 3 fd, 4 addr, 5 txid, 6 packet,
// 7 sent at, 8 attempt, 9 result, 10 job]
// State 0 resolving, 1 connect, 2 announce, 3 done.

func udpxNew(d, url, job) {
    let u = recNew(11)
    recSet(u, 0, url)
    recSet(u, 3, -1)
    recSet(u, 10, job)
    let r = driverLookup(d, urlHost(url), urlPort(url))
    if !resultOk(r) { emit udpxFinish(u, r) }
    recSet(u, 2, resultValue(r))
    emit u
}

func udpxFinish(u, result) {
    if recGet(u, 2) != 0 {
        platLookupClose(recGet(u, 2))
        recSet(u, 2, 0)
    }
    if recGet(u, 3) >= 0 {
        platSockClose(recGet(u, 3))
        recSet(u, 3, -1)
    }
    recSet(u, 9, result)
    recSet(u, 1, 3)
    emit u
}

func udpxTxid() {
    let b = platRandom(4)
    if b == 0 { emit wide(platPid()) }
    emit binU32(b, 0)
}

func udpxSend(d, u) {
    let rc = platSendTo(recGet(u, 3), recGet(u, 6), recGet(u, 4))
    recSet(u, 7, driverNow(d))
    if rc < 0 && !platRetry(rc) { emit udpxFinish(u, errResult(textCat("udp tracker: ", platErrText(rc)))) }
    emit u
}

func udpxFd(u) {
    if recGet(u, 1) == 0 { emit platLookupFd(recGet(u, 2)) }
    emit recGet(u, 3)
}

func udpxStep(d, u) {
    let st = recGet(u, 1)
    if st == 3 { emit u }
    if st == 0 {
        let l = recGet(u, 2)
        let r = platLookupPoll(l)
        if r == 0 { emit u }
        if r < 0 { emit udpxFinish(u, errResult(textCat("lookup failed: ", platErrText(r)))) }
        if platLookupCount(l) == 0 { emit udpxFinish(u, errResult("lookup failed: no address")) }
        let a = platLookupAddr(l, 0)
        platLookupClose(l)
        recSet(u, 2, 0)
        if !driverAllowed(d, a) { emit udpxFinish(u, errResult("udp tracker: address not allowed")) }
        let fd = platUdp(platAddrFamily(a))
        if fd < 0 { emit udpxFinish(u, errResult(textCat("udp tracker: ", platErrText(fd)))) }
        recSet(u, 3, fd)
        recSet(u, 4, a)
        let tx = udpxTxid()
        recSet(u, 5, tx)
        recSet(u, 6, udpConnectRequest(tx))
        recSet(u, 1, 1)
        emit udpxSend(d, u)
    }
    let buf = recGet(d, 8)
    let from = platAddrNew()
    while 1 {
        let n = platRecvFrom(recGet(u, 3), buf, 65536, from)
        if n < 0 {
            if platRetry(n) { break }
            emit udpxFinish(u, errResult(textCat("udp tracker: ", platErrText(n))))
        }
        if !platAddrEqual(from, recGet(u, 4)) || n < 8 { continue }
        let b = binNew(n)
        binAppendRaw(b, buf, 0, n)
        let tx = recGet(u, 5)
        if !wideEq(binU32(b, 4), tx) { continue }
        if recGet(u, 1) == 1 {
            let r = udpConnectReply(b, tx)
            if !resultOk(r) { emit udpxFinish(u, r) }
            tx = udpxTxid()
            recSet(u, 5, tx)
            recSet(u, 6, udpAnnounceRequest(resultValue(r), tx, jobAnnounce(recGet(u, 10))))
            recSet(u, 1, 2)
            recSet(u, 8, 0)
            emit udpxSend(d, u)
        }
        let width = 4
        if platAddrFamily(recGet(u, 4)) == 6 { width = 16 }
        emit udpxFinish(u, udpAnnounceReply(b, tx, width))
    }
    let attempt = recGet(u, 8)
    if driverNow(d) - recGet(u, 7) >= udpTimeout(attempt) * 1000 {
        if attempt >= 2 { emit udpxFinish(u, errResult("udp tracker: timed out")) }
        recSet(u, 8, attempt + 1)
        emit udpxSend(d, u)
    }
    emit u
}

func driverAnnounces(d) {
    let s = recGet(d, 0)
    let j = sessionNextAnnounce(s)
    while j != 0 {
        let url = trackerParsed(jobTracker(j))
        let scheme = urlScheme(url)
        let a = recNew(3)
        recSet(a, 0, j)
        if textEqual(scheme, "udp") {
            recSet(a, 2, udpxNew(d, url, j))
        } else {
            recSet(a, 1, httpxNew(d, url, httpAnnounceRequest(url, jobAnnounce(j)), httpMaxResponse(), 20000))
        }
        vecPush(recGet(d, 5), a)
        j = sessionNextAnnounce(s)
    }
    emit 0
}

// Returns 1 while the announce is still running.
func driverAnnounceStep(d, a, ready) {
    let h = recGet(a, 1)
    if h != 0 {
        httpxStep(d, h, ready)
        if !httpxDone(h) { emit 1 }
        let r = httpxResult(h)
        if resultOk(r) { r = httpTrackerReply(resultValue(r)) }
        sessionAnnounceDone(recGet(a, 0), r)
        emit 0
    }
    let u = recGet(a, 2)
    udpxStep(d, u)
    if recGet(u, 1) != 3 { emit 1 }
    sessionAnnounceDone(recGet(a, 0), recGet(u, 9))
    emit 0
}

// ---------------------------------------------------------------------------
// Generic fetches driven alongside the session.

func driverFetch(d, url, request, maxBytes, timeoutMs) {
    let h = httpxNew(d, url, request, maxBytes, timeoutMs)
    vecPush(recGet(d, 14), h)
    emit h
}

// Hooks let other transports share the loop. A hook is [0 fd getter,
// 1 step, 2 context, 3 close]. getter(ctx) returns an fd or -1;
// step(ctx, driver, ready) runs every pass; close(ctx) releases it.
func driverHook(d, getter, step, ctx, closer) {
    let h = recNew(4)
    recSet(h, 0, getter)
    recSet(h, 1, step)
    recSet(h, 2, ctx)
    recSet(h, 3, closer)
    vecPush(recGet(d, 16), h)
    emit h
}

// ---------------------------------------------------------------------------
// Loop

func driverPollAdd(d, fd, events) {
    if fd < 0 { emit -1 }
    emit platPollAdd(recGet(d, 6), fd, events)
}
func driverReady(d, idx) {
    if idx < 0 { emit 0 }
    emit platPollReady(recGet(d, 6), idx)
}

func driverStep(d, waitMs) {
    if recGet(d, 15) { emit 0 }
    let s = recGet(d, 0)
    sessionTick(s, driverNow(d))
    if sessionOnline(s) {
        driverDial(d)
        driverAnnounces(d)
    }
    let socks = recGet(d, 2)
    let pend = recGet(d, 4)
    let anns = recGet(d, 5)
    let fetches = recGet(d, 14)
    let hooks = recGet(d, 16)
    let need = vecLen(socks) + vecLen(pend) + vecLen(anns) + vecLen(fetches) + vecLen(hooks) + 1
    if need > recGet(d, 7) {
        recSet(d, 7, need * 2)
        recSet(d, 6, platPollNew(need * 2))
    }
    platPollClear(recGet(d, 6))
    let li = driverPollAdd(d, recGet(d, 3), platIn())
    let si = vecNew()
    let i = 0
    while i < vecLen(socks) {
        let k = vecAt(socks, i)
        let c = recGet(k, 0)
        let ev = platIn()
        if recGet(k, 2) { ev = platOut() }
        else if connOutPending(c) > 0 { ev = platIn() + platOut() }
        vecPush(si, driverPollAdd(d, recGet(k, 1), ev))
        i += 1
    }
    let pi = vecNew()
    i = 0
    while i < vecLen(pend) {
        vecPush(pi, driverPollAdd(d, recGet(vecAt(pend, i), 0), platIn()))
        i += 1
    }
    let ai = vecNew()
    i = 0
    while i < vecLen(anns) {
        let a = vecAt(anns, i)
        let h = recGet(a, 1)
        if h != 0 { vecPush(ai, driverPollAdd(d, httpxFd(h), httpxEvents(h))) }
        else { vecPush(ai, driverPollAdd(d, udpxFd(recGet(a, 2)), platIn())) }
        i += 1
    }
    let fi = vecNew()
    i = 0
    while i < vecLen(fetches) {
        let h = vecAt(fetches, i)
        vecPush(fi, driverPollAdd(d, httpxFd(h), httpxEvents(h)))
        i += 1
    }
    let hi = vecNew()
    i = 0
    while i < vecLen(hooks) {
        let h = vecAt(hooks, i)
        vecPush(hi, driverPollAdd(d, callPtr(recGet(h, 0), recGet(h, 2)), platIn()))
        i += 1
    }
    platPollWait(recGet(d, 6), waitMs)

    i = 0
    let keep = vecNew()
    while i < vecLen(socks) {
        let k = vecAt(socks, i)
        driverService(d, k, driverReady(d, vecAt(si, i)))
        if connClosed(recGet(k, 0)) {
            platSockClose(recGet(k, 1))
            connSetHandle(recGet(k, 0), 0)
        } else {
            vecPush(keep, k)
        }
        i += 1
    }
    recSet(d, 2, keep)

    keep = vecNew()
    i = 0
    while i < vecLen(pend) {
        let p = vecAt(pend, i)
        if driverHandshake(d, p) { vecPush(keep, p) }
        i += 1
    }
    recSet(d, 4, keep)
    if driverReady(d, li) != 0 { driverAccept(d) }

    keep = vecNew()
    i = 0
    while i < vecLen(anns) {
        let a = vecAt(anns, i)
        if driverAnnounceStep(d, a, driverReady(d, vecAt(ai, i))) { vecPush(keep, a) }
        i += 1
    }
    recSet(d, 5, keep)

    keep = vecNew()
    i = 0
    while i < vecLen(fetches) {
        let h = vecAt(fetches, i)
        httpxStep(d, h, driverReady(d, vecAt(fi, i)))
        if !httpxDone(h) { vecPush(keep, h) }
        i += 1
    }
    recSet(d, 14, keep)

    i = 0
    while i < vecLen(hooks) {
        let h = vecAt(hooks, i)
        callPtr(recGet(h, 1), recGet(h, 2), d, driverReady(d, vecAt(hi, i)))
        i += 1
    }

    // Send anything the session queued during this pass.
    socks = recGet(d, 2)
    i = 0
    while i < vecLen(socks) {
        let k = vecAt(socks, i)
        if !recGet(k, 2) { driverFlush(d, k) }
        i += 1
    }

    let now = driverNow(d)
    if recGet(d, 12) > 16777216 || now - recGet(d, 11) > 5000 {
        platCollect()
        recSet(d, 11, now)
        recSet(d, 12, 0)
    }
    emit 1
}

// Stops transfers, gives final announces up to graceMs, and closes sockets.
func driverClose(d, graceMs) {
    if recGet(d, 15) { emit 0 }
    let s = recGet(d, 0)
    sessionShutdown(s)
    let end = driverNow(d) + graceMs
    if sessionOnline(s) && graceMs > 0 {
        driverAnnounces(d)
        while vecLen(recGet(d, 5)) > 0 && driverNow(d) < end {
            let keep = vecNew()
            let anns = recGet(d, 5)
            let i = 0
            while i < vecLen(anns) {
                let a = vecAt(anns, i)
                let h = recGet(a, 1)
                let ready = 0
                if h != 0 && httpxFd(h) >= 0 {
                    ready = platPollOne(httpxFd(h), httpxEvents(h), 0)
                    if ready < 0 { ready = 0 }
                }
                if driverAnnounceStep(d, a, ready) { vecPush(keep, a) }
                i += 1
            }
            recSet(d, 5, keep)
            platSleep(5)
        }
    }
    let socks = recGet(d, 2)
    while vecLen(socks) > 0 { platSockClose(recGet(vecPop(socks), 1)) }
    let pend = recGet(d, 4)
    while vecLen(pend) > 0 { platSockClose(recGet(vecPop(pend), 0)) }
    let anns = recGet(d, 5)
    while vecLen(anns) > 0 {
        let a = vecPop(anns)
        if recGet(a, 1) != 0 { httpxFinish(recGet(a, 1), errResult("closed")) }
        else { udpxFinish(recGet(a, 2), errResult("closed")) }
    }
    let fetches = recGet(d, 14)
    while vecLen(fetches) > 0 { httpxFinish(vecPop(fetches), errResult("closed")) }
    let hooks = recGet(d, 16)
    while vecLen(hooks) > 0 {
        let h = vecPop(hooks)
        callPtr(recGet(h, 3), recGet(h, 2))
    }
    if recGet(d, 3) >= 0 {
        platSockClose(recGet(d, 3))
        recSet(d, 3, -1)
    }
    recSet(d, 15, 1)
    emit 0
}
