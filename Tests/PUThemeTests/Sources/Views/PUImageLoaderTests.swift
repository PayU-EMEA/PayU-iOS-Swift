//
//  PUImageLoaderTests.swift
//
//  Created by PayU S.A. on 26/11/2026.
//  Copyright © 2026 PayU S.A. All rights reserved.
//

import XCTest
@testable import PUTheme

final class PUImageLoaderTests: XCTestCase {

  // MARK: - Private Properties
  private let url = URL(string: "https://example.com/logo.png")!
  private var directory: URL!
  private var dataLoader: FakeDataLoader!
  private var requestCount: Int { dataLoader.requestCount }

  // MARK: - Lifecycle
  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString, isDirectory: true)
    dataLoader = FakeDataLoader()
    dataLoader.response = { [unowned self] url in
      (makePNG(), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
    }
  }

  override func tearDownWithError() throws {
    dataLoader = nil
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - Network
  func testLoadImageShouldDownloadImageAndCallCompletionOnMainThread() {
    let sut = makeSUT()
    let completed = expectation(description: "completion")

    sut.loadImage(from: url) { image in
      XCTAssertTrue(Thread.isMainThread)
      XCTAssertNotNil(image)
      completed.fulfill()
    }

    wait(for: [completed], timeout: 2)
    XCTAssertEqual(requestCount, 1)
  }

  func testLoadImageShouldNotCallCompletionNorSaveFileWhenStatusCodeIsNotSuccessful() throws {
    dataLoader.response = { url in
      (Data(), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil))
    }
    let sut = makeSUT()
    let notCompleted = expectation(description: "completion")
    notCompleted.isInverted = true

    sut.loadImage(from: url) { _ in notCompleted.fulfill() }

    wait(for: [notCompleted], timeout: 0.5)
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
  }

  func testLoadImageShouldNotCallCompletionWhenDataIsNotImage() throws {
    dataLoader.response = { url in
      (Data("html".utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
    }
    let sut = makeSUT()
    let notCompleted = expectation(description: "completion")
    notCompleted.isInverted = true

    sut.loadImage(from: url) { _ in notCompleted.fulfill() }

    wait(for: [notCompleted], timeout: 0.5)
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
  }

  // MARK: - Concurrent Loads
  func testLoadImageShouldShareOneRequestForConcurrentLoadsOfSameURL() {
    dataLoader.holdResponses()
    let sut = makeSUT()
    let completed = expectation(description: "completion")
    completed.expectedFulfillmentCount = 2

    sut.loadImage(from: url) { _ in completed.fulfill() }
    sut.loadImage(from: url) { _ in completed.fulfill() }
    dataLoader.releaseResponses()

    wait(for: [completed], timeout: 2)
    XCTAssertEqual(requestCount, 1)
  }

  func testLoadImageShouldCompleteRemainingLoadWhenOtherLoadOfSameURLIsCancelled() {
    dataLoader.holdResponses()
    let sut = makeSUT()
    let cancelledCompleted = expectation(description: "cancelled completion")
    cancelledCompleted.isInverted = true
    let completed = expectation(description: "completion")

    let task = sut.loadImage(from: url) { _ in cancelledCompleted.fulfill() }
    sut.loadImage(from: url) { _ in completed.fulfill() }
    task?.cancel()
    dataLoader.releaseResponses()

    wait(for: [completed], timeout: 2)
    wait(for: [cancelledCompleted], timeout: 0.2)
    XCTAssertEqual(requestCount, 1)
  }

  func testLoadImageShouldNotCallCompletionWhenCancelled() {
    dataLoader.holdResponses()
    let sut = makeSUT()
    let notCompleted = expectation(description: "completion")
    notCompleted.isInverted = true

    let task = sut.loadImage(from: url) { _ in notCompleted.fulfill() }
    task?.cancel()
    dataLoader.releaseResponses()

    wait(for: [notCompleted], timeout: 0.5)
  }

  func testLoadImageShouldStartNewRequestAfterPreviousLoadOfSameURLIsCancelled() {
    dataLoader.holdResponses()
    let sut = makeSUT()
    let completed = expectation(description: "completion")

    let task = sut.loadImage(from: url) { _ in }
    task?.cancel()
    sut.loadImage(from: url) { _ in completed.fulfill() }
    dataLoader.releaseResponses()

    wait(for: [completed], timeout: 2)
  }

  // MARK: - Memory Cache
  func testLoadImageShouldUseMemoryCacheOnSecondLoad() {
    let sut = makeSUT()
    load(url, with: sut)
    var completed = false

    let task = sut.loadImage(from: url) { _ in completed = true }

    XCTAssertNil(task)
    XCTAssertTrue(completed)
    XCTAssertEqual(requestCount, 1)
  }

  // MARK: - Disk Cache
  func testLoadImageShouldSaveDownloadedImageOnDisk() throws {
    let sut = makeSUT()

    load(url, with: sut)

    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 1)
  }

  func testLoadImageShouldUseDiskCacheWhenMemoryCacheIsEmpty() {
    load(url, with: makeSUT())
    let completed = expectation(description: "completion")

    makeSUT().loadImage(from: url) { _ in
      XCTAssertTrue(Thread.isMainThread)
      completed.fulfill()
    }

    wait(for: [completed], timeout: 2)
    XCTAssertEqual(requestCount, 1)
  }

  func testLoadImageShouldUseFixedLengthFileNameForLongURL() throws {
    let longURL = URL(string: "https://example.com/" + String(repeating: "a", count: 500) + ".png")!

    load(longURL, with: makeSUT())
    load(longURL, with: makeSUT())

    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    XCTAssertEqual(files.count, 1)
    XCTAssertEqual(files.first?.count, 64)
    XCTAssertEqual(requestCount, 1)
  }

  func testLoadImageShouldIgnoreDiskFileOlderThan7Days() throws {
    load(url, with: makeSUT())
    try setModificationDate(Date(timeIntervalSinceNow: -8 * 24 * 60 * 60))

    load(url, with: makeSUT())

    XCTAssertEqual(requestCount, 2)
  }

  func testLoadImageShouldUseDiskFileYoungerThan7Days() throws {
    load(url, with: makeSUT())
    try setModificationDate(Date(timeIntervalSinceNow: -6 * 24 * 60 * 60))

    load(url, with: makeSUT())

    XCTAssertEqual(requestCount, 1)
  }

  func testLoadImageShouldRefreshModificationDateWhenReadingFromDisk() throws {
    load(url, with: makeSUT())
    let old = Date(timeIntervalSinceNow: -5 * 24 * 60 * 60)
    try setModificationDate(old)

    load(url, with: makeSUT())

    XCTAssertGreaterThan(try modificationDate(), old.addingTimeInterval(24 * 60 * 60))
  }

  func testInitShouldRemoveOldestFilesUntilSizeIsWithin20MB() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (name, daysAgo) in [("oldest", 3), ("middle", 2), ("newest", 1)] {
      let file = directory.appendingPathComponent(name)
      try Data(count: 8 * 1024 * 1024).write(to: file)
      try FileManager.default.setAttributes(
        [.modificationDate: Date(timeIntervalSinceNow: -Double(daysAgo) * 24 * 60 * 60)],
        ofItemAtPath: file.path
      )
    }
    let removed = expectation(for: NSPredicate { [directory] _, _ in
      !FileManager.default.fileExists(atPath: directory!.appendingPathComponent("oldest").path)
    }, evaluatedWith: nil)

    let sut = makeSUT()

    wait(for: [removed], timeout: 2)
    withExtendedLifetime(sut) {}
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("oldest").path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("middle").path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("newest").path))
  }

  func testInitShouldKeepFilesWhenSizeDoesNotExceed20MB() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(count: 1024).write(to: directory.appendingPathComponent("small"))
    let sut = makeSUT()
    let notRemoved = expectation(for: NSPredicate { [directory] _, _ in
      !FileManager.default.fileExists(atPath: directory!.appendingPathComponent("small").path)
    }, evaluatedWith: nil)
    notRemoved.isInverted = true

    wait(for: [notRemoved], timeout: 0.5)
    withExtendedLifetime(sut) {}
  }

  // MARK: - Helpers
  private func makeSUT() -> PUImageLoader {
    PUImageLoader(dataLoader: dataLoader, directory: directory)
  }

  private func load(_ url: URL, with sut: PUImageLoader) {
    let completed = expectation(description: "completion")
    sut.loadImage(from: url) { _ in completed.fulfill() }
    wait(for: [completed], timeout: 2)
  }

  private func makePNG() -> Data {
    UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).pngData { _ in }
  }

  private var fileURL: URL {
    get throws {
      let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      return try XCTUnwrap(files.first)
    }
  }

  private func setModificationDate(_ date: Date) throws {
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: try fileURL.path)
  }

  private func modificationDate() throws -> Date {
    try XCTUnwrap(try fileURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
  }
}

