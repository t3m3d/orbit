module orbit_pieces

// Pure-Krypton bencode spans. A span keeps the original byte buffer intact,
// which is required for the exact SHA-1 info dictionary hash.
func btSpan(start, end) {
    let span = structNew()
    span = setField(span, "start", start)
    span = setField(span, "end", end)
    span = setField(span, "length", end - start)
    emit span
}

func btSpanStart(span) { emit getField(span, "start") }
func btSpanEnd(span) { emit getField(span, "end") }
func btSpanLength(span) { emit getField(span, "length") }

func btBencodeStringSpan(buffer, pos, limit) {
    let i = pos
    let digits = 0
    while i < limit && bufGetByte(buffer, i) >= 48 && bufGetByte(buffer, i) <= 57 {
        digits = digits + 1
        i = i + 1
    }
    if digits == 0 || i >= limit || bufGetByte(buffer, i) != 58 { emit 0 }
    let size = 0
    let j = pos
    while j < pos + digits {
        size = size * 10 + bufGetByte(buffer, j) - 48
        j = j + 1
    }
    let start = i + 1
    let end = start + size
    if end > limit { emit 0 }
    emit btSpan(start, end)
}

func btBencodeSkip(buffer, pos, limit) {
    if pos < 0 || pos >= limit { emit -1 }
    let first = bufGetByte(buffer, pos)
    if first == 105 { // integer: i<number>e
        let i = pos + 1
        while i < limit {
            if bufGetByte(buffer, i) == 101 { emit i + 1 }
            i = i + 1
        }
        emit -1
    }
    if first == 108 || first == 100 { // list or dictionary
        let i = pos + 1
        while i < limit && bufGetByte(buffer, i) != 101 {
            let next = i
            if first == 100 {
                let key = btBencodeStringSpan(buffer, i, limit)
                if key == 0 { emit -1 }
                next = btSpanEnd(key)
            }
            next = btBencodeSkip(buffer, next, limit)
            if next < 0 { emit -1 }
            i = next
        }
        if i < limit { emit i + 1 }
        emit -1
    }
    if first >= 48 && first <= 57 {
        let span = btBencodeStringSpan(buffer, pos, limit)
        if span == 0 { emit -1 }
        emit btSpanEnd(span)
    }
    emit -1
}

func btBencodeText(buffer, span) {
    let out = ""
    let i = btSpanStart(span)
    let end = btSpanEnd(span)
    while i < end {
        out = out + fromCharCode(bufGetByte(buffer, i))
        i = i + 1
    }
    emit out
}

func btBencodeKeyEquals(buffer, span, key) {
    if btSpanLength(span) != len(key) { emit 0 }
    let i = 0
    while i < len(key) {
        if bufGetByte(buffer, btSpanStart(span) + i) != charCode(key[i]) { emit 0 }
        i = i + 1
    }
    emit 1
}

func btBencodeFindInDict(buffer, dictStart, limit, wanted) {
    if bufGetByte(buffer, dictStart) != 100 { emit 0 }
    let i = dictStart + 1
    while i < limit && bufGetByte(buffer, i) != 101 {
        let key = btBencodeStringSpan(buffer, i, limit)
        if key == 0 { emit 0 }
        let valueStart = btSpanEnd(key)
        let valueEnd = btBencodeSkip(buffer, valueStart, limit)
        if valueEnd < 0 { emit 0 }
        if btBencodeKeyEquals(buffer, key, wanted) { emit btSpan(valueStart, valueEnd) }
        i = valueEnd
    }
    emit 0
}

func btBencodeInt(buffer, span) {
    let i = btSpanStart(span)
    let end = btSpanEnd(span)
    if bufGetByte(buffer, i) != 105 { emit 0 }
    let pos = i + 1
    let negative = bufGetByte(buffer, pos) == 45
    let first = pos + negative
    let value = 0
    let j = first
    while j < end && bufGetByte(buffer, j) >= 48 && bufGetByte(buffer, j) <= 57 {
        value = value * 10 + bufGetByte(buffer, j) - 48
        j = j + 1
    }
    if negative { emit 0 - value }
    emit value
}

