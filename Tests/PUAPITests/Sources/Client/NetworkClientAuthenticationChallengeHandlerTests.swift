//
//  NetworkClientAuthenticationChallengeHandlerTests.swift
//
//  Created by PayU S.A. on 01/12/2026.
//  Copyright © 2026 PayU S.A. All rights reserved.
//

import XCTest
import Security
@testable import PUAPI

#if canImport(PUCore)
import PUCore
#endif

/// Certificate chains in `Data/Files` were captured from the live hosts:
/// - `prod-*`: mobilesdk.platnosci.pl → DigiCert G2 TLS EU RSA4096 SHA384 2022 CA1 → DigiCert Global Root G2,
/// - `snd-*`: mobilesdk.snd.platnosci.pl → DigiCert G5 TLS EU RSA4096 SHA384 2022 CA1 → DigiCert TLS RSA4096 Root G5
///   (`snd-cross-signed-root-g5` is Root G5 cross-signed by DigiCert Global Root G2),
/// - `self-signed-leaf`: generated locally for mobilesdk.platnosci.pl, not issued by any bundled root.
///
/// Trusts are evaluated at a fixed date with network fetching disabled, so the tests don't depend on the current date
/// or on connectivity.
final class NetworkClientAuthenticationChallengeHandlerTests: XCTestCase {

  // MARK: - Accepted
  func testShouldAcceptProductionChainAnchoredInRootG2() throws {
    let trust = try makeTrust(["prod-leaf", "prod-intermediate"])

    let result = evaluate(trust, environment: .production)

    XCTAssertEqual(result.disposition, .useCredential)
    XCTAssertNotNil(result.credential)
  }

  func testShouldAcceptSandboxChainSentByServerWithBundledCertificates() throws {
    let trust = try makeTrust(["snd-leaf", "snd-intermediate", "snd-cross-signed-root-g5"])

    let result = evaluate(trust, environment: .sandbox)

    XCTAssertEqual(result.disposition, .useCredential)
    XCTAssertNotNil(result.credential)
  }

  func testShouldAcceptSandboxChainAnchoredInRootG5() throws {
    let trust = try makeTrust(["snd-leaf", "snd-intermediate"])

    let result = evaluate(trust, environment: .sandbox, certificates: try bundled("digicert-tls-rsa4096-root-g5"))

    XCTAssertEqual(result.disposition, .useCredential)
    XCTAssertNotNil(result.credential)
  }

  func testShouldAcceptSandboxChainThroughCrossSignedRootG5WhenOnlyRootG2IsBundled() throws {
    let trust = try makeTrust(["snd-leaf", "snd-intermediate", "snd-cross-signed-root-g5"])

    let result = evaluate(trust, environment: .sandbox, certificates: try bundled("digicert-global-root-g2"))

    XCTAssertEqual(result.disposition, .useCredential)
    XCTAssertNotNil(result.credential)
  }

  func testShouldAcceptSandboxChainWithoutCrossSignedRootG5WithBundledCertificates() throws {
    let trust = try makeTrust(["snd-leaf", "snd-intermediate"])

    let result = evaluate(trust, environment: .sandbox)

    XCTAssertEqual(result.disposition, .useCredential)
    XCTAssertNotNil(result.credential)
  }

  // MARK: - Rejected
  func testShouldRejectChainNotIssuedByBundledRootEvenWhenBundledRootIsAppended() throws {
    let rootG2 = try XCTUnwrap(NetworkClientCertificate.certificate(name: "digicert-global-root-g2")?.certificate)
    let trust = try makeTrust([try fixture("self-signed-leaf"), rootG2])

    let result = evaluate(trust, environment: .production)

    XCTAssertEqual(result.disposition, .cancelAuthenticationChallenge)
    XCTAssertNil(result.credential)
  }

  func testShouldRejectChainIssuedForDifferentHost() throws {
    let trust = try makeTrust(["prod-leaf", "prod-intermediate"])

    let result = evaluate(trust, environment: .sandbox)

    XCTAssertEqual(result.disposition, .cancelAuthenticationChallenge)
    XCTAssertNil(result.credential)
  }

  func testShouldRejectExpiredChain() throws {
    // prod-leaf is valid until 19/06/2027
    let trust = try makeTrust(["prod-leaf", "prod-intermediate"], date: date("2027-07-01T00:00:00Z"))

    let result = evaluate(trust, environment: .production)

    XCTAssertEqual(result.disposition, .cancelAuthenticationChallenge)
    XCTAssertNil(result.credential)
  }

