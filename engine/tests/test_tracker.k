import "../core.k"
import "harness.k"
import "../sha1.k"
import "../bencode.k"
import "../metainfo.k"
import "../magnet.k"
import "../tracker.k"

func testUrls(s) {
    let r = urlParse("HTTP://Tracker.Example:8080/announce?x=1#f")
    if checkOk(s, "url", r) {
        let u = resultValue(r)
        checkText(s, "scheme", urlScheme(u), "http")
        checkText(s, "host", urlHost(u), "tracker.example")
        checkInt(s, "port", urlPort(u), 8080)
        checkText(s, "path", urlPath(u), "/announce?x=1")
    }
    let u = resultValue(urlParse("https://example.org"))
    check(s, "https defaults", urlPort(u) == 443 && textEqual(urlPath(u), "/"))
    u = resultValue(urlParse("http://[::1]:9000?a=b"))
    check(s, "ipv6 url", textEqual(urlHost(u), "::1") && urlPort(u) == 9000 && textEqual(urlPath(u), "/?a=b"))
    u = resultValue(urlParse("udp://127.0.0.1:6969/announce"))
    checkInt(s, "udp port", urlPort(u), 6969)
    checkErr(s, "udp no port", urlParse("udp://example.org/announce"), "missing port")
    checkErr(s, "scheme", urlParse("ftp://example.org"), "unsupported")
    checkErr(s, "no scheme", urlParse("example.org"), "missing scheme")
    checkErr(s, "no host", urlParse("http:///x"), "missing host")
    checkErr(s, "creds", urlParse("http://a@b/"), "credentials")
    checkErr(s, "shell chars", urlParse("http://a'b/"), "bad host")
    checkErr(s, "space", urlParse("http://a b/"), "invalid character")
    checkErr(s, "crlf", urlParse("http://a/\r\nX: y"), "invalid character")
    checkErr(s, "port range", urlParse("http://a:70000/"), "bad port")
    checkErr(s, "port zero", urlParse("http://a:0/"), "bad port")
    checkErr(s, "ipv6 bad", urlParse("http://[zz]/"), "IPv6")
    emit 0
}

func testAddrs(s) {
    checkHex(s, "ipv4", ipv4Parse("192.168.0.1"), "c0a80001")
    check(s, "ipv4 range", ipv4Parse("256.0.0.1") == 0)
    check(s, "ipv4 short", ipv4Parse("1.2.3") == 0)
    checkHex(s, "ipv6 loopback", ipv6Parse("::1"), lit("#00000000000000000000000000000001"))
    checkHex(s, "ipv6 full", ipv6Parse("2001:db8:0:0:0:0:0:1"), "20010db8000000000000000000000001")
    checkHex(s, "ipv6 gap", ipv6Parse("2001:db8::1"), "20010db8000000000000000000000001")
    checkHex(s, "ipv6 trailing", ipv6Parse("fe80::"), "fe800000000000000000000000000000")
    check(s, "ipv6 double gap", ipv6Parse("1::2::3") == 0)
    check(s, "ipv6 too many", ipv6Parse("1:2:3:4:5:6:7:8:9") == 0)
    checkText(s, "ipv6 text", addrText(ipv6Parse("2001:db8::1")), "2001:db8:0:0:0:0:0:1")
    let p = peerParse("10.0.0.2:6881")
    checkText(s, "peer text", peerText(p), "10.0.0.2:6881")
    p = peerParse("[::1]:51413")
    checkText(s, "peer6 text", peerText(p), "[0:0:0:0:0:0:0:1]:51413")
    check(s, "peer no port", peerParse("10.0.0.2") == 0)
    check(s, "peer bad port", peerParse("10.0.0.2:x") == 0)
    emit 0
}

func sampleAnnounce() {
    let a = announceNew(binFromHex("000102030405060708090a0b0c0d0e0f41424344"), binFromText("-OR0300-abcdefghijkl"), 6881)
    announceSetStats(a, wide(10), wideOf(lit("#5000000000")), wide(20))
    announceSetEvent(a, eventStarted())
    announceSetKey(a, wide(255))
    emit a
}

