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
import "../pex.k"
import "../pieces.k"
import "../store.k"
import "../json.k"
import "../settings.k"
import "../session.k"
import "../platform.k"
import "../tls.k"
import "../driver.k"
import "../dht.k"
import "../upnp.k"
import "../discovery.k"
import "scratch.k"
import "fixtures.k"

func plan(mode, listen, dht, upnp) {
    let p = prefsNew("/dl/Orbit")
    if !textEqual(mode, "offline") { prefsSetMode(p, mode, 1) }
    cfgSetBool(p, "dht_enabled", dht)
    cfgSetBool(p, "incoming_connections_enabled", listen)
    cfgSetBool(p, "upnp_enabled", upnp)
    cfgSetInt(p, "listen_port_start", 21000)
    cfgSetInt(p, "listen_port_end", 21999)
    emit prefsNetworkPlan(p)
}

func driverFor(pl, seed) {
    let d = driverNew(sessionNew(peerIdFrom(patternBytes(12, seed)), pl))
    driverLoopbackOnly(d)
    driverStart(d)
    emit d
}

func privateTorrent(data) {
    let info = benDict()
    benSet(info, "name", benText("secret"))
    benSet(info, "piece length", benSmall(16384))
    benSet(info, "pieces", benStr(sha1(data)))
    benSet(info, "length", benSmall(binLen(data)))
    benSet(info, "private", benSmall(1))
    emit resultValue(torrentParseInfo(benEncode(info)))
}

func fakePeer(sess, x, pex, dht) {
    sessionTick(sess, 10)
    let c = sessionNextDial(sess)
    connOpened(c)
    connTakeOutput(c)
    connReceiveBytes(c, handshakeEncode(xferInfoHash(x), peerIdFrom(patternBytes(12, 77)), 1, dht))
    let hs = extHandshakeEncode(0, pex)
    connReceiveBytes(c, hs)
    emit c
}

func testPex(s) {
    let peers = vecNew()
    vecPush(peers, peerNew(addrParse("192.0.2.7"), 6881))
    vecPush(peers, peerNew(addrParse("2001:db8::1"), 7000))
    let msg = pexEncode(2, peers)
    let back = pexDecode(binSlice(msg, 6, binLen(msg) - 6))
    checkInt(s, "pex round trip", vecLen(back), 2)
    check(s, "pex v4", peerEqual(vecAt(back, 0), vecAt(peers, 0)))
    check(s, "pex v6", peerEqual(vecAt(back, 1), vecAt(peers, 1)))
    check(s, "pex malformed", pexDecode(binFromText("d5:added3:abce")) == 0)

    let data = fxContent(1000, 1)
    let t = fxTorrent(data, 16384, "p", "")
    let sess = sessionNew(peerIdFrom(patternBytes(12, 1)), plan("standard", 0, 1, 0))
    let x = resultValue(sessionAddTorrent(sess, t, storeMemory(t)))
    xferAddPeer(x, fxPeer(5000))
    sessionSetDhtPort(sess, 6000)
    let c = fakePeer(sess, x, 1, 1)
    let out = connTakeOutput(c)
    check(s, "dht port sent", binLen(out) >= 7 && binEqual(binSlice(out, binLen(out) - 7, 7), wirePort(6000)))
    connReceiveBytes(c, msg)
    checkInt(s, "pex peers added", xferCandidates(x), 3)
    let more = vecPush(vecNew(), peerNew(addrParse("192.0.2.8"), 1))
    connReceiveBytes(c, pexEncode(2, more))
    checkInt(s, "pex rate limited", xferCandidates(x), 3)
    connReceiveBytes(c, wirePort(7777))
    let node = sessionNextDhtNode(sess)
    check(s, "dht node learned", node != 0 && peerPort(node) == 7777)

    let pt = privateTorrent(data)
    let s2 = sessionNew(peerIdFrom(patternBytes(12, 2)), plan("standard", 0, 1, 0))
    let y = resultValue(sessionAddTorrent(s2, pt, storeMemory(pt)))
    xferAddPeer(y, fxPeer(5000))
    check(s, "private no dht", !xferDhtAllowed(y) && !xferPexAllowed(y))
    let c2 = fakePeer(s2, y, 1, 1)
    out = connTakeOutput(c2)
    check(s, "private offers no pex", rawFind(out, "ut_pex", 0) < 0)
    connReceiveBytes(c2, msg)
    checkInt(s, "private ignores pex", xferCandidates(y), 1)
    connReceiveBytes(c2, wirePort(7777))
    check(s, "private ignores dht port", sessionNextDhtNode(s2) == 0)
    emit 0
}