func btBencodeSumLengths(buffer, pos, limit) {
    if pos < 0 || pos >= limit { emit 0 }
    let first = bufGetByte(buffer, pos)
    if first == 105 || (first >= 48 && first <= 57) { emit 0 }
    let total = 0
    if first == 108 { // list
        let i = pos + 1
        while i < limit && bufGetByte(buffer, i) != 101 {
            total = total + btBencodeSumLengths(buffer, i, limit)
            i = btBencodeSkip(buffer, i, limit)
        }
        emit total
    }
    if first == 100 { // dictionary
        let i = pos + 1
        while i < limit && bufGetByte(buffer, i) != 101 {
            let key = btBencodeStringSpan(buffer, i, limit)
            if key == 0 { emit total }
            let valueStart = btSpanEnd(key)
            let valueEnd = btBencodeSkip(buffer, valueStart, limit)
            if btBencodeKeyEquals(buffer, key, "length") {
                let value = btSpan(valueStart, valueEnd)
                total = total + btBencodeInt(buffer, value)
            } else {
                total = total + btBencodeSumLengths(buffer, valueStart, limit)
            }
            i = valueEnd
        }
    }
    emit total
}

func btMetadataExtensionId(buffer, length) {
    let key = btFindBytes(buffer, length, "11:ut_metadatai")
    if key < 0 { emit -1 }
    emit btDecimalAt(buffer, key + 15, length)
}

func btMetadataRequestWithId(piece, extensionId) {
    let dict = "d8:msg_typei0e5:piecei" + toStr(piece) + "ee"
    let output = bufNew(len(dict) + 6)
    btPutU32BE(output, 0, len(dict) + 2)
    bufSetByte(output, 4, 20)
    bufSetByte(output, 5, extensionId)
    let i = 0
    while i < len(dict) {
        bufSetByte(output, i + 6, charCode(dict[i]))
        i = i + 1
    }
    emit output
}

func btRecvExact(fd, buffer, offset, wanted) {
    let got = 0
    while got < wanted {
        let chunk = bufNew(wanted - got)
        let n = sockRecv(fd, chunk, wanted - got)
        if n <= 0 { emit 0 }
        let i = 0
        while i < n { bufSetByte(buffer, offset + got + i, bufGetByte(chunk, i))  i = i + 1 }
        got = got + n
    }
    emit 1
}

func btRecvFrame(fd) {
    let header = bufNew(4)
    if btRecvExact(fd, header, 0, 4) != 1 { emit 0 }
    let payloadLength = btU32BE(header, 0)
    if payloadLength > 1048576 { emit 0 }
    let frame = bufNew(payloadLength + 4)
    let i = 0
    while i < 4 { bufSetByte(frame, i, bufGetByte(header, i))  i = i + 1 }
    if payloadLength > 0 && btRecvExact(fd, frame, 4, payloadLength) != 1 { emit 0 }
    emit frame
}

func btMetadataState(infoHash) {
    let state = structNew()
    state = setField(state, "targetHash", infoHash)
    state = setField(state, "totalSize", 0)
    state = setField(state, "pieceCount", 0)
    state = setField(state, "data", 0)
    state = setField(state, "seen", 0)
    state = setField(state, "complete", 0)
    state = setField(state, "valid", 0)
    emit state
}

func btMetadataBegin(state, totalSize) {
    if totalSize <= 0 || totalSize > 67108864 { emit state }
    let count = (totalSize + 16383) / 16384
    state = setField(state, "totalSize", totalSize)
    state = setField(state, "pieceCount", count)
    state = setField(state, "data", bufNew(totalSize))
    state = setField(state, "seen", bufNew(count))
    let i = 0
    while i < count { bufSetByte(getField(state, "seen"), i, 0)  i = i + 1 }
    emit state
}

