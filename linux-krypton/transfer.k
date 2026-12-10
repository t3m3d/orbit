module orbit_transfer

import "k:url"

func btPair(hi, lo) {
    let pair = structNew()
    pair = setField(pair, "hi", hi)
    pair = setField(pair, "lo", lo)
    emit pair
}

func btPairHi(pair) { emit getField(pair, "hi") }
func btPairLo(pair) { emit getField(pair, "lo") }

func btPairAdd(left, right) {
    let lo = btPairLo(left) + btPairLo(right)
    let carry = lo / 65536
    lo = lo - carry * 65536
    let hi = (btPairHi(left) + btPairHi(right) + carry) % 65536
    emit btPair(hi, lo)
}

func btPairAnd(left, right) {
    emit btPair(bitAnd(btPairHi(left), btPairHi(right)), bitAnd(btPairLo(left), btPairLo(right)))
}

func btPairOr(left, right) {
    emit btPair(bitOr(btPairHi(left), btPairHi(right)), bitOr(btPairLo(left), btPairLo(right)))
}

func btPairXor(left, right) {
    emit btPair(bitXor(btPairHi(left), btPairHi(right)), bitXor(btPairLo(left), btPairLo(right)))
}

func btPairNot(value) {
    emit btPair(bitAnd(bitNot(btPairHi(value)), 65535), bitAnd(bitNot(btPairLo(value)), 65535))
}

func btPairRol(value, amount) {
    let hi = btPairHi(value)
    let lo = btPairLo(value)
    let scale = 1
    let inverse = 1
    let i = 0
    if amount < 16 {
        while i < amount { scale *= 2  i += 1 }
        i = 0
        while i < 16 - amount { inverse *= 2  i += 1 }
        emit btPair((hi * scale + lo / inverse) % 65536, ((lo * scale) % 65536 + hi / inverse) % 65536)
    }
    while i < amount - 16 { scale *= 2  i += 1 }
    inverse = 1
    i = 0
    while i < 16 - (amount - 16) { inverse *= 2  i += 1 }
    emit btPair(((lo * scale) % 65536 + hi / inverse) % 65536,
                ((hi * scale) % 65536 + lo / inverse) % 65536)
}

func btHexDigit(value) {
    let digits = "0123456789abcdef"
    emit substring(digits, value, value + 1)
}

func btHexPair(value) {
    let high = btPairHi(value)
    let low = btPairLo(value)
    let divisor = 4096
    let out = sbNew()
    let i = 0
    while i < 4 {
        let digit = (high / divisor) % 16
        out = sbAppend(out, btHexDigit(digit))
        divisor = divisor / 16
        i += 1
    }
    divisor = 4096
    i = 0
    while i < 4 {
        let digit = (low / divisor) % 16
        out = sbAppend(out, btHexDigit(digit))
        divisor = divisor / 16
        i += 1
    }
    emit sbToString(out)
}

func btSha1Text(data) {
    let length = len(data)
    let total = ((length + 9 + 63) / 64) * 64
    let message = bufNew(total)
    let i = 0
    while i < length {
        bufSetByte(message, i, charCode(data[i]))
        i += 1
    }
    bufSetByte(message, length, 128)
    let bits = length * 8
    let bitOffset = total - 8
    i = 0
    while i < 8 {
        if i < 4 { bufSetByte(message, bitOffset + i, 0) }
        else {
            let divisor = 1
            let j = 0
            let shift = 24 - (i - 4) * 8
            while j < shift { divisor *= 2  j += 1 }
            bufSetByte(message, bitOffset + i, (bits / divisor) % 256)
        }
        i += 1
    }

    let h0 = btPair(26437, 8961)
    let h1 = btPair(61389, 43913)
    let h2 = btPair(39098, 56574)
    let h3 = btPair(4146, 21622)
    let h4 = btPair(50130, 57840)
    let block = 0
    while block < total {
        let words = structNew()
        i = 0
        while i < 16 {
            let off = block + i * 4
            let word = btPair(bufGetByte(message, off) * 256 + bufGetByte(message, off + 1),
                              bufGetByte(message, off + 2) * 256 + bufGetByte(message, off + 3))
            words = setField(words, "w" + toStr(i), word)
            i += 1
        }
        while i < 80 {
            let mixed = btPairXor(btPairXor(getField(words, "w" + toStr(i - 3)), getField(words, "w" + toStr(i - 8))),
                                  btPairXor(getField(words, "w" + toStr(i - 14)), getField(words, "w" + toStr(i - 16))))
            words = setField(words, "w" + toStr(i), btPairRol(mixed, 1))
            i += 1
        }
        let a = h0
        let b = h1
        let c = h2
        let d = h3
        let e = h4
        i = 0
        while i < 80 {
            let f = btPair(0, 0)
            let constant = btPair(0, 0)
            if i < 20 {
                f = btPairOr(btPairAnd(b, c), btPairAnd(btPairNot(b), d))
                constant = btPair(23170, 31129)
            } else if i < 40 {
                f = btPairXor(btPairXor(b, c), d)
                constant = btPair(28377, 60321)
            } else if i < 60 {
                f = btPairOr(btPairOr(btPairAnd(b, c), btPairAnd(b, d)), btPairAnd(c, d))
                constant = btPair(36635, 48348)
            } else {
                f = btPairXor(btPairXor(b, c), d)
                constant = btPair(51810, 49622)
            }
            let temp = btPairAdd(btPairAdd(btPairAdd(btPairAdd(btPairRol(a, 5), f), e), constant), getField(words, "w" + toStr(i)))
            e = d
            d = c
            c = btPairRol(b, 30)
            b = a
            a = temp
            i += 1
        }
        h0 = btPairAdd(h0, a)
        h1 = btPairAdd(h1, b)
        h2 = btPairAdd(h2, c)
        h3 = btPairAdd(h3, d)
        h4 = btPairAdd(h4, e)
        block += 64
    }
    emit btHexPair(h0) + btHexPair(h1) + btHexPair(h2) + btHexPair(h3) + btHexPair(h4)
}

