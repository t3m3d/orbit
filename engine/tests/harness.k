module orbit_test_harness

import "../core.k"

// Suite: [0 name, 1 passed, 2 failed]
func suiteNew(name) {
    let s = recNew(3)
    recSet(s, 0, name)
    print(textCat("suite ", name))
    emit s
}

func check(s, label, cond) {
    if cond {
        recSet(s, 1, recGet(s, 1) + 1)
        emit 1
    }
    recSet(s, 2, recGet(s, 2) + 1)
    print(textCat("[FAIL] ", label))
    emit 0
}

func checkInt(s, label, actual, expected) {
    if actual == expected { emit check(s, label, 1) }
    emit check(s, `{label}: got {toStr(actual)}, want {toStr(expected)}`, 0)
}

func checkText(s, label, actual, expected) {
    if textEqual(actual, expected) { emit check(s, label, 1) }
    emit check(s, `{label}: got <{actual}>, want <{expected}>`, 0)
}

func checkWide(s, label, actual, expected) {
    emit checkText(s, label, wideText(actual), expected)
}

func checkHex(s, label, actual, expected) {
    if actual == 0 { emit check(s, `{label}: got nothing`, 0) }
    emit checkText(s, label, binHex(actual), expected)
}

func checkOk(s, label, r) {
    if resultOk(r) { emit check(s, label, 1) }
    emit check(s, `{label}: {resultError(r)}`, 0)
}

func checkErr(s, label, r, fragment) {
    if resultOk(r) { emit check(s, `{label}: unexpectedly succeeded`, 0) }
    if textFind(resultError(r), fragment, 0) < 0 {
        emit check(s, `{label}: got error <{resultError(r)}>, want <{fragment}>`, 0)
    }
    emit check(s, label, 1)
}

func suiteDone(s) {
    let passed = recGet(s, 1)
    let failed = recGet(s, 2)
    print(`{recGet(s, 0)}: {toStr(passed)} passed, {toStr(failed)} failed`)
    if failed > 0 || passed == 0 { exit(1) }
    print(textCat("[PASS] ", recGet(s, 0)))
    emit 0
}

// Drops the first byte. Lets tests spell numeric text without colliding
// with other numeric literals in the x86-64 backend's string table.
func lit(s) { emit textSlice(s, 1, len(s)) }

func wideOf(text) { emit parseValue(wideParse(text)) }

func patternBytes(n, seed) {
    let b = binZeroed(n)
    let i = 0
    while i < n {
        binPut(b, i, bitAnd(i * 31 + seed, 255))
        i += 1
    }
    emit b
}
