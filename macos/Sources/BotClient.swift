import Foundation

struct BotFile: Decodable { let name: String; var url: String }
struct BotMessage: Decodable { let id: String; let text: String; var images: [String]; var files: [BotFile] }
struct StatusResp: Decodable { let done: Bool; let working: String?; let messages: [BotMessage]; let unknown: Bool? }
struct SendResp: Decodable { let id: String?; let after: String?; let immediate: String? }

struct BotError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Talks to the bot's localhost endpoint (overlay_bridge.py). The port and token come from a 0600 file the
/// bot writes at boot, re-read on every request so a bot restart never needs an app restart.
final class BotClient {
    private struct Endpoint: Decodable { let port: Int; let token: String }

    private func endpoint() throws -> Endpoint {
        guard let data = try? Data(contentsOf: Config.endpointFile) else {
            throw BotError(message: "cant find the bot's endpoint file (is prominence-chan running on this computer?)")
        }
        return try JSONDecoder().decode(Endpoint.self, from: data)
    }

    private func request(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 30) async throws -> Data {
        let ep = try endpoint()
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(ep.port)\(path)")!, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(ep.token)", forHTTPHeaderField: "Authorization")
        if let body { req.httpBody = body; req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw BotError(message: "bot said \(code)\(msg.map { ": " + $0 } ?? "")")
        }
        return data
    }

    /// Images and files from a turn with Discord off have no CDN url: the bot serves them at `/media?k=…` behind the
    /// token. Fetch those into the app's cache and point the message at the local copies (file:// URLs), so the chat
    /// panel shows and opens them like any other.
    private func resolve(_ m: BotMessage) async -> BotMessage {
        var m = m
        func local(_ path: String, name: String?) async -> String? {
            guard path.hasPrefix("/"), let data = try? await request(path, timeout: 120) else { return nil }
            let key = URLComponents(string: path)?.queryItems?.first { $0.name == "k" }?.value ?? UUID().uuidString
            let dir = Config.supportDir.appendingPathComponent("media/\(key.replacingOccurrences(of: "/", with: "_"))")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent((name ?? key).replacingOccurrences(of: "/", with: "_"))
            guard (try? data.write(to: file)) != nil else { return nil }
            return file.absoluteString
        }
        var imgs: [String] = []
        for u in m.images { imgs.append(await local(u, name: nil) ?? u) }
        m.images = imgs
        for k in m.files.indices { m.files[k].url = await local(m.files[k].url, name: m.files[k].name) ?? m.files[k].url }
        return m
    }

    /// The stop button on one task: the bot drops it if it's still queued, or stops it if it's running.
    func cancel(id: String) async {
        guard let body = try? JSONSerialization.data(withJSONObject: ["id": id]) else { return }
        if (try? await request("/cancel", method: "POST", body: body, timeout: 10)) == nil {
            // an older bot without /cancel: /stop stops whatever is running
            if let b = try? JSONSerialization.data(withJSONObject: ["text": "/stop", "images": []]) {
                _ = try? await request("/send", method: "POST", body: b, timeout: 10)
            }
        }
    }

    func ping() async -> Bool {
        (try? await request("/ping", timeout: 3)) != nil
    }

    /// The bot's avatar PNG, if it's reachable.
    func avatar() async -> Data? {
        try? await request("/avatar", timeout: 15)
    }

    /// Send a question and follow it until the bot's turn is over. `onMessage` gets each bot message once, in order;
    /// `onWorking` gets the current activity ("" = thinking) and nil when done. Callbacks run on the main queue.
    /// `discord`: the setup switch unless given (the self-test's `--discord on|off`).
    func ask(text: String, images: [Data], discord: Bool? = nil, onStarted: @escaping (String) -> Void = { _ in },
             onWorking: @escaping (String?) -> Void,
             onMessage: @escaping (BotMessage) -> Void) async throws {
        let payload: [String: Any] = ["text": text, "images": images.map { $0.base64EncodedString() },
                                      "discord": discord ?? Config.discord]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let sent = try JSONDecoder().decode(SendResp.self, from: try await request("/send", method: "POST", body: body, timeout: 90))
        if let imm = sent.immediate {
            await MainActor.run { onMessage(BotMessage(id: "", text: imm, images: [], files: [])) }
            return
        }
        guard let id = sent.id, var after = sent.after else { throw BotError(message: "bad reply from the bot") }
        await MainActor.run { onStarted(id) }
        await MainActor.run { onWorking("") }
        var seen = Set<String>(), failures = 0, finalPass = false
        while true {
            try await Task.sleep(nanoseconds: 1_500_000_000)
            let st: StatusResp
            do {
                st = try JSONDecoder().decode(StatusResp.self, from: try await request("/status?id=\(id)&after=\(after)"))
                failures = 0
            } catch {
                failures += 1  // the bot may be restarting: keep trying for a while
                if failures > 60 { await MainActor.run { onWorking(nil) }; throw error }
                continue
            }
            for m in st.messages where !seen.contains(m.id) {
                seen.insert(m.id)
                if let a = UInt64(after), let b = UInt64(m.id), b > a { after = m.id }
                let r = await resolve(m)
                await MainActor.run { onMessage(r) }
            }
            if st.unknown == true {
                await MainActor.run { onWorking(nil) }
                throw BotError(message: "the bot restarted and lost track of that one" + ((discord ?? Config.discord) ? ", check the dm" : ""))
            }
            if st.done {
                if finalPass { break }
                finalPass = true  // one more look for anything posted right as it finished
                continue
            }
            await MainActor.run { onWorking(st.working ?? "") }
        }
        await MainActor.run { onWorking(nil) }
    }
}
