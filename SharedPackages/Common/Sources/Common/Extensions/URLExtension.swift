//
//  URLExtension.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Foundation
import FoundationExtensions
import Network
import URLPredictor

extension URL {

    public static let empty = (NSURL(string: "") ?? NSURL()) as URL

    public static let blankPage = URL(string: "about:blank")!

    public var isEmpty: Bool {
        absoluteString.isEmpty
    }

    /// Returns `absoluteString` truncated to at most 1024 characters, with the middle replaced by `"…"` for longer strings.
    public var shortDescription: String {
        absoluteString.truncated(to: 1024)
    }

#if _ORIGINAL_DATA_AS_STRING_ENABLED
    public var originalWebKitString: String? {
        guard NSURL.instancesRespond(to: NSSelectorFromString(URL.Selector.originalDataAsString)) else { return nil }
        return (self as NSURL).value(forKey: Selector.originalDataAsString) as? String
    }
#endif

    /// URL without the scheme and the '/' suffix of the path.
    /// Useful for finding duplicate URLs
    public var naked: URL? {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        components.scheme = nil
        components.host = components.host?.droppingWwwPrefix()
        if components.path.last == "/" {
            components.path.removeLast()
        }
        return components.url
    }

    /// URL string without the scheme and the '/' suffix of the path.
    public var nakedString: String? {
        naked?.absoluteString.dropping(prefix: "//")
    }

    public var root: URL? {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        components.path = "/"
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url
    }

    public var isRoot: Bool {
        (path.isEmpty || path == "/") &&
        query == nil &&
        fragment == nil &&
        user == nil &&
        password == nil
    }

    public var securityOrigin: SecurityOrigin {
        SecurityOrigin(protocol: self.scheme ?? "",
                       host: self.host ?? "",
                       port: self.port ?? 0)
    }

    public func isPart(ofDomain domain: String) -> Bool {
        guard let host = host else { return false }
        return host == domain || host.hasSuffix(".\(domain)")
    }

    public struct NavigationalScheme: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public static let separator = "://"

        public static let http = NavigationalScheme(rawValue: "http")
        public static let https = NavigationalScheme(rawValue: "https")
        public static let ftp = NavigationalScheme(rawValue: "ftp")
        public static let file = NavigationalScheme(rawValue: "file")
        public static let data = NavigationalScheme(rawValue: "data")
        public static let blob = NavigationalScheme(rawValue: "blob")
        public static let about = NavigationalScheme(rawValue: "about")
        public static let duck = NavigationalScheme(rawValue: "duck")
        public static let mailto = NavigationalScheme(rawValue: "mailto")
        public static let webkitExtension = NavigationalScheme(rawValue: "webkit-extension")
        public static let safariWebExtension = NavigationalScheme(rawValue: "safari-web-extension")

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        /// Whether pages under this scheme are web extension pages, matched case-insensitively.
        public var isWebExtension: Bool {
            [.webkitExtension, .safariWebExtension].contains(NavigationalScheme(rawValue: rawValue.lowercased()))
        }

        public func separated() -> String {
            if case .mailto = self {
                return self.rawValue + ":"
            }
            return self.rawValue + Self.separator
        }

        public static var navigationalSchemes: [NavigationalScheme] {
            return [.http, .https, .ftp, .file, .data, .blob, .about, duck]
        }

        public static var schemesWithRemovableBasicAuth: [NavigationalScheme] {
            return [.http, .https, .ftp, .file]
        }

        public static var hypertextSchemes: [NavigationalScheme] {
            return [.http, .https]
        }

        public static var punycodeEncodableSchemes: [NavigationalScheme] {
            return [.http, .https, .ftp, .mailto]
        }

