import "../core.k"
import "harness.k"
import "k:platform/all"
import "../platform.k"
import "scratch.k"

func testWide(s) {
    let values = textSplit("0 1 65535 1073741824 2000000000 2000000001 4294967296 1099511627776 9007199254740991", 32)
    let i = 0
    while i < vecLen(values) {
        let text = vecAt(values, i)
        let w = platToW64(w64New(), wideOf(text))
        checkText(s, "wide to w64", w64ToStr(w), text)
        checkWide(s, "w64 to wide", platFromW64(w), text)
        i += 1
    }
    let huge = w64FromStr("18446744073709551615")
    check(s, "oversized w64 clamps", wideEq(platFromW64(huge), wideMax()))
    emit 0
}

func testTime(s) {
    let c = platClock()
    platSleep(20)
    let now = platNow(c)
    check(s, "clock advances", now >= 15 && now < 5000)
    check(s, "wall clock", wideGt(platWallSec(), wide(1700000000)))
    check(s, "wall ms", wideGt(platWallMs(), wideMul(wide(1700000000), wide(1000))))
    let a = platRandom(32)
    let b = platRandom(32)
    check(s, "random differs", a != 0 && b != 0 && !binEqual(a, b))
    let r = platRandomInt(10)
    check(s, "random int", r >= 0 && r < 10)
    check(s, "pid", platPid() > 0)
    emit 0
}

func testFiles(s, dir) {
    let path = scratchJoin(dir, "data.bin")
    let data = patternBytes(5000, 3)
    checkOk(s, "write file", platWriteFile(path, data, 384))
    let r = platReadFile(path, 10000)
    checkOk(s, "read file", r)
    check(s, "round trip", resultOk(r) && binEqual(resultValue(r), data))
    checkErr(s, "size limit", platReadFile(path, 100), "too large")
    checkErr(s, "missing file", platReadFile(scratchJoin(dir, "none"), 100), "ENOENT")
    checkErr(s, "directory read", platReadFile(dir, 100), "not a regular file")
    checkOk(s, "replace file", platWriteFile(path, binFromText("new"), 384))
    checkText(s, "replaced", binText(resultValue(platReadFile(path, 100))), "new")
    let names = platList(dir)
    checkInt(s, "no temporary files left", vecLen(names), 1)
    checkErr(s, "write into missing dir", platWriteFile(scratchJoin(dir, "no/such"), data, 384), "ENOENT")
    checkInt(s, "kind file", platKind(path), 1)
    checkInt(s, "kind dir", platKind(dir), 2)
    checkInt(s, "kind missing", platKind(scratchJoin(dir, "none")), 0)
    checkWide(s, "size", platSize(path), lit("#3"))
    check(s, "mtime", wideGt(platMtime(path), wide(1700000000)))
    check(s, "disk free", wideGt(platDiskFree(dir), wideZero()))
    check(s, "disk free missing", wideIsNeg(platDiskFree(scratchJoin(dir, "none"))))

    // Offsets beyond 4 GiB.
    let fd = platOpenWrite(scratchJoin(dir, "sparse"), 384)
    check(s, "open sparse", fd >= 0)
    let pos = wideOf("5368709131")
    let chunk = binFromText("beyond four gibibytes")
    checkInt(s, "pwrite far", platPwrite(fd, binData(chunk), 0, binLen(chunk), pos), binLen(chunk))
    let back = binZeroed(binLen(chunk))
    checkInt(s, "pread far", platPread(fd, binData(back), 0, binLen(back), pos), binLen(back))
    check(s, "far bytes", binEqual(back, chunk))
    checkWide(s, "far size", platFdSize(fd), "5368709152")
    checkInt(s, "short read at eof", platPread(fd, binData(back), 0, binLen(back), wideAdd(pos, wide(10))), 11)
    checkInt(s, "truncate", platTruncate(fd, wide(8)), 0)
    checkWide(s, "truncated size", platFdSize(fd), lit("#8"))
    checkInt(s, "lock", platLock(fd), 0)
    let other = platOpenWrite(scratchJoin(dir, "sparse"), 384)
    check(s, "second lock refused", platWouldBlock(platLock(other)))
    platClose(fd)
    checkInt(s, "lock released", platLock(other), 0)
    platClose(other)

    let deep = scratchJoin(dir, "a/b/c")
    checkInt(s, "mkdir all", platMkdirAll(deep, 448), 0)
    checkInt(s, "deep dir", platKind(deep), 2)
    check(s, "exists", platExists(platMkdir(deep, 448)))
    checkInt(s, "rename", platRename(path, scratchJoin(deep, "moved")), 0)
    checkInt(s, "remove", platRemove(scratchJoin(deep, "moved")), 0)
    check(s, "remove missing", platMissing(platRemove(path)))
    check(s, "cwd", len(platCwd()) > 0)
    emit 0
}

