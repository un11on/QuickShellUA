.pragma library
.import "QrCodeTables.js" as Tables

// Pure-JS QR encoder (byte mode, ECC L/M/Q/H) for the Canvas fallback when
// the native QsuaFast plugin is absent. Port of Project Nayuki's QR Code
// generator (MIT License, https://www.nayuki.io/page/qr-code-generator-library).

var ECC = Tables.ECC_CODEWORDS_PER_BLOCK
var BLOCKS = Tables.NUM_ERROR_CORRECTION_BLOCKS

function utf8Bytes(str) {
    var out = []
    for (var i = 0; i < str.length; ++i) {
        var c = str.charCodeAt(i)
        if (c >= 0xD800 && c <= 0xDBFF && i + 1 < str.length) {
            var c2 = str.charCodeAt(i + 1)
            if (c2 >= 0xDC00 && c2 <= 0xDFFF) {
                c = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00)
                ++i
            }
        }
        if (c < 0x80)
            out.push(c)
        else if (c < 0x800)
            out.push(0xC0 | (c >> 6), 0x80 | (c & 63))
        else if (c < 0x10000)
            out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63))
        else
            out.push(0xF0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63))
    }
    return out
}

function appendBits(bits, val, len) {
    for (var i = len - 1; i >= 0; --i)
        bits.push((val >>> i) & 1)
}

function getBit(x, i) {
    return ((x >>> i) & 1) !== 0
}

function formatBitsForEcl(ecl) {
    var map = [1, 0, 3, 2]
    return map[ecl]
}

function rawDataModules(ver) {
    var result = (16 * ver + 128) * ver + 64
    if (ver >= 2) {
        var numAlign = Math.floor(ver / 7) + 2
        result -= (25 * numAlign - 10) * numAlign - 55
        if (ver >= 7)
            result -= 36
    }
    return result
}

function dataCodewords(ver, ecl) {
    return Math.floor(rawDataModules(ver) / 8) - ECC[ecl][ver] * BLOCKS[ecl][ver]
}

function rsMultiply(x, y) {
    var z = 0
    for (var i = 7; i >= 0; --i) {
        z = (z << 1) ^ ((z >>> 7) * 0x11D)
        z ^= ((y >>> i) & 1) * x
    }
    return z & 0xFF
}

function rsDivisor(degree) {
    var result = []
    for (var k = 0; k < degree; ++k)
        result.push(0)
    result[degree - 1] = 1
    var root = 1
    for (var i = 0; i < degree; ++i) {
        for (var j = 0; j < degree; ++j) {
            result[j] = rsMultiply(result[j], root)
            if (j + 1 < degree)
                result[j] ^= result[j + 1]
        }
        root = rsMultiply(root, 0x02)
    }
    return result
}

function rsRemainder(data, divisor) {
    var result = []
    for (var k = 0; k < divisor.length; ++k)
        result.push(0)
    for (var i = 0; i < data.length; ++i) {
        var factor = data[i] ^ result[0]
        result.shift()
        result.push(0)
        for (var j = 0; j < result.length; ++j)
            result[j] ^= rsMultiply(divisor[j], factor)
    }
    return result
}

function addEccAndInterleave(version, ecl, data) {
    var numBlocks = BLOCKS[ecl][version]
    var blockEccLen = ECC[ecl][version]
    var rawCodewords = Math.floor(rawDataModules(version) / 8)
    var numShortBlocks = numBlocks - (rawCodewords % numBlocks)
    var shortBlockLen = Math.floor(rawCodewords / numBlocks)
    var div = rsDivisor(blockEccLen)
    var blocks = []
    var k = 0
    for (var i = 0; i < numBlocks; ++i) {
        var datLen = shortBlockLen - blockEccLen + (i < numShortBlocks ? 0 : 1)
        var dat = data.slice(k, k + datLen)
        k += datLen
        var ecc = rsRemainder(dat, div)
        if (i < numShortBlocks)
            dat.push(0)
        blocks.push(dat.concat(ecc))
    }
    var result = []
    for (var r = 0; r < blocks[0].length; ++r) {
        for (var b = 0; b < blocks.length; ++b) {
            if (r !== shortBlockLen - blockEccLen || b >= numShortBlocks)
                result.push(blocks[b][r])
        }
    }
    return result
}

function alignmentPositions(version, size) {
    if (version === 1)
        return []
    var numAlign = Math.floor(version / 7) + 2
    var step = Math.floor((version * 8 + numAlign * 3 + 5) / (numAlign * 4 - 4)) * 2
    var result = []
    var pos = size - 7
    for (var i = 0; i < numAlign - 1; ++i, pos -= step)
        result.unshift(pos)
    result.unshift(6)
    return result
}

