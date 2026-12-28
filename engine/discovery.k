module orbit_discovery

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
import "session.k"
import "platform.k"
import "tls.k"
import "driver.k"
import "dht.k"
import "upnp.k"

// Runs DHT and UPnP inside a driver's loop. Each starts only when the
// network plan allows it.

func discoveryBootstrapHosts() {
    emit textSplit("dht.transmissionbt.com:6881 router.bittorrent.com:6881 dht.libtorrent.org:25401", 32)
}

// ---------------------------------------------------------------------------
// DHT runner: [0 dht, 1 fd, 2 lookups, 3 schedule, 4 next bootstrap,
// 5 bootstrap peers]

// Starts DHT on driver d. bootstrap is a vector of "host:port" strings.
// Returns the runner, or 0 when DHT is off or cannot start.
func discoveryStartDht(d, bootstrap) {
    let s = driverSession(d)
    let plan = sessionPlan(s)
    if !sessionOnline(s) || netPlanNoDht(plan) { emit 0 }
    let id = platRandom(20)
    let secret = platRandom(20)
    if id == 0 || secret == 0 { emit 0 }
    let fd = platUdp(4)
    if fd < 0 { emit 0 }
    let port = driverListenPort(d)
    let a = platAddrAny(4, port)
    if driverIsLoopbackOnly(d) { a = platAddrLoopback(port) }
    if platBind(fd, a) < 0 {
        platSockClose(fd)
        emit 0
    }
    let r = recNew(6)
    // Without an incoming port the node only asks questions.
    recSet(r, 0, dhtNew(id, secret, port == 0))
    recSet(r, 1, fd)
    recSet(r, 2, vecNew())
    recSet(r, 3, vecNew())
    recSet(r, 5, vecNew())
    let i = 0
    while i < vecLen(bootstrap) {
        let text = vecAt(bootstrap, i)
        i += 1
        let colon = textFindByte(text, 58, 0)
        if colon <= 0 { continue }
        let p = intParse(textSlice(text, colon + 1, len(text)), 65535)
        if p <= 0 { continue }
        let l = driverLookup(d, textSlice(text, 0, colon), p)
        if resultOk(l) { vecPush(recGet(r, 2), resultValue(l)) }
    }
    sessionSetDhtPort(s, platLocalPort(fd))
    driverHook(d, funcptr(dhtRunFd), funcptr(dhtRunStep), r, funcptr(dhtRunClose))
    emit r
}

func dhtRunFd(r) { emit recGet(r, 1) }
func dhtRunNode(r) { emit recGet(r, 0) }
func dhtRunPort(r) { emit platLocalPort(recGet(r, 1)) }

func dhtRunStep(r, d, ready) {
    let n = recGet(r, 0)
    let s = driverSession(d)
    let now = driverNow(d)
    dhtTick(n, now)
    if dhtNeedsRotation(n) {
        let secret = platRandom(20)
        if secret != 0 { dhtRotate(n, secret) }
    }
    let ls = recGet(r, 2)
    let i = vecLen(ls) - 1
    while i >= 0 {
        let l = vecAt(ls, i)
        let st = platLookupPoll(l)
        if st != 0 {
            if st > 0 && platLookupCount(l) > 0 {
                let a = platLookupAddr(l, 0)
                if driverAllowed(d, a) { vecPush(recGet(r, 5), peerNew(platAddrIp(a), platAddrPort(a))) }
            }
            platLookupClose(l)
            vecRemoveAt(ls, i)
        }
        i -= 1
    }
    let boots = recGet(r, 5)
    if dhtNodeCount(n) == 0 && vecLen(boots) > 0 && now >= recGet(r, 4) {
        recSet(r, 4, now + 30000)
        i = 0
        while i < vecLen(boots) {
            dhtBootstrap(n, vecAt(boots, i))
            i += 1
        }
    }
    let learned = sessionNextDhtNode(s)
    while learned != 0 {
        if binLen(peerAddr(learned)) == 4 { dhtBootstrap(n, learned) }
        learned = sessionNextDhtNode(s)
    }
    let buf = driverScratch(d)
    let from = platAddrNew()
    let rounds = 0
    while rounds < 64 {
        let got = platRecvFrom(recGet(r, 1), buf, 65536, from)
        if got < 0 { break }
        rounds += 1
        if got > 2048 || !driverAllowed(d, from) { continue }
        let b = binNew(got)
        binAppendRaw(b, buf, 0, got)
        dhtReceive(n, peerNew(platAddrIp(from), platAddrPort(from)), b)
    }
    dhtRunSchedule(r, d, now)
    let res = dhtNextResult(n)
    while res != 0 {
        let x = sessionFind(s, dhtResultHash(res))
        if x != 0 && xferDhtAllowed(x) {
            let ps = dhtResultPeers(res)
            i = 0
            while i < vecLen(ps) {
                xferAddPeer(x, vecAt(ps, i))
                i += 1
            }
        }
        res = dhtNextResult(n)
    }
    let o = dhtNextPacket(n)
    while o != 0 {
        let p = dhtPacketPeer(o)
        let a = platAddr(peerAddr(p), peerPort(p))
        if a != 0 && driverAllowed(d, a) { platSendTo(recGet(r, 1), dhtPacketData(o), a) }
        o = dhtNextPacket(n)
    }
    emit 0
}

