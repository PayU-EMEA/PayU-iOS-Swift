//
//  ScreenCaptureProtectedViewTests.swift
//
//  Created by PayU S.A. on 10/12/2026.
//  Copyright © 2026 PayU S.A. All rights reserved.
//

import XCTest
@testable import PUPaymentCard

/// Screen capture protection relies on UIKit internals (the canvas view of a secure `UITextField`).
/// A failure here means the current iOS version changed those internals and `PaymentCardWidget`
/// is no longer hidden from screenshots and screen recordings.
final class ScreenCaptureProtectedViewTests: XCTestCase {

  func testSecureContainerIsFoundInSecureTextField() {
    let container = ScreenCaptureProtectedView.secureContainer(of: UITextField())
    XCTAssertNotNil(
      container,
      "Secure canvas view not found on iOS \(UIDevice.current.systemVersion). Screen capture protection is broken.")
  }

  func testContentIsEmbeddedInSecureContainer() {
    let contentView = UIView()
    let sut = ScreenCaptureProtectedView(contentView: contentView)

    XCTAssertTrue(sut.isProtected)
    XCTAssertNotNil(contentView.superview)
    XCTAssertFalse(contentView.superview === sut)
    XCTAssertTrue(contentView.superview?.superview === sut)
  }
}
