module orbit_tracker

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"
import "magnet.k"

// Tracker URLs, HTTP announces, and UDP tracker packets. No I/O happens here.

// ---------------------------------------------------------------------------
// URL: [0 scheme, 1 host, 2 port, 3 path]

func urlScheme(u) { emit recGet(u, 0) }
func urlHost(u) { emit recGet(u, 1) }
func urlPort(u) { emit recGet(u, 2) }
func urlPath(u) { emit recGet(u, 3) }

func hostCharOk(c) {
    emit isDigitByte(c) || isAlphaByte(c) || c == 45 || c == 46 || c == 95
}

func urlParse(text) {
    let n = len(text)
    if n == 0 || n > 2048 { emit errResult("url: bad length") }
    let i = 0
    while i < n {
        let c = textAt(text, i)
        if c <= 32 || c >= 127 { emit errResult("url: invalid character") }
        i += 1
    }
    let sep = textFind(text, "://", 0)
    if sep <= 0 { emit errResult("url: missing scheme") }
    let scheme = textLower(textSlice(text, 0, sep))
    let port = 0
    if textEqual(scheme, "http") { port = 80 }
    else if textEqual(scheme, "https") { port = 443 }
    else if !textEqual(scheme, "udp") { emit errResult("url: unsupported scheme") }
    let start = sep + 3
    let end = start
    while end < n && textAt(text, end) != 47 && textAt(text, end) != 63 && textAt(text, end) != 35 { end += 1 }
    let auth = textSlice(text, start, end)
    if textEmpty(auth) { emit errResult("url: missing host") }
    if textFindByte(auth, 64, 0) >= 0 { emit errResult("url: credentials are not supported") }
    let host = auth
    let portText = ""
    let hasPort = 0
    if textAt(auth, 0) == 91 {
        let close = textFindByte(auth, 93, 0)
        if close < 2 { emit errResult("url: bad IPv6 host") }
        host = textSlice(auth, 1, close)
        if ipv6Parse(host) == 0 { emit errResult("url: bad IPv6 host") }
        if close + 1 < len(auth) {
            if textAt(auth, close + 1) != 58 { emit errResult("url: bad host") }
            hasPort = 1
            portText = textSlice(auth, close + 2, len(auth))
        }
    } else {
        let colon = textFindByte(auth, 58, 0)
        if colon >= 0 {
            host = textSlice(auth, 0, colon)
            hasPort = 1
            portText = textSlice(auth, colon + 1, len(auth))
        }
        if textEmpty(host) || len(host) > 253 { emit errResult("url: bad host") }
        i = 0
        while i < len(host) {
            if !hostCharOk(textAt(host, i)) { emit errResult("url: bad host") }
            i += 1
        }
    }
    if hasPort {
        port = intParse(portText, 65535)
        if port <= 0 { emit errResult("url: bad port") }
    }
    if port == 0 { emit errResult("url: missing port") }
    let path = textSlice(text, end, n)
    let frag = textFindByte(path, 35, 0)
    if frag >= 0 { path = textSlice(path, 0, frag) }
    if textEmpty(path) || textAt(path, 0) == 63 { path = textCat("/", path) }
    let u = recNew(4)
    recSet(u, 0, scheme)
    recSet(u, 1, textLower(host))
    recSet(u, 2, port)
    recSet(u, 3, path)
    emit okResult(u)
}

// ---------------------------------------------------------------------------
// Addresses and peers: [0 address bytes (4 or 16), 1 port]

func peerNew(addr, port) {
    let p = recNew(2)
    recSet(p, 0, addr)
    recSet(p, 1, port)
    emit p
}
func peerAddr(p) { emit recGet(p, 0) }
func peerPort(p) { emit recGet(p, 1) }
func peerEqual(a, b) { emit peerPort(a) == peerPort(b) && binEqual(peerAddr(a), peerAddr(b)) }

func ipv4Parse(text) {
    let parts = textSplit(text, 46)
    if vecLen(parts) != 4 { emit 0 }
    let out = binZeroed(4)
    let i = 0
    while i < 4 {
        let part = vecAt(parts, i)
        if len(part) > 3 { emit 0 }
        let v = intParse(part, 255)
        if v < 0 { emit 0 }
        binPut(out, i, v)
        i += 1
    }
    emit out
}