        public var defaultPort: Int? {
            switch self {
            case .http: return 80
            case .https: return 443
            case .ftp: return 23
            default: return nil
            }
        }
    }

    public var navigationalScheme: NavigationalScheme? {
        self.scheme.map(NavigationalScheme.init(rawValue:))
    }

    /// Checks if a URL is valid, using native logic.
    ///
    /// - Note: The logic differs slightly between unified (rust-library-based) and native validation.
    ///         This property uses native prediction for backward compatibility. To use unified validation
    ///         use `isValid(usingUnifiedLogic:)` instead.
    ///
    public var isValid: Bool {
        guard let navigationalScheme else { return false }

        if NavigationalScheme.hypertextSchemes.contains(navigationalScheme) {
           return host?.isValidHost == true
        }

        // This effectively allows file:// and External App Scheme URLs to be entered by user
        // Without this check single word entries get treated like domains
        return true
    }

    /// Checks if a URL is valid.
    ///
    /// - Parameters:
    ///   - usingUnifiedLogic: a boolean value indicating whether to use unified URL predictor
    ///                        or native validation logic.
    ///
    /// - Note: This function is added temporarily and will be removed when unified logic
    ///         is fully rolled out on macOS and iOS.
    ///
    public func isValid(usingUnifiedLogic: Bool) -> Bool {
        guard usingUnifiedLogic else {
            return isValid
        }
        /// URL is valid if its string representation can be classified as a URL
        return Self.makeUsingUnifiedLogic(trimmedAddressBarString: absoluteString) != nil
    }

    /// Check if location pointed by the URL is writable
    /// - Note: if there‘s no file at the URL, it will try to create a file and then remove it
    public func isWritableLocation() -> Bool {
        do {
            try FileManager.default.checkWritability(self)
            return true
        } catch {
            return false
        }
    }

    static func makeUsingUnifiedLogic(trimmedAddressBarString: String) -> Self? {
        try? Classifier.classify(input: trimmedAddressBarString).url
    }

    // swiftlint:disable cyclomatic_complexity
    /// Construct a URL from a text typed into the address bar.
    ///
    /// URL and URLComponents can't cope with emojis and international characters so this routine does some manual processing while trying to
    /// retain the input as much as possible.
    ///
    /// - Parameters:
    ///   - useUnifiedLogic: when `true`, this function switches to using a unified URL predictor and skips native logic.
    ///                      This parameter is added temporarily and will be removed when unified logic is fully rolled out
    ///                      on macOS and iOS.
    public init?(trimmedAddressBarString: String, useUnifiedLogic: Bool = false) {
        guard !useUnifiedLogic else {
            guard let url = Self.makeUsingUnifiedLogic(trimmedAddressBarString: trimmedAddressBarString) else {
                return nil
            }
            self = url
            return
        }
        var s = trimmedAddressBarString

        // Creates URL even if user enters one slash "/" instead of two slashes "//" after the hypertext scheme component
        if let scheme = NavigationalScheme.hypertextSchemes.first(where: { s.hasPrefix($0.rawValue + ":/") }),
           !s.hasPrefix(scheme.separated()) {
            s = scheme.separated() + s.dropFirst(scheme.separated().count - 1)
        }

        let url: URL?
        let urlWithScheme: URL?
        if #available(macOS 14.0, iOS 17.0, *) {
            // Making sure string is strictly valid according to the RFC
            url = URL(string: s, encodingInvalidCharacters: false)
            urlWithScheme = URL(string: NavigationalScheme.http.separated() + s, encodingInvalidCharacters: false)
        } else {
            url = URL(string: s)
            urlWithScheme = URL(string: NavigationalScheme.http.separated() + s)
        }

        if let url {
            // if URL has domain:port or user:password@domain mistakengly interpreted as a scheme
            if url.navigationalScheme != .mailto,
               let urlWithScheme,
               urlWithScheme.port != nil || urlWithScheme.user != nil {
                // could be a local domain but user needs to use the protocol to specify that
                // make exception for "localhost"
                let hasDomain = urlWithScheme.host?.contains(".") == true
                guard hasDomain || urlWithScheme.host == .localhost else { return nil }

                let isInvalidUserInfo = {
                    let hasUser = urlWithScheme.user != nil
                    let hasPassword = urlWithScheme.password != nil
                    let hasPath = !urlWithScheme.path.isEmpty
                    let hasPort = urlWithScheme.port != nil
                    let hasFragment = urlWithScheme.fragment != nil

                    return hasUser && !hasPassword && !hasPath && !hasPort && !hasFragment
                }()

                if isInvalidUserInfo {
                    return nil
                }

                self = urlWithScheme
                return

            } else if url.scheme != nil {
                self = url
                return

            } else if let hostname = s.split(separator: "/").first {
                guard hostname.contains(".") || String(hostname) == .localhost else {
                    // could be a local domain but user needs to use the protocol to specify that
                    return nil
                }
                if IPv4Address(String(hostname)) != nil {
                    // Require 4 octets specified explicitly for an IPv4 address (avoid 1.4 -> 1.0.0.4 expansion)
                    guard hostname.split(separator: ".").count == 4 else {
                        return nil
                    }
                }
            } else {
                return nil
            }

            s = NavigationalScheme.http.separated() + s
        }

        self.init(punycodeEncodedString: s)
    }
    // swiftlint:enable cyclomatic_complexity

    private init?(punycodeEncodedString: String) {
        var s = punycodeEncodedString
        let scheme: String

        let supportedSchemes = NavigationalScheme.punycodeEncodableSchemes
        if let navigationalScheme = supportedSchemes.first(where: { s.hasPrefix($0.separated()) }) {
            scheme = navigationalScheme.separated()
            s = s.dropping(prefix: scheme)
        } else if !s.contains(".") {
            return nil
        } else if s.hasPrefix("#") {
            return nil
        } else {
            scheme = URL.NavigationalScheme.http.separated()
        }

        guard let (authData, urlPart, query) = Self.fixupAndSplitURLString(s) else { return nil }

        let componentsWithoutQuery = urlPart.split(separator: "/").map(String.init)
        guard !componentsWithoutQuery.isEmpty else { return nil }

        let host = componentsWithoutQuery[0].punycodeEncodedHostname

        let encodedPath = componentsWithoutQuery
            .dropFirst()
            .map { $0.percentEncoded(withAllowedCharacters: .urlPathAllowed) }
            .joined(separator: "/")

        let hostPathSeparator = !encodedPath.isEmpty || urlPart.hasSuffix("/") ? "/" : ""
        let trailingPathSeparator = !encodedPath.isEmpty && urlPart.hasSuffix("/") ? "/" : ""
        let url = scheme + (authData != nil ? String(authData!) + "@" : "") + host + hostPathSeparator + encodedPath + trailingPathSeparator + query

        self.init(string: url)
    }

    private static func fixupAndSplitURLString(_ s: String) -> (authData: String.SubSequence?, domainAndPath: String.SubSequence, query: String)? {
        let urlAndFragment = s.split(separator: "#", maxSplits: 1)
        guard !urlAndFragment.isEmpty else { return nil }

        let authDataAndUrl = urlAndFragment[0].split(separator: "@", maxSplits: 1)
        guard !authDataAndUrl.isEmpty else { return nil }

        let urlAndQuery = authDataAndUrl.last!.split(separator: "?", maxSplits: 1)

        guard let host = urlAndQuery.first?.split(separator: "/", maxSplits: 1).first,
              !host.contains(" ") else { return nil }

        var query = ""
        if urlAndQuery.count > 1 {
            // escape invalid characters with %20 in query values
            // keep already encoded characters and + sign in place
            query = "?" + urlAndQuery[1].split(separator: "&").map { component in
                component.split(separator: "=", maxSplits: 1).map { component -> String in
                    return component.percentEncoded(withAllowedCharacters: .urlQueryStringAllowed)
                }.joined(separator: "=")
            }.joined(separator: "&")
        } else if urlAndFragment[0].hasSuffix("?") {
            query = "?"
        }
        if urlAndFragment.count > 1 {
            query += "#" + urlAndFragment[1].percentEncoded(withAllowedCharacters: .urlQueryStringAllowed)
        } else if s.hasSuffix("#") {
            query += "#"
        }

        return (authData: authDataAndUrl.count > 1 && !authDataAndUrl[0].isEmpty ? authDataAndUrl[0] : nil,
                domainAndPath: urlAndQuery[0],
                query: query)
    }

    public func replacing(host: String?) -> URL? {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        components.host = host
        return components.url
    }

    public func replacing(scheme: String?) -> URL? {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        components.scheme = scheme
        return components.url
    }

    public func replacing(path: String?) -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        components.path = ""

        guard let url = components.url else { return self }

        if let path {
            return url.appendingPathComponent(path)
        } else {
            return url
        }
    }

    public func appending(_ path: String) -> URL {
        if #available(macOS 13.0, iOS 16.0, *) {
            return appending(path: path)
        } else {
            return appendingPathComponent(path)
        }
    }

    // MARK: - Component-based URL equality

    /// Returns `true` if the URL has a fragment (including empty fragments: `about:blank#`)
    public var hasFragment: Bool {
        guard let components = URLComponents(webKitUrl: self) else { return false }
        return components.fragment != nil
    }

    /// `true` when the URL is opaque (scheme without authority), e.g. `about:`, `data:`, `javascript:`.
    public var isOpaque: Bool {
        guard let scheme else { return false }
        return !absoluteString.dropFirst(scheme.count + 1).hasPrefix("//")
    }

    /// Composable component mask for `equals(_:by:)`.
    ///
    /// Use the named presets for common cases:
    /// - `.sameDocument`  — ignores fragment (scheme+host+port+path+query)
    /// - `.fuzzyIdentity` — includes fragment, normalizes trailing '/' in path
    ///
    /// Or build a custom mask: `[.scheme, .host, .query]`
    public struct EqualityComponents: OptionSet {
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public let rawValue: UInt8
        public static let scheme   = Self(rawValue: 1 << 0)
        public static let host     = Self(rawValue: 1 << 1)
        public static let port     = Self(rawValue: 1 << 2)
        public static let path     = Self(rawValue: 1 << 3)
        public static let query    = Self(rawValue: 1 << 4)
        public static let fragment = Self(rawValue: 1 << 5)

        /// Ignores fragment: scheme + host + port + path + query
        public static let sameDocument: Self = [.scheme, .host, .port, .path, .query]
        /// Includes fragment, normalizes trailing '/' in path
        public static let fuzzyIdentity: Self = [.scheme, .host, .port, .path, .query, .fragment]

        static let allComponents: [Self] = [.scheme, .host, .port, .path, .query, .fragment]
    }

    /// Returns true when `self` and `other` are equal for every component in `components`.
    ///
    /// Components are extracted via `URLComponents(webKitUrl:)`, which uses the WebKit-internal
    /// original string representation for opaque URLs (`about:`, `data:`, `javascript:`, …),
    /// correctly surfacing fragments and other components that plain `URLComponents(url:)` would miss.
    ///
    /// Path comparison strips a trailing `'/'` for hierarchical URLs.
    public func equals(_ other: URL, by components: EqualityComponents) -> Bool {
        guard self.isOpaque == other.isOpaque,
              let selfParsed  = URLComponents(webKitUrl: self),
              let otherParsed = URLComponents(webKitUrl: other) else { return false }

        // Returns true only when at least one component yielded a non-nil match.
        // Components absent (nil) in both URLs are skipped; a mismatch or one-sided
        // nil returns false immediately.
        enum UrlComponentValue: Equatable {
            case string(String)
            case int(Int)
        }
        func urlComponents(_ urlComponents: URLComponents, valueFor component: EqualityComponents) -> UrlComponentValue? {
            switch component {
            case .scheme: urlComponents.scheme.map(UrlComponentValue.string)
            case .host: urlComponents.host.map(UrlComponentValue.string)
            case .port: urlComponents.port.map(UrlComponentValue.int)
            case .path: .string(urlComponents.path)
            case .query: urlComponents.query.map(UrlComponentValue.string)
            case .fragment: urlComponents.fragment.map(UrlComponentValue.string)
            default: fatalError("Unknown component: \(self)")
            }
        }
        return EqualityComponents.allComponents.filter(components.contains).reduce(nil as Bool?) { previousResult, component in
            // Return early if any component already returned false
            guard previousResult != false else { return false }

            // Special case for path: strip trailing '/' for hierarchical URLs
            if component == .path && !isOpaque {
                return selfParsed.path.dropping(suffix: "/") == otherParsed.path.dropping(suffix: "/")
            }

            let selfComponent = urlComponents(selfParsed, valueFor: component)
            let otherComponent = urlComponents(otherParsed, valueFor: component)

            // Both components are absent → skip
            if selfComponent == nil && otherComponent == nil { return previousResult }

            return selfComponent == otherComponent

        } ?? false // Default to false if no components matched
    }

    /// Drops text fragment from a URL.
    ///
    /// The `#:~:text=` URL fragment is used to highlight text on a website.
    /// When a website fails to load, WebKit (and Safari) may drop that fragment
    /// from the URL. This function is here to support this case specifically.
    ///
    /// > The implementation matches only the `:~:` string even though it's not a valid
    /// text fragment, but manual testing shows that it's what WebKit already considers
    /// a text fragment and decides to drop on some occasions.
    public func removingTextFragment() -> URL? {
        guard var components = URLComponents(webKitUrl: self),
              components.fragment?.hasPrefix(":~:") == true
        else {
            return self
        }
        components.fragment = nil
        return components.url
    }

    // MARK: - HTTP/HTTPS

    public func toHttps() -> URL? {
        guard navigationalScheme == .http else { return self }
        guard port == nil,
              var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return nil }
        components.scheme = NavigationalScheme.https.rawValue
        return components.url
    }

    public var isHttp: Bool {
        navigationalScheme == .http
    }

    public var isHttps: Bool {
        navigationalScheme == .https
    }

    // MARK: - Parameters

    @_disfavoredOverload // prefer ordered KeyValuePairs collection when `parameters` passed as a Dictionary literal to preserve order.
    public func appendingParameters<QueryParams: Collection>(_ parameters: QueryParams, allowedReservedCharacters: CharacterSet? = nil) -> URL
    where QueryParams.Element == (key: String, value: String) {
        let result = self.appending(percentEncodedQueryItems: parameters.map { name, value in
            URLQueryItem(percentEncodingName: name, value: value, withAllowedCharacters: allowedReservedCharacters)
        })
        return result
    }

    public func appendingParameters(_ parameters: KeyValuePairs<String, String>, allowedReservedCharacters: CharacterSet? = nil) -> URL {
        let result = self.appending(percentEncodedQueryItems: parameters.map { name, value in
            URLQueryItem(percentEncodingName: name, value: value, withAllowedCharacters: allowedReservedCharacters)
        })
        return result
    }

    public func appendingParameter(name: String, value: String, allowedReservedCharacters: CharacterSet? = nil) -> URL {
        let queryItem = URLQueryItem(percentEncodingName: name, value: value, withAllowedCharacters: allowedReservedCharacters)
        return self.appending(percentEncodedQueryItem: queryItem)
    }

    public func appending(percentEncodedQueryItem: URLQueryItem) -> URL {
        appending(percentEncodedQueryItems: [percentEncodedQueryItem])
    }

    public func appending(percentEncodedQueryItems: [URLQueryItem]) -> URL {
        guard !percentEncodedQueryItems.isEmpty,
              var components = URLComponents(url: self, resolvingAgainstBaseURL: true) else { return self }

        var existingPercentEncodedQueryItems = components.percentEncodedQueryItems ?? [URLQueryItem]()
        existingPercentEncodedQueryItems.append(contentsOf: percentEncodedQueryItems)
        components.percentEncodedQueryItems = existingPercentEncodedQueryItems
        let result = components.url ?? self

        return result
    }

    public func getQueryItems() -> [URLQueryItem]? {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false),
              let encodedQuery = components.percentEncodedQuery
        else { return nil }
        components.percentEncodedQuery = encodedQuery.encodingPlusesAsSpaces()
        return components.queryItems ?? nil
    }

    public func getQueryItem(named name: String) -> URLQueryItem? {
        getQueryItems()?.first(where: { queryItem -> Bool in
            queryItem.name == name
        })
    }

    public func getParameter(named name: String) -> String? {
        getQueryItem(named: name)?.value
    }

    public func isThirdParty(to otherUrl: URL, tld: TLD) -> Bool {
        guard let thisHost = host else {
            return false
        }
        guard let otherHost = otherUrl.host else {
            return false
        }
        let thisRoot = tld.eTLDplus1(thisHost)
        let otherRoot = tld.eTLDplus1(otherHost)

        return thisRoot != otherRoot
    }

    public func removingParameters(named parametersToRemove: Set<String>) -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }

        var percentEncodedQueryItems = components.percentEncodedQueryItems ?? [URLQueryItem]()
        percentEncodedQueryItems.removeAll { parametersToRemove.contains($0.name) }
        components.percentEncodedQueryItems = percentEncodedQueryItems

        return components.url ?? self
    }

    // MARK: Basic Auth username/password

    public var basicAuthCredential: URLCredential? {
        guard let navigationalScheme,
              NavigationalScheme.schemesWithRemovableBasicAuth.contains(navigationalScheme),
              let user = self.user?.removingPercentEncoding else { return nil }

        return URLCredential(user: user, password: self.password?.removingPercentEncoding ?? "", persistence: .forSession)
    }

    public func removingBasicAuthCredential() -> URL {
        guard let navigationalScheme,
              NavigationalScheme.schemesWithRemovableBasicAuth.contains(navigationalScheme),
              var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }

        components.user = nil
        components.password = nil

        return components.url ?? self
    }

    public var basicAuthProtectionSpace: URLProtectionSpace? {
        guard let host, let scheme else {
            return nil
        }
        return URLProtectionSpace(host: host,
                                  port: port ?? navigationalScheme?.defaultPort ?? 0,
                                  protocol: scheme,
                                  realm: nil,
                                  authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
    }

    public func matches(_ protectionSpace: URLProtectionSpace) -> Bool {
        return host == protectionSpace.host && (port ?? navigationalScheme?.defaultPort) == protectionSpace.port && scheme == protectionSpace.protocol
    }

    // MARK: Canonicalization
    public func canonicalHost() -> String? {
        // Step 1: Extract hostname portion from the URL
        guard var canonicalHost = self.host else {
            return nil
        }

        // Step 2: Decode any %XX escapes present in the hostname
        if let decodedHost = canonicalHost.removingPercentEncoding {
            canonicalHost = decodedHost
        }

        // Step 3: Discard any characters outside the range 0x20 to 0x7E
        canonicalHost = canonicalHost.filter { character in
            let asciiValue = character.unicodeScalars.first?.value ?? 0
            return (asciiValue >= 0x20 && asciiValue <= 0x7E)
        }

        // Step 4: Discard any leading and/or trailing full-stops
        canonicalHost = canonicalHost.trimmingCharacters(in: CharacterSet(charactersIn: "."))

        // Step 5: Replace sequences of two or more full-stops with a single full-stop
        canonicalHost = canonicalHost.replacingOccurrences(of: "\\.+", with: ".", options: .regularExpression)

        // Step 6: If the hostname is a numeric IPv4 address then reduce it to the canonical dotted quad form
        let ipv4AddressComponents = canonicalHost.components(separatedBy: ".")
        if ipv4AddressComponents.count == 4, ipv4AddressComponents.allSatisfy({ Int($0) != nil }) {
            canonicalHost = ipv4AddressComponents.joined(separator: ".")
        }

        // Step 7: Replace any characters other than letters, numbers, ".", and "-" with "%XX" escape codes, using lowercase hexadecimal digits
        canonicalHost = canonicalHost.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? ""

        // Step 8: Strip www. prefix (if present)
        canonicalHost = canonicalHost.droppingWwwPrefix()

        // Step 9: If more than six components in the resulting hostname, discard all but the rightmost six components
        let components = canonicalHost.components(separatedBy: ".").suffix(6)
        canonicalHost = components.joined(separator: ".")

        return canonicalHost
     }

    /// Byte offset of the `#` that starts the fragment in `bytes` (the UTF-8 of `absoluteString`), or `nil` if there is
    /// none. An encoded `%23` is not a delimiter.
    ///
    /// Core Foundation reports it from the already parsed URL, so nothing is scanned. That offset counts the bytes the
    /// URL was created from, which differ from `absoluteString` when it had non-ASCII characters or a tab, and it
    /// doesn't cover a relative URL's base. Opaque URLs (`about:`, `data:`) have no parsed fragment. In those cases the
    /// `#` is found in the bytes instead.
    private func fragmentDelimiterOffset(in bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        if baseURL == nil, !isOpaque {
            var rangeWithDelimiter = CFRange()
            let range = CFURLGetByteRangeForComponent(self as CFURL, .fragment, &rangeWithDelimiter)
            guard range.location != kCFNotFound else { return nil }

            let offset = rangeWithDelimiter.location
            if offset < bytes.count, bytes[offset] == UInt8(ascii: "#") { return offset }
        }
        return bytes.firstIndex(of: UInt8(ascii: "#"))
    }

    /// `absoluteString` up to the fragment. URLs without a fragment are returned as is, without a copy.
    ///
    /// `String.range(of:)` walks grapheme clusters and took hundreds of milliseconds on multi-megabyte URLs, which
    /// stalled the main thread.
    private var absoluteStringWithoutFragment: String {
        var string = absoluteString
        guard let end = string.withUTF8({ fragmentDelimiterOffset(in: $0) }) else { return string }

        let utf8 = string.utf8
        return String(string[..<utf8.index(utf8.startIndex, offsetBy: end)])
    }

    public func canonicalURL() -> URL? {
        // Remove the fragment before copying or transforming the URL: fragments can contain very large payloads.
        // Steps 1 and 2: Remove tab (0x09), CR (0x0d), LF (0x0a), and the fragment.
        // A URL never contains a raw tab, CR or LF (they are percent-encoded when it is created), so only the
        // fragment is removed here.
        var urlString = absoluteStringWithoutFragment

        // Step 3: Repeatedly percent-unescape the URL until it has no more percent-escapes
        urlString = urlString.fullyRemovingPercentEncoding()

        // Step 4: Remove all trailing slashes, but keep the single slash after the domain
        if let url = URL(string: urlString), url.path == "/" {
            // Do not remove the single trailing slash if it's just the domain
        } else {
            while urlString.last == "/" {
                urlString.removeLast()
            }
        }

        // Step 5: Remove all occurrences of more than one "/", but not in the protocol part
        if let range = urlString.range(of: "://") {
            let protocolPart = urlString[..<range.upperBound]
            let restOfURL = urlString[range.upperBound...]
            urlString = protocolPart + restOfURL.replacingOccurrences(of: "/+", with: "/", options: .regularExpression)
        }

        // Step 6: Remove all occurrences of "/./" in the path
        urlString = urlString.replacingOccurrences(of: "/./", with: "/")

        // Step 7: Remove all occurrences of "/../" in the path
        while let range = urlString.range(of: "/../") {
            let previousComponentRange = urlString.range(of: "/", options: .backwards, range: urlString.startIndex..<range.lowerBound)
            if let previousComponentRange = previousComponentRange {
                urlString.removeSubrange(previousComponentRange.upperBound..<range.upperBound)
            } else {
                break
            }
        }

        // Step 8: Lowercase everything
        urlString = urlString.lowercased()

        // Step 9: Remove "www." from the host component
        if let tempURL = URL(string: urlString) {
            if let urlWithoutWWW = tempURL.removingWWWFromHost() {
                urlString = urlWithoutWWW.absoluteString
            }
        }

        // Validate the URL according to RFC 2396
        guard let validURL = URL(string: urlString), validURL.path.count > 0 else {
            return nil
        }

        return validURL
    }

    public func removingWWWFromHost() -> URL? {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false),
              let host = components.host,
              host.hasPrefix("www.") else {
            return self
        }

        components.host = host.droppingWwwPrefix()
        return components.url
    }