func btMetadataAccept(state, frame, length) {
    if length < 7 || bufGetByte(frame, 4) != 20 { emit state }
    let headerEnd = btBencodeSkip(frame, 6, length)
    if headerEnd < 0 { emit state }
    let msgType = btMetadataMessageType(frame, length)
    let piece = btMetadataPieceIndex(frame, length)
    if msgType != 1 || piece < 0 { emit state }
    let totalSize = btMetadataTotalSize(frame, length)
    if getField(state, "totalSize") == 0 && totalSize > 0 { state = btMetadataBegin(state, totalSize) }
    let count = getField(state, "pieceCount")
    if piece >= count { emit state }
    let dataStart = headerEnd
    let bytes = length - dataStart
    let maxBytes = getField(state, "totalSize") - piece * 16384
    if bytes > maxBytes { bytes = maxBytes }
    let destination = piece * 16384
    let data = getField(state, "data")
    let i = 0
    while i < bytes { bufSetByte(data, destination + i, bufGetByte(frame, dataStart + i))  i = i + 1 }
    bufSetByte(getField(state, "seen"), piece, 1)
    let complete = 1
    i = 0
    while i < count {
        if bufGetByte(getField(state, "seen"), i) == 0 { complete = 0 }
        i = i + 1
    }
    state = setField(state, "complete", complete)
    if complete == 1 {
        let actual = btSha1BufferHex(data, 0, getField(state, "totalSize"))
        if actual == getField(state, "targetHash") { state = setField(state, "valid", 1) }
    }
    emit state
}

func btMetadataReady(state) { emit getField(state, "complete") }
func btMetadataValid(state) { emit getField(state, "valid") }
func btMetadataData(state) { emit getField(state, "data") }

func btPeerFetchMetadata(fd, infoHash) {
    let extension = btExtendedHandshake()
    let extensionLength = len("d1:md11:ut_metadatai1eee") + 6
    if sockSend(fd, extension, extensionLength) != extensionLength { emit 0 }
    let state = btMetadataState(toLower(infoHash))
    let extensionId = 1
    let rounds = 0
    while rounds < 128 && btMetadataReady(state) != 1 {
        let frame = btRecvFrame(fd)
        if frame == 0 { emit 0 }
        let frameLength = btU32BE(frame, 0) + 4
        if btPeerMessageId(frame) == 20 {
            let remoteId = bufGetByte(frame, 5)
            if remoteId == 0 {
                let assigned = btMetadataExtensionId(frame, frameLength)
                if assigned > 0 { extensionId = assigned  sockSend(fd, btMetadataRequestWithId(0, extensionId), len("d8:msg_typei0e5:piecei0ee") + 6) }
            } else if remoteId == extensionId {
                let piece = btMetadataPieceIndex(frame, frameLength)
                state = btMetadataAccept(state, frame, frameLength)
                if btMetadataReady(state) != 1 && piece >= 0 {
                    let next = piece + 1
                    if next < getField(state, "pieceCount") {
                        let request = btMetadataRequestWithId(next, extensionId)
                        sockSend(fd, request, len("d8:msg_typei0e5:piecei") + len(toStr(next)) + 8)
                    }
                }
            }
        }
        rounds = rounds + 1
    }
    if btMetadataReady(state) == 1 && btMetadataValid(state) == 1 { emit state }
    emit 0
}

func btPeerDownload(fd, state) {
    let rounds = 0
    while rounds < 4096 && btStateComplete(state) != 1 {
        let request = btNextPieceRequest(state)
        if request == 0 { emit state }
        let message = getField(request, "message")
        let messageLength = getField(request, "length") + 17 - 3
        if sockSend(fd, message, 17) != 17 { emit state }
        let frame = btRecvFrame(fd)
        if frame == 0 { emit state }
        let frameLength = btU32BE(frame, 0) + 4
        if btPeerMessageId(frame) == 7 && frameLength >= 13 {
            let piece = btU32BE(frame, 5)
            let begin = btU32BE(frame, 9)
            let bytes = frameLength - 13
            let block = bufNew(bytes)
            let i = 0
            while i < bytes { bufSetByte(block, i, bufGetByte(frame, 13 + i))  i = i + 1 }
            btAcceptPieceBlock(state, piece, begin, block, bytes)
        }
        rounds = rounds + 1
    }
    emit state
}