function build(version, ecl, dataCw) {
    var size = version * 4 + 17
    var modules = []
    var isFunc = []
    for (var i = 0; i < size * size; ++i) {
        modules.push(0)
        isFunc.push(0)
    }

    function setFunc(x, y, dark) {
        if (x < 0 || y < 0 || x >= size || y >= size)
            return
        var idx = y * size + x
        modules[idx] = dark ? 1 : 0
        isFunc[idx] = 1
    }
    function drawFinder(cx, cy) {
        for (var dy = -4; dy <= 4; ++dy) {
            for (var dx = -4; dx <= 4; ++dx) {
                var dist = Math.max(Math.abs(dx), Math.abs(dy))
                setFunc(cx + dx, cy + dy, dist !== 2 && dist !== 4)
            }
        }
    }
    function drawAlignment(cx, cy) {
        for (var dy = -2; dy <= 2; ++dy) {
            for (var dx = -2; dx <= 2; ++dx)
                setFunc(cx + dx, cy + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1)
        }
    }
    function drawFormatBits(msk) {
        var data = (formatBitsForEcl(ecl) << 3) | msk
        var rem = data
        for (var i = 0; i < 10; ++i)
            rem = (rem << 1) ^ ((rem >>> 9) * 0x537)
        var bits = ((data << 10) | rem) ^ 0x5412
        for (var a = 0; a <= 5; ++a)
            setFunc(8, a, getBit(bits, a))
        setFunc(8, 7, getBit(bits, 6))
        setFunc(8, 8, getBit(bits, 7))
        setFunc(7, 8, getBit(bits, 8))
        for (var b = 9; b < 15; ++b)
            setFunc(14 - b, 8, getBit(bits, b))
        for (var c = 0; c < 8; ++c)
            setFunc(size - 1 - c, 8, getBit(bits, c))
        for (var d = 8; d < 15; ++d)
            setFunc(8, size - 15 + d, getBit(bits, d))
        setFunc(8, size - 8, true)
    }
    function drawVersion() {
        if (version < 7)
            return
        var rem = version
        for (var i = 0; i < 12; ++i)
            rem = (rem << 1) ^ ((rem >>> 11) * 0x1F25)
        var bits = (version << 12) | rem
        for (var j = 0; j < 18; ++j) {
            var bit = getBit(bits, j)
            var a = size - 11 + (j % 3)
            var b = Math.floor(j / 3)
            setFunc(a, b, bit)
            setFunc(b, a, bit)
        }
    }

    for (var t = 0; t < size; ++t) {
        setFunc(6, t, t % 2 === 0)
        setFunc(t, 6, t % 2 === 0)
    }
    drawFinder(3, 3)
    drawFinder(size - 4, 3)
    drawFinder(3, size - 4)
    var align = alignmentPositions(version, size)
    for (var ai = 0; ai < align.length; ++ai) {
        for (var aj = 0; aj < align.length; ++aj) {
            if ((ai === 0 && aj === 0)
                    || (ai === 0 && aj === align.length - 1)
                    || (ai === align.length - 1 && aj === 0))
                continue
            drawAlignment(align[ai], align[aj])
        }
    }
    drawFormatBits(0)
    drawVersion()

    var allCw = addEccAndInterleave(version, ecl, dataCw)
    var bitIdx = 0
    for (var right = size - 1; right >= 1; right -= 2) {
        if (right === 6)
            right = 5
        for (var vert = 0; vert < size; ++vert) {
            for (var j = 0; j < 2; ++j) {
                var x = right - j
                var upward = ((right + 1) & 2) === 0
                var y = upward ? size - 1 - vert : vert
                var idx = y * size + x
                if (!isFunc[idx] && bitIdx < allCw.length * 8) {
                    modules[idx] = getBit(allCw[bitIdx >>> 3], 7 - (bitIdx & 7)) ? 1 : 0
                    ++bitIdx
                }
            }
        }
    }

    function applyMask(msk) {
        for (var y = 0; y < size; ++y) {
            for (var x = 0; x < size; ++x) {
                var idx = y * size + x
                if (isFunc[idx])
                    continue
                var inv = false
                switch (msk) {
                case 0: inv = (x + y) % 2 === 0; break
                case 1: inv = y % 2 === 0; break
                case 2: inv = x % 3 === 0; break
                case 3: inv = (x + y) % 3 === 0; break
                case 4: inv = (Math.floor(x / 3) + Math.floor(y / 2)) % 2 === 0; break
                case 5: inv = (x * y % 2) + (x * y % 3) === 0; break
                case 6: inv = ((x * y % 2) + (x * y % 3)) % 2 === 0; break
                case 7: inv = (((x + y) % 2) + (x * y % 3)) % 2 === 0; break
                }
                if (inv)
                    modules[idx] ^= 1
            }
        }
    }
    function addHistory(runLen, rh) {
        if (rh[0] === 0)
            runLen += size
        for (var i = 6; i >= 1; --i)
            rh[i] = rh[i - 1]
        rh[0] = runLen
    }
    function countPatterns(rh) {
        var n = rh[1]
        var core = n > 0 && rh[2] === n && rh[3] === n * 3 && rh[4] === n && rh[5] === n
        return (core && rh[0] >= n * 4 && rh[6] >= n ? 1 : 0)
            + (core && rh[6] >= n * 4 && rh[0] >= n ? 1 : 0)
    }
    function terminateAndCount(curColor, curLen, rh) {
        if (curColor) {
            addHistory(curLen, rh)
            curLen = 0
        }
        curLen += size
        addHistory(curLen, rh)
        return countPatterns(rh)
    }
    function penalty() {
        var result = 0
        for (var y = 0; y < size; ++y) {
            var runColor = false
            var runX = 0
            var rh = [0, 0, 0, 0, 0, 0, 0]
            for (var x = 0; x < size; ++x) {
                var dark = modules[y * size + x] !== 0
                if (dark === runColor) {
                    ++runX
                    if (runX === 5) result += 3
                    else if (runX > 5) result += 1
                } else {
                    addHistory(runX, rh)
                    if (!runColor)
                        result += countPatterns(rh) * 40
                    runColor = dark
                    runX = 1
                }
            }
            result += terminateAndCount(runColor, runX, rh) * 40
        }
        for (var xx = 0; xx < size; ++xx) {
            var rc = false
            var runY = 0
            var rh2 = [0, 0, 0, 0, 0, 0, 0]
            for (var yy = 0; yy < size; ++yy) {
                var dk = modules[yy * size + xx] !== 0
                if (dk === rc) {
                    ++runY
                    if (runY === 5) result += 3
                    else if (runY > 5) result += 1
                } else {
                    addHistory(runY, rh2)
                    if (!rc)
                        result += countPatterns(rh2) * 40
                    rc = dk
                    runY = 1
                }
            }
            result += terminateAndCount(rc, runY, rh2) * 40
        }
        for (var by = 0; by < size - 1; ++by) {
            for (var bx = 0; bx < size - 1; ++bx) {
                var col = modules[by * size + bx]
                if (col === modules[by * size + bx + 1]
                        && col === modules[(by + 1) * size + bx]
                        && col === modules[(by + 1) * size + bx + 1])
                    result += 3
            }
        }
        var darkCount = 0
        for (var d = 0; d < modules.length; ++d)
            darkCount += modules[d]
        var total = size * size
        var k = Math.floor((Math.abs(darkCount * 20 - total * 10) + total - 1) / total) - 1
        result += k * 10
        return result
    }

    var msk = -1
    var minPenalty = 1e15
    for (var m = 0; m < 8; ++m) {
        applyMask(m)
        drawFormatBits(m)
        var p = penalty()
        if (p < minPenalty) {
            msk = m
            minPenalty = p
        }
        applyMask(m)
    }
    if (msk < 0)
        msk = 0
    applyMask(msk)
    drawFormatBits(msk)
    return { size: size, modules: modules }
}

