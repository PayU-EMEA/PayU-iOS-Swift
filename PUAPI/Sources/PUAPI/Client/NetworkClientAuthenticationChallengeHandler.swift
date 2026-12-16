//
//  NetworkClientAuthenticationChallengeHandler.swift
//
//  Created by PayU S.A. on 14/12/2022.
//  Copyright © 2022 PayU S.A. All rights reserved.
//

import Foundation
import Security

class NetworkClientAuthenticationChallengeHandler: NSObject {

  // MARK: - Private Properties
  private let anchorCertificates: [SecCertificate]
  private let configuration: NetworkClientConfiguration

  // MARK: - Initialization
  init(
    configuration: NetworkClientConfiguration,
    certificates: [NetworkClientCertificate] = NetworkClientCertificate.certificates()) {
    self.anchorCertificates = certificates.compactMap { $0.certificate }
    self.configuration = configuration
  }
}

// MARK: - URLSessionDelegate
extension NetworkClientAuthenticationChallengeHandler: URLSessionDelegate {
  func urlSession(
    _ session: URLSession,
    didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {

      guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
            let serverTrust = challenge.protectionSpace.serverTrust,
            let hostname = configuration.baseUrl.host,
            !anchorCertificates.isEmpty else {
        completionHandler(.cancelAuthenticationChallenge, nil)
        return
      }

      guard SecTrustSetPolicies(serverTrust, SecPolicyCreateSSL(true, hostname as CFString)) == errSecSuccess,
            SecTrustSetAnchorCertificates(serverTrust, anchorCertificates as CFArray) == errSecSuccess,
            SecTrustSetAnchorCertificatesOnly(serverTrust, true) == errSecSuccess else {
        completionHandler(.cancelAuthenticationChallenge, nil)
        return
      }

      var error: CFError?
      guard SecTrustEvaluateWithError(serverTrust, &error) else {
        completionHandler(.cancelAuthenticationChallenge, nil)
        return
      }

      completionHandler(.useCredential, URLCredential(trust: serverTrust))
    }
}