func btSha1BufferHex(buffer, offset, length) {
    let total = ((length + 9 + 63) / 64) * 64
    let message = bufNew(total)
    let i = 0
    while i < length {
        bufSetByte(message, i, bufGetByte(buffer, offset + i))
        i = i + 1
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
            while j < shift { divisor = divisor * 2  j = j + 1 }
            bufSetByte(message, bitOffset + i, (bits / divisor) % 256)
        }
        i = i + 1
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
            i = i + 1
        }
        while i < 80 {
            let mixed = btPairXor(btPairXor(getField(words, "w" + toStr(i - 3)), getField(words, "w" + toStr(i - 8))),
                                  btPairXor(getField(words, "w" + toStr(i - 14)), getField(words, "w" + toStr(i - 16))))
            words = setField(words, "w" + toStr(i), btPairRol(mixed, 1))
            i = i + 1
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
            i = i + 1
        }
        h0 = btPairAdd(h0, a)
        h1 = btPairAdd(h1, b)
        h2 = btPairAdd(h2, c)
        h3 = btPairAdd(h3, d)
        h4 = btPairAdd(h4, e)
        block = block + 64
    }
    emit btHexPair(h0) + btHexPair(h1) + btHexPair(h2) + btHexPair(h3) + btHexPair(h4)
}

func btTextBuffer(text) {
    let output = bufNew(len(text))
    let i = 0
    while i < len(text) {
        bufSetByte(output, i, charCode(text[i]))
        i = i + 1
    }
    emit output
}

func btBase64Value(value) {
    if value >= "A" && value <= "Z" { emit charCode(value) - 65 }
    if value >= "a" && value <= "z" { emit charCode(value) - 71 }
    if value >= "0" && value <= "9" { emit charCode(value) - 48 + 52 }
    if value == "+" { emit 62 }
    if value == "/" { emit 63 }
    emit -1
}

func btBase64DecodeText(encoded) {
    let length = len(encoded)
    let clean = sbNew()
    let i = 0
    while i < length {
        if encoded[i] != "\n" && encoded[i] != "\r" && encoded[i] != " " && encoded[i] != "\t" { clean = sbAppend(clean, substring(encoded, i, i + 1)) }
        i = i + 1
    }
    let text = sbToString(clean)
    let groups = len(text) / 4
    let padding = 0
    if len(text) > 0 && text[len(text) - 1] == "=" { padding = padding + 1 }
    if len(text) > 1 && text[len(text) - 2] == "=" { padding = padding + 1 }
    let outputLength = groups * 3 - padding
    let output = bufNew(outputLength)
    i = 0
    let out = 0
    while i < groups {
        let a = btBase64Value(text[i * 4])
        let b = btBase64Value(text[i * 4 + 1])
        let c = btBase64Value(text[i * 4 + 2])
        let d = btBase64Value(text[i * 4 + 3])
        if c < 0 { c = 0 }
        if d < 0 { d = 0 }
        let bits = a * 262144 + b * 4096 + c * 64 + d
        if out < outputLength { bufSetByte(output, out, bits / 65536)  out = out + 1 }
        if out < outputLength { bufSetByte(output, out, (bits / 256) % 256)  out = out + 1 }
        if out < outputLength { bufSetByte(output, out, bits % 256)  out = out + 1 }
        i = i + 1
    }
    emit output
}

func btBase64EncodeBuffer(buffer, offset, length) {
    let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    let groups = (length + 2) / 3
    let output = sbNew()
    let i = 0
    while i < groups {
        let base = offset + i * 3
        let remain = length - i * 3
        let a = bufGetByte(buffer, base)
        let b = 0
        let c = 0
        if remain > 1 { b = bufGetByte(buffer, base + 1) }
        if remain > 2 { c = bufGetByte(buffer, base + 2) }
        let first = a / 4
        let second = (a % 4) * 16 + b / 16
        let third = (b % 16) * 4 + c / 64
        let fourth = c % 64
        output = sbAppend(output, substring(alphabet, first, first + 1))
        output = sbAppend(output, substring(alphabet, second, second + 1))
        if remain > 1 { output = sbAppend(output, substring(alphabet, third, third + 1)) }
        else { output = sbAppend(output, "=") }
        if remain > 2 { output = sbAppend(output, substring(alphabet, fourth, fourth + 1)) }
        else { output = sbAppend(output, "=") }
        i = i + 1
    }
    emit sbToString(output)
}