func btHexValue(value) {
    if value >= "0" && value <= "9" { emit charCode(value) - 48 }
    if value >= "a" && value <= "f" { emit charCode(value) - 87 }
    if value >= "A" && value <= "F" { emit charCode(value) - 55 }
    emit -1
}

func btHexByte(value) {
    let high = btHexValue(substring(value, 0, 1))
    let low = btHexValue(substring(value, 1, 2))
    if high < 0 || low < 0 { emit -1 }
    emit high * 16 + low
}

func btInfoHashBytes(hexHash) {
    let output = bufNew(20)
    let i = 0
    while i < 20 {
        bufSetByte(output, i, btHexByte(substring(hexHash, i * 2, i * 2 + 2)))
        i += 1
    }
    emit output
}

func btPercentInfoHash(hexHash) {
    if len(hexHash) != 40 { emit "" }
    let out = sbNew()
    let i = 0
    while i + 1 < len(hexHash) {
        out = sbAppend(out, "%")
        out = sbAppend(out, toUpper(substring(hexHash, i, i + 2)))
        i += 2
    }
    emit sbToString(out)
}

func btPeerId() { emit "-OR0200-KRYPTON00001" }

func btPeerIdBuffer(peerId) {
    let output = bufNew(20)
    let i = 0
    while i < 20 {
        let code = 45
        if i < len(peerId) { code = charCode(peerId[i]) }
        bufSetByte(output, i, code)
        i += 1
    }
    emit output
}

func btHandshake(infoHash, peerId) {
    let output = bufNew(68)
    bufSetByte(output, 0, 19)
    let protocol = "BitTorrent protocol"
    let i = 0
    while i < 19 { bufSetByte(output, i + 1, charCode(protocol[i]))  i += 1 }
    i = 0
    while i < 8 { bufSetByte(output, i + 20, 0)  i += 1 }
    let hash = btInfoHashBytes(infoHash)
    i = 0
    while i < 20 { bufSetByte(output, i + 28, bufGetByte(hash, i))  i += 1 }
    let peer = btPeerIdBuffer(peerId)
    i = 0
    while i < 20 { bufSetByte(output, i + 48, bufGetByte(peer, i))  i += 1 }
    emit output
}

func btInterested() {
    let output = bufNew(5)
    bufSetByte(output, 3, 1)
    bufSetByte(output, 4, 2)
    emit output
}

func btPutU32BE(output, offset, value) {
    let high = value / 16777216
    let rest = value - high * 16777216
    bufSetByte(output, offset, high % 256)
    high = rest / 65536
    rest = rest - high * 65536
    bufSetByte(output, offset + 1, high % 256)
    high = rest / 256
    bufSetByte(output, offset + 2, high % 256)
    bufSetByte(output, offset + 3, rest - high * 256)
}

func btMessageFrame(messageId, payload) {
    let payloadLength = len(payload)
    let output = bufNew(payloadLength + 5)
    btPutU32BE(output, 0, payloadLength + 1)
    bufSetByte(output, 4, messageId)
    let i = 0
    while i < payloadLength {
        bufSetByte(output, i + 5, charCode(payload[i]))
        i += 1
    }
    emit output
}

