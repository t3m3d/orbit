module orbit_magnet

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"

// Magnet links.
// Magnet: [0 infoHash bytes, 1 name, 2 trackers vec, 3 peers vec, 4 size wide]

func magnetInfoHash(m) { emit recGet(m, 0) }
func magnetInfoHashHex(m) { emit binHex(recGet(m, 0)) }
func magnetName(m) { emit recGet(m, 1) }
func magnetTrackers(m) { emit recGet(m, 2) }
func magnetPeers(m) { emit recGet(m, 3) }
func magnetSize(m) { emit recGet(m, 4) }

func isMagnet(s) { emit textStartsFold(textTrim(s), "magnet:?") }

// Percent-decodes into bytes. Returns 0 on a malformed escape.
func urlDecodeBytes(s, plusIsSpace) {
    let n = len(s)
    let out = binNew(n)
    let i = 0
    while i < n {
        let c = textAt(s, i)
        if c == 37 {
            if i + 2 >= n { emit 0 }
            let hi = hexValue(textAt(s, i + 1))
            let lo = hexValue(textAt(s, i + 2))
            if hi < 0 || lo < 0 { emit 0 }
            binAppend(out, hi * 16 + lo)
            i += 3
            continue
        }
        if c == 43 && plusIsSpace { c = 32 }
        binAppend(out, c)
        i += 1
    }
    emit out
}

func urlDecode(s) {
    let b = urlDecodeBytes(s, 1)
    if b == 0 || binHasNul(b) { emit "" }
    emit binText(b)
}

func urlUnreserved(c) {
    emit isDigitByte(c) || isAlphaByte(c) || c == 45 || c == 46 || c == 95 || c == 126
}

func urlEncodeBytes(b) {
    let n = binLen(b)
    let out = binNew(n * 3)
    let i = 0
    while i < n {
        let c = binAt(b, i)
        if urlUnreserved(c) {
            binAppend(out, c)
        } else {
            binAppend(out, 37)
            binAppend(out, asciiUpper(hexDigit(shr(c, 4))))
            binAppend(out, asciiUpper(hexDigit(bitAnd(c, 15))))
        }
        i += 1
    }
    emit binText(out)
}

func urlEncode(s) { emit urlEncodeBytes(binFromText(s)) }

// Accepts a 40-digit hex or 32-character base32 info hash.
func infoHashParse(s) {
    let n = len(s)
    if n == 40 { emit binFromHex(s) }
    if n == 32 { emit binFromBase32(s) }
    emit 0
}

func magnetParse(input) {
    let s = textTrim(input)
    if len(s) > magnetMaxLength() { emit errResult("magnet: link too long") }
    if !textStartsFold(s, "magnet:?") { emit errResult("magnet: not a magnet link") }
    let query = textSlice(s, 8, len(s))
    let hash = textFindByte(query, 35, 0)
    if hash >= 0 { query = textSlice(query, 0, hash) }
    let parts = textSplit(query, 38)
    let infoHash = 0
    let name = ""
    let trackers = vecNew()
    let peers = vecNew()
    let size = wideZero()
    let sawV2 = 0
    let i = 0
    while i < vecLen(parts) {
        let part = vecAt(parts, i)
        i += 1
        let eq = textFindByte(part, 61, 0)
        if eq <= 0 { continue }
        let key = textLower(urlDecode(textSlice(part, 0, eq)))
        let rawValue = textSlice(part, eq + 1, len(part))
        let decoded = urlDecodeBytes(rawValue, 1)
        if decoded == 0 { emit errResult("magnet: bad escape") }
        if binHasNul(decoded) { emit errResult("magnet: NUL in value") }
        let value = binText(decoded)
        if textEqual(key, "xt") || textStarts(key, "xt.") {
            if textStartsFold(value, "urn:btih:") {
                let h = infoHashParse(textSlice(value, 9, len(value)))
                if h == 0 { emit errResult("magnet: bad info hash") }
                if infoHash != 0 && !binEqual(infoHash, h) { emit errResult("magnet: conflicting info hashes") }
                infoHash = h
            } else if textStartsFold(value, "urn:btmh:") {
                sawV2 = 1
            }
        } else if textEqual(key, "dn") {
            name = value
        } else if textEqual(key, "tr") || textStarts(key, "tr.") {
            if trackerUrlSupported(value) && len(value) <= 2048 && vecLen(trackers) < torrentMaxTrackers() && !vecContainsText(trackers, value) {
                vecPush(trackers, value)
            }
        } else if textEqual(key, "x.pe") {
            if !textEmpty(value) && len(value) <= 255 && !vecContainsText(peers, value) { vecPush(peers, value) }
        } else if textEqual(key, "xl") {
            let p = wideParse(value)
            if parseOk(p) && !wideIsNeg(parseValue(p)) { size = parseValue(p) }
        }
    }
    if infoHash == 0 {
        if sawV2 { emit errResult("magnet: v2-only magnets are not supported") }
        emit errResult("magnet: missing info hash")
    }
    let m = recNew(5)
    recSet(m, 0, infoHash)
    recSet(m, 1, name)
    recSet(m, 2, trackers)
    recSet(m, 3, peers)
    recSet(m, 4, size)
    emit okResult(m)
}

func magnetMaxLength() { emit 16384 }

func magnetAppend(out, key, value) {
    let enc = urlEncode(value)
    if binLen(out) + len(key) + len(enc) > magnetMaxLength() { emit out }
    binAppendText(out, key)
    emit binAppendText(out, enc)
}

// Builds a link that magnetParse accepts. A name or trackers that would push
// it past magnetMaxLength are left out.
func magnetBuild(infoHash, name, trackers) {
    let out = binFromText("magnet:?xt=urn:btih:")
    binAppendText(out, binHex(infoHash))
    if !textEmpty(name) { magnetAppend(out, "&dn=", name) }
    let i = 0
    while i < vecLen(trackers) {
        magnetAppend(out, "&tr=", vecAt(trackers, i))
        i += 1
    }
    emit binText(out)
}

func torrentMagnet(t) {
    emit magnetBuild(torrentInfoHash(t), torrentName(t), torrentTrackers(t))
}