function encode(text, eclLevel) {
    var str = String(text === undefined || text === null ? "" : text)
    if (str.length === 0)
        return null
    var ecl = Math.max(0, Math.min(3, Math.round(Number(eclLevel) || 0)))
    var bytes = utf8Bytes(str)
    var version = 0
    var dataBits = 0
    for (var v = 1; v <= 40; ++v) {
        var ccbits = v <= 9 ? 8 : 16
        if (bytes.length >= (1 << ccbits))
            continue
        var used = 4 + ccbits + bytes.length * 8
        if (used <= dataCodewords(v, ecl) * 8) {
            version = v
            dataBits = used
            break
        }
    }
    if (version === 0)
        return null
    var bits = []
    appendBits(bits, 4, 4)
    appendBits(bits, bytes.length, version <= 9 ? 8 : 16)
    for (var i = 0; i < bytes.length; ++i)
        appendBits(bits, bytes[i], 8)
    var capBits = dataCodewords(version, ecl) * 8
    appendBits(bits, 0, Math.min(4, capBits - bits.length))
    appendBits(bits, 0, (8 - (bits.length % 8)) % 8)
    for (var pad = 0xEC; bits.length < capBits; pad ^= 0xEC ^ 0x11)
        appendBits(bits, pad, 8)
    var cw = []
    for (var b = 0; b < bits.length; b += 8) {
        var val = 0
        for (var j = 0; j < 8; ++j)
            val = (val << 1) | bits[b + j]
        cw.push(val)
    }
    return build(version, ecl, cw)
}