// MARK: - FakeDataLoader
/// Responds synchronously with `response`, or holds responses until `releaseResponses()`.
private final class FakeDataLoader: PUImageDataLoading {

  private struct Request {
    let url: URL
    let completion: (Data?, URLResponse?) -> Void
  }

  var response: ((URL) -> (Data?, URLResponse?))?

  private let lock = NSLock()
  private var isHolding = false
  private var held: [UUID: Request] = [:]
  private var _requestCount = 0

  var requestCount: Int { lock.withLock { _requestCount } }

  /// Requests started from now on wait for `releaseResponses()`.
  func holdResponses() {
    lock.withLock { isHolding = true }
  }

  /// Responds to held requests that were not cancelled, and lets the following requests respond immediately.
  func releaseResponses() {
    let released = lock.withLock { () -> [Request] in
      isHolding = false
      defer { held = [:] }
      return Array(held.values)
    }
    released.forEach(respond)
  }

  func loadData(from url: URL, completion: @escaping (Data?, URLResponse?) -> Void) -> () -> Void {
    let id = UUID()
    let request = Request(url: url, completion: completion)
    let shouldHold = lock.withLock { () -> Bool in
      _requestCount += 1
      if isHolding { held[id] = request }
      return isHolding
    }
    if !shouldHold {
      respond(request)
    }
    return { [weak self] in
      self?.lock.withLock { _ = self?.held.removeValue(forKey: id) }
    }
  }

  private func respond(_ request: Request) {
    let (data, response) = response?(request.url) ?? (nil, nil)
    request.completion(data, response)
  }
}
