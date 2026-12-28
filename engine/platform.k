module orbit_platform

import "core.k"
import "k:platform/sys"
import "k:platform/file"
import "k:platform/net"
import "k:platform/poll"
import "k:platform/clock"
import "k:platform/random"
import "k:platform/dns"

// The engine's only contact with the operating system. Programs that use it
// also import "k:platform/all".
//
// Low-level calls return a non-negative value or a negative error code.
// Higher-level helpers return results.

func platInit() {
    sysIgnoreSigpipe()
    emit 0
}

func platFailed(v) { emit sysFailed(v) }
func platErrno(rc) { emit sysErrno(rc) }
func platWouldBlock(rc) { emit sysWouldBlock(rc) }
func platInterrupted(rc) { emit sysInterrupted(rc) }
func platRetry(rc) { emit sysWouldBlock(rc) || sysInterrupted(rc) }
func platMissing(rc) { emit sysErrno(rc) == 2 }
func platExists(rc) { emit sysErrno(rc) == 17 }
func platErrText(rc) { emit sysErrName(rc) }
func platError(what, path, rc) {
    emit errResult(textCat3(textCat3(what, " ", path), ": ", sysErrName(rc)))
}

// ---------------------------------------------------------------------------
// Wide values

func platToW64(out, w) {
    if wideFitsInt(w) { emit w64SetFromInt(out, wideInt(w)) }
    let base = intToFloat(1073741824)
    let hi = wideDiv(w, base)
    let lo = fsub(w, fmul(hi, base))
    emit w64Set(out, floatToInt(hi), floatToInt(lo))
}

func platFromW64(v) {
    if w64FitsInt(v) { emit wide(w64ToInt(v)) }
    let hi = w64Hi(v)
    if w64Limb(v, 3) >= 32 { emit wideMax() }
    emit fadd(fmul(intToFloat(hi), intToFloat(1073741824)), intToFloat(w64Lo(v)))
}

// ---------------------------------------------------------------------------
// Time and randomness

// Clock: [0 start w64]. platNow returns milliseconds since the clock began.
func platClock() {
    let c = recNew(1)
    let start = w64New()
    clockMonoMs(start)
    recSet(c, 0, start)
    emit c
}
func platNow(c) { emit clockElapsedMs(recGet(c, 0)) }
func platSleep(ms) { emit clockSleepMs(ms) }

func platWallSec() {
    let w = w64New()
    clockWallSec(w)
    emit platFromW64(w)
}
func platWallMs() {
    let w = w64New()
    clockWallMs(w)
    emit platFromW64(w)
}

// n random bytes, or 0 if the system source fails.
func platRandom(n) {
    let b = binZeroed(n)
    if secureRandom(binData(b), 0, n) < 0 { emit 0 }
    emit b
}
func platRandomInt(upper) { emit secureRandomInt(upper) }
func platPid() { emit sysPid() }
func platEnv(name) { emit environ(name) }
func platCollect() { emit gcCollect() }

// ---------------------------------------------------------------------------
// Files

func platOpenRead(path) { emit fileOpen(path, fileReadOnly(), 0) }
func platOpenReadNoFollow(path) { emit fileOpen(path, fileReadOnly() + fileNoFollow(), 0) }
func platOpenWrite(path, mode) { emit fileOpen(path, fileReadWrite() + fileCreate(), mode) }
func platOpenWriteNoFollow(path, mode) { emit fileOpen(path, fileReadWrite() + fileCreate() + fileNoFollow(), mode) }
func platOpenNew(path, mode) { emit fileOpen(path, fileWriteOnly() + fileCreate() + fileExcl() + fileNoFollow(), mode) }
func platOpenCreateNew(path, mode) { emit fileOpen(path, fileReadWrite() + fileCreate() + fileExcl() + fileNoFollow(), mode) }
func platOpenExisting(path) { emit fileOpen(path, fileReadWrite() + fileNoFollow(), 0) }
func platClose(fd) { emit fileClose(fd) }
func platSync(fd) { emit fileSync(fd) }
func platLock(fd) { emit fileLock(fd, 1) }

func platPread(fd, buf, off, n, pos) {
    emit filePreadAll(fd, buf, off, n, platToW64(w64New(), pos))
}
func platPwrite(fd, buf, off, n, pos) {
    emit filePwriteAll(fd, buf, off, n, platToW64(w64New(), pos))
}
func platTruncate(fd, size) { emit fileTruncate(fd, platToW64(w64New(), size)) }
func platWriteAll(fd, b) { emit fdWriteAll(fd, binData(b), 0, binLen(b)) }

