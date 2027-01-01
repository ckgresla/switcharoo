//
//  NativeVisibilityBridge.swift
//  Hidden Bar
//
//  Copyright © 2026 Console Labs. All rights reserved.
//

import Foundation

// A held native visibility restriction. Hiding lasts until invalidate() or until
// this process exits, when macOS drops it and restores the bar by itself.
protocol NativeVisibilityAssertion: AnyObject {
    func invalidate()
}

protocol NativeVisibilityProviding: AnyObject {
    var isAvailable: Bool { get }

    // Keeps only these system items and apps visible. The completion runs on the
    // main queue.
    func activate(allowedSystemItems: [Int],
                  allowedBundleIdentifiers: [String],
                  completion: @escaping (Result<NativeVisibilityAssertion, Error>) -> Void)
}

final class NativeVisibilityBridge: NativeVisibilityProviding {
    var isAvailable: Bool {
        return HBNativeVisibilityIsAvailable()
    }

    func activate(allowedSystemItems: [Int],
                  allowedBundleIdentifiers: [String],
                  completion: @escaping (Result<NativeVisibilityAssertion, Error>) -> Void) {
        HBNativeVisibilityActivate(allowedSystemItems.map { NSNumber(value: $0) },
                                   allowedBundleIdentifiers) { handle, error in
            if let handle = handle {
                completion(.success(Handle(raw: handle)))
            } else {
                completion(.failure(error ?? NSError(domain: "HBNativeVisibility", code: 2)))
            }
        }
    }

    private final class Handle: NativeVisibilityAssertion {
        private var raw: Any?

        init(raw: Any) {
            self.raw = raw
        }

        func invalidate() {
            guard let raw = raw else { return }
            self.raw = nil
            HBNativeVisibilityInvalidate(raw)
        }

        deinit {
            invalidate()
        }
    }
}

// macOS 27.4 Beta 1 refuses the restriction for good when the process lacks the
// private entitlement behind it: the system service rejects the request, and its
// client library hands back one of these two errors within milliseconds. Only
// these count as a permanent refusal; a timeout or any other failure may pass,
// so those keep the engine recoverable.
enum VisibilityRestrictionRefusal {
    private static let refusals: [(domain: String, code: Int)] = [
        ("MenuBarClientCore.VisibilityRestrictionError", 1),
        ("MenuBarCore.VisibilityRestrictionXPCServerError", 2),
    ]
    private static let maxDepth = 4

    static func matches(_ error: Error) -> Bool {
        return matches(error as NSError, depth: 0)
    }

    private static func matches(_ error: NSError, depth: Int) -> Bool {
        if refusals.contains(where: { $0.domain == error.domain && $0.code == error.code }) { return true }
        guard depth < maxDepth else { return false }
        var nested: [NSError] = []
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { nested.append(underlying) }
        if let many = error.userInfo[NSMultipleUnderlyingErrorsKey] as? [NSError] { nested.append(contentsOf: many) }
        return nested.contains { matches($0, depth: depth + 1) }
    }
}