func ipv6Groups(text, out) {
    if textEmpty(text) { emit 1 }
    let parts = textSplit(text, 58)
    let i = 0
    while i < vecLen(parts) {
        let g = vecAt(parts, i)
        if len(g) == 0 || len(g) > 4 { emit 0 }
        let v = 0
        let j = 0
        while j < len(g) {
            let d = hexValue(textAt(g, j))
            if d < 0 { emit 0 }
            v = v * 16 + d
            j += 1
        }
        vecPush(out, v)
        i += 1
    }
    emit 1
}

func ipv6Parse(text) {
    let n = len(text)
    if n < 2 || n > 39 { emit 0 }
    let head = vecNew()
    let tail = vecNew()
    let gap = textFind(text, "::", 0)
    if gap >= 0 {
        if textFind(text, "::", gap + 1) >= 0 { emit 0 }
        if !ipv6Groups(textSlice(text, 0, gap), head) || !ipv6Groups(textSlice(text, gap + 2, n), tail) { emit 0 }
        if vecLen(head) + vecLen(tail) > 7 { emit 0 }
    } else {
        if !ipv6Groups(text, head) || vecLen(head) != 8 { emit 0 }
    }
    let out = binZeroed(16)
    let i = 0
    while i < vecLen(head) {
        binPutU16(out, i * 2, vecAt(head, i))
        i += 1
    }
    i = 0
    while i < vecLen(tail) {
        binPutU16(out, (8 - vecLen(tail) + i) * 2, vecAt(tail, i))
        i += 1
    }
    emit out
}

func addrParse(text) {
    if textFindByte(text, 58, 0) >= 0 { emit ipv6Parse(text) }
    emit ipv4Parse(text)
}

func addrText(a) {
    let out = binNew(40)
    let i = 0
    if binLen(a) == 4 {
        while i < 4 {
            if i > 0 { binAppend(out, 46) }
            binAppendText(out, toStr(binAt(a, i)))
            i += 1
        }
        emit binText(out)
    }
    while i < 8 {
        if i > 0 { binAppend(out, 58) }
        let g = binU16(a, i * 2)
        let shift = 12
        let started = 0
        while shift >= 0 {
            let d = bitAnd(shr(g, shift), 15)
            if d != 0 || started || shift == 0 {
                binAppend(out, hexDigit(d))
                started = 1
            }
            shift -= 4
        }
        i += 1
    }
    emit binText(out)
}

func peerText(p) {
    let a = peerAddr(p)
    let port = toStr(peerPort(p))
    if binLen(a) == 16 { emit textCat(textCat3("[", addrText(a), "]:"), port) }
    emit textCat3(addrText(a), ":", port)
}

func peerParse(text) {
    let colon = -1
    let i = len(text) - 1
    while i >= 0 {
        if textAt(text, i) == 58 {
            colon = i
            break
        }
        i -= 1
    }
    if colon <= 0 { emit 0 }
    let host = textSlice(text, 0, colon)
    if len(host) > 2 && textAt(host, 0) == 91 && textAt(host, len(host) - 1) == 93 {
        host = textSlice(host, 1, len(host) - 1)
    }
    let a = addrParse(host)
    let port = intParse(textSlice(text, colon + 1, len(text)), 65535)
    if a == 0 || port <= 0 { emit 0 }
    emit peerNew(a, port)
}

func peerUsable(p) {
    if peerPort(p) == 0 { emit 0 }
    let a = peerAddr(p)
    let i = 0
    while i < binLen(a) {
        if binAt(a, i) != 0 { emit 1 }
        i += 1
    }
    emit 0
}

func peersAdd(peers, p) {
    if !peerUsable(p) || vecLen(peers) >= 500 { emit peers }
    let i = 0
    while i < vecLen(peers) {
        if peerEqual(vecAt(peers, i), p) { emit peers }
        i += 1
    }
    emit vecPush(peers, p)
}

func peersCompact(peers, b, off, count, width) {
    let stride = width + 2
    if count % stride != 0 { emit 0 }
    let i = 0
    while i < count {
        peersAdd(peers, peerNew(binSlice(b, off + i, width), binU16(b, off + i + width)))
        i += stride
    }
    emit 1
}

// ---------------------------------------------------------------------------
// Announce parameters: [0 infoHash, 1 peerId, 2 port, 3 uploaded, 4 downloaded,
//                       5 left, 6 event, 7 numwant, 8 key]

func eventNone() { emit 0 }
func eventCompleted() { emit 1 }
func eventStarted() { emit 2 }
func eventStopped() { emit 3 }

