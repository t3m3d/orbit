module orbit_test_fixtures

import "../core.k"
import "../sha1.k"
import "../bencode.k"
import "../metainfo.k"
import "../wire.k"
import "../tracker.k"
import "../settings.k"
import "../session.k"
import "../platform.k"
import "../driver.k"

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

func fxPlan(mode, listen) {
    let p = prefsNew("/dl/Orbit")
    if !textEqual(mode, "offline") { prefsSetMode(p, mode, 1) }
    cfgSetBool(p, "dht_enabled", 0)
    cfgSetBool(p, "incoming_connections_enabled", listen)
    cfgSetInt(p, "listen_port_start", 20000)
    cfgSetInt(p, "listen_port_end", 20999)
    emit prefsNetworkPlan(p)
}

func fxDriver(mode, listen, seed) {
    let d = driverNew(sessionNew(peerIdFrom(patternBytes(12, seed)), fxPlan(mode, listen)))
    driverLoopbackOnly(d)
    driverStart(d)
    emit d
}

func fxPeer(port) { emit peerNew(addrParse("127.0.0.1"), port) }
func fxOnly(d) { emit vecAt(sessionTransfers(driverSession(d)), 0) }

func fxCompact(port) {
    let b = binFromHex("7f000001")
    emit binAppendU16(b, port)
}

// HTTP tracker: [0 listener, 1 peer port, 2 requests, 3 clients, 4 mode]
// Mode 0 normal, 1 failure reason, 2 never answers.
func fxTracker(peerPort) {
    let t = recNew(5)
    recSet(t, 0, platListen(platAddrLoopback(0)))
    recSet(t, 1, peerPort)
    recSet(t, 2, vecNew())
    recSet(t, 3, vecNew())
    emit t
}
func fxTrackerUrl(t) { emit textCat3("http://127.0.0.1:", toStr(platLocalPort(recGet(t, 0))), "/announce") }
func fxTrackerRequests(t) { emit recGet(t, 2) }
func fxTrackerSaw(t, fragment) {
    let rs = recGet(t, 2)
    let i = 0
    while i < vecLen(rs) {
        if textFind(vecAt(rs, i), fragment, 0) >= 0 { emit 1 }
        i += 1
    }
    emit 0
}
func fxTrackerStep(t) {
    let a = platAddrNew()
    let fd = platAccept(recGet(t, 0), a)
    while fd >= 0 {
        let c = recNew(2)
        recSet(c, 0, fd)
        recSet(c, 1, binNew(512))
        vecPush(recGet(t, 3), c)
        fd = platAccept(recGet(t, 0), a)
    }
    let cs = recGet(t, 3)
    let buf = bufNew(4096)
    let i = vecLen(cs) - 1
    while i >= 0 {
        let c = vecAt(cs, i)
        let n = platRecv(recGet(c, 0), buf, 0, 4096)
        if n > 0 { binAppendRaw(recGet(c, 1), buf, 0, n) }
        if n == 0 {
            platSockClose(recGet(c, 0))
            vecRemoveAt(cs, i)
        } else if recGet(t, 4) != 2 && rawFind(recGet(c, 1), "\r\n\r\n", 0) >= 0 {
            vecPush(recGet(t, 2), binText(recGet(c, 1)))
            let body = benDict()
            if recGet(t, 4) == 1 {
                benSet(body, "failure reason", benText("nope"))
            } else {
                benSet(body, "interval", benSmall(1800))
                let peers = binNew(6)
                if recGet(t, 1) > 0 { peers = fxCompact(recGet(t, 1)) }
                benSet(body, "peers", benStr(peers))
            }
            let enc = benEncode(body)
            let out = binFromText(textCat3("HTTP/1.1 200 OK\r\nContent-Length: ", toStr(binLen(enc)), "\r\n\r\n"))
            binAppendBytes(out, enc)
            platSend(recGet(c, 0), binData(out), 0, binLen(out))
            platSockClose(recGet(c, 0))
            vecRemoveAt(cs, i)
        }
        i -= 1
    }
    emit 0
}
func fxTrackerClose(t) {
    let cs = recGet(t, 3)
    while vecLen(cs) > 0 { platSockClose(recGet(vecPop(cs), 0)) }
    platSockClose(recGet(t, 0))
    emit 0
}

// UDP tracker: [0 fd, 1 peer port, 2 announces]
func fxUdpTracker(peerPort) {
    let t = recNew(3)
    let fd = platUdp(4)
    platBind(fd, platAddrLoopback(0))
    recSet(t, 0, fd)
    recSet(t, 1, peerPort)
    emit t
}
func fxUdpUrl(t) { emit textCat3("udp://127.0.0.1:", toStr(platLocalPort(recGet(t, 0))), "/announce") }
func fxUdpStep(t) {
    let buf = bufNew(2048)
    let from = platAddrNew()
    let n = platRecvFrom(recGet(t, 0), buf, 2048, from)
    while n >= 16 {
        let b = binNew(n)
        binAppendRaw(b, buf, 0, n)
        let action = binU32(b, 8)
        let out = binNew(32)
        binAppendU32(out, action)
        binAppendRange(out, b, 12, 4)
        if wideIsZero(action) {
            binAppendBytes(out, binFromHex("0102030405060708"))
        } else {
            recSet(t, 2, recGet(t, 2) + 1)
            binAppendU32(out, wide(1800))
            binAppendU32(out, wide(0))
            binAppendU32(out, wide(1))
            binAppendBytes(out, fxCompact(recGet(t, 1)))
        }
        platSendTo(recGet(t, 0), out, from)
        n = platRecvFrom(recGet(t, 0), buf, 2048, from)
    }
    emit 0
}
