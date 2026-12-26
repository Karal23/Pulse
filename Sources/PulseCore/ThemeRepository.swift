import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Resolve a public repository through the Contents API. Only names cross the
/// boundary from a directory response. Never follow URLs supplied by a repo.
package struct ThemeRepository: Sendable {
    package enum Issue: LocalizedError, Equatable {
        case address, notFound, limited, noThemes, directory, response, network
        package var errorDescription: String? {
            switch self {
            case .address: "请输入 GitHub 公开仓库地址，例如 github.com/作者/仓库。"
            case .notFound: "找不到仓库或主题文件，请检查地址和公开权限。"
            case .limited: "GitHub 暂时限制了请求，请稍后再试，或从本地文件导入。"
            case .noThemes: "仓库根目录和 Themes 目录中未找到 .pulsetheme 或 theme.json。"
            case .directory: "目录过大，请直接粘贴 GitHub 主题文件链接。"
            case .response: "GitHub 未返回有效的主题内容，请检查地址。"
            case .network: "暂时无法连接 GitHub，请检查网络后重试。"
            }
        }
    }

    package struct Choice: Encodable, Sendable, Equatable {
        package let path: String
        package let title: String

        // Show short names without downloading every package. Keep the exact
        // filenames when removing extensions would make two choices identical.
        static func list(_ paths: [String]) -> [Self] {
            let files = paths.map { String($0.split(separator: "/").last ?? "") }
            let titles = files.map { file in
                let suffix = ".pulsetheme"
                guard file.lowercased().hasSuffix(suffix) else { return file }
                let stem = file.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
                return stem.isEmpty ? file : stem
            }
            let labels = Set(titles).count == titles.count ? titles : files
            return zip(paths, labels).map { Self(path: $0, title: $1) }
        }
    }

    package enum Result: Sendable, Equatable {
        case theme(PulseTheme)
        case choices([Choice])
    }

    private let repository: String
    private let ref: String?
    private let folder: String
    private let file: String?

    package init(_ address: String) throws {
        var input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, input.utf8.count <= 2048, !input.contains("\\") else { throw Issue.address }
        if !input.contains("://") {
            let userRepo = input.split(separator: "/").count == 2
            input = (userRepo ? "https://github.com/" : "https://") + input
        }
        guard let components = URLComponents(string: input),
              components.scheme?.lowercased() == "https", components.user == nil, components.password == nil,
              components.port == nil, let host = components.host?.lowercased(),
              ["github.com", "www.github.com", "raw.githubusercontent.com"].contains(host),
              !components.percentEncodedPath.lowercased().contains("%2f"),
              !components.path.contains("//") else { throw Issue.address }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts.allSatisfy(Self.safe) else { throw Issue.address }
        let owner = parts[0], repo = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        guard Self.safe(repo), owner.unicodeScalars.allSatisfy(allowed.contains),
              repo.unicodeScalars.allSatisfy(allowed.union(CharacterSet(charactersIn: "_.")).contains)
        else { throw Issue.address }
        repository = "\(owner)/\(repo)"
        let raw = host == "raw.githubusercontent.com"
        let branchIndex = raw ? (parts.dropFirst(2).starts(with: ["refs", "heads"]) ? 4 : 2) : 3
        if !raw && parts.count == 2 {
            ref = nil
            folder = ""
            file = nil
        } else {
            guard parts.count > branchIndex, raw || ["tree", "blob"].contains(parts[2]) else { throw Issue.address }
            ref = parts[branchIndex]
            let tail = parts.dropFirst(branchIndex + 1)
            if raw || parts[2] == "blob" {
                guard let filename = tail.last, Self.themeFile(filename) else { throw Issue.address }
                folder = tail.dropLast().joined(separator: "/")
                file = filename
            } else {
                folder = tail.joined(separator: "/")
                file = nil
            }
        }
    }

    private static func safe(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 255 &&
        !name.contains("/") && !name.contains("\\") &&
        !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || $0.properties.isBidiControl }
    }

    private static func themeFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".pulsetheme") || lower == "theme.json"
    }

    private struct Entry: Decodable {
        let name: String
        let type: String
    }

    package func load(choice: String? = nil, using protocolClass: URLProtocol.Type? = nil) async throws -> Result {
        func read(_ path: String, directory: Bool) async throws -> Data {
            try Task.checkCancellation()
            var url = URLComponents()
            url.scheme = "https"
            url.host = "api.github.com"
            url.path = "/repos/\(repository)/contents" + (path.isEmpty ? "" : "/" + path)
            if let ref { url.queryItems = [URLQueryItem(name: "ref", value: ref)] }
            guard let endpoint = url.url else { throw Issue.address }
            var request = URLRequest(url: endpoint)
            request.setValue("Pulse-Theme", forHTTPHeaderField: "User-Agent")
            request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
            request.setValue(directory ? "application/vnd.github+json" : "application/vnd.github.raw+json",
                             forHTTPHeaderField: "Accept")
            return try await GitHubDownload.read(request, directory: directory, using: protocolClass)
        }

        func contents(_ path: String) async throws -> [Entry] {
            let data = try await read(path, directory: true)
            guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else { throw Issue.response }
            return entries.filter { Self.safe($0.name) }
        }

        func join(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }

        let selected: String
        if let file {
            selected = join(folder, file)
        } else if let choice {
            let parts = choice.components(separatedBy: "/")
            guard let name = parts.last, Self.themeFile(name), parts.allSatisfy(Self.safe),
                  parts.dropLast().joined(separator: "/") == folder ||
                    (folder.isEmpty && parts.count == 2 && parts.first?.lowercased() == "themes")
            else { throw Issue.address }
            selected = choice
        } else {
            let entries = try await contents(folder)
            func names(_ items: [Entry], in folder: String) -> [String] {
                items.filter { $0.type == "file" && Self.themeFile($0.name) }
                    .map { join(folder, $0.name) }.sorted()
            }
            var options = names(entries, in: folder)
            if options.isEmpty, folder.isEmpty,
               let sub = entries.first(where: { $0.type == "dir" && $0.name.lowercased() == "themes" }) {
                options = try await names(contents(sub.name), in: sub.name)
            }
            guard let first = options.first else { throw Issue.noThemes }
            if options.count > 1 { return .choices(Choice.list(options)) }
            selected = first
        }
        let data = try await read(selected, directory: false)
        try Task.checkCancellation()
        return .theme(try PulseTheme.read(data))
    }
}

