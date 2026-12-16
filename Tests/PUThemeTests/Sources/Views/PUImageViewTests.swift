//
//  PUImageViewTests.swift
//
//  Created by PayU S.A. on 14/12/2026.
//  Copyright © 2026 PayU S.A. All rights reserved.
//

import XCTest
@testable import PUTheme

#if canImport(PUCore)
import PUCore
#endif

final class PUImageViewTests: XCTestCase {

  // MARK: - Private Properties
  private let urlA = "https://example.com/a.png"
  private let urlB = "https://example.com/b.png"
  private var imageLoader: PUImageLoaderProtocolMock!
  private var completions: [URL: (UIImage) -> Void]!
  private var cancelledURLs: [URL]!
  private var sut: PUImageView!

  // MARK: - Lifecycle
  override func setUp() {
    super.setUp()
    completions = [:]
    cancelledURLs = []
    imageLoader = PUImageLoaderProtocolMock()
    imageLoader.loadImageHandler = { [unowned self] url, completion in
      completions[url] = completion
      return PUImageLoaderTask { [unowned self] in cancelledURLs.append(url) }
    }
    sut = PUImageView()
    sut.imageLoader = imageLoader
  }

  // MARK: - Tests
  func testShouldSetLoadedImage() {
    let image = makeImage()

    sut.brandImageProvider = .url(urlA)
    complete(urlA, with: image)

    XCTAssertEqual(imageLoader.loadImageArgValues.last, URL(string: urlA))
    XCTAssertTrue(sut.image === image)
  }

  func testShouldClearPreviousImageWhenLoadingStarts() {
    sut.image = makeImage()

    sut.brandImageProvider = .url(urlA)

    XCTAssertNil(sut.image)
  }

  func testShouldIgnoreImageLoadedForPreviousURL() {
    let imageB = makeImage()

    sut.brandImageProvider = .url(urlA)
    sut.brandImageProvider = .url(urlB)
    complete(urlA, with: makeImage())

    XCTAssertNil(sut.image)

    complete(urlB, with: imageB)

    XCTAssertTrue(sut.image === imageB)
  }

  func testShouldCancelPreviousLoadWhenURLChanges() {
    sut.brandImageProvider = .url(urlA)
    sut.brandImageProvider = .url(urlB)

    XCTAssertEqual(cancelledURLs, [URL(string: urlA)])
  }

  func testShouldCancelLoadAndKeepAssetWhenProviderChangesToAsset() {
    let asset = makeImage()

    sut.brandImageProvider = .url(urlA)
    sut.brandImageProvider = .asset(asset, .center)
    complete(urlA, with: makeImage())

    XCTAssertEqual(cancelledURLs, [URL(string: urlA)])
    XCTAssertTrue(sut.image === asset)
  }

  func testPrepareForReuseShouldCancelLoadAndIgnoreItsResult() {
    sut.brandImageProvider = .url(urlA)

    sut.prepareForReuse()
    complete(urlA, with: makeImage())

    XCTAssertEqual(cancelledURLs, [URL(string: urlA)])
    XCTAssertNil(sut.image)
  }

  func testShouldSetImageSynchronouslyWhenLoaderCompletesImmediately() {
    let image = makeImage()
    imageLoader.loadImageHandler = { _, completion in
      completion(image)
      return nil
    }

    sut.brandImageProvider = .url(urlA)

    XCTAssertTrue(sut.image === image)
  }

  // MARK: - Helpers
  private func complete(_ url: String, with image: UIImage) {
    completions[URL(string: url)!]?(image)
  }

  private func makeImage() -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
  }
}
