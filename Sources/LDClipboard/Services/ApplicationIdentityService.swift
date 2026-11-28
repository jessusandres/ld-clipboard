import AppKit
import Foundation

struct ResolvedApplicationIdentity: Identifiable {
    let bundleIdentifier: String
    let displayName: String
    let icon: NSImage

    var id: String { bundleIdentifier }
}

enum ApplicationIdentityError: LocalizedError {
    case notApplicationBundle(URL)
    case missingBundleIdentifier(URL)

    var errorDescription: String? {
        switch self {
        case let .notApplicationBundle(url):
            "\(url.lastPathComponent) is not an application bundle."
        case let .missingBundleIdentifier(url):
            "\(url.lastPathComponent) does not contain an application identifier."
        }
    }
}

@MainActor
final class ApplicationIdentityService {
    private let bundleIdentifierAtURL: (URL) -> String?
    private let applicationURLForIdentifier: (String) -> URL?
    private let displayNameAtURL: (URL) -> String?
    private let iconAtURL: (URL) -> NSImage?
    private var cache: [String: ResolvedApplicationIdentity] = [:]

    init(
        bundleIdentifierAtURL: @escaping (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier },
        applicationURLForIdentifier: @escaping (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        displayNameAtURL: @escaping (URL) -> String? = { url in
            guard let bundle = Bundle(url: url) else { return nil }
            return bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
        },
        iconAtURL: @escaping (URL) -> NSImage? = { NSWorkspace.shared.icon(forFile: $0.path) }
    ) {
        self.bundleIdentifierAtURL = bundleIdentifierAtURL
        self.applicationURLForIdentifier = applicationURLForIdentifier
        self.displayNameAtURL = displayNameAtURL
        self.iconAtURL = iconAtURL
    }

    func resolve(applicationURL: URL) throws -> ResolvedApplicationIdentity {
        guard applicationURL.pathExtension.caseInsensitiveCompare("app") == .orderedSame else {
            throw ApplicationIdentityError.notApplicationBundle(applicationURL)
        }
        guard let bundleIdentifier = bundleIdentifierAtURL(applicationURL), !bundleIdentifier.isEmpty else {
            throw ApplicationIdentityError.missingBundleIdentifier(applicationURL)
        }
        let name = displayNameAtURL(applicationURL) ?? applicationURL.deletingPathExtension().lastPathComponent
        let identity = ResolvedApplicationIdentity(
            bundleIdentifier: bundleIdentifier,
            displayName: name,
            icon: iconAtURL(applicationURL) ?? Self.genericIcon
        )
        cache[bundleIdentifier] = identity
        return identity
    }

    func resolve(bundleIdentifier: String) -> ResolvedApplicationIdentity {
        if let cached = cache[bundleIdentifier] { return cached }
        let identity: ResolvedApplicationIdentity
        if let applicationURL = applicationURLForIdentifier(bundleIdentifier),
           applicationURL.pathExtension.caseInsensitiveCompare("app") == .orderedSame {
            let name = displayNameAtURL(applicationURL) ?? applicationURL.deletingPathExtension().lastPathComponent
            identity = ResolvedApplicationIdentity(
                bundleIdentifier: bundleIdentifier,
                displayName: name,
                icon: iconAtURL(applicationURL) ?? Self.genericIcon
            )
        } else {
            identity = ResolvedApplicationIdentity(
                bundleIdentifier: bundleIdentifier,
                displayName: bundleIdentifier,
                icon: Self.genericIcon
            )
        }
        cache[bundleIdentifier] = identity
        return identity
    }

    func refresh(bundleIdentifiers: [String]) -> [ResolvedApplicationIdentity] {
        cache.removeAll(keepingCapacity: true)
        return bundleIdentifiers.map(resolve(bundleIdentifier:))
    }

    private static var genericIcon: NSImage {
        NSImage(systemSymbolName: "app.dashed", accessibilityDescription: "Application")
            ?? NSWorkspace.shared.icon(forFile: "/Applications")
    }
}