func btShellQuote(value) {
    let out = "'"
    let i = 0
    while i < len(value) {
        let c = substring(value, i, i + 1)
        if c == "'" { out = out + "'\"'\"'" } else { out = out + c }
        i = i + 1
    }
    emit out + "'"
}

func btReadBinary(source) {
    let command = "base64 -w0 -- " + btShellQuote(source) + " 2>/dev/null"
    if startsWith(toLower(source), "http://") || startsWith(toLower(source), "https://") {
        command = "curl -fsSL --max-time 30 " + btShellQuote(source) + " | base64 -w0"
    }
    let encoded = trim(exec(command))
    if encoded == "" { emit 0 }
    let result = structNew()
    let data = btBase64DecodeText(encoded)
    let padding = 0
    if len(encoded) > 0 && encoded[len(encoded) - 1] == "=" { padding = padding + 1 }
    if len(encoded) > 1 && encoded[len(encoded) - 2] == "=" { padding = padding + 1 }
    result = setField(result, "data", data)
    result = setField(result, "length", len(encoded) / 4 * 3 - padding)
    emit result
}

func btLoadDescriptor(source) {
    let raw = btReadBinary(source)
    if raw == 0 { emit 0 }
    let descriptor = btTorrentDescriptor(getField(raw, "data"), getField(raw, "length"))
    if getField(descriptor, "valid") != 1 { emit 0 }
    emit descriptor
}

func btVerifyTorrentFile(path, descriptor) {
    let raw = btReadBinary(path)
    if raw == 0 { emit 0 }
    let data = getField(raw, "data")
    let length = getField(raw, "length")
    if length < getField(descriptor, "totalLength") { emit 0 }
    let i = 0
    while i < getField(descriptor, "pieceCount") {
        let pieceLength = btPieceLengthAt(descriptor, i)
        let piece = bufNew(pieceLength)
        let j = 0
        while j < pieceLength { bufSetByte(piece, j, bufGetByte(data, i * getField(descriptor, "pieceLength") + j))  j = j + 1 }
        if btPieceVerify(descriptor, i, piece, pieceLength) != 1 { emit 0 }
        i = i + 1
    }
    emit 1
}

func btWriteBinary(path, buffer, offset, length) {
    let encoded = btBase64EncodeBuffer(buffer, offset, length)
    let temporary = path + ".orbit-krypton-b64"
    writeFile(temporary, encoded)
    exec("base64 -d -- " + btShellQuote(temporary) + " > " + btShellQuote(path))
    exec("rm -f " + btShellQuote(temporary))
    emit 1
}

func btPersistTransfer(state, path) {
    if btStateComplete(state) != 1 { emit 0 }
    let descriptor = getField(state, "descriptor")
    let parent = path
    let i = len(path) - 1
    while i >= 0 {
        if path[i] == "/" { parent = substring(path, 0, i)  i = -1 }
        else { i = i - 1 }
    }
    if parent != path { exec("mkdir -p " + btShellQuote(parent)) }
    emit btWriteBinary(path, getField(state, "data"), 0, getField(descriptor, "totalLength"))
}

func btSafeFileName(name) {
    let out = ""
    let i = 0
    while i < len(name) {
        let c = name[i]
        if c == "/" || c == "\\" || c == ":" { out = out + "_" }
        else { out = out + c }
        i = i + 1
    }
    if out == "" { emit "orbit-download" }
    emit out
}

func btDownloadPath(descriptor) {
    let home = environ("HOME")
    if home == "" { home = "/tmp" }
    emit home + "/Downloads/" + btSafeFileName(getField(descriptor, "name"))
}

