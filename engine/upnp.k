module orbit_upnp

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"
import "magnet.k"
import "tracker.k"

// UPnP Internet Gateway Device messages for mapping the listening port.

func upnpSearch() {
    emit binFromText("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: urn:schemas-upnp-org:device:InternetGatewayDevice:1\r\n\r\n")
}

// The description URL in an SSDP reply, or "".
func upnpLocation(reply) {
    let text = binText(reply)
    if !textStarts(text, "HTTP/1.") { emit "" }
    emit httpHeader(text, "location")
}

// Text of the first <tag> in xml at or after from, or "".
func xmlText(xml, tag, from) {
    let open = textCat3("<", tag, ">")
    let a = textFind(xml, open, from)
    if a < 0 { emit "" }
    a += len(open)
    let b = textFind(xml, textCat3("</", tag, ">"), a)
    if b < 0 { emit "" }
    emit textTrim(textSlice(xml, a, b))
}

// Finds the WAN connection service in a device description. Returns
// [service type, control URL] or 0.
func upnpService(xml, location) {
    let base = xmlText(xml, "URLBase", 0)
    if textEmpty(base) { base = location }
    let r = urlParse(base)
    if !resultOk(r) { emit 0 }
    let u = resultValue(r)
    if !textEqual(urlScheme(u), "http") { emit 0 }
    let at = textFind(xml, "<service>", 0)
    while at >= 0 {
        let end = textFind(xml, "</service>", at)
        if end < 0 { emit 0 }
        let block = textSlice(xml, at, end)
        let kind = xmlText(block, "serviceType", 0)
        if textStarts(kind, "urn:schemas-upnp-org:service:WANIPConnection:") || textStarts(kind, "urn:schemas-upnp-org:service:WANPPPConnection:") {
            let ctl = xmlText(block, "controlURL", 0)
            if textEmpty(ctl) || !upnpSafe(kind) { emit 0 }
            let full = ctl
            if !textStartsFold(ctl, "http://") {
                let host = urlHost(u)
                if textFindByte(host, 58, 0) >= 0 { host = textCat3("[", host, "]") }
                if !textStarts(ctl, "/") { ctl = textCat("/", ctl) }
                full = textCat(textCat3(textCat("http://", host), ":", toStr(urlPort(u))), ctl)
            }
            let out = recNew(2)
            recSet(out, 0, kind)
            recSet(out, 1, full)
            emit out
        }
        at = textFind(xml, "<service>", end)
    }
    emit 0
}
func upnpServiceType(s) { emit recGet(s, 0) }
func upnpControlUrl(s) { emit recGet(s, 1) }

func upnpSafe(s) {
    let i = 0
    while i < len(s) {
        let c = textAt(s, i)
        if !hostCharOk(c) && c != 58 { emit 0 }
        i += 1
    }
    emit 1
}

func upnpArg(out, name, value) {
    binAppendText(out, textCat3("<", name, ">"))
    binAppendText(out, value)
    emit binAppendText(out, textCat3("</", name, ">"))
}

func upnpSoap(url, kind, action, args) {
    let body = binFromText("<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body>")
    binAppendText(body, textCat3("<u:", action, " xmlns:u=\""))
    binAppendText(body, textCat(kind, "\">"))
    binAppendBytes(body, args)
    binAppendText(body, textCat3("</u:", action, "></s:Body></s:Envelope>"))
    let out = binFromText("POST ")
    binAppendText(out, urlPath(url))
    binAppendText(out, " HTTP/1.1\r\nHost: ")
    binAppendText(out, textCat3(urlHost(url), ":", toStr(urlPort(url))))
    binAppendText(out, "\r\nContent-Type: text/xml; charset=\"utf-8\"\r\nSOAPAction: \"")
    binAppendText(out, textCat3(kind, "#", action))
    binAppendText(out, "\"\r\nContent-Length: ")
    binAppendText(out, toStr(binLen(body)))
    binAppendText(out, "\r\nConnection: close\r\n\r\n")
    emit binAppendBytes(out, body)
}

func upnpAddMapping(url, kind, protocol, port, client, lease) {
    let a = binNew(256)
    upnpArg(a, "NewRemoteHost", "")
    upnpArg(a, "NewExternalPort", toStr(port))
    upnpArg(a, "NewProtocol", protocol)
    upnpArg(a, "NewInternalPort", toStr(port))
    upnpArg(a, "NewInternalClient", client)
    upnpArg(a, "NewEnabled", "1")
    upnpArg(a, "NewPortMappingDescription", "Orbit")
    upnpArg(a, "NewLeaseDuration", toStr(lease))
    emit upnpSoap(url, kind, "AddPortMapping", a)
}

func upnpDeleteMapping(url, kind, protocol, port) {
    let a = binNew(128)
    upnpArg(a, "NewRemoteHost", "")
    upnpArg(a, "NewExternalPort", toStr(port))
    upnpArg(a, "NewProtocol", protocol)
    emit upnpSoap(url, kind, "DeletePortMapping", a)
}

func httpGetRequest(url) {
    let out = binFromText("GET ")
    binAppendText(out, urlPath(url))
    binAppendText(out, " HTTP/1.1\r\nHost: ")
    let host = urlHost(url)
    if textFindByte(host, 58, 0) >= 0 { host = textCat3("[", host, "]") }
    binAppendText(out, host)
    let defPort = 80
    if textEqual(urlScheme(url), "https") { defPort = 443 }
    if urlPort(url) != defPort {
        binAppend(out, 58)
        binAppendText(out, toStr(urlPort(url)))
    }
    emit binAppendText(out, "\r\nUser-Agent: Orbit/0.3.0\r\nAccept-Encoding: identity\r\nConnection: close\r\n\r\n")
}
