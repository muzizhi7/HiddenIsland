import Foundation

public enum TaskNavigation {
    public static func codexThreadURL(sessionID: String) -> URL? {
        guard sessionID.count == 36, UUID(uuidString: sessionID) != nil else { return nil }
        var components = URLComponents()
        components.scheme = "codex"
        components.host = "threads"
        components.path = "/" + sessionID.lowercased()
        return components.url
    }
}