func testHttp(s) {
    let u = resultValue(urlParse("http://127.0.0.1:8000/announce"))
    let a = sampleAnnounce()
    let path = httpAnnouncePath(u, a)
    checkText(s, "announce path", path, "/announce?info_hash=%00%01%02%03%04%05%06%07%08%09%0A%0B%0C%0D%0E%0FABCD&peer_id=-OR0300-abcdefghijkl&port=6881&uploaded=10&downloaded=5000000000&left=20&compact=1&numwant=50&key=000000ff&event=started")
    let req = binText(httpAnnounceRequest(u, a))
    check(s, "request line", textStarts(req, "GET /announce?info_hash="))
    check(s, "host header", textFind(req, "\r\nHost: 127.0.0.1:8000\r\n", 0) > 0)
    check(s, "request end", textEnds(req, "\r\n\r\n"))
    announceSetEvent(a, eventNone())
    let u2 = resultValue(urlParse("http://example.org/a?passkey=1"))
    let p2 = httpAnnouncePath(u2, a)
    check(s, "existing query", textStarts(p2, "/a?passkey=1&info_hash="))
    check(s, "no event", textFind(p2, "event=", 0) < 0)
    check(s, "default port host", textFind(binText(httpAnnounceRequest(u2, a)), "Host: example.org\r\n", 0) > 0)

    let body = binFromText("d8:completei3e10:incompletei4e8:intervali900e12:min intervali300e5:peers12:")
    binAppendBytes(body, binFromHex("7f0000011ae10a0000021ae2"))
    binAppend(body, 101)
    let resp = binFromText(`HTTP/1.1 200 OK\r\nContent-Length: {toStr(binLen(body))}\r\n\r\n`)
    binAppendBytes(resp, body)
    checkInt(s, "partial header", httpComplete(binSlice(resp, 0, 10), 0), 0)
    checkInt(s, "partial body", httpComplete(binSlice(resp, 0, binLen(resp) - 1), 0), 0)
    checkInt(s, "truncated at eof", httpComplete(binSlice(resp, 0, binLen(resp) - 1), 1), -1)
    checkInt(s, "complete", httpComplete(resp, 0), 1)
    let r = httpTrackerReply(resp)
    if checkOk(s, "reply", r) {
        let t = resultValue(r)
        checkInt(s, "interval", replyInterval(t), 900)
        checkInt(s, "min interval", replyMinInterval(t), 300)
        checkInt(s, "seeders", replySeeders(t), 3)
        checkInt(s, "leechers", replyLeechers(t), 4)
        checkInt(s, "peers", vecLen(replyPeers(t)), 2)
        checkText(s, "peer 0", peerText(vecAt(replyPeers(t), 0)), "127.0.0.1:6881")
        checkText(s, "peer 1", peerText(vecAt(replyPeers(t), 1)), "10.0.0.2:6882")
    }

    let chunked = binFromText("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6;x=y\r\n world\r\n0\r\n\r\n")
    r = httpParse(chunked)
    if checkOk(s, "chunked", r) { checkText(s, "chunked body", binText(httpBody(resultValue(r))), "hello world") }
    checkInt(s, "chunked partial", httpComplete(binSlice(chunked, 0, binLen(chunked) - 8), 0), 0)
    checkErr(s, "chunked bad", httpParse(binFromText("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n")), "malformed")
    let close = binFromText("HTTP/1.0 200 OK\r\n\r\nabc")
    checkInt(s, "until close", httpComplete(close, 0), 0)
    checkText(s, "close body", binText(httpBody(resultValue(httpParse(close)))), "abc")
    checkErr(s, "bad status", httpParse(binFromText("FOO/1.1 200 OK\r\n\r\n")), "bad status")
    checkErr(s, "http 404", httpTrackerReply(binFromText("HTTP/1.1 404 Not Found\r\n\r\nnope")), "HTTP 404")
    checkErr(s, "failure on 400", httpTrackerReply(binFromText("HTTP/1.1 400 Bad\r\n\r\nd14:failure reason4:nopee")), "tracker: nope")
    emit 0
}