func btTorrentDescriptor(buffer, length) {
    let descriptor = structNew()
    descriptor = setField(descriptor, "valid", 0)
    descriptor = setField(descriptor, "infoStart", 0)
    descriptor = setField(descriptor, "infoEnd", 0)
    descriptor = setField(descriptor, "infoHash", "")
    descriptor = setField(descriptor, "announce", "")
    descriptor = setField(descriptor, "name", "")
    descriptor = setField(descriptor, "pieceLength", 0)
    descriptor = setField(descriptor, "totalLength", 0)
    descriptor = setField(descriptor, "pieceCount", 0)
    descriptor = setField(descriptor, "pieceHashes", 0)
    if bufGetByte(buffer, 0) != 100 { emit descriptor }
    let info = btBencodeFindInDict(buffer, 0, length, "info")
    if info == 0 { emit descriptor }
    let announce = btBencodeFindInDict(buffer, 0, length, "announce")
    if announce != 0 {
        let announceBytes = btBencodeStringSpan(buffer, btSpanStart(announce), length)
        if announceBytes != 0 { descriptor = setField(descriptor, "announce", btBencodeText(buffer, announceBytes)) }
    }
    let infoStart = btSpanStart(info)
    let infoEnd = btSpanEnd(info)
    let infoDict = btBencodeFindInDict(buffer, infoStart, infoEnd, "piece length")
    let pieces = btBencodeFindInDict(buffer, infoStart, infoEnd, "pieces")
    if infoDict == 0 || pieces == 0 { emit descriptor }
    let pieceLength = btBencodeInt(buffer, infoDict)
    let pieceSpan = btBencodeStringSpan(buffer, btSpanStart(pieces), infoEnd)
    if pieceSpan == 0 || pieceLength <= 0 { emit descriptor }
    let totalLength = 0
    let single = btBencodeFindInDict(buffer, infoStart, infoEnd, "length")
    if single != 0 { totalLength = btBencodeInt(buffer, single) }
    else { totalLength = btBencodeSumLengths(buffer, infoStart, infoEnd) }
    let pieceCount = (totalLength + pieceLength - 1) / pieceLength
    let hashBytes = btSpanLength(pieceSpan)
    if hashBytes < pieceCount * 20 { emit descriptor }
    let hashes = bufNew(pieceCount * 20)
    let i = 0
    while i < pieceCount * 20 {
        bufSetByte(hashes, i, bufGetByte(buffer, btSpanStart(pieceSpan) + i))
        i = i + 1
    }
    let nameSpan = btBencodeFindInDict(buffer, infoStart, infoEnd, "name")
    if nameSpan != 0 {
        let nameBytes = btBencodeStringSpan(buffer, btSpanStart(nameSpan), infoEnd)
        if nameBytes != 0 { descriptor = setField(descriptor, "name", btBencodeText(buffer, nameBytes)) }
    }
    descriptor = setField(descriptor, "valid", 1)
    descriptor = setField(descriptor, "infoStart", infoStart)
    descriptor = setField(descriptor, "infoEnd", infoEnd)
    descriptor = setField(descriptor, "infoHash", btSha1BufferHex(buffer, infoStart, infoEnd - infoStart))
    descriptor = setField(descriptor, "name", getField(descriptor, "name"))
    descriptor = setField(descriptor, "pieceLength", pieceLength)
    descriptor = setField(descriptor, "totalLength", totalLength)
    descriptor = setField(descriptor, "pieceCount", pieceCount)
    descriptor = setField(descriptor, "pieceHashes", hashes)
    emit descriptor
}

func btPieceLengthAt(descriptor, piece) {
    let pieceLength = getField(descriptor, "pieceLength")
    let total = getField(descriptor, "totalLength")
    let start = piece * pieceLength
    let remaining = total - start
    if remaining < pieceLength { emit remaining }
    emit pieceLength
}

func btPieceExpected(descriptor, piece) {
    let hashes = getField(descriptor, "pieceHashes")
    let out = bufNew(20)
    let i = 0
    while i < 20 { bufSetByte(out, i, bufGetByte(hashes, piece * 20 + i))  i = i + 1 }
    emit out
}

func btPieceVerify(descriptor, piece, data, length) {
    let expected = btPieceExpected(descriptor, piece)
    let actual = btSha1BufferHex(data, 0, length)
    let expectedHex = ""
    let i = 0
    while i < 20 {
        let high = bufGetByte(expected, i) / 16
        let low = bufGetByte(expected, i) - high * 16
        expectedHex = expectedHex + btHexDigit(high) + btHexDigit(low)
        i = i + 1
    }
    emit actual == expectedHex
}

