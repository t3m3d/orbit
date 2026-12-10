import "transfer.k"
import "pieces.k"

just run {
    if btSha1Text("abc") != "a9993e364706816aba3e25717850c26c9cd0d89d" { exit(1) }
    let hash = "00112233445566778899aabbccddeeff00112233"
    if btPercentInfoHash(hash) == "" { exit(1) }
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
    if btCompactPeers(response, 16) != "127.0.0.1:6882" { exit(1) }
    if btPieceSmoke() != 1 { exit(1) }
    print("[PASS] pure Krypton BitTorrent primitives")
}