func btExtendedHandshake() {
    let dict = "d1:md11:ut_metadatai1eee"
    let output = bufNew(len(dict) + 6)
    btPutU32BE(output, 0, len(dict) + 2)
    bufSetByte(output, 4, 20)
    bufSetByte(output, 5, 0)
    let i = 0
    while i < len(dict) {
        bufSetByte(output, i + 6, charCode(dict[i]))
        i += 1
    }
    emit output
}

func btMetadataRequest(piece) {
    let dict = "d8:msg_typei0e5:piecei" + toStr(piece) + "ee"
    let output = bufNew(len(dict) + 6)
    btPutU32BE(output, 0, len(dict) + 2)
    bufSetByte(output, 4, 20)
    bufSetByte(output, 5, 1)
    let i = 0
    while i < len(dict) {
        bufSetByte(output, i + 6, charCode(dict[i]))
        i += 1
    }
    emit output
}

func btPieceRequest(piece, begin, blockLength) {
    let output = bufNew(17)
    btPutU32BE(output, 0, 13)
    bufSetByte(output, 4, 6)
    btPutU32BE(output, 5, piece)
    btPutU32BE(output, 9, begin)
    btPutU32BE(output, 13, blockLength)
    emit output
}

func btU32BE(buffer, offset) {
    emit bufGetByte(buffer, offset) * 16777216 +
        bufGetByte(buffer, offset + 1) * 65536 +
        bufGetByte(buffer, offset + 2) * 256 +
        bufGetByte(buffer, offset + 3)
}

func btPeerMessageLength(buffer) {
    emit btU32BE(buffer, 0)
}

func btPeerMessageId(buffer) {
    if btPeerMessageLength(buffer) < 1 { emit -1 }
    emit bufGetByte(buffer, 4)
}

func btMetadataMessageType(buffer, length) {
    let key = btFindBytes(buffer, length, "8:msg_typei")
    if key < 0 { emit -1 }
    emit bufGetByte(buffer, key + 11) - 48
}

func btMetadataPieceIndex(buffer, length) {
    let key = btFindBytes(buffer, length, "5:piecei")
    if key < 0 { emit -1 }
    emit btDecimalAt(buffer, key + 8, length)
}

func btMetadataTotalSize(buffer, length) {
    let key = btFindBytes(buffer, length, "10:total_sizei")
    if key < 0 { emit -1 }
    emit btDecimalAt(buffer, key + 14, length)
}

func btUrlHost(url) {
    let scheme = indexOf(url, "://")
    if scheme < 0 { emit "" }
    let rest = substring(url, scheme + 3, len(url))
    let end = len(rest)
    let i = 0
    while i < len(rest) {
        if rest[i] == "/" || rest[i] == "?" { end = i  i = len(rest) }
        else { i += 1 }
    }
    let host = substring(rest, 0, end)
    let colon = indexOf(host, ":")
    if colon >= 0 { emit substring(host, 0, colon) }
    emit host
}

func btUrlPort(url) {
    let host = btUrlHost(url)
    let scheme = indexOf(url, "://")
    let rest = substring(url, scheme + 3, len(url))
    let end = indexOf(rest, "/")
    if end < 0 { end = len(rest) }
    let authority = substring(rest, 0, end)
    let colon = indexOf(authority, ":")
    if colon >= 0 { emit toInt(substring(authority, colon + 1, len(authority))) }
    if startsWith(lower(url), "https://") { emit 443 }
    emit 80
}

func btUrlPath(url) {
    let scheme = indexOf(url, "://")
    if scheme < 0 { emit "/" }
    let rest = substring(url, scheme + 3, len(url))
    let slash = indexOf(rest, "/")
    if slash < 0 { emit "/" }
    emit substring(rest, slash, len(rest))
}

func btOctet(ip, index) {
    let start = 0
    let field = 0
    while field < index {
        let rest = substring(ip, start, len(ip))
        let dot = indexOf(rest, ".")
        if dot < 0 { emit 0 }
        start = start + dot + 1
        field += 1
    }
    let rest = substring(ip, start, len(ip))
    let dot = indexOf(rest, ".")
    if dot >= 0 { emit toInt(substring(rest, 0, dot)) }
    emit toInt(rest)
}