func platFdSize(fd) {
    let st = statFd(fd)
    if sysFailed(st) { emit wide(-1) }
    emit platFromW64(statSize(st, w64New()))
}
func platFdKind(fd) {
    let st = statFd(fd)
    if sysFailed(st) { emit 0 }
    emit statType(st)
}

// Kind of path: 0 missing, 1 file, 2 directory, 3 symlink, 4 other.
func platKind(path) {
    let st = statPath(path)
    if sysFailed(st) { emit 0 }
    emit statType(st)
}
func platLinkKind(path) {
    let st = statLink(path)
    if sysFailed(st) { emit 0 }
    emit statType(st)
}
func platSize(path) {
    let st = statPath(path)
    if sysFailed(st) { emit wide(-1) }
    emit platFromW64(statSize(st, w64New()))
}
func platMtime(path) {
    let st = statPath(path)
    if sysFailed(st) { emit wide(-1) }
    emit platFromW64(statMtime(st, w64New()))
}

func platRename(from, to) { emit fileRename(from, to) }
func platRemove(path) { emit fileRemove(path) }
func platMkdir(path, mode) { emit dirCreate(path, mode) }
func platMkdirAll(path, mode) { emit dirCreateAll(path, mode) }
func platRmdir(path) { emit dirRemove(path) }
func platChmod(path, mode) { emit fileChmod(path, mode) }

func platCwd() {
    let d = dirCwd()
    if sysFailed(d) { emit "" }
    emit d
}

// Entry names of a directory, or 0.
func platList(path) {
    let l = dirList(path)
    if sysFailed(l) { emit 0 }
    let out = vecNew()
    let i = 0
    while i < dirListCount(l) {
        vecPush(out, dirListName(l, i))
        i += 1
    }
    emit out
}

// Free bytes on the volume holding path, or -1.
func platDiskFree(path) {
    let w = w64New()
    if diskFree(path, w) < 0 { emit wide(-1) }
    emit platFromW64(w)
}

// Reads a whole regular file of at most max bytes.
func platReadFile(path, max) {
    let fd = fileOpen(path, fileReadOnly(), 0)
    if fd < 0 { emit platError("cannot open", path, fd) }
    let st = statFd(fd)
    if sysFailed(st) {
        fileClose(fd)
        emit platError("cannot inspect", path, st)
    }
    if statType(st) != 1 {
        fileClose(fd)
        emit errResult(textCat3("cannot read ", path, ": not a regular file"))
    }
    let size = platFromW64(statSize(st, w64New()))
    if wideGt(size, wide(max)) {
        fileClose(fd)
        emit errResult(textCat3("cannot read ", path, ": file is too large"))
    }
    let n = wideInt(size)
    let b = binZeroed(n)
    let r = filePreadAll(fd, binData(b), 0, n, w64New())
    fileClose(fd)
    if r < 0 { emit platError("cannot read", path, r) }
    recSet(b, 0, r)
    emit okResult(b)
}

// Replaces path with b through a synced temporary file in the same directory.
func platWriteFile(path, b, mode) {
    let nonce = platRandom(6)
    if nonce == 0 { emit errResult("cannot write: no random source") }
    let tmp = textCat3(path, ".tmp-", binHex(nonce))
    let fd = platOpenNew(tmp, mode)
    if fd < 0 { emit platError("cannot create", tmp, fd) }
    let r = fdWriteAll(fd, binData(b), 0, binLen(b))
    if r >= 0 { r = fileSync(fd) }
    let c = fileClose(fd)
    if r >= 0 && c < 0 { r = c }
    if r >= 0 { r = fileRename(tmp, path) }
    if r < 0 {
        fileRemove(tmp)
        emit platError("cannot write", path, r)
    }
    emit okResult(1)
}

// ---------------------------------------------------------------------------
// Addresses. Address: [0 handle]

