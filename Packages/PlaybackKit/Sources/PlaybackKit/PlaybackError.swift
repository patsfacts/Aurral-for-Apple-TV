import Foundation

public enum PlaybackError: Error, LocalizedError, Equatable {
    case http(Int)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .http(401): "You’ve been signed out. Sign in again to keep listening."
        case .http(404): "Aurral couldn’t find this track."
        case .http(let status): "The server couldn’t send this file (\(status))."
        case .unreadable: "This file couldn’t be played."
        }
    }
}

/// Why there's no more music to follow on.
public enum Supply {
    case asking, gaveUp
    /// The server is back, but nobody has pressed Play.
    case reached

    var message: String? {
        switch self {
        case .asking: "Can’t reach the server. Trying again…"
        case .gaveUp: "Can’t reach the server. Press Play to try again."
        case .reached: nil
        }
    }
}

/// What a failure says about whether trying again could help.
enum Trouble: Equatable {
    /// The server can't be reached, or says it's not ready. Worth waiting for.
    case away
    /// Something went wrong along the way. Worth a few more tries.
    case hiccup
    case signedOut
    /// The song itself can't be played.
    case song

    init(_ error: Error) {
        if let error = error as? PlaybackError {
            self = switch error {
            case .http(401): .signedOut
            case .http(408), .http(429), .http(502...504): .away
            case .http(500...): .hiccup
            case .http, .unreadable: .song
            }
        } else if let error = error as? URLError {
            self = switch error.code {
            case .networkConnectionLost, .badServerResponse, .cannotParseResponse, .zeroByteResource: .hiccup
            case .badURL, .unsupportedURL, .httpTooManyRedirects, .fileDoesNotExist, .cannotCreateFile, .cannotWriteToFile: .song
            default: .away
            }
        } else {
            self = .song
        }
    }

    /// AVPlayer doesn't say why a song failed, so this asks the server for a
    /// little of it. No answer means there's nothing wrong with the file's address.
    static func check(_ url: URL) async -> Error? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("bytes=0-1", forHTTPHeaderField: "Range")
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            bytes.task.cancel()
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200..<300).contains(status) ? nil : PlaybackError.http(status)
        } catch {
            return error
        }
    }
}
