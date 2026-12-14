//
//  ScreenCaptureProtectedView.swift
//
//  Created by PayU S.A.
//  Copyright © 2026 PayU S.A. All rights reserved.
//

import UIKit

/// Container that hides its content from screenshots and screen recordings.
final class ScreenCaptureProtectedView: UIView {

  // MARK: - Public Properties
  let isProtected: Bool

  // MARK: - Private Properties
  private let secureTextField: UITextField?

  // MARK: - Initialization
  init(contentView: UIView) {
    let secureTextField = SecureTextField()
    let secureContainer = Self.secureContainer(of: secureTextField)

    self.secureTextField = secureContainer == nil ? nil : secureTextField
    self.isProtected = secureContainer != nil
    super.init(frame: .zero)

    if let secureContainer {
      secureContainer.isUserInteractionEnabled = true
      secureContainer.addSubview(contentView)
      contentView.pinEdges()
      addSubview(secureContainer)
      secureContainer.pinEdges()
    } else {
      addSubview(contentView)
      contentView.pinEdges()
    }
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: - Internal Methods
  static func secureContainer(of textField: UITextField) -> UIView? {
    textField.isSecureTextEntry = true
    return textField.subviews.first { subview in
      type(of: subview).description().contains("CanvasView")
    }
  }
}

// MARK: - SecureTextField
private final class SecureTextField: UITextField {
  override var canBecomeFirstResponder: Bool { false }
  override func becomeFirstResponder() -> Bool { false }
}