func testNet(s, dir) {
    let a = platAddrParse("192.0.2.7", 6881)
    checkInt(s, "v4 family", platAddrFamily(a), 4)
    checkInt(s, "v4 port", platAddrPort(a), 6881)
    checkHex(s, "v4 ip", platAddrIp(a), "c0000207")
    check(s, "v4 round trip", platAddrEqual(a, platAddr(platAddrIp(a), 6881)))
    let v6 = platAddrParse("2001:db8::1", 80)
    checkInt(s, "v6 family", platAddrFamily(v6), 6)
    checkText(s, "v6 text", platAddrText(platAddr(platAddrIp(v6), 80)), "2001:db8::1")
    check(s, "bad address", platAddrParse("example.invalid", 1) == 0)
    checkInt(s, "with port", platAddrPort(platAddrWithPort(a, 9)), 9)

    let l = platListen(platAddrLoopback(0))
    check(s, "listen", l >= 0)
    let port = platLocalPort(l)
    check(s, "listen port", port > 0)
    let peer = platAddrNew()
    check(s, "accept would block", platWouldBlock(platAccept(l, peer)))
    let c = platConnect(platAddrLoopback(port))
    check(s, "connect", c >= 0)
    check(s, "connect writable", bitAnd(scratchWait(c, platOut()), platOut()) != 0)
    checkInt(s, "connected", platConnected(c), 0)
    scratchWait(l, platIn())
    let srv = platAccept(l, peer)
    check(s, "accept", srv >= 0)
    checkInt(s, "accepted peer", platAddrPort(peer), platLocalPort(c))
    let buf = bufNew(64)
    check(s, "recv would block", platWouldBlock(platRecv(srv, buf, 0, 64)))
    let msg = binFromText("hello")
    checkInt(s, "send", platSend(c, binData(msg), 0, 5), 5)
    let p = platPollNew(4)
    let idx = platPollAdd(p, srv, platIn())
    checkInt(s, "poll", platPollWait(p, 2000), 1)
    check(s, "poll ready", bitAnd(platPollReady(p, idx), platIn()) != 0)
    checkInt(s, "recv", platRecv(srv, buf, 0, 64), 5)
    platSockClose(c)
    scratchWait(srv, platIn())
    checkInt(s, "eof", platRecv(srv, buf, 0, 64), 0)
    platSockClose(srv)
    platSockClose(l)

    let refused = platConnect(platAddrLoopback(port))
    let rc = refused
    if refused >= 0 {
        scratchWait(refused, platOut())
        rc = platConnected(refused)
        platSockClose(refused)
    }
    checkText(s, "refused", platErrText(rc), "ECONNREFUSED")

    let u1 = platUdp(4)
    let u2 = platUdp(4)
    checkInt(s, "udp bind", platBind(u1, platAddrLoopback(0)), 0)
    platBind(u2, platAddrLoopback(0))
    checkInt(s, "udp send", platSendTo(u2, msg, platLocalAddr(u1)), 5)
    scratchWait(u1, platIn())
    let from = platAddrNew()
    checkInt(s, "udp recv", platRecvFrom(u1, buf, 64, from), 5)
    checkInt(s, "udp from", platAddrPort(from), platLocalPort(u2))
    platSockClose(u1)
    platSockClose(u2)

    let up = scratchJoin(dir, "sock")
    let ul = platUnixListen(up)
    check(s, "unix listen", ul >= 0)
    let uc = platUnixConnect(up)
    check(s, "unix connect", uc >= 0)
    let us = platUnixAccept(ul)
    check(s, "unix accept", us >= 0)
    platSockClose(us)
    platSockClose(uc)
    platSockClose(ul)
    emit 0
}

func testLookup(s) {
    let r = platLookup("127.0.0.1", 4, 80, 1000)
    checkOk(s, "literal lookup", r)
    let l = resultValue(r)
    checkInt(s, "literal done", platLookupPoll(l), 1)
    checkInt(s, "literal count", platLookupCount(l), 1)
    checkText(s, "literal addr", platAddrText(platLookupAddr(l, 0)), "127.0.0.1")
    platLookupClose(l)

    let srv = platUdp(4)
    platBind(srv, platAddrLoopback(0))
    r = platLookupAt("tracker.test", 4, 6969, 2000, platLocalAddr(srv))
    checkOk(s, "dns lookup", r)
    l = resultValue(r)
    checkInt(s, "dns pending", platLookupPoll(l), 0)
    scratchWait(srv, platIn())
    let q = binZeroed(512)
    let from = platAddrNew()
    let n = platRecvFrom(srv, binData(q), 400, from)
    recSet(q, 0, n)
    binPut(q, 2, 129)
    binPut(q, 3, 128)
    binPut(q, 7, 1)
    binAppendBytes(q, binFromHex("c00c000100010000003c00047f000001"))
    platSendTo(srv, q, from)
    scratchWait(platLookupFd(l), platIn())
    checkInt(s, "dns done", platLookupPoll(l), 1)
    let a = platLookupAddr(l, 0)
    checkText(s, "dns addr", platAddrText(a), "127.0.0.1")
    checkInt(s, "dns port", platAddrPort(a), 6969)
    platLookupClose(l)
    platLookupClose(l)
    platSockClose(srv)
    emit 0
}

func testCollect(s) {
    let keep = vecNew()
    let i = 0
    while i < 200 {
        let r = recNew(3)
        recSet(r, 0, wideAdd(wideOf("4294967296"), wide(i)))
        recSet(r, 1, textCat("item-", toStr(i)))
        recSet(r, 2, patternBytes(100, i))
        vecPush(keep, r)
        patternBytes(200, 1)
        i += 1
    }
    check(s, "collector sweeps", platCollect() > 0)
    let ok = 1
    i = 0
    while i < 200 {
        let r = vecAt(keep, i)
        if !wideEq(recGet(r, 0), wideAdd(wideOf("4294967296"), wide(i))) { ok = 0 }
        if !textEqual(recGet(r, 1), textCat("item-", toStr(i))) { ok = 0 }
        if !binEqual(recGet(r, 2), patternBytes(100, i)) { ok = 0 }
        i += 1
    }
    check(s, "records survive collection", ok)
    emit 0
}

just run {
    platInit()
    let s = suiteNew("platform")
    let dir = scratchDir()
    testWide(s)
    testTime(s)
    testFiles(s, dir)
    testNet(s, dir)
    testLookup(s)
    testCollect(s)
    scratchRemove(dir)
    checkInt(s, "scratch removed", platKind(dir), 0)
    suiteDone(s)
}