// Schedule entry: [0 transfer, 1 next at]
func dhtRunSchedule(r, d, now) {
    let n = recGet(r, 0)
    if dhtNodeCount(n) == 0 { emit 0 }
    let sched = recGet(r, 3)
    let xs = sessionTransfers(driverSession(d))
    let i = vecLen(sched) - 1
    while i >= 0 {
        let x = recGet(vecAt(sched, i), 0)
        let found = sessionFind(driverSession(d), xferInfoHash(x))
        if found == 0 || !recSame(found, x) { vecRemoveAt(sched, i) }
        i -= 1
    }
    i = 0
    while i < vecLen(xs) {
        let x = vecAt(xs, i)
        i += 1
        if !xferRunning(x) || !xferDhtAllowed(x) { continue }
        let e = 0
        let k = 0
        while k < vecLen(sched) {
            if recSame(recGet(vecAt(sched, k), 0), x) { e = vecAt(sched, k) }
            k += 1
        }
        if e == 0 {
            e = recNew(2)
            recSet(e, 0, x)
            vecPush(sched, e)
        }
        if now < recGet(e, 1) { continue }
        if dhtLookup(n, xferInfoHash(x), driverListenPort(d)) != 0 {
            let wait = 900000
            if xferPeerCount(x) < 5 && !xferComplete(x) { wait = 120000 }
            recSet(e, 1, now + wait)
        }
    }
    emit 0
}

func dhtRunClose(r) {
    let ls = recGet(r, 2)
    while vecLen(ls) > 0 { platLookupClose(vecPop(ls)) }
    if recGet(r, 1) >= 0 {
        platSockClose(recGet(r, 1))
        recSet(r, 1, -1)
    }
    emit 0
}

// ---------------------------------------------------------------------------
// UPnP runner: [0 fd, 1 state, 2 fetch, 3 location, 4 service, 5 control,
// 6 client, 7 next at, 8 attempts, 9 error, 10 gateway, 11 driver,
// 12 target, 13 mapped]
// State 0 searching, 1 describing, 2 mapping, 3 mapped, 4 failed.

// Starts UPnP port mapping. target is the SSDP address, or 0 for the
// standard multicast group.
func discoveryStartUpnp(d, target) {
    let s = driverSession(d)
    if !sessionOnline(s) || !netPlanUpnp(sessionPlan(s)) || driverListenPort(d) == 0 { emit 0 }
    if target == 0 { target = platAddrParse("239.255.255.250", 1900) }
    if !driverAllowed(d, target) { emit 0 }
    let fd = platUdp(4)
    if fd < 0 { emit 0 }
    let a = platAddrAny(4, 0)
    if driverIsLoopbackOnly(d) { a = platAddrLoopback(0) }
    if platBind(fd, a) < 0 {
        platSockClose(fd)
        emit 0
    }
    platMulticastTtl(fd, 4, 2)
    let u = recNew(14)
    recSet(u, 0, fd)
    recSet(u, 9, "")
    recSet(u, 11, d)
    recSet(u, 12, target)
    driverHook(d, funcptr(upnpRunFd), funcptr(upnpRunStep), u, funcptr(upnpRunClose))
    emit u
}

func upnpRunFd(u) {
    if recGet(u, 1) == 0 { emit recGet(u, 0) }
    emit -1
}
func upnpMapped(u) { emit recGet(u, 13) }
func upnpError(u) { emit recGet(u, 9) }

func upnpFail(u, message) {
    recSet(u, 1, 4)
    recSet(u, 9, message)
    emit 0
}

