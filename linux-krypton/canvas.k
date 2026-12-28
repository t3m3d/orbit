module orbit_canvas

import "../engine/core.k"
import "k:wayland"
import "k:kapsuleui/geometry"
import "k:kapsuleui/view"
import "k:kapsuleui/compositor"

// Draws into a KapsuleUI RGBA surface. Colors are KapsuleUI color tokens
// converted once into packed pixels.

// Canvas: [0 surface, 1 pixels, 2 width, 3 height, 4 font, 5 clip top, 6 clip bottom]
// The stock font's dotted zero reads as a missing-glyph box, and its
// backslash is empty.
func canvasFont() {
    let font = wlFontLoad()
    let zero = binFromHex("00000000003c66666e7e7666663c0000")
    rawCopy(font, 16 * 16, binData(zero), 0, 16)
    let slash = binFromHex("00000000406020103018080c04060000")
    rawCopy(font, (92 - 32) * 16, binData(slash), 0, 16)
    emit font
}

func canvasNew(w, h, font) {
    let s = surface(w, h)
    let c = recNew(7)
    recSet(c, 0, s)
    recSet(c, 1, getField(s, "buf"))
    recSet(c, 2, w)
    recSet(c, 3, h)
    recSet(c, 4, font)
    recSet(c, 6, h)
    emit c
}
func canvasSurface(c) { emit recGet(c, 0) }
func canvasWidth(c) { emit recGet(c, 2) }
func canvasHeight(c) { emit recGet(c, 3) }
func canvasClip(c, top, bottom) {
    recSet(c, 5, max(0, top))
    emit recSet(c, 6, min(recGet(c, 3), bottom))
}

// Packed RGB pixel for a KapsuleUI color token. The top byte stays zero so
// the value fits in a native integer.
func ink(token) {
    let p = bufNew(8)
    bufSetByte(p, 0, colorRed(token))
    bufSetByte(p, 1, colorGreen(token))
    bufSetByte(p, 2, colorBlue(token))
    bufSetByte(p, 3, 0)
    emit bufGetDwordAt(p, 0)
}

func canvasFill(c, x, y, w, h, px) {
    let cw = recGet(c, 2)
    let x1 = min(x + w, cw)
    let y1 = min(y + h, recGet(c, 6))
    let x0 = max(x, 0)
    let y0 = max(y, recGet(c, 5))
    if x1 <= x0 || y1 <= y0 { emit 0 }
    let buf = recGet(c, 1)
    let row = y0
    while row < y1 {
        let o = (row * cw + x0) * 4
        let end = (row * cw + x1) * 4
        while o < end {
            bufSetDwordAt(buf, o, px)
            o += 4
        }
        row += 1
    }
    emit 0
}

func canvasStroke(c, x, y, w, h, px) {
    canvasFill(c, x, y, w, 1, px)
    canvasFill(c, x, y + h - 1, w, 1, px)
    canvasFill(c, x, y, 1, h, px)
    emit canvasFill(c, x + w - 1, y, 1, h, px)
}

// Maps UTF-8 text onto the ASCII glyphs of the bitmap font.
func canvasGlyphs(s) {
    let n = len(s)
    let out = binNew(n + 1)
    let i = 0
    while i < n {
        let b = textAt(s, i)
        i += 1
        if b < 128 {
            if b < 32 || b == 127 { b = 32 }
            binAppend(out, b)
            continue
        }
        let g = 63
        if b == 194 && i < n && textAt(s, i) == 183 { g = 45 }
        if b == 226 && i + 1 < n && textAt(s, i) == 128 {
            let t = textAt(s, i + 1)
            if t == 148 || t == 147 { g = 45 }
            if t == 166 {
                binAppendText(out, "..")
                g = 46
            }
        }
        while i < n && textAt(s, i) >= 128 && textAt(s, i) < 192 { i += 1 }
        binAppend(out, g)
    }
    emit out
}

func canvasGlyph(c, x, y, code, px) {
    let cw = recGet(c, 2)
    let top = recGet(c, 5)
    let ch = recGet(c, 6)
    let buf = recGet(c, 1)
    let font = recGet(c, 4)
    let base = (code - 32) * 16
    let row = 0
    while row < 16 {
        let bits = bufGetByte(font, base + row)
        let py = y + row
        if bits != 0 && py >= top && py < ch {
            let col = 0
            while col < 8 {
                if bitAnd(bits, shr(128, col)) != 0 {
                    let pxx = x + col
                    if pxx >= 0 && pxx < cw { bufSetDwordAt(buf, (py * cw + pxx) * 4, px) }
                }
                col += 1
            }
        }
        row += 1
    }
    emit 0
}

// Draws text clipped to maxW pixels. Returns the end x.
func canvasText(c, x, y, s, px, maxW) {
    let g = canvasGlyphs(s)
    let n = binLen(g)
    let room = maxW / 8
    if room <= 0 { emit x }
    let cut = n > room
    if cut { n = room }
    let i = 0
    while i < n {
        let code = binAt(g, i)
        if cut && i >= n - 2 { code = 46 }
        if code != 32 { canvasGlyph(c, x + i * 8, y, code, px) }
        i += 1
    }
    emit x + n * 8
}

func canvasTextWidth(s) { emit binLen(canvasGlyphs(s)) * 8 }

// Draws the tail of text so the end stays visible while typing.
func canvasTail(c, x, y, s, px, maxW) {
    let g = canvasGlyphs(s)
    let room = maxW / 8
    if room <= 0 { emit x }
    let start = max(0, binLen(g) - room)
    let i = start
    while i < binLen(g) {
        canvasGlyph(c, x + (i - start) * 8, y, binAt(g, i), px)
        i += 1
    }
    emit x + (binLen(g) - start) * 8
}

func canvasPixel(c, x, y) { emit bufGetDwordAt(recGet(c, 1), (y * recGet(c, 2) + x) * 4) }
