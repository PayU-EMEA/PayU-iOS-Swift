//
//  PUImageLoader.swift
//
//  Created by PayU S.A. on 26/11/2026.
//  Copyright © 2026 PayU S.A. All rights reserved.
//

import CryptoKit
import UIKit

/// Cancellable handle of a single ``PUImageLoaderProtocol/loadImage(from:completion:)`` call.
final class PUImageLoaderTask {

  // MARK: - Private Properties
  private let onCancel: () -> Void

  // MARK: - Initialization
  init(onCancel: @escaping () -> Void) {
    self.onCancel = onCancel
  }

  // MARK: - Public Methods
  func cancel() {
    onCancel()
  }
}

/// @mockable
protocol PUImageLoaderProtocol: AnyObject {
  /// Loads the image from memory cache, disk cache or network.
  ///
  /// `completion` is called on the main thread and only when the image was loaded.
  /// When the image is in memory cache, `completion` is called synchronously and `nil` is returned.
  @discardableResult
  func loadImage(from url: URL, completion: @escaping (UIImage) -> Void) -> PUImageLoaderTask?
}

/// Downloads the data of a remote image.
protocol PUImageDataLoading {
  /// Starts the download. `completion` may be called on any thread, and is not called after cancellation.
  /// - Returns: Closure that cancels the download.
  func loadData(from url: URL, completion: @escaping (Data?, URLResponse?) -> Void) -> () -> Void
}

extension URLSession: PUImageDataLoading {
  func loadData(from url: URL, completion: @escaping (Data?, URLResponse?) -> Void) -> () -> Void {
    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    let task = dataTask(with: request) { data, response, error in
      if (error as? URLError)?.code == .cancelled { return }
      completion(data, response)
    }
    task.resume()
    return task.cancel
  }
}

/// Loads remote images with a memory cache and a disk cache in `Caches/PUSDK/Images`.
///
/// Disk entries expire after 7 days without access, and the disk cache is trimmed
/// to 20 MB (oldest entries first) on initialization.
/// Concurrent loads of the same URL share one network request.
final class PUImageLoader: PUImageLoaderProtocol {

  // MARK: - Constants
  private struct Constants {
    static let diskTimeToLive: TimeInterval = 7 * 24 * 60 * 60
    static let diskSizeLimit = 20 * 1024 * 1024
  }

  // MARK: - Public Properties
  static let shared = PUImageLoader()

  // MARK: - Private Properties
  private let dataLoader: PUImageDataLoading
  private let cache = NSCache<NSURL, UIImage>()
  private let directory: URL

  /// Guards `loads`; disk access and decoding run on it as well, off the main thread.
  private let queue = DispatchQueue(label: "com.payu.PUTheme.PUImageLoader", qos: .userInitiated)
  private var loads: [URL: Load] = [:]

  // MARK: - Initialization
  init(
    dataLoader: PUImageDataLoading = URLSession(configuration: .ephemeral),
    memoryLimit: Int = 20 * 1024 * 1024,
    directory: URL? = nil
  ) {
    self.dataLoader = dataLoader
    self.directory = directory
      ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PUSDK/Images", isDirectory: true)
    cache.totalCostLimit = memoryLimit
    DispatchQueue.global(qos: .utility).async { [weak self] in
      self?.clearDiskIfNeeded()
    }
  }

  // MARK: - PUImageLoaderProtocol
  @discardableResult
  func loadImage(from url: URL, completion: @escaping (UIImage) -> Void) -> PUImageLoaderTask? {
    if let image = cache.object(forKey: url as NSURL) {
      completion(image)
      return nil
    }

    let id = UUID()
    queue.async { self.start(url, id: id, completion: completion) }
    return PUImageLoaderTask { [weak self] in
      self?.queue.async { self?.cancel(url, id: id) }
    }
  }
}

// MARK: - Load
private extension PUImageLoader {
  final class Load {
    var cancel: (() -> Void)?
    var completions: [UUID: (UIImage) -> Void] = [:]
  }

  /// Runs on `queue`.
  func start(_ url: URL, id: UUID, completion: @escaping (UIImage) -> Void) {
    if let load = loads[url] {
      load.completions[id] = completion
      return
    }

    let load = Load()
    load.completions[id] = completion
    loads[url] = load

    if let image = readFromDisk(url) {
      store(image, for: url)
      finish(load, for: url, with: image)
      return
    }

    load.cancel = dataLoader.loadData(from: url) { [weak self] data, response in
      self?.queue.async {
        guard let self = self else { return }
        let image = self.decode(data, response: response)
        if let image = image, let data = data {
          self.store(image, for: url)
          self.writeToDisk(data, for: url)
        }
        self.finish(load, for: url, with: image)
      }
    }
  }

  /// Runs on `queue`.
  func finish(_ load: Load, for url: URL, with image: UIImage?) {
    // The load may have been cancelled and replaced by a new one for the same URL.
    guard loads[url] === load else { return }
    loads[url] = nil

    guard let image = image else { return }
    let completions = Array(load.completions.values)
    DispatchQueue.main.async {
      completions.forEach { $0(image) }
    }
  }

  /// Runs on `queue`.
  func cancel(_ url: URL, id: UUID) {
    guard let load = loads[url] else { return }
    load.completions[id] = nil

    guard load.completions.isEmpty else { return }
    load.cancel?()
    loads[url] = nil
  }

  func decode(_ data: Data?, response: URLResponse?) -> UIImage? {
    let isSuccess = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? true
    guard isSuccess, let data = data, let image = UIImage(data: data) else { return nil }
    return image.preparingForDisplay() ?? image
  }

  func store(_ image: UIImage, for url: URL) {
    let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
    cache.setObject(image, forKey: url as NSURL, cost: cost)
  }
}

// MARK: - Disk
private extension PUImageLoader {
  /// SHA-256 keeps the file name at 64 characters, regardless of the URL length.
  func fileURL(for url: URL) -> URL {
    let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
    let name = digest.map { String(format: "%02x", $0) }.joined()
    return directory.appendingPathComponent(name)
  }

  func readFromDisk(_ url: URL) -> UIImage? {
    let file = fileURL(for: url)
    guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
          Date().timeIntervalSince(modified) < Constants.diskTimeToLive,
          let data = try? Data(contentsOf: file),
          let image = UIImage(data: data)
    else { return nil }

    try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
    return image.preparingForDisplay() ?? image
  }

  func writeToDisk(_ data: Data, for url: URL) {
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try? data.write(to: fileURL(for: url), options: .atomic)
  }

  func clearDiskIfNeeded() {
    let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
    let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
    var files = urls.map { url -> (url: URL, size: Int, date: Date) in
      let values = try? url.resourceValues(forKeys: Set(keys))
      return (url, values?.fileSize ?? 0, values?.contentModificationDate ?? .distantPast)
    }
    var size = files.reduce(0) { $0 + $1.size }
    guard size > Constants.diskSizeLimit else { return }

    files.sort { $0.date < $1.date }
    for file in files where size > Constants.diskSizeLimit {
      try? FileManager.default.removeItem(at: file.url)
      size -= file.size
    }
  }
}