func announceNew(infoHash, peerId, port) {
    let a = recNew(9)
    recSet(a, 0, infoHash)
    recSet(a, 1, peerId)
    recSet(a, 2, port)
    recSet(a, 3, wideZero())
    recSet(a, 4, wideZero())
    recSet(a, 5, wideZero())
    recSet(a, 7, 50)
    recSet(a, 8, wideZero())
    emit a
}

func announceSetStats(a, uploaded, downloaded, left) {
    recSet(a, 3, uploaded)
    recSet(a, 4, downloaded)
    recSet(a, 5, left)
    emit a
}
func announceSetEvent(a, event) { emit recSet(a, 6, event) }
func announceSetNumwant(a, n) { emit recSet(a, 7, n) }
func announceSetKey(a, key) { emit recSet(a, 8, key) }

func eventName(e) {
    if e == 1 { emit "completed" }
    if e == 2 { emit "started" }
    if e == 3 { emit "stopped" }
    emit ""
}

func queryAdd(out, key, value) {
    binAppend(out, 38)
    binAppendText(out, key)
    binAppend(out, 61)
    emit binAppendText(out, value)
}

func httpAnnouncePath(u, a) {
    let path = urlPath(u)
    let out = binFromText(path)
    if textFindByte(path, 63, 0) >= 0 { binAppend(out, 38) } else { binAppend(out, 63) }
    binAppendText(out, "info_hash=")
    binAppendText(out, urlEncodeBytes(recGet(a, 0)))
    queryAdd(out, "peer_id", urlEncodeBytes(recGet(a, 1)))
    queryAdd(out, "port", toStr(recGet(a, 2)))
    queryAdd(out, "uploaded", wideText(recGet(a, 3)))
    queryAdd(out, "downloaded", wideText(recGet(a, 4)))
    queryAdd(out, "left", wideText(recGet(a, 5)))
    queryAdd(out, "compact", toStr(1))
    queryAdd(out, "numwant", toStr(recGet(a, 7)))
    let key = binZeroed(4)
    binPutU32(key, 0, recGet(a, 8))
    queryAdd(out, "key", binHex(key))
    let ev = eventName(recGet(a, 6))
    if !textEmpty(ev) { queryAdd(out, "event", ev) }
    emit binText(out)
}


func httpAnnounceRequest(u, a) {
    let out = binFromText("GET ")
    binAppendText(out, httpAnnouncePath(u, a))
    binAppendText(out, " HTTP/1.1\r\nHost: ")
    let host = urlHost(u)
    if textFindByte(host, 58, 0) >= 0 { host = textCat3("[", host, "]") }
    binAppendText(out, host)
    let defPort = 80
    if textEqual(urlScheme(u), "https") { defPort = 443 }
    if urlPort(u) != defPort {
        binAppend(out, 58)
        binAppendText(out, toStr(urlPort(u)))
    }
    binAppendText(out, "\r\nUser-Agent: Orbit/0.3.0\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n")
    emit out
}

// ---------------------------------------------------------------------------
// HTTP response: [0 status, 1 body]

func httpStatusCode(r) { emit recGet(r, 0) }
func httpBody(r) { emit recGet(r, 1) }
func httpHead(r) { emit recGet(r, 2) }
func httpMaxResponse() { emit 1048576 }

func rawFind(b, needle, from) {
    let n = binLen(b)
    let m = len(needle)
    let d = binData(b)
    let i = from
    while i + m <= n {
        if rawEqual(d, i, needle, 0, m) { emit i }
        i += 1
    }
    emit -1
}

func httpHeader(head, name) {
    let lines = textSplit(head, 10)
    let i = 1
    while i < vecLen(lines) {
        let line = textTrim(vecAt(lines, i))
        let colon = textFindByte(line, 58, 0)
        if colon > 0 && textEqualFold(textTrim(textSlice(line, 0, colon)), name) {
            emit textTrim(textSlice(line, colon + 1, len(line)))
        }
        i += 1
    }
    emit ""
}