func btTransferState(descriptor) {
    let state = structNew()
    let count = getField(descriptor, "pieceCount")
    state = setField(state, "descriptor", descriptor)
    state = setField(state, "data", bufNew(getField(descriptor, "totalLength")))
    state = setField(state, "received", bufNew(count * 4))
    state = setField(state, "done", bufNew(count))
    state = setField(state, "cursor", bufNew(8))
    let i = 0
    while i < count { bufSetByte(getField(state, "done"), i, 0)  i = i + 1 }
    emit state
}

func btStateComplete(state) {
    let descriptor = getField(state, "descriptor")
    let i = 0
    while i < getField(descriptor, "pieceCount") {
        if bufGetByte(getField(state, "done"), i) == 0 { emit 0 }
        i = i + 1
    }
    emit 1
}

func btNextPieceRequest(state) {
    let descriptor = getField(state, "descriptor")
    let count = getField(descriptor, "pieceCount")
    let cursor = getField(state, "cursor")
    let piece = bufGetDwordAt(cursor, 0)
    let begin = bufGetDwordAt(cursor, 4)
    while piece < count && bufGetByte(getField(state, "done"), piece) != 0 {
        piece = piece + 1
        begin = 0
    }
    if piece >= count { emit 0 }
    let pieceLength = btPieceLengthAt(descriptor, piece)
    if begin >= pieceLength {
        bufSetDwordAt(cursor, 0, piece + 1)
        bufSetDwordAt(cursor, 4, 0)
        emit btNextPieceRequest(state)
    }
    let block = 16384
    if pieceLength - begin < block { block = pieceLength - begin }
    bufSetDwordAt(cursor, 0, piece)
    bufSetDwordAt(cursor, 4, begin + block)
    let request = structNew()
    request = setField(request, "piece", piece)
    request = setField(request, "begin", begin)
    request = setField(request, "length", block)
    request = setField(request, "message", btPieceRequest(piece, begin, block))
    emit request
}

func btAcceptPieceBlock(state, piece, begin, block, length) {
    let descriptor = getField(state, "descriptor")
    if piece < 0 || piece >= getField(descriptor, "pieceCount") { emit 0 }
    let pieceLength = btPieceLengthAt(descriptor, piece)
    if begin < 0 || begin + length > pieceLength { emit 0 }
    let data = getField(state, "data")
    let destination = piece * getField(descriptor, "pieceLength") + begin
    let i = 0
    while i < length { bufSetByte(data, destination + i, bufGetByte(block, i))  i = i + 1 }
    let received = getField(state, "received")
    let total = bufGetDwordAt(received, piece * 4) + length
    bufSetDwordAt(received, piece * 4, total)
    if total < pieceLength { emit 1 }
    let pieceData = bufNew(pieceLength)
    i = 0
    while i < pieceLength { bufSetByte(pieceData, i, bufGetByte(data, piece * getField(descriptor, "pieceLength") + i))  i = i + 1 }
    if btPieceVerify(descriptor, piece, pieceData, pieceLength) != 1 {
        bufSetDwordAt(received, piece * 4, 0)
        emit 0
    }
    bufSetByte(getField(state, "done"), piece, 1)
    emit 1
}