#if _ORIGINAL_DATA_AS_STRING_ENABLED
    enum Selector {
        static let originalDataAsString = "_web_originalDataAsString"
    }
#endif

    /**
     Returns a new URL with the given query item added or replaced.  If the query item's value
     is nil or empty after trimming whitespace, the original URL is returned.

     - Parameter queryItem: The query item to add or replace.
     - Returns: A new URL with the query item added or replaced, or the original URL if the query item's value is invalid.
     */
    public func addingOrReplacing(_ queryItem: URLQueryItem) -> URL {
        guard let queryValue = queryItem.value,
              !queryValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return self
        }

        var components = URLComponents(url: self, resolvingAgainstBaseURL: false)

        var queryItems = components?.queryItems ?? []
        queryItems.removeAll { $0.name == queryItem.name }
        queryItems.append(queryItem)
        components?.queryItems = queryItems

        return components?.url ?? self
    }
}

public extension CharacterSet {

    /**
     * As per [RFC 3986](https://www.rfc-editor.org/rfc/rfc3986#section-2.2).
     *
     * This set contains all reserved characters that are otherwise
     * included in `CharacterSet.urlQueryAllowed` but still need to be percent-escaped.
     */
    static let urlQueryReserved = CharacterSet(charactersIn: ":/?#[]@!$&'()*+,;=")

    static let urlQueryParameterAllowed = CharacterSet.urlQueryAllowed.subtracting(Self.urlQueryReserved)
    static let urlQueryStringAllowed = CharacterSet(charactersIn: "%+?").union(.urlQueryParameterAllowed)

}

public extension URLQueryItem {

    init(percentEncodingName name: String, value: String, withAllowedCharacters allowedReservedCharacters: CharacterSet? = nil) {
        let allowedCharacters: CharacterSet = {
            if let allowedReservedCharacters = allowedReservedCharacters {
                return .urlQueryParameterAllowed.union(allowedReservedCharacters)
            }
            return .urlQueryParameterAllowed
        }()

        let percentEncodedName = name.percentEncoded(withAllowedCharacters: allowedCharacters)
        let percentEncodedValue = value.percentEncoded(withAllowedCharacters: allowedCharacters)

        self.init(name: percentEncodedName, value: percentEncodedValue)
    }

}