// Returns 1 when a complete response has arrived, 0 when more is needed,
// and -1 when the response is malformed or too large.
func httpComplete(b, eof) { emit httpCompleteMax(b, eof, httpMaxResponse()) }
func httpCompleteMax(b, eof, max) {
    if binLen(b) > max { emit -1 }
    let end = rawFind(b, "\r\n\r\n", 0)
    if end < 0 {
        if eof || binLen(b) > 16384 { emit -1 }
        emit 0
    }
    let head = binTextRange(b, 0, end)
    let bodyLen = binLen(b) - end - 4
    if textEqualFold(httpHeader(head, "transfer-encoding"), "chunked") {
        let r = httpDechunkMax(b, end + 4, max)
        if r == 0 { emit -1 }
        if r == 1 {
            if eof { emit -1 }
            emit 0
        }
        emit 1
    }
    let cl = httpHeader(head, "content-length")
    if !textEmpty(cl) {
        let want = intParse(cl, max)
        if want < 0 { emit -1 }
        if bodyLen >= want { emit 1 }
        if eof { emit -1 }
        emit 0
    }
    if eof { emit 1 }
    emit 0
}

// Returns the decoded body, 1 when incomplete, or 0 when malformed.
func httpDechunk(b, off) { emit httpDechunkMax(b, off, httpMaxResponse()) }
func httpDechunkMax(b, off, max) {
    let out = binNew(binLen(b) - off)
    let p = off
    while 1 {
        let eol = rawFind(b, "\r\n", p)
        if eol < 0 {
            if binLen(b) - p > 64 { emit 0 }
            emit 1
        }
        let line = binTextRange(b, p, eol - p)
        let semi = textFindByte(line, 59, 0)
        if semi >= 0 { line = textSlice(line, 0, semi) }
        line = textTrim(line)
        if len(line) == 0 || len(line) > 7 { emit 0 }
        let size = 0
        let i = 0
        while i < len(line) {
            let d = hexValue(textAt(line, i))
            if d < 0 { emit 0 }
            size = size * 16 + d
            i += 1
        }
        p = eol + 2
        if size == 0 { emit out }
        if size > max { emit 0 }
        if p + size + 2 > binLen(b) { emit 1 }
        if binAt(b, p + size) != 13 || binAt(b, p + size + 1) != 10 { emit 0 }
        binAppendRange(out, b, p, size)
        p += size + 2
    }
    emit 0
}

func httpParse(b) { emit httpParseMax(b, httpMaxResponse()) }
func httpParseMax(b, max) {
    let state = httpCompleteMax(b, 1, max)
    if state != 1 { emit errResult("http: incomplete or malformed response") }
    let end = rawFind(b, "\r\n\r\n", 0)
    let head = binTextRange(b, 0, end)
    if !textStarts(head, "HTTP/1.") || len(head) < 12 || textAt(head, 8) != 32 { emit errResult("http: bad status line") }
    let status = intParse(textSlice(head, 9, 12), 999)
    if status < 100 { emit errResult("http: bad status code") }
    let body = 0
    if textEqualFold(httpHeader(head, "transfer-encoding"), "chunked") {
        body = httpDechunkMax(b, end + 4, max)
    } else {
        let cl = httpHeader(head, "content-length")
        let n = binLen(b) - end - 4
        if !textEmpty(cl) { n = intParse(cl, max) }
        body = binSlice(b, end + 4, n)
    }
    let r = recNew(3)
    recSet(r, 0, status)
    recSet(r, 1, body)
    recSet(r, 2, head)
    emit okResult(r)
}

// ---------------------------------------------------------------------------
// Tracker reply: [0 interval, 1 minInterval, 2 seeders, 3 leechers, 4 peers, 5 warning]

func replyNew() {
    let r = recNew(6)
    recSet(r, 0, 1800)
    recSet(r, 4, vecNew())
    recSet(r, 5, "")
    emit r
}
func replyInterval(r) { emit recGet(r, 0) }
func replyMinInterval(r) { emit recGet(r, 1) }
func replySeeders(r) { emit recGet(r, 2) }
func replyLeechers(r) { emit recGet(r, 3) }
func replyPeers(r) { emit recGet(r, 4) }
func replyWarning(r) { emit recGet(r, 5) }

func clampInterval(v) {
    if v < 60 { emit 60 }
    if v > 86400 { emit 86400 }
    emit v
}

func trackerInt(d, key, fallback) {
    let v = benGetInt(d, key, wide(fallback))
    if !wideFitsInt(v) { emit fallback }
    emit wideInt(v)
}