// Delivers every queued datagram among nodes. nodes: [dht, peer]
func route(nodes) {
    let moved = 1
    let rounds = 0
    while moved && rounds < 100 {
        moved = 0
        rounds += 1
        let i = 0
        while i < vecLen(nodes) {
            let src = vecAt(nodes, i)
            let o = dhtNextPacket(recGet(src, 0))
            while o != 0 {
                moved = 1
                let k = 0
                while k < vecLen(nodes) {
                    let dst = vecAt(nodes, k)
                    if peerEqual(recGet(dst, 1), dhtPacketPeer(o)) { dhtReceive(recGet(dst, 0), recGet(src, 1), dhtPacketData(o)) }
                    k += 1
                }
                o = dhtNextPacket(recGet(src, 0))
            }
            i += 1
        }
        i = 0
        while i < vecLen(nodes) {
            dhtTick(recGet(vecAt(nodes, i), 0), rounds)
            i += 1
        }
    }
    emit 0
}

func addNode(nodes, i, readOnly) {
    let n = recNew(2)
    recSet(n, 0, dhtNew(sha1Text(toStr(i)), sha1Text(textCat("s", toStr(i))), readOnly))
    recSet(n, 1, peerNew(addrParse("192.0.2.1"), 1000 + i))
    vecPush(nodes, n)
    emit recGet(n, 0)
}

func testDht(s) {
    let nodes = vecNew()
    let i = 0
    while i < 12 {
        addNode(nodes, i, 0)
        i += 1
    }
    let root = recGet(vecAt(nodes, 0), 1)
    i = 1
    while i < 12 {
        dhtBootstrap(recGet(vecAt(nodes, i), 0), root)
        route(nodes)
        i += 1
    }
    let a = recGet(vecAt(nodes, 5), 0)
    let b = recGet(vecAt(nodes, 9), 0)
    check(s, "bootstrapped", dhtNodeCount(a) > 0 && dhtNodeCount(b) > 0)
    let hash = sha1Text("swarm")
    check(s, "lookup starts", dhtLookup(a, hash, 6881) != 0)
    route(nodes)
    check(s, "lookup finishes", dhtNextResult(a) != 0)
    dhtLookup(b, hash, 0)
    route(nodes)
    let r = dhtNextResult(b)
    check(s, "peer found", r != 0 && vecLen(dhtResultPeers(r)) == 1 && peerPort(vecAt(dhtResultPeers(r), 0)) == 6881)

    // A forged announce token is rejected.
    let n0 = recGet(vecAt(nodes, 0), 0)
    let args = benDict()
    benSet(args, "id", benStr(sha1Text("x")))
    benSet(args, "info_hash", benStr(sha1Text("other")))
    benSet(args, "port", benSmall(1))
    benSet(args, "token", benText("nope"))
    let m = benDict()
    benSet(m, "t", benText("aa"))
    benSet(m, "y", benText("q"))
    benSet(m, "q", benText("announce_peer"))
    benSet(m, "a", args)
    dhtReceive(n0, peerNew(addrParse("192.0.2.9"), 9), benEncode(m))
    let o = dhtNextPacket(n0)
    check(s, "bad token rejected", o != 0 && rawFind(dhtPacketData(o), "bad token", 0) >= 0)
    checkInt(s, "garbage ignored", dhtReceive(n0, root, binFromText("garbage")), 0)

    let ro = addNode(nodes, 50, 1)
    dhtBootstrap(a, recGet(vecAt(nodes, 12), 1))
    route(nodes)
    checkInt(s, "read only node silent", dhtNodeCount(ro), 0)
    dhtTick(a, 10000)
    emit 0
}