func platAddrWrap(h) {
    let a = recNew(1)
    recSet(a, 0, h)
    emit a
}
func platAddrRaw(a) { emit recGet(a, 0) }
func platAddrNew() { emit platAddrWrap(netAddrNew()) }
func platAddr(ip, port) {
    let a = platAddrNew()
    let d = binData(ip)
    if binLen(ip) == 4 {
        netAddr4(recGet(a, 0), bufGetByte(d, 0), bufGetByte(d, 1), bufGetByte(d, 2), bufGetByte(d, 3), port)
        emit a
    }
    if binLen(ip) == 16 {
        netAddr6(recGet(a, 0), d, 0, port)
        emit a
    }
    emit 0
}
func platAddrAny(family, port) {
    let a = platAddrNew()
    if family == 6 { netAddr6(recGet(a, 0), bufNew(16), 0, port) }
    else { netAddr4(recGet(a, 0), 0, 0, 0, 0, port) }
    emit a
}
func platAddrLoopback(port) { emit platAddrWrap(netAddr4(netAddrNew(), 127, 0, 0, 1, port)) }
func platAddrParse(text, port) {
    let h = netAddrNew()
    if netAddrParse(h, text, port) < 0 { emit 0 }
    emit platAddrWrap(h)
}
func platAddrFamily(a) { emit netAddrFamily(recGet(a, 0)) }
func platAddrPort(a) { emit netAddrPort(recGet(a, 0)) }
func platAddrIp(a) {
    let n = 4
    if platAddrFamily(a) == 6 { n = 16 }
    let b = binZeroed(n)
    netAddrBytes(recGet(a, 0), binData(b), 0)
    emit b
}
func platAddrEqual(a, b) { emit netAddrEq(recGet(a, 0), recGet(b, 0)) }
func platAddrText(a) { emit netAddrStr(recGet(a, 0)) }
func platAddrWithPort(a, port) { emit platAddr(platAddrIp(a), port) }

// ---------------------------------------------------------------------------
// Sockets. Every socket returned here is non-blocking.

func platNonblock(fd) {
    if fd < 0 { emit fd }
    let r = fdNonblock(fd, 1)
    if r < 0 {
        netClose(fd)
        emit r
    }
    emit fd
}

// Starts a TCP connection. Completion is reported by platConnected.
func platConnect(a) {
    let fd = platNonblock(tcpSocket(platAddrFamily(a)))
    if fd < 0 { emit fd }
    netSetNoDelay(fd, 1)
    let r = netConnect(fd, recGet(a, 0))
    if r < 0 && sysErrno(r) != 115 && !sysInterrupted(r) {
        netClose(fd)
        emit r
    }
    emit fd
}
// 0 when connected, otherwise a negative error code.
func platConnected(fd) {
    let e = netError(fd)
    if e > 0 { emit 0 - e }
    emit e
}

func platListen(a) {
    let fd = platNonblock(tcpSocket(platAddrFamily(a)))
    if fd < 0 { emit fd }
    netSetReuseAddr(fd, 1)
    let r = netBind(fd, recGet(a, 0))
    if r >= 0 { r = netListen(fd, 64) }
    if r < 0 {
        netClose(fd)
        emit r
    }
    emit fd
}
// Accepts a connection and fills address a with the peer.
func platAccept(fd, a) {
    let c = platNonblock(netAccept(fd, recGet(a, 0)))
    if c >= 0 { netSetNoDelay(c, 1) }
    emit c
}

func platUdp(family) { emit platNonblock(udpSocket(family)) }
func platBind(fd, a) { emit netBind(fd, recGet(a, 0)) }
func platReuse(fd) { emit netSetReuseAddr(fd, 1) }
func platJoinGroup(fd, a) { emit netJoinGroup(fd, recGet(a, 0)) }
func platMulticastTtl(fd, family, ttl) { emit netSetMulticastTtl(fd, family, ttl) }

func platSend(fd, buf, off, n) { emit netSend(fd, buf, off, n) }
func platRecv(fd, buf, off, n) { emit netRecv(fd, buf, off, n) }
func platSendTo(fd, b, a) { emit netSendTo(fd, binData(b), 0, binLen(b), recGet(a, 0)) }
func platRecvFrom(fd, buf, n, a) { emit netRecvFrom(fd, buf, 0, n, recGet(a, 0)) }
func platSockClose(fd) { emit netClose(fd) }
func platShutdownWrite(fd) { emit netShutdown(fd, 1) }

func platLocalAddr(fd) {
    let h = netAddrNew()
    if netLocalAddr(fd, h) < 0 { emit 0 }
    emit platAddrWrap(h)
}
func platLocalPort(fd) {
    let a = platLocalAddr(fd)
    if a == 0 { emit 0 }
    emit platAddrPort(a)
}

func platUnixListen(path) { emit platNonblock(unixListen(path)) }
func platUnixConnect(path) { emit unixConnect(path) }
func platUnixAccept(fd) { emit platNonblock(netAccept(fd, 0)) }

// ---------------------------------------------------------------------------
// Polling

func platIn() { emit 1 }
func platOut() { emit 4 }
func platErr() { emit 8 }
func platHup() { emit 16 }