/// URLSession serializes delegate calls. Enforce the limit as bytes arrive,
/// including chunked or compressed responses without a useful Content-Length.
private final class GitHubDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private typealias Stream = AsyncThrowingStream<Data, Error>
    private let output: Stream.Continuation
    private let directory: Bool
    private var bytes = Data()
    private var limit: Int { directory ? 2 * 1024 * 1024 : PulseTheme.byteLimit }
    private var overflow: Error { directory ? ThemeRepository.Issue.directory : PulseTheme.Issue.size }

    private init(_ output: Stream.Continuation, directory: Bool) {
        self.output = output
        self.directory = directory
    }

    static func read(_ request: URLRequest, directory: Bool, using protocolClass: URLProtocol.Type?) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        if let protocolClass { config.protocolClasses = [protocolClass] }
        let stream = Stream { continuation in
            let session = URLSession(configuration: config, delegate: GitHubDownload(continuation, directory: directory),
                                     delegateQueue: nil)
            continuation.onTermination = { _ in session.invalidateAndCancel() }
            session.dataTask(with: request).resume()
        }
        for try await data in stream { return data }
        throw CancellationError()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        let failure: Error?
        switch http?.statusCode {
        case 200: failure = response.expectedContentLength > limit ? overflow : nil
        case 404: failure = ThemeRepository.Issue.notFound
        case 429: failure = ThemeRepository.Issue.limited
        case 403 where http?.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" ||
            http?.value(forHTTPHeaderField: "Retry-After") != nil: failure = ThemeRepository.Issue.limited
        case 401, 403: failure = ThemeRepository.Issue.notFound
        default: failure = ThemeRepository.Issue.response
        }
        if let failure {
            output.finish(throwing: failure)
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard data.count <= limit - bytes.count else {
            output.finish(throwing: overflow)
            dataTask.cancel()
            return
        }
        bytes.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if error != nil { output.finish(throwing: ThemeRepository.Issue.network) }
        else {
            output.yield(bytes)
            output.finish()
        }
    }
}
