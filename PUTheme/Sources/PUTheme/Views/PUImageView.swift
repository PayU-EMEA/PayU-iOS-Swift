//
//  PUImageView.swift
//
//  Created by PayU S.A. on 21/11/2022.
//  Copyright © 2022 PayU S.A. All rights reserved.
//

import UIKit

#if canImport(PUCore)
import PUCore
#endif

public class PUImageView: UIImageView {

  // MARK: - Public Properties
  public var brandImageProvider: BrandImageProvider? {
    didSet {
      setupWithBrandImageProvider()
    }
  }

  // MARK: - Internal Properties
  var imageLoader: PUImageLoaderProtocol = PUImageLoader.shared

  // MARK: - Private Properties
  private var loadTask: PUImageLoaderTask?
  private var currentURL: URL?

  // MARK: - Initialization
  public convenience init(brandImageProvider: BrandImageProvider?) {
    self.init(frame: .zero)
    self.brandImageProvider = brandImageProvider
    setupWithBrandImageProvider()
  }

  // MARK: - Public Methods
  public func prepareForReuse() {
    cancelLoading()
  }

  // MARK: - Private Methods
  private func cancelLoading() {
    loadTask?.cancel()
    loadTask = nil
    currentURL = nil
  }

  private func loadImage(from urlString: String) {
    // Clear the previous image, so a reused view never shows a stale one
    // (e.g. when the new image fails to load).
    image = nil
    currentURL = URL(string: urlString)
    guard let url = currentURL else { return }

    loadTask = imageLoader.loadImage(from: url) { [weak self] image in
      guard let self = self, self.currentURL == url else { return }

      self.image = image
      self.loadTask = nil
    }
  }

  private func setupWithBrandImageProvider() {
    cancelLoading()
    guard let brandImageProvider = brandImageProvider else { return }

    switch brandImageProvider {
      case .asset(let image, let contentMode):
        self.image = image
        self.tintColor = PUTheme.theme.colorTheme.primary2
        self.contentMode = contentMode
      case .dynamicAsset(let imageFn, let contentMode):
        self.image = imageFn()
        self.tintColor = PUTheme.theme.colorTheme.primary2
        self.contentMode = contentMode
      case .dynamic:
        guard let url = brandImageProvider.url else { return }
        loadImage(from: url)
        self.contentMode = .scaleAspectFit
      case .url(let url):
        guard let url = url else { return }
        loadImage(from: url)
        self.contentMode = .scaleAspectFit
    }
  }

  // MARK: - Overrides
  public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    setupWithBrandImageProvider()
  }
}
