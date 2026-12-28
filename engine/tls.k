module orbit_tls

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"
import "magnet.k"
import "tracker.k"
import "platform.k"

// TLS client connections through the system's openssl program. The peer's
// certificate chain and name are always verified.

func tlsProgram() {
    if platKind("/usr/bin/openssl") == 1 { emit "/usr/bin/openssl" }
    if platKind("/bin/openssl") == 1 { emit "/bin/openssl" }
    if platKind("/usr/local/bin/openssl") == 1 { emit "/usr/local/bin/openssl" }
    emit ""
}

// Opens a TLS connection to address a on behalf of host. The returned child
// carries plaintext on platChildFd.
func tlsStart(host, a, caFile) {
    let prog = tlsProgram()
    if textEmpty(prog) { emit errResult("https: openssl is not installed") }
    let ip = addrText(platAddrIp(a))
    if platAddrFamily(a) == 6 { ip = textCat3("[", ip, "]") }
    let args = vecNew()
    vecPush(args, "s_client")
    vecPush(args, "-quiet")
    vecPush(args, "-connect")
    vecPush(args, textCat3(ip, ":", toStr(platAddrPort(a))))
    vecPush(args, "-min_protocol")
    vecPush(args, "TLSv1.2")
    vecPush(args, "-verify_return_error")
    if addrParse(host) != 0 {
        vecPush(args, "-verify_ip")
        vecPush(args, host)
    } else {
        vecPush(args, "-servername")
        vecPush(args, host)
        vecPush(args, "-verify_hostname")
        vecPush(args, host)
    }
    if !textEmpty(caFile) {
        vecPush(args, "-no-CAfile")
        vecPush(args, "-no-CApath")
        vecPush(args, "-no-CAstore")
        vecPush(args, "-CAfile")
        vecPush(args, caFile)
    }
    emit platSpawn(prog, args)
}