func btTrackerRequest(tracker, infoHash, peerId, port) {
    if startsWith(lower(tracker), "https://") { emit "" }
    let host = btUrlHost(tracker)
    let path = btUrlPath(tracker)
    let query = "?info_hash=" + btPercentInfoHash(infoHash) +
        "&peer_id=" + urlEncode(peerId) +
        "&port=" + toStr(port) +
        "&uploaded=0&downloaded=0&left=0&compact=1&event=started"
    emit "GET " + path + query + " HTTP/1.0\r\nHost: " + host +
        "\r\nUser-Agent: Orbit-Krypton/0.2\r\nConnection: close\r\n\r\n"
}

func btFindBytes(buffer, length, needle) {
    let limit = length - len(needle)
    let i = 0
    while i <= limit {
        let equal = 1
        let j = 0
        while j < len(needle) {
            if bufGetByte(buffer, i + j) != charCode(needle[j]) { equal = 0 }
            j += 1
        }
        if equal == 1 { emit i }
        i += 1
    }
    emit -1
}

func btBodyOffset(buffer, length) {
    let marker = btFindBytes(buffer, length, "\r\n\r\n")
    if marker < 0 { emit 0 }
    emit marker + 4
}

func btDecimalAt(buffer, offset, length) {
    let value = 0
    let i = offset
    while i < length {
        let c = bufGetByte(buffer, i)
        if c < 48 || c > 57 { emit value }
        value = value * 10 + c - 48
        i += 1
    }
    emit value
}

func btCompactPeers(buffer, length) {
    let key = btFindBytes(buffer, length, "5:peers")
    if key < 0 { emit "" }
    let lengthStart = key + 7
    let peerLength = btDecimalAt(buffer, lengthStart, length)
    let digits = 0
    let p = lengthStart
    while bufGetByte(buffer, p + digits) != 58 { digits += 1 }
    let start = p + digits + 1
    let out = sbNew()
    let count = peerLength / 6
    let i = 0
    while i < count {
        let off = start + i * 6
        let ip = toStr(bufGetByte(buffer, off)) + "." +
            toStr(bufGetByte(buffer, off + 1)) + "." +
            toStr(bufGetByte(buffer, off + 2)) + "." +
            toStr(bufGetByte(buffer, off + 3))
        let port = bufGetByte(buffer, off + 4) * 256 + bufGetByte(buffer, off + 5)
        if i > 0 { out = sbAppend(out, ",") }
        out = sbAppend(out, ip + ":" + toStr(port))
        i += 1
    }
    emit sbToString(out)
}

func btResolve(host) {
    let first = host
    if indexOf(host, ".") >= 0 {
        let allDigits = 1
        let i = 0
        while i < len(host) {
            let c = charCode(host[i])
            if (c < 48 || c > 57) && c != 46 { allDigits = 0 }
            i += 1
        }
        if allDigits == 1 { emit host }
    }
    emit trim(exec("getent ahostsv4 '" + host + "' 2>/dev/null | awk 'NR==1{print $1}'"))
}

func btTrackerAnnounce(tracker, infoHash, peerId, port) {
    let host = btUrlHost(tracker)
    let ip = btResolve(host)
    if ip == "" { emit "" }
    let fd = sockMake()
    if fd < 0 { emit "" }
    let targetPort = btUrlPort(tracker)
    let hi = targetPort / 256
    let lo = targetPort - hi * 256
    if sockConnect(fd, btOctet(ip, 0), btOctet(ip, 1), btOctet(ip, 2), btOctet(ip, 3), hi, lo) < 0 {
        sockClose(fd)
        emit ""
    }
    let request = btTrackerRequest(tracker, infoHash, peerId, port)
    sockSend(fd, request, len(request))
    let payload = bufNew(131072)
    let chunk = bufNew(16384)
    let total = 0
    let reading = 1
    while reading == 1 && total < 131072 {
        let got = sockRecv(fd, chunk, 16384)
        if got <= 0 { reading = 0 }
        else {
            let i = 0
            while i < got { bufSetByte(payload, total + i, bufGetByte(chunk, i))  i += 1 }
            total += got
            if got < 16384 { reading = 0 }
        }
    }
    sockClose(fd)
    if total == 0 { emit "" }
    emit btCompactPeers(payload, total)
}

func btPeerConnect(peer, infoHash, peerId) {
    let colon = indexOf(peer, ":")
    if colon < 0 { emit -1 }
    let host = substring(peer, 0, colon)
    let port = toInt(substring(peer, colon + 1, len(peer)))
    let ip = btResolve(host)
    if ip == "" { emit -1 }
    let fd = sockMake()
    if fd < 0 { emit -1 }
    let hi = port / 256
    let lo = port - hi * 256
    if sockConnect(fd, btOctet(ip, 0), btOctet(ip, 1), btOctet(ip, 2), btOctet(ip, 3), hi, lo) < 0 {
        sockClose(fd)
        emit -1
    }
    let hello = btHandshake(infoHash, peerId)
    if sockSend(fd, hello, 68) != 68 { sockClose(fd)  emit -1 }
    let reply = bufNew(68)
    if sockRecv(fd, reply, 68) != 68 { sockClose(fd)  emit -1 }
    let interested = btInterested()
    sockSend(fd, interested, 5)
    emit fd
}