func testReplies(s) {
    checkErr(s, "failure", trackerReplyParse(binFromText("d14:failure reason4:nopee")), "tracker: nope")
    let r = trackerReplyParse(binFromText("d8:intervali5e5:peersld2:ip9:127.0.0.14:porti6881eed2:ip3:bad4:porti1eeee"))
    if checkOk(s, "dict peers", r) {
        let t = resultValue(r)
        checkInt(s, "interval clamp", replyInterval(t), 60)
        checkInt(s, "dict peer count", vecLen(replyPeers(t)), 1)
    }
    let six = binFromText("d6:peers618:")
    binAppendBytes(six, ipv6Parse("::1"))
    binAppendU16(six, 7000)
    binAppend(six, 101)
    r = trackerReplyParse(six)
    if checkOk(s, "peers6", r) { checkText(s, "peer6", peerText(vecAt(replyPeers(resultValue(r)), 0)), "[0:0:0:0:0:0:0:1]:7000") }
    checkErr(s, "bad compact", trackerReplyParse(binFromText("d5:peers5:abcdee")), "bad compact")
    let dup = binFromText("d5:peers18:")
    binAppendBytes(dup, binFromHex("7f0000011ae17f0000011ae1000000001ae1"))
    binAppend(dup, 101)
    r = trackerReplyParse(dup)
    checkInt(s, "dedupe and drop unusable", vecLen(replyPeers(resultValue(r))), 1)
    checkErr(s, "list reply", trackerReplyParse(binFromText("le")), "not a dict")
    emit 0
}

func testUdp(s) {
    let tx = wide(305419896)
    checkHex(s, "connect request", udpConnectRequest(tx), lit("#00000417271019800000000012345678"))
    let r = udpConnectReply(binFromHex("0000000012345678aabbccddeeff0011"), tx)
    if checkOk(s, "connect reply", r) { checkHex(s, "conn id", resultValue(r), "aabbccddeeff0011") }
    checkErr(s, "txid mismatch", udpConnectReply(binFromHex("0000000012345679aabbccddeeff0011"), tx), "mismatch")
    checkErr(s, "short", udpConnectReply(binFromHex(lit("#00000000")), tx), "short")
    let err = binFromHex(lit("#0000000312345678"))
    binAppendText(err, "denied")
    checkErr(s, "udp error", udpConnectReply(err, tx), "denied")
    checkErr(s, "wrong action", udpConnectReply(binFromHex("0000000112345678aabbccddeeff0011"), tx), "unexpected action")

    let req = udpAnnounceRequest(binFromHex("aabbccddeeff0011"), tx, sampleAnnounce())
    checkInt(s, "announce length", binLen(req), 98)
    checkHex(s, "announce head", binSlice(req, 0, 16), "aabbccddeeff00110000000112345678")
    checkHex(s, "downloaded u64", binSlice(req, 56, 8), "000000012a05f200")
    checkHex(s, "left u64", binSlice(req, 64, 8), lit("#0000000000000014"))
    checkHex(s, "uploaded u64", binSlice(req, 72, 8), "000000000000000a")
    checkHex(s, "event", binSlice(req, 80, 4), lit("#00000002"))
    checkHex(s, "key", binSlice(req, 88, 4), "000000ff")
    checkHex(s, "numwant", binSlice(req, 92, 4), lit("#00000032"))
    checkInt(s, "port", binU16(req, 96), 6881)

    let rep = binFromHex("00000001123456780000070800000002000000037f0000011ae1")
    r = udpAnnounceReply(rep, tx, 4)
    if checkOk(s, "announce reply", r) {
        let t = resultValue(r)
        check(s, "udp stats", replyInterval(t) == 1800 && replyLeechers(t) == 2 && replySeeders(t) == 3)
        checkText(s, "udp peer", peerText(vecAt(replyPeers(t), 0)), "127.0.0.1:6881")
    }
    checkErr(s, "udp bad peers", udpAnnounceReply(binSlice(rep, 0, 25), tx, 4), "bad peers")
    check(s, "timeouts", udpTimeout(0) == 15 && udpTimeout(1) == 30 && udpTimeout(9) == 120)
    emit 0
}

just run {
    let s = suiteNew("tracker")
    testUrls(s)
    testAddrs(s)
    testHttp(s)
    testReplies(s)
    testUdp(s)
    suiteDone(s)
}