func trackerReplyParse(body) {
    let r = benDecodePrefix(body, 0, binLen(body), 1)
    if !resultOk(r) { emit r }
    let d = resultValue(r)
    if !benIsDict(d) { emit errResult("tracker: reply is not a dict") }
    let failure = benGetStr(d, "failure reason")
    if failure != 0 { emit errResult(textCat("tracker: ", binText(failure))) }
    let reply = replyNew()
    recSet(reply, 0, clampInterval(trackerInt(d, "interval", 1800)))
    recSet(reply, 1, trackerInt(d, "min interval", 0))
    recSet(reply, 2, trackerInt(d, "complete", 0))
    recSet(reply, 3, trackerInt(d, "incomplete", 0))
    recSet(reply, 5, benGetText(d, "warning message", ""))
    let peers = replyPeers(reply)
    let list = benGet(d, "peers")
    if benIsStr(list) {
        let b = benValue(list)
        if !peersCompact(peers, b, 0, binLen(b), 4) { emit errResult("tracker: bad compact peers") }
    } else if benIsList(list) {
        let i = 0
        while i < benCount(list) {
            let e = benItem(list, i)
            let ip = addrParse(benGetText(e, "ip", ""))
            let port = trackerInt(e, "port", 0)
            if ip != 0 && port > 0 && port <= 65535 { peersAdd(peers, peerNew(ip, port)) }
            i += 1
        }
    }
    let six = benGetStr(d, "peers6")
    if six != 0 && !peersCompact(peers, six, 0, binLen(six), 16) { emit errResult("tracker: bad compact IPv6 peers") }
    emit okResult(reply)
}

func httpTrackerReply(response) {
    let r = httpParse(response)
    if !resultOk(r) { emit r }
    let h = resultValue(r)
    let parsed = trackerReplyParse(httpBody(h))
    if httpStatusCode(h) != 200 {
        if !resultOk(parsed) && textStarts(resultError(parsed), "tracker: ") { emit parsed }
        emit errResult(textCat("tracker: HTTP ", toStr(httpStatusCode(h))))
    }
    emit parsed
}

// ---------------------------------------------------------------------------
// UDP tracker (BEP 15)

func binAppendU64(b, v) {
    let base = wideMul(wide(65536), wide(65536))
    binAppendU32(b, wideDiv(v, base))
    emit binAppendU32(b, wideMod(v, base))
}

func udpConnectRequest(txid) {
    let out = binFromHex("0000041727101980")
    binAppendU32(out, wideZero())
    emit binAppendU32(out, txid)
}

func udpCheck(b, action, txid, minLen) {
    if binLen(b) < 8 { emit errResult("udp tracker: short reply") }
    if !wideEq(binU32(b, 4), txid) { emit errResult("udp tracker: transaction mismatch") }
    let got = binU32(b, 0)
    if wideEq(got, wide(3)) { emit errResult(textCat("udp tracker: ", binTextRange(b, 8, binLen(b) - 8))) }
    if !wideEq(got, wide(action)) { emit errResult("udp tracker: unexpected action") }
    if binLen(b) < minLen { emit errResult("udp tracker: short reply") }
    emit okResult(b)
}

func udpConnectReply(b, txid) {
    let r = udpCheck(b, 0, txid, 16)
    if !resultOk(r) { emit r }
    emit okResult(binSlice(b, 8, 8))
}

func udpAnnounceRequest(connId, txid, a) {
    let out = binNew(98)
    binAppendBytes(out, connId)
    binAppendU32(out, wide(1))
    binAppendU32(out, txid)
    binAppendBytes(out, recGet(a, 0))
    binAppendBytes(out, recGet(a, 1))
    binAppendU64(out, recGet(a, 4))
    binAppendU64(out, recGet(a, 5))
    binAppendU64(out, recGet(a, 3))
    binAppendU32(out, wide(recGet(a, 6)))
    binAppendU32(out, wideZero())
    binAppendU32(out, recGet(a, 8))
    binAppendU32(out, wide(recGet(a, 7)))
    emit binAppendU16(out, recGet(a, 2))
}

func udpInt(b, off) {
    let v = binU32(b, off)
    if !wideFitsInt(v) { emit 0 }
    emit wideInt(v)
}

func udpAnnounceReply(b, txid, width) {
    let r = udpCheck(b, 1, txid, 20)
    if !resultOk(r) { emit r }
    let reply = replyNew()
    recSet(reply, 0, clampInterval(udpInt(b, 8)))
    recSet(reply, 3, udpInt(b, 12))
    recSet(reply, 2, udpInt(b, 16))
    if !peersCompact(replyPeers(reply), b, 20, binLen(b) - 20, width) { emit errResult("udp tracker: bad peers") }
    emit okResult(reply)
}

// Retransmission timeout in seconds for attempt n.
func udpTimeout(n) {
    if n > 3 { emit 120 }
    emit 15 * shl(1, n)
}