func btPieceSmoke() {
    let raw = btTextBuffer("abc")
    let decoded = btBase64DecodeText("YWJj")
    if bufGetByte(decoded, 0) != 97 || bufGetByte(decoded, 1) != 98 || bufGetByte(decoded, 2) != 99 { emit 0 }
    let smokePath = "/tmp/orbit-krypton-piece-smoke"
    writeFile(smokePath, "abc")
    let disk = btReadBinary(smokePath)
    exec("rm -f " + btShellQuote(smokePath))
    if disk == 0 || getField(disk, "length") != 3 || bufGetByte(getField(disk, "data"), 2) != 99 { emit 0 }
    if btBase64EncodeBuffer(raw, 0, 3) != "YWJj" { emit 0 }
    let binary = bufNew(3)
    bufSetByte(binary, 0, 0)
    bufSetByte(binary, 1, 255)
    bufSetByte(binary, 2, 1)
    let binaryPath = "/tmp/orbit-krypton-piece-binary"
    btWriteBinary(binaryPath, binary, 0, 3)
    let roundTrip = btReadBinary(binaryPath)
    exec("rm -f " + btShellQuote(binaryPath))
    if roundTrip == 0 || getField(roundTrip, "length") != 3 || bufGetByte(getField(roundTrip, "data"), 0) != 0 || bufGetByte(getField(roundTrip, "data"), 1) != 255 || bufGetByte(getField(roundTrip, "data"), 2) != 1 { emit 0 }
    let hash = btSha1BufferHex(raw, 0, 3)
    if hash != "a9993e364706816aba3e25717850c26c9cd0d89d" { emit 0 }
    let prefix = "d4:infod6:lengthi3e4:name4:test12:piece lengthi16384e6:pieces20:"
    let suffix = "ee"
    let torrent = bufNew(len(prefix) + 20 + len(suffix))
    let i = 0
    while i < len(prefix) { bufSetByte(torrent, i, charCode(prefix[i]))  i = i + 1 }
    let hashBytes = btInfoHashBytes(hash)
    i = 0
    while i < 20 { bufSetByte(torrent, len(prefix) + i, bufGetByte(hashBytes, i))  i = i + 1 }
    i = 0
    while i < len(suffix) { bufSetByte(torrent, len(prefix) + 20 + i, charCode(suffix[i]))  i = i + 1 }
    let descriptor = btTorrentDescriptor(torrent, len(prefix) + 20 + len(suffix))
    if getField(descriptor, "valid") != 1 || getField(descriptor, "pieceCount") != 1 || getField(descriptor, "totalLength") != 3 { emit 0 }
    if btMetadataExtensionId(btExtendedHandshake(), len("d1:md11:ut_metadatai1eee") + 6) != 1 { emit 0 }
    let torrentPath = "/tmp/orbit-krypton-piece-torrent"
    btWriteBinary(torrentPath, torrent, 0, len(prefix) + 20 + len(suffix))
    let loaded = btLoadDescriptor(torrentPath)
    exec("rm -f " + btShellQuote(torrentPath))
    if loaded == 0 || getField(loaded, "infoHash") != getField(descriptor, "infoHash") { emit 0 }
    let state = btTransferState(descriptor)
    let request = btNextPieceRequest(state)
    if request == 0 || getField(request, "piece") != 0 || getField(request, "begin") != 0 || getField(request, "length") != 3 { emit 0 }
    if btAcceptPieceBlock(state, 0, 0, raw, 3) != 1 || btStateComplete(state) != 1 || bufGetByte(getField(state, "done"), 0) != 1 { emit 0 }
    if btNextPieceRequest(state) != 0 { emit 0 }
    let metadataText = "d4:name4:testee"
    let metadataBytes = btTextBuffer(metadataText)
    let metadataHash = btSha1BufferHex(metadataBytes, 0, len(metadataText))
    let metadataDict = "d8:msg_typei1e5:piecei0e10:total_sizei15ee"
    let metadataFrame = bufNew(len(metadataDict) + len(metadataText) + 6)
    btPutU32BE(metadataFrame, 0, len(metadataDict) + len(metadataText) + 2)
    bufSetByte(metadataFrame, 4, 20)
    bufSetByte(metadataFrame, 5, 1)
    let j = 0
    while j < len(metadataDict) { bufSetByte(metadataFrame, 6 + j, charCode(metadataDict[j]))  j = j + 1 }
    j = 0
    while j < len(metadataText) { bufSetByte(metadataFrame, 6 + len(metadataDict) + j, bufGetByte(metadataBytes, j))  j = j + 1 }
    let metadataState = btMetadataState(metadataHash)
    metadataState = btMetadataAccept(metadataState, metadataFrame, len(metadataDict) + len(metadataText) + 6)
    if btMetadataReady(metadataState) != 1 || btMetadataValid(metadataState) != 1 { emit 0 }
    emit 1
}