func platPollNew(capacity) { emit pollNew(capacity) }
func platPollClear(p) { emit pollClear(p) }
func platPollAdd(p, fd, events) { emit pollAdd(p, fd, events) }
func platPollWait(p, ms) {
    let r = pollWait(p, ms)
    if sysInterrupted(r) { emit 0 }
    emit r
}
func platPollReady(p, i) { emit pollReady(p, i) }
func platPollOne(fd, events, ms) { emit pollOne(fd, events, ms) }

// ---------------------------------------------------------------------------
// Name lookup. Lookups are records so callers can test them with == 0.
// Lookup: [0 handle, 1 closed]

func platLookupWrap(h) {
    if sysFailed(h) { emit errResult(textCat("lookup failed: ", sysErrName(h))) }
    let l = recNew(2)
    recSet(l, 0, h)
    emit okResult(l)
}
func platLookup(host, family, port, timeoutMs) {
    emit platLookupWrap(dnsStart(host, family, port, timeoutMs))
}
func platLookupAt(host, family, port, timeoutMs, server) {
    emit platLookupWrap(dnsStartAt(host, family, port, timeoutMs, recGet(server, 0)))
}
func platLookupFd(l) { emit dnsFd(recGet(l, 0)) }
// 0 pending, 1 done, negative on failure.
func platLookupPoll(l) { emit dnsPoll(recGet(l, 0)) }
func platLookupCount(l) { emit dnsCount(recGet(l, 0)) }
func platLookupAddr(l, i) {
    let h = netAddrNew()
    dnsAddr(recGet(l, 0), i, h)
    emit platAddrWrap(h)
}
func platLookupClose(l) {
    if !recGet(l, 1) {
        dnsClose(recGet(l, 0))
        recSet(l, 1, 1)
    }
    emit 0
}

func platPeerAddr(fd) {
    let h = netAddrNew()
    if netPeerAddr(fd, h) < 0 { emit 0 }
    emit platAddrWrap(h)
}

// ---------------------------------------------------------------------------
// Child processes. Child: [0 pid, 1 socket]

// Starts path with the arguments in args, without a shell. The child's
// stdin and stdout are one end of a socket pair; its stderr is discarded.
// The returned socket is non-blocking.
func platSpawn(path, args) {
    let pair = bufNew(8)
    // AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC
    let rc = linuxSyscall(53, 199, 1, 524289, 0, pair, 0, 0)
    if rc < 0 { emit platError("cannot start", path, rc) }
    let mine = bufGetDwordAt(pair, 0)
    let theirs = bufGetDwordAt(pair, 4)
    let n = vecLen(args)
    let argv = bufNew((n + 2) * 8)
    bufSetQwordAt(argv, 0, path)
    let i = 0
    while i < n {
        bufSetQwordAt(argv, (i + 1) * 8, vecAt(args, i))
        i += 1
    }
    let envp = bufNew(8)
    let devnull = fileOpen("/dev/null", fileWriteOnly(), 0)
    let pid = linuxSyscall(56, 220, 17, 0, 0, 0, 0, 0)
    if pid == 0 {
        linuxSyscall(292, 24, theirs, 0, 0, 0, 0, 0)
        linuxSyscall(292, 24, theirs, 1, 0, 0, 0, 0)
        if devnull >= 0 { linuxSyscall(292, 24, devnull, 2, 0, 0, 0, 0) }
        linuxSyscall(59, 221, path, argv, envp, 0, 0, 0)
        linuxSyscall(231, 94, 127, 0, 0, 0, 0, 0)
    }
    netClose(theirs)
    if devnull >= 0 { fileClose(devnull) }
    if pid < 0 {
        netClose(mine)
        emit platError("cannot start", path, pid)
    }
    fdNonblock(mine, 1)
    let c = recNew(2)
    recSet(c, 0, pid)
    recSet(c, 1, mine)
    emit okResult(c)
}
func platChildFd(c) { emit recGet(c, 1) }

// Stops and reaps a child.
func platChildStop(c) {
    let pid = recGet(c, 0)
    if pid <= 0 { emit 0 }
    netClose(recGet(c, 1))
    linuxSyscall(62, 129, pid, 9, 0, 0, 0, 0)
    let st = bufNew(8)
    let r = linuxSyscall(61, 260, pid, st, 0, 0, 0, 0)
    while r == -4 { r = linuxSyscall(61, 260, pid, st, 0, 0, 0, 0) }
    recSet(c, 0, 0)
    emit 0
}

func platRead(fd, buf, off, n) { emit fdReadAt(fd, buf, off, n) }
