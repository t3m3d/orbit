import "../core.k"
import "harness.k"
import "../bencode.k"

func dec(text) { emit benDecode(binFromText(text)) }

func roundTrip(s, text) {
    let r = dec(text)
    if checkOk(s, `decode {text}`, r) {
        checkText(s, `encode {text}`, binText(benEncode(resultValue(r))), text)
    }
    emit 0
}

func reject(s, text, fragment) {
    emit checkErr(s, `reject <{text}>`, dec(text), fragment)
}

just run {
    let s = suiteNew("bencode")
    roundTrip(s, "i0e")
    roundTrip(s, "i42e")
    roundTrip(s, "i-42e")
    roundTrip(s, "i9007199254740991e")
    roundTrip(s, "i-9007199254740991e")
    roundTrip(s, "0:")
    roundTrip(s, "4:spam")
    roundTrip(s, "le")
    roundTrip(s, "l4:spami42ee")
    roundTrip(s, "de")
    roundTrip(s, "d3:bar4:spam3:fooi42ee")
    roundTrip(s, "d1:al1:bd1:ci-1eeee")
    roundTrip(s, "d0:i1e1:ai2ee")

    let bin = binFromHex("343a00ff0a0d")
    let r = benDecode(bin)
    if checkOk(s, "binary string", r) {
        checkHex(s, "binary value", benValue(resultValue(r)), "00ff0a0d")
        check(s, "binary round trip", binEqual(benEncode(resultValue(r)), bin))
    }

    reject(s, "", "unexpected end")
    reject(s, "x", "unexpected byte")
    reject(s, "ie", "empty integer")
    reject(s, "i-e", "empty integer")
    reject(s, "i03e", "non-canonical")
    reject(s, "i-0e", "non-canonical")
    reject(s, "i-01e", "non-canonical")
    reject(s, "i1", "unterminated integer")
    reject(s, "i1x2e", "invalid integer")
    reject(s, "i+1e", "invalid integer")
    reject(s, "i9007199254740992e", "invalid integer")
    reject(s, "3:ab", "truncated string")
    reject(s, "03:abc", "non-canonical string length")
    reject(s, "3abc", "bad string length")
    reject(s, "99999999999:a", "string too long")
    reject(s, "l", "unterminated list")
    reject(s, "li1e", "unterminated list")
    reject(s, "d", "unterminated dict")
    reject(s, "d1:a", "unexpected end")
    reject(s, "di1ei2ee", "expected string")
    reject(s, "d1:bi1e1:ai2ee", "out of order")
    reject(s, "d1:ai1e1:ai2ee", "out of order")
    reject(s, "i1ei2e", "trailing data")
    reject(s, "e", "unexpected byte")

    let deep = binNew(200)
    let i = 0
    while i < 100 {
        binAppend(deep, 108)
        i += 1
    }
    i = 0
    while i < 100 {
        binAppend(deep, 101)
        i += 1
    }
    checkErr(s, "depth limit", benDecode(deep), "nesting too deep")

    let lenient = binFromText("d1:bi1e1:ai2e1:ci3ee")
    r = benDecodeRange(lenient, 0, binLen(lenient), 1)
    if checkOk(s, "lenient order", r) {
        let d = resultValue(r)
        checkWide(s, "lenient a", benGetInt(d, "a", wideZero()), lit("#2"))
        checkWide(s, "lenient b", benGetInt(d, "b", wideZero()), lit("#1"))
        checkText(s, "lenient reorders", binText(benEncode(d)), "d1:ai2e1:bi1e1:ci3ee")
    }
    let dup = binFromText("d1:ai1e1:ai2ee")
    checkErr(s, "lenient duplicate", benDecodeRange(dup, 0, binLen(dup), 1), "duplicate")
    let far = binFromText("d1:ci1e1:ai2e1:bi3e1:ci4ee")
    checkErr(s, "lenient distant duplicate", benDecodeRange(far, 0, binLen(far), 1), "duplicate")
    let rev = binFromText("d")
    i = 999
    while i >= 100 {
        benWriteStr(rev, binFromText(textCat("k", toStr(i))))
        benWrite(rev, benSmall(i))
        i -= 1
    }
    binAppend(rev, 101)
    r = benDecodeRange(rev, 0, binLen(rev), 1)
    if checkOk(s, "reversed dict", r) {
        let d = resultValue(r)
        checkText(s, "first key", binText(benKeyAt(d, 0)), "k100")
        checkWide(s, "last value", benValue(benItem(d, 899)), lit("#999"))
    }

    let prefix = binFromText("xxi7eTAIL")
    r = benDecodePrefix(prefix, 2, binLen(prefix), 0)
    if checkOk(s, "prefix", r) {
        checkInt(s, "prefix start", benStart(resultValue(r)), 2)
        checkInt(s, "prefix end", benEnd(resultValue(r)), 5)
    }
    checkErr(s, "bad range", benDecodePrefix(prefix, 0, 100, 0), "bad range")
    checkErr(s, "limited range", benDecodeRange(binFromText("4:spam"), 0, 4, 0), "truncated")

    let d = benDict()
    benSet(d, "zeta", benSmall(1))
    benSet(d, "alpha", benText("A"))
    benSet(d, "mid", benPush(benList(), benSmall(2)))
    benSet(d, "zeta", benSmall(3))
    checkText(s, "builder order", binText(benEncode(d)), "d5:alpha1:A3:midli2ee4:zetai3ee")
    checkInt(s, "dict count", benCount(d), 3)
    checkText(s, "key at", binText(benKeyAt(d, 1)), "mid")
    checkText(s, "get text", benGetText(d, "alpha", "?"), "A")
    checkText(s, "missing text", benGetText(d, "none", "?"), "?")
    checkText(s, "wrong type text", benGetText(d, "zeta", "?"), "?")
    checkWide(s, "missing int", benGetInt(d, "none", wide(9)), lit("#9"))
    check(s, "get on non-dict", benGet(benSmall(1), "a") == 0)
    check(s, "kind of nothing", benKind(0) == 0)
    checkInt(s, "count of scalar", benCount(benSmall(1)), 0)
    checkWide(s, "list item", benValue(benItem(benGet(d, "mid"), 0)), lit("#2"))

    let many = benDict()
    i = 0
    while i < 200 {
        benSet(many, textCat("k", toStr(i)), benSmall(i))
        i += 1
    }
    let found = 1
    i = 0
    while i < 200 {
        if !wideEq(benGetInt(many, textCat("k", toStr(i)), wide(-1)), wide(i)) { found = 0 }
        i += 1
    }
    check(s, "lookup across many keys", found)
    checkOk(s, "many keys canonical", benDecode(benEncode(many)))

    // Truncations and single-byte mutations must never crash, and anything
    // accepted must re-encode to the same bytes.
    let sample = binFromText("d8:announce5:http:4:infod6:lengthi10e4:name3:abcee")
    checkOk(s, "mutation sample", benDecode(sample))
    let stable = 1
    i = 0
    while i < binLen(sample) {
        if resultOk(benDecode(binSlice(sample, 0, i))) { stable = 0 }
        let m = binSlice(sample, 0, binLen(sample))
        binPut(m, i, bitAnd(binAt(m, i) + 1, 255))
        let mr = benDecode(m)
        if resultOk(mr) && !binEqual(benEncode(resultValue(mr)), m) { stable = 0 }
        i += 1
    }
    check(s, "mutations stay canonical", stable)
    suiteDone(s)
}