// The local address used to reach gateway.
func upnpClientAddr(gateway) {
    let fd = platConnect(gateway)
    if fd < 0 { emit "" }
    let a = platLocalAddr(fd)
    platSockClose(fd)
    if a == 0 { emit "" }
    emit addrText(platAddrIp(a))
}

func upnpMap(u, d) {
    let url = recGet(u, 5)
    let req = upnpAddMapping(url, upnpServiceType(recGet(u, 4)), "TCP", driverListenPort(d), recGet(u, 6), 3600)
    recSet(u, 2, driverFetch(d, url, req, 65536, 10000))
    recSet(u, 1, 2)
    emit 0
}

func upnpRunStep(u, d, ready) {
    let st = recGet(u, 1)
    let now = driverNow(d)
    if st == 4 { emit 0 }
    if st == 0 {
        let buf = driverScratch(d)
        let from = platAddrNew()
        let n = platRecvFrom(recGet(u, 0), buf, 65536, from)
        while n >= 0 {
            let b = binNew(n)
            binAppendRaw(b, buf, 0, n)
            let loc = upnpLocation(b)
            let r = urlParse(loc)
            if resultOk(r) && driverAllowed(d, from) {
                let url = resultValue(r)
                let ip = addrParse(urlHost(url))
                // The description must come from the device that answered.
                if textEqual(urlScheme(url), "http") && ip != 0 && binEqual(ip, platAddrIp(from)) {
                    recSet(u, 3, loc)
                    recSet(u, 10, ip)
                    recSet(u, 2, driverFetch(d, url, httpGetRequest(url), 262144, 10000))
                    recSet(u, 1, 1)
                    emit 0
                }
            }
            n = platRecvFrom(recGet(u, 0), buf, 65536, from)
        }
        if now >= recGet(u, 7) {
            if recGet(u, 8) >= 3 { emit upnpFail(u, "upnp: no gateway found") }
            recSet(u, 8, recGet(u, 8) + 1)
            recSet(u, 7, now + 3000)
            platSendTo(recGet(u, 0), upnpSearch(), recGet(u, 12))
        }
        emit 0
    }
    if st == 3 {
        if now >= recGet(u, 7) { upnpMap(u, d) }
        emit 0
    }
    let h = recGet(u, 2)
    if !httpxDone(h) { emit 0 }
    let r = httpxResult(h)
    if resultOk(r) { r = httpParse(resultValue(r)) }
    if !resultOk(r) { emit upnpFail(u, textCat("upnp: ", resultError(r))) }
    let resp = resultValue(r)
    if httpStatusCode(resp) != 200 { emit upnpFail(u, textCat("upnp: gateway answered ", toStr(httpStatusCode(resp)))) }
    if st == 1 {
        let svc = upnpService(binText(httpBody(resp)), recGet(u, 3))
        if svc == 0 { emit upnpFail(u, "upnp: gateway has no port mapping service") }
        let c = urlParse(upnpControlUrl(svc))
        if !resultOk(c) { emit upnpFail(u, "upnp: bad control URL") }
        let url = resultValue(c)
        let ip = addrParse(urlHost(url))
        if ip == 0 || !binEqual(ip, recGet(u, 10)) { emit upnpFail(u, "upnp: control URL is on another host") }
        let client = upnpClientAddr(platAddr(ip, urlPort(url)))
        if textEmpty(client) { emit upnpFail(u, "upnp: cannot reach gateway") }
        recSet(u, 4, svc)
        recSet(u, 5, url)
        recSet(u, 6, client)
        emit upnpMap(u, d)
    }
    recSet(u, 1, 3)
    recSet(u, 13, 1)
    recSet(u, 7, now + 1800000)
    emit 0
}

func upnpRunClose(u) {
    let d = recGet(u, 11)
    if recGet(u, 13) {
        let url = recGet(u, 5)
        let h = httpxNew(d, url, upnpDeleteMapping(url, upnpServiceType(recGet(u, 4)), "TCP", driverListenPort(d)), 65536, 1000)
        while !httpxDone(h) {
            let ready = 0
            let fd = httpxFd(h)
            if fd >= 0 {
                ready = platPollOne(fd, httpxEvents(h), 5)
                if ready < 0 { ready = 0 }
            }
            httpxStep(d, h, ready)
        }
        recSet(u, 13, 0)
    }
    if recGet(u, 0) >= 0 {
        platSockClose(recGet(u, 0))
        recSet(u, 0, -1)
    }
    emit 0
}
