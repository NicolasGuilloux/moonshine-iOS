//
//  SunlightAuth.swift
//  Moonshine
//
//  How Moonshine proves who it is to Sunlight. With "sunshine_pairing",
//  Sunlight serves Sunshine's own certificate and accepts the client
//  certificate Sunshine paired, so a PC already paired in Moonlight needs
//  no PIN. Otherwise, or when Sunshine does not know this device, the
//  bearer token of a PIN pairing. The decisions are kept apart from the
//  network so they can be tested.
//

import CryptoKit
import Foundation
import Security

enum SunlightAuthMode: String, Codable, Equatable {
    /// Moonlight's client certificate, paired in Sunshine; no token.
    case sunshine
    /// The bearer token of a PIN pairing.
    case token
}

/// GET /v1/me: how the request was authenticated.
struct SunlightMe: Decodable, Equatable {
    struct Device: Decodable, Equatable {
        var id: String?
        var name: String?
    }
    var device: Device?
    var auth: String?
}

/// The TLS client identity Moonlight pairs with Sunshine (client.p12).
struct SunlightClientIdentity {
    let identity: SecIdentity
    let certificates: [SecCertificate]

    /// Moonlight's PKCS#12 password (HttpManager getClientCertificate).
    static let moonlightPassword = "limelight"

    /// Decodes a PKCS#12. Touches the keychain machinery: never call it on
    /// the main thread.
    static func load(p12: Data, password: String = moonlightPassword) -> SunlightClientIdentity? {
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        // Never into a keychain (already so on iOS; on macOS it could
        // prompt for the login keychain).
        if #available(iOS 18, macOS 15, *) { options[kSecImportToMemoryOnly as String] = true }
        var items: CFArray?
        guard SecPKCS12Import(p12 as CFData, options as CFDictionary, &items) == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let value = first[kSecImportItemIdentity as String] else { return nil }
        let identity = value as! SecIdentity
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        return SunlightClientIdentity(identity: identity, certificates: certificate.map { [$0] } ?? [])
    }

    var credential: URLCredential {
        URLCredential(identity: identity, certificates: certificates, persistence: .forSession)
    }
}

enum SunlightAuth {
    static let feature = "sunshine_pairing"

    /// SHA-256 of a DER certificate, as Sunlight publishes fingerprints.
    static func fingerprint(ofDER der: Data) -> String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    /// Sunlight serves the very certificate Moonlight pinned when it paired
    /// with this Sunshine host, and accepts Sunshine's client certificates.
    static func servesSunshineCertificate(info: SunlightInfo, sunshineCertificate: Data?) -> Bool {
        guard info.features?.contains(feature) == true,
              let der = sunshineCertificate, !der.isEmpty,
              let served = normalizedFingerprint(info.fingerprint) else { return false }
        return served == fingerprint(ofDER: der)
    }

    /// The modes to try, best first. Empty: pair with a PIN.
    static func modes(info: SunlightInfo, sunshineCertificate: Data?, hasClientIdentity: Bool,
                      hasToken: Bool, sunshineAllowed: Bool = true) -> [SunlightAuthMode] {
        var modes: [SunlightAuthMode] = []
        if sunshineAllowed, hasClientIdentity, servesSunshineCertificate(info: info, sunshineCertificate: sunshineCertificate) {
            modes.append(.sunshine)
        }
        if hasToken { modes.append(.token) }
        return modes
    }

    /// The certificate to pin from now on: the one already pinned, or
    /// Sunshine's (Moonlight trusts it through its own pairing). Anything
    /// else is a changed certificate.
    static func trustedFingerprint(observed: String?, pinned: String?, sunshineCertificate: Data?) -> String? {
        guard let observed = normalizedFingerprint(observed) else { return nil }
        if let pinned = normalizedFingerprint(pinned), pinned == observed { return observed }
        if let der = sunshineCertificate, !der.isEmpty, fingerprint(ofDER: der) == observed { return observed }
        // Nothing pinned yet (address typed by hand): first use.
        return pinned == nil ? observed : nil
    }

    /// /v1/me confirms the mode the request used.
    static func confirms(_ me: SunlightMe, _ mode: SunlightAuthMode) -> Bool {
        me.auth == mode.rawValue
    }

    enum UnauthorizedOutcome: Equatable {
        /// Try the next mode (a token left from a PIN pairing).
        case retry(SunlightAuthMode)
        /// Back to unpaired, offering a PIN. `deleteToken` when the token
        /// itself was refused; `sunshineRefused` when Sunshine no longer
        /// knows this device.
        case unpaired(deleteToken: Bool, sunshineRefused: Bool)
    }

    /// A 401 while using `mode`, `modes` being what `modes(...)` returned.
    static func afterUnauthorized(_ mode: SunlightAuthMode, modes: [SunlightAuthMode]) -> UnauthorizedOutcome {
        if let i = modes.firstIndex(of: mode), i + 1 < modes.count { return .retry(modes[i + 1]) }
        return .unpaired(deleteToken: mode == .token, sunshineRefused: mode == .sunshine)
    }

    enum ForgetAction: Equatable {
        /// DELETE /v1/pair, then forget locally.
        case revokeToken
        /// Forget locally only. `sunshine`: unpairing is done in Sunshine,
        /// and DELETE /v1/pair would answer 409 sunshine_paired.
        case localOnly(sunshine: Bool)
    }

    static func forgetAction(mode: SunlightAuthMode?, hasToken: Bool, supportsUnpair: Bool) -> ForgetAction {
        switch mode {
        case .sunshine: return .localOnly(sunshine: true)
        case .token, nil: return hasToken && supportsUnpair ? .revokeToken : .localOnly(sunshine: false)
        }
    }
}
