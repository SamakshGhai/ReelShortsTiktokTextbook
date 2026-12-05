import Foundation
import UIKit

final class BackgroundDownloadManager: NSObject, URLSessionDownloadDelegate {
    static let shared = BackgroundDownloadManager()

    private var session: URLSession!
    private var continuations: [Int: CheckedContinuation<URL, Error>] = [:]
    private let lock = NSLock()
    var systemCompletionHandler: (() -> Void)?

    private override init() {
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: "com.reeltextbook.bgdownload")
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.shouldUseExtendedBackgroundExecution = true
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    /// Drop-in replacement for URLSession.shared.download(from:) that survives app backgrounding.
    func downloadFile(from url: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        return try await downloadFile(for: request)
    }

    func downloadFile(for request: URLRequest) async throws -> URL {
        return try await withCheckedThrowingContinuation { continuation in
            let task = session.downloadTask(with: request)
            lock.lock()
            continuations[task.taskIdentifier] = continuation
            lock.unlock()
            task.resume()
        }
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let tempCopy = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(location.pathExtension.isEmpty ? "mp4" : location.pathExtension)
        do {
            try FileManager.default.moveItem(at: location, to: tempCopy)
            resumeContinuation(for: downloadTask.taskIdentifier, with: .success(tempCopy))
        } catch {
            resumeContinuation(for: downloadTask.taskIdentifier, with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            resumeContinuation(for: task.taskIdentifier, with: .failure(error))
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            self.systemCompletionHandler?()
            self.systemCompletionHandler = nil
        }
    }

    private func resumeContinuation(for taskId: Int, with result: Result<URL, Error>) {
        lock.lock()
        let continuation = continuations.removeValue(forKey: taskId)
        lock.unlock()
        continuation?.resume(with: result)
    }
}
