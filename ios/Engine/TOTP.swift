import Foundation

/// TOTP nach RFC 6238 für das "otp"-Feld in jedem JSON-RPC-Aufruf (auth: { user, otp, clientTime }).
/// Schlüssel: userAppSharedSecret (Base32), HMAC-SHA1, 30-Sekunden-Schritte, 6 Stellen.
/// Eigene SHA-1-Umsetzung, damit die Engine auch unter Linux (Tests) ohne CryptoKit läuft.
enum TOTP {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    static func base32Decode(_ input: String) -> [UInt8] {
        var bits = 0
        var value: UInt32 = 0
        var out: [UInt8] = []
        for ch in input.uppercased() {
            guard let idx = alphabet.firstIndex(of: ch) else { continue }
            value = (value << 5) | UInt32(idx)
            bits += 5
            if bits >= 8 {
                out.append(UInt8((value >> UInt32(bits - 8)) & 0xFF))
                bits -= 8
            }
        }
        return out
    }

    static func sha1(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0]
        var msg = message
        let ml = UInt64(message.count) * 8
        msg.append(0x80)
        while msg.count % 64 != 56 { msg.append(0) }
        for i in (0..<8).reversed() { msg.append(UInt8((ml >> (UInt64(i) * 8)) & 0xFF)) }
        var w = [UInt32](repeating: 0, count: 80)
        for chunk in stride(from: 0, to: msg.count, by: 64) {
            for i in 0..<16 {
                let b = chunk + i * 4
                w[i] = UInt32(msg[b]) << 24 | UInt32(msg[b + 1]) << 16 | UInt32(msg[b + 2]) << 8 | UInt32(msg[b + 3])
            }
            for i in 16..<80 {
                let x = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]
                w[i] = (x << 1) | (x >> 31)
            }
            var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4]
            for i in 0..<80 {
                let f: UInt32
                let k: UInt32
                switch i {
                case 0..<20: f = (b & c) | (~b & d); k = 0x5A827999
                case 20..<40: f = b ^ c ^ d; k = 0x6ED9EBA1
                case 40..<60: f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC
                default: f = b ^ c ^ d; k = 0xCA62C1D6
                }
                let t = ((a << 5) | (a >> 27)) &+ f &+ e &+ k &+ w[i]
                e = d; d = c; c = (b << 30) | (b >> 2); b = a; a = t
            }
            h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d; h[4] = h[4] &+ e
        }
        return h.flatMap { v in (0..<4).map { UInt8((v >> UInt32(24 - $0 * 8)) & 0xFF) } }
    }

    static func hmacSHA1(key: [UInt8], message: [UInt8]) -> [UInt8] {
        var k = key.count > 64 ? sha1(key) : key
        k += [UInt8](repeating: 0, count: 64 - k.count)
        let inner = sha1(k.map { $0 ^ 0x36 } + message)
        return sha1(k.map { $0 ^ 0x5C } + inner)
    }

    static func hotp(key: [UInt8], counter: UInt64, digits: Int = 6) -> Int {
        let msg = (0..<8).map { UInt8((counter >> UInt64(56 - $0 * 8)) & 0xFF) }
        let h = hmacSHA1(key: key, message: msg)
        let off = Int(h[h.count - 1] & 0x0F)
        let code = (UInt32(h[off] & 0x7F) << 24) | (UInt32(h[off + 1]) << 16) | (UInt32(h[off + 2]) << 8) | UInt32(h[off + 3])
        var mod: UInt32 = 1
        for _ in 0..<digits { mod *= 10 }
        return Int(code % mod)
    }

    /// 6-stelliger Code als Zahl (die App sendet otp als long)
    static func code(secret: String, timeMs: Double, step: Double = 30) -> Int {
        code(key: base32Decode(secret), timeMs: timeMs, step: step)
    }

    static func code(key: [UInt8], timeMs: Double, step: Double = 30) -> Int {
        hotp(key: key, counter: UInt64((timeMs / 1000 / step).rounded(.down)))
    }
}