func testDhtDriver(s) {
    let off = driverFor(plan("offline", 1, 1, 1), 1)
    check(s, "offline no dht", discoveryStartDht(off, vecNew()) == 0)
    check(s, "offline no upnp", discoveryStartUpnp(off, platAddrLoopback(1900)) == 0)
    driverClose(off, 0)
    let nodht = driverFor(plan("standard", 0, 0, 0), 2)
    check(s, "dht disabled", discoveryStartDht(nodht, vecNew()) == 0)
    check(s, "upnp disabled", discoveryStartUpnp(nodht, platAddrLoopback(1900)) == 0)
    driverClose(nodht, 0)

    let data = fxContent(40000, 2)
    let t = fxTorrent(data, 16384, "d", "")
    let seed = driverFor(plan("standard", 1, 1, 0), 3)
    let st = storeMemory(t)
    storeWrite(st, wideZero(), data, 0, binLen(data))
    let sx = resultValue(sessionAddTorrent(driverSession(seed), t, st))
    storeRecheck(st, xferPicker(sx))
    xferRefresh(sx)
    let hub = driverFor(plan("standard", 1, 1, 0), 4)
    let h = discoveryStartDht(hub, vecNew())
    check(s, "hub started", h != 0)
    let boot = vecPush(vecNew(), textCat("127.0.0.1:", toStr(dhtRunPort(h))))
    let sr = discoveryStartDht(seed, boot)
    let c = platClock()
    while platNow(c) < 5000 && dhtSwarm(dhtRunNode(h), torrentInfoHash(t), 0) == 0 {
        driverStep(hub, 2)
        driverStep(seed, 2)
    }
    check(s, "seeder announced on dht", dhtSwarm(dhtRunNode(h), torrentInfoHash(t), 0) != 0)
    let leech = driverFor(plan("download_only", 0, 1, 0), 5)
    let x = resultValue(sessionAddTorrent(driverSession(leech), t, storeMemory(t)))
    discoveryStartDht(leech, boot)
    c = platClock()
    while platNow(c) < 20000 && !xferComplete(x) {
        driverStep(hub, 1)
        driverStep(seed, 1)
        driverStep(leech, 1)
    }
    check(s, "download found through dht", xferComplete(x))
    driverClose(leech, 0)
    driverClose(seed, 0)
    driverClose(hub, 0)
    emit 0
}

func gatewayXml() {
    emit "<root><device><serviceList><service><serviceType>urn:schemas-upnp-org:service:Layer3Forwarding:1</serviceType><controlURL>/l3</controlURL></service><service><serviceType>urn:schemas-upnp-org:service:WANIPConnection:1</serviceType><controlURL>/ctl</controlURL></service></serviceList></device></root>"
}

func testUpnp(s) {
    let svc = upnpService(gatewayXml(), "http://192.168.1.1:5000/desc.xml")
    check(s, "service found", svc != 0)
    checkText(s, "control url", upnpControlUrl(svc), "http://192.168.1.1:5000/ctl")
    check(s, "no service", upnpService("<root/>", "http://192.168.1.1/") == 0)
    checkText(s, "location", upnpLocation(binFromText("HTTP/1.1 200 OK\r\nLOCATION: http://10.0.0.1/x\r\n\r\n")), "http://10.0.0.1/x")

    let ssdp = platUdp(4)
    platBind(ssdp, platAddrLoopback(0))
    let l = platListen(platAddrLoopback(0))
    let d = driverFor(plan("standard", 1, 0, 1), 6)
    let u = discoveryStartUpnp(d, platAddrLoopback(platLocalPort(ssdp)))
    check(s, "upnp started", u != 0)
    let seen = vecNew()
    let buf = bufNew(2048)
    let from = platAddrNew()
    let c = platClock()
    while platNow(c) < 10000 && !upnpMapped(u) && textEmpty(upnpError(u)) {
        driverStep(d, 2)
        let n = platRecvFrom(ssdp, buf, 2048, from)
        if n > 0 {
            let reply = binFromText(textCat3("HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1:", toStr(platLocalPort(l)), "/desc\r\n\r\n"))
            platSendTo(ssdp, reply, from)
        }
        // The driver must keep running while the gateway reads.
        let fd = platAccept(l, platAddrNew())
        if fd >= 0 {
            let req = binNew(1024)
            let k = platClock()
            while platNow(k) < 2000 {
                driverStep(d, 1)
                let got = platRecv(fd, buf, 0, 2048)
                if got == 0 { break }
                if got > 0 { binAppendRaw(req, buf, 0, got) }
                let end = rawFind(req, "\r\n\r\n", 0)
                if end >= 0 {
                    let cl = httpHeader(binTextRange(req, 0, end), "content-length")
                    let want = 0
                    if !textEmpty(cl) { want = intParse(cl, 100000) }
                    if binLen(req) >= end + 4 + want {
                        let text = binText(req)
                        vecPush(seen, text)
                        let body = "<ok/>"
                        if textStarts(text, "GET /desc") { body = gatewayXml() }
                        let out = binFromText(textCat(textCat3("HTTP/1.1 200 OK\r\nContent-Length: ", toStr(len(body)), "\r\n\r\n"), body))
                        platSend(fd, binData(out), 0, binLen(out))
                        break
                    }
                }
            }
            platSockClose(fd)
        }
    }
    checkText(s, "upnp no error", upnpError(u), "")
    check(s, "port mapped", upnpMapped(u))
    let mapped = 0
    let i = 0
    while i < vecLen(seen) {
        let t = vecAt(seen, i)
        if textFind(t, "AddPortMapping", 0) >= 0 && textFind(t, textCat3("<NewExternalPort>", toStr(driverListenPort(d)), "<"), 0) >= 0 && textFind(t, "<NewInternalClient>127.0.0.1<", 0) >= 0 { mapped = 1 }
        i += 1
    }
    check(s, "mapping request", mapped)
    driverClose(d, 0)
    check(s, "unmapped on close", !upnpMapped(u))
    platSockClose(ssdp)
    platSockClose(l)
    emit 0
}

