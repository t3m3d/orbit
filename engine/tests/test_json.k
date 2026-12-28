import "../core.k"
import "harness.k"
import "../json.k"
import "../sha256.k"

func dec(t) { emit jsnDecode(binFromText(t)) }
func val(t) { emit resultValue(dec(t)) }
func enc(n) { emit binText(jsnEncode(n)) }

func testValues(s) {
    let n = val(" {\"a\": [1, -2.5e+3, true, false, null, \"x\"], \"b\": {}, \"c\": []} ")
    check(s, "object", jsnIsObject(n) && jsnCount(n) == 3)
    let a = jsnGet(n, "a")
    checkInt(s, "array len", jsnCount(a), 6)
    checkWide(s, "int", parseValue(jsnWideOf(jsnItem(a, 0))), lit("#1"))
    check(s, "float is not int", !parseOk(jsnWideOf(jsnItem(a, 1))))
    check(s, "bools", jsnValue(jsnItem(a, 2)) == 1 && jsnValue(jsnItem(a, 3)) == 0)
    check(s, "null", jsnIsNull(jsnItem(a, 4)))
    checkText(s, "string", jsnValue(jsnItem(a, 5)), "x")
    check(s, "missing", jsnGet(n, "zz") == 0)
    checkText(s, "compact", enc(n), "{\"a\":[1,-2.5e+3,true,false,null,\"x\"],\"b\":{},\"c\":[]}")
    checkText(s, "pretty", binText(jsnPretty(val("{\"a\":[1],\"b\":{}}"))), "{\n  \"a\": [\n    1\n  ],\n  \"b\": {}\n}\n")
    jsnSet(n, "b", jsnInt(7))
    jsnRemove(n, "c")
    checkText(s, "edit", enc(jsnGet(n, "b")), lit("#7"))
    checkInt(s, "removed", jsnCount(n), 2)
    checkText(s, "wide", enc(jsnWide(wideOf(lit("#5000000000")))), lit("#5000000000"))
    emit 0
}

func testStrings(s) {
    let n = val("\"q\\\"b\\\\s\\/\\n\\t\\r\\b\\f\\u0041\\u00e9\\u20ac\\ud83d\\ude00\"")
    let t = jsnValue(n)
    checkText(s, "decoded", binHex(binFromText(t)), "7122625c732f0a090d080c41c3a9e282acf09f9880")
    let back = val(enc(n))
    checkText(s, "round trip", jsnValue(back), t)
    let ctl = binNew(2)
    binAppend(ctl, 1)
    checkText(s, "control escape", enc(jsnStr(binText(ctl))), "\"\\u0001\"")
    emit 0
}

func testErrors(s) {
    checkErr(s, "empty", dec(""), "unexpected end")
    checkErr(s, "trailing", dec("{} x"), "trailing")
    checkErr(s, "literal", dec("tru"), "bad literal")
    checkErr(s, "char", dec("?"), "unexpected character")
    checkErr(s, "minus", dec("-"), "bad number")
    checkErr(s, "leading zero", dec("01"), "trailing")
    checkErr(s, "fraction", dec("1."), "bad fraction")
    checkErr(s, "exponent", dec("1e"), "bad exponent")
    checkErr(s, "unterminated", dec("\"abc"), "unterminated")
    checkErr(s, "raw control", dec("\"a\nb\""), "control character")
    checkErr(s, "escape", dec("\"\\q\""), "bad escape")
    checkErr(s, "unicode", dec("\"\\u12zz\""), "unicode")
    checkErr(s, "surrogate", dec("\"\\ud800\""), "surrogate")
    checkErr(s, "low surrogate", dec("\"\\udc00\""), "surrogate")
    checkErr(s, "nul", dec("\"\\u0000\""), "NUL")
    checkErr(s, "array comma", dec("[1,]"), "unexpected character")
    checkErr(s, "array sep", dec("[1 2]"), "expected ,")
    checkErr(s, "key", dec("{1:2}"), "expected key")
    checkErr(s, "colon", dec("{\"a\" 2}"), "expected :")
    checkErr(s, "dup", dec("{\"a\":1,\"a\":2}"), "duplicate")
    let deep = binNew(200)
    let i = 0
    while i < 100 {
        binAppend(deep, 91)
        i += 1
    }
    checkErr(s, "depth", jsnDecode(deep), "too deep")
    emit 0
}

func testSha256(s) {
    checkText(s, "sha empty", digest256Hex(binFromText("")), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    checkText(s, "sha abc", digest256Hex(binFromText("abc")), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    checkText(s, "sha two blocks", digest256Hex(binFromText("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")), "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    let long = binNew(1000)
    let i = 0
    while i < 1000 {
        binAppend(long, 97)
        i += 1
    }
    checkText(s, "sha long", digest256Hex(long), "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    emit 0
}

just run {
    let s = suiteNew("json")
    testValues(s)
    testStrings(s)
    testErrors(s)
    testSha256(s)
    suiteDone(s)
}
