import Foundation

// The signed variant of the host's API (`app/DshIOS/VScreen/VScreenSign.swift`): the token's secret
// never travels, and a captured request cannot be replayed or edited. Anything wrong here makes the
// host answer `BAD_SIGNATURE`, so the parts are pinned down.
// Run with `scripts/test-swift-units.sh`.

@main
enum VScreenSignTests {
    static func main() {
        var failures = 0
        func expect<T: Equatable>(_ value: T, _ wanted: T, _ what: String) {
            if value == wanted { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): \(value) ≠ \(wanted)") }
        }

        // A known vector, so a broken digest cannot agree with itself.
        expect(VScreenSignature.digest("abc"),
               "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
               "sha256 of \"abc\"")

        // `avs_<id>_<secret>` names itself with the id and signs with the secret; anything else is
        // the main token, which signs with itself.
        expect(VScreenSignature.parts(of: "avs_phone1_s3cret").id, "phone1", "the id half")
        expect(VScreenSignature.parts(of: "avs_phone1_s3cret").secret, "s3cret", "the secret half")
        expect(VScreenSignature.parts(of: "plain-token").id, "main", "a plain token signs as main")
        expect(VScreenSignature.parts(of: "plain-token").secret, "plain-token", "a plain token signs with itself")
        expect(VScreenSignature.parts(of: "avs_ab_cd_ef").id, "ab_cd", "the last underscore splits")
        expect(VScreenSignature.parts(of: "avs_ab_cd_ef").secret, "ef", "…leaving the rest as the secret")
        expect(VScreenSignature.parts(of: "avs__x").id, "main", "an empty id falls back to main")
        expect(VScreenSignature.parts(of: " avs_a_b ").id, "a", "surrounding space is trimmed")

        // K is the digest of the secret, never the secret.
        expect(VScreenSignature.key("avs_phone1_s3cret"), VScreenSignature.digest("s3cret"), "K hashes the secret")
        expect(VScreenSignature.key("plain-token"), VScreenSignature.digest("plain-token"), "K hashes a plain token")

        // No token, no headers: the host answers 401, and that is the right answer.
        expect(VScreenSignature.headers(token: "  ", signed: true, method: "GET", path: "/v2/run", body: Data()).isEmpty,
               true, "an empty token sends nothing")

        // Loopback and Tailscale take the token itself.
        let bearer = VScreenSignature.headers(token: "avs_a_b", signed: false, method: "GET", path: "/v2/run", body: Data())
        expect(bearer, ["Authorization": "Bearer avs_a_b"], "an unsigned host gets a bearer token")

        // A signed request: four headers, and no token among them.
        let body = Data("{\"cmd\":\"look\"}".utf8)
        let headers = VScreenSignature.headers(token: "avs_phone1_s3cret", signed: true, method: "POST",
                                              path: "/v2/run", body: body, time: 1_700_000_000, nonce: "abc123")
        expect(headers["X-VScreen-Key"], "phone1", "the key header names the token")
        expect(headers["X-VScreen-Time"], "1700000000", "the time header is seconds")
        expect(headers["X-VScreen-Nonce"], "abc123", "the nonce travels as given")
        expect(headers["Authorization"], String?.none, "no token on the wire")
        expect(headers.count, 4, "exactly the four signature headers")

        // Deterministic: the same inputs sign the same way, and each part changes the signature.
        let k = VScreenSignature.digest("s3cret")
        let wanted = VScreenSignature.digest([k, "1700000000", "abc123", "POST", "/v2/run",
                                              VScreenSignature.digest("{\"cmd\":\"look\"}"), k].joined(separator: "\n"))
        expect(headers["X-VScreen-Sign"], wanted, "the signature covers time, nonce, method, path and body")
        func sign(_ path: String, _ body: Data, time: Int = 1_700_000_000, nonce: String = "abc123") -> String {
            VScreenSignature.headers(token: "avs_phone1_s3cret", signed: true, method: "POST",
                                     path: path, body: body, time: time, nonce: nonce)["X-VScreen-Sign"] ?? ""
        }
        expect(sign("/v2/run", body) == sign("/v2/run", Data("{\"cmd\":\"look\"} ".utf8)), false,
               "a changed body changes the signature")
        expect(sign("/v2/run", body) == sign("/v2/shot", body), false, "a changed path changes the signature")
        expect(sign("/v2/run", body) == sign("/v2/run", body, time: 1_700_000_001), false,
               "a changed time changes the signature")
        expect(sign("/v2/run", body) == sign("/v2/run", body, nonce: "abc124"), false,
               "a changed nonce changes the signature")
        expect(sign("/v2/run", body) == sign("/v2/run", body), true, "the same request signs the same way")

        if failures == 0 { print("\nall checks passed") } else { print("\n\(failures) failure(s)") }
        exit(failures == 0 ? 0 : 1)
    }
}