func fetchWait(d, url) {
    let u = resultValue(urlParse(url))
    let h = driverFetch(d, u, httpGetRequest(u), 65536, 10000)
    while !httpxDone(h) { driverStep(d, 5) }
    emit httpxResult(h)
}

// Returns 1 when a TLS connection to a for host delivers a response.
func tlsAnswers(host, a, ca) {
    let r = tlsStart(host, a, ca)
    if !resultOk(r) { emit 0 }
    let child = resultValue(r)
    let fd = platChildFd(child)
    let req = binFromText("GET / HTTP/1.0\r\n\r\n")
    platSend(fd, binData(req), 0, binLen(req))
    let buf = bufNew(256)
    platPollOne(fd, platIn(), 10000)
    let n = platRecv(fd, buf, 0, 256)
    platChildStop(child)
    emit n > 0
}

func testTls(s, dir) {
    if textEmpty(tlsProgram()) {
        print("skipping TLS: openssl is not installed")
        emit 0
    }
    let cert = scratchJoin(dir, "cert.pem")
    let key = scratchJoin(dir, "key.pem")
    shellRun(textCat(textCat3("openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=127.0.0.1 -addext subjectAltName=IP:127.0.0.1,DNS:tracker.test -keyout ", key, " -out "), textCat(cert, " >/dev/null 2>&1")))
    let probe = platListen(platAddrLoopback(0))
    let port = platLocalPort(probe)
    platSockClose(probe)
    let args = vecNew()
    vecPush(args, "s_server")
    vecPush(args, "-quiet")
    vecPush(args, "-www")
    vecPush(args, "-accept")
    vecPush(args, textCat("127.0.0.1:", toStr(port)))
    vecPush(args, "-cert")
    vecPush(args, cert)
    vecPush(args, "-key")
    vecPush(args, key)
    let server = resultValue(platSpawn(tlsProgram(), args))
    let c = platClock()
    while platNow(c) < 5000 {
        let fd = platConnect(platAddrLoopback(port))
        scratchWait(fd, platOut())
        let rc = platConnected(fd)
        platSockClose(fd)
        if rc == 0 { break }
        platSleep(20)
    }
    let url = textCat3("https://127.0.0.1:", toStr(port), "/")
    let d = driverFor(plan("standard", 0, 0, 0), 7)
    checkErr(s, "untrusted certificate refused", fetchWait(d, url), "TLS connection failed")
    driverSetCaFile(d, cert)
    let r = fetchWait(d, url)
    if checkOk(s, "https fetch", r) {
        let resp = httpParse(resultValue(r))
        check(s, "https status", resultOk(resp) && httpStatusCode(resultValue(resp)) == 200)
    }
    let a = platAddrLoopback(port)
    check(s, "matching hostname accepted", tlsAnswers("tracker.test", a, cert))
    check(s, "trusted certificate for the wrong hostname refused", !tlsAnswers("other.test", a, cert))
    checkErr(s, "outside https refused", fetchWait(d, "https://192.0.2.1/"), "not allowed")
    driverClose(d, 0)
    platChildStop(server)
    emit 0
}

just run {
    platInit()
    let s = suiteNew("discovery")
    let dir = scratchDir()
    testPex(s)
    testDht(s)
    testDhtDriver(s)
    testUpnp(s)
    testTls(s, dir)
    scratchRemove(dir)
    suiteDone(s)
}