func btPeerCount(peers) {
    if peers == "" { emit 0 }
    let total = 1
    let i = 0
    while i < len(peers) {
        if peers[i] == "," { total += 1 }
        i += 1
    }
    emit total
}

func btEngineNew() {
    let engine = structNew()
    engine = setField(engine, "phase", "idle")
    engine = setField(engine, "tracker", "")
    engine = setField(engine, "peers", "")
    engine = setField(engine, "peerCount", 0)
    engine = setField(engine, "downloaded", 0)
    engine = setField(engine, "uploaded", 0)
    engine = setField(engine, "socket", -1)
    emit engine
}

func btEngineStart(engine, source) {
    if !startsWith(lower(source), "magnet:") {
        emit setField(engine, "phase", "descriptor-needed")
    }
    let infoHash = magnetValue(source, "xt=")
    if infoHash == "" { emit setField(engine, "phase", "missing-info-hash") }
    let tracker = magnetValue(source, "tr=")
    if tracker == "" { emit setField(engine, "phase", "tracker-needed") }
    engine = setField(engine, "phase", "announcing")
    engine = setField(engine, "tracker", tracker)
    let peers = btTrackerAnnounce(tracker, magnetHash(source), btPeerId(), 47618)
    engine = setField(engine, "peers", peers)
    engine = setField(engine, "peerCount", btPeerCount(peers))
    if peers == "" { engine = setField(engine, "phase", "announce-failed") }
    else { engine = setField(engine, "phase", "peers-found") }
    emit engine
}

func btTransferSmoke() {
    let digest = btSha1Text("abc")
    if digest != "a9993e364706816aba3e25717850c26c9cd0d89d" { emit 0 }
    let infoHash = "00112233445566778899aabbccddeeff00112233"
    let escaped = btPercentInfoHash(infoHash)
    if escaped != "%00%11%22%33%44%55%66%77%88%99%AA%BB%CC%DD%EE%FF%00%11%22%33" { emit 0 }
    let request = btTrackerRequest("http://127.0.0.1:8080/announce", infoHash, btPeerId(), 47618)
    if !contains(request, "GET /announce?") || !contains(request, "compact=1") { emit 0 }
    let handshake = btHandshake(infoHash, btPeerId())
    if bufGetByte(handshake, 0) != 19 || bufGetByte(handshake, 1) != 66 || bufGetByte(handshake, 28) != 0 { emit 0 }
    let extensionDict = "d1:md11:ut_metadatai1eee"
    let extension = btExtendedHandshake()
    if btPeerMessageLength(extension) != len(extensionDict) + 2 || btPeerMessageId(extension) != 20 || bufGetByte(extension, 5) != 0 { emit 0 }
    let metadataDict = "d8:msg_typei0e5:piecei3ee"
    let metadata = btMetadataRequest(3)
    let metadataLength = len(metadataDict) + 6
    if btPeerMessageId(metadata) != 20 || bufGetByte(metadata, 5) != 1 || btMetadataMessageType(metadata, metadataLength) != 0 || btMetadataPieceIndex(metadata, metadataLength) != 3 { emit 0 }
    let piece = btPieceRequest(7, 16384, 16384)
    if btPeerMessageLength(piece) != 13 || btPeerMessageId(piece) != 6 || btU32BE(piece, 5) != 7 || btU32BE(piece, 9) != 16384 || btU32BE(piece, 13) != 16384 { emit 0 }
    let response = bufNew(32)
    let prefix = "d5:peers6:"
    let i = 0
    while i < len(prefix) { bufSetByte(response, i, charCode(prefix[i]))  i += 1 }
    bufSetByte(response, 10, 127)
    bufSetByte(response, 11, 0)
    bufSetByte(response, 12, 0)
    bufSetByte(response, 13, 1)
    bufSetByte(response, 14, 26)
    bufSetByte(response, 15, 226)
    let peers = btCompactPeers(response, 16)
    if peers != "127.0.0.1:6882" { emit 0 }
    if btPeerCount(peers) != 1 || btPeerCount("127.0.0.1:1,127.0.0.1:2") != 2 || btPeerCount("") != 0 { emit 0 }
    emit 1
}