  func testShouldRejectWhenNoCertificatesAreBundled() throws {
    let trust = try makeTrust(["prod-leaf", "prod-intermediate"])

    let result = evaluate(trust, environment: .production, certificates: [])

    XCTAssertEqual(result.disposition, .cancelAuthenticationChallenge)
    XCTAssertNil(result.credential)
  }

  func testShouldRejectChallengeOtherThanServerTrust() throws {
    let trust = try makeTrust(["prod-leaf", "prod-intermediate"])

    let result = evaluate(trust, environment: .production, authenticationMethod: NSURLAuthenticationMethodHTTPBasic)

    XCTAssertEqual(result.disposition, .cancelAuthenticationChallenge)
    XCTAssertNil(result.credential)
  }

  func testShouldRejectChallengeWithoutServerTrust() throws {
    let result = evaluate(nil, environment: .production)

    XCTAssertEqual(result.disposition, .cancelAuthenticationChallenge)
    XCTAssertNil(result.credential)
  }
}

// MARK: - Helpers
private extension NetworkClientAuthenticationChallengeHandlerTests {
  func evaluate(
    _ trust: SecTrust?,
    environment: Environment,
    certificates: [NetworkClientCertificate] = NetworkClientCertificate.certificates(),
    authenticationMethod: String = NSURLAuthenticationMethodServerTrust
  ) -> (disposition: URLSession.AuthChallengeDisposition, credential: URLCredential?) {
    let configuration = NetworkClientConfiguration(environment: environment)
    let sut = NetworkClientAuthenticationChallengeHandler(configuration: configuration, certificates: certificates)
    let protectionSpace = ServerTrustProtectionSpace(
      host: configuration.baseUrl.host ?? "",
      trust: trust,
      authenticationMethod: authenticationMethod)
    let challenge = URLAuthenticationChallenge(
      protectionSpace: protectionSpace,
      proposedCredential: nil,
      previousFailureCount: 0,
      failureResponse: nil,
      error: nil,
      sender: ChallengeSender())

    var result: (URLSession.AuthChallengeDisposition, URLCredential?)?
    sut.urlSession(URLSession.shared, didReceive: challenge) { result = ($0, $1) }

    guard let result else {
      XCTFail("completionHandler was not called")
      return (.performDefaultHandling, nil)
    }
    return result
  }

  func makeTrust(_ names: [String], date: Date? = nil) throws -> SecTrust {
    try makeTrust(names.map(fixture), date: date)
  }

  func makeTrust(_ certificates: [SecCertificate], date: Date? = nil) throws -> SecTrust {
    var trust: SecTrust?
    XCTAssertEqual(
      SecTrustCreateWithCertificates(certificates as CFArray, SecPolicyCreateBasicX509(), &trust),
      errSecSuccess)

    let unwrapped = try XCTUnwrap(trust)
    SecTrustSetVerifyDate(unwrapped, (date ?? self.date("2026-12-15T12:00:00Z")) as CFDate)
    SecTrustSetNetworkFetchAllowed(unwrapped, false)
    return unwrapped
  }

  func fixture(_ name: String) throws -> SecCertificate {
    let url = try XCTUnwrap(Bundle.current(.PUAPITests).url(forResource: name, withExtension: "cer"))
    let data = try Data(contentsOf: url)
    return try XCTUnwrap(SecCertificateCreateWithData(nil, data as CFData))
  }

  func bundled(_ names: String...) throws -> [NetworkClientCertificate] {
    try names.map { try XCTUnwrap(NetworkClientCertificate.certificate(name: $0), "Missing \($0).cer in PUAPI") }
  }

  func date(_ string: String) -> Date {
    ISO8601DateFormatter().date(from: string)!
  }
}

private final class ServerTrustProtectionSpace: URLProtectionSpace {
  private let trust: SecTrust?

  init(host: String, trust: SecTrust?, authenticationMethod: String) {
    self.trust = trust
    super.init(
      host: host,
      port: 443,
      protocol: NSURLProtectionSpaceHTTPS,
      realm: nil,
      authenticationMethod: authenticationMethod)
  }

  required init?(coder: NSCoder) {
    nil
  }

  override var serverTrust: SecTrust? {
    trust
  }
}

private final class ChallengeSender: NSObject, URLAuthenticationChallengeSender {
  func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
  func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
  func cancel(_ challenge: URLAuthenticationChallenge) {}
}
