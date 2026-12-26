import Foundation

public enum OpenCodeConfig {
    /// Provider key in `opencode.jsonc` and prefix of the selectable model.
    public static let providerID = "localstarter"
    /// The identifier to select in OpenCode: `localstarter/local`.
    public static let modelReference = "\(providerID)/\(EngineCommand.modelID)"
    /// Placeholder required by clients that insist on a non-empty API key.
    public static let apiKeyPlaceholder = "local"
    /// Runtime package used for the OpenAI-compatible provider.
    public static let packageName = "@opencode/ai/providers/openai-compatible"
    public static let schemaURL = "https://opencode.ai/config.json"
    public static let defaultModelName = "Local Model Launcher"

    public static func baseURLString(port: Int) -> String {
        "http://\(EngineCommand.host):\(port)/v1"
    }

    /// A ready-to-paste provider entry for `opencode.jsonc`.
    /// `modelName` is the display name shown in OpenCode (the currently selected
    /// LocalStarter model). The API model ID stays `local` so existing sessions
    /// and config references keep working when models are switched.
    public static func json(port: Int, contextSize: Int, modelName: String = defaultModelName) -> String {
        let outputLimit = EngineCommand.maxOutputTokens(contextSize: contextSize)
        let trimmedName = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = trimmedName.isEmpty ? defaultModelName : trimmedName
        let escapedName = jsonStringLiteral(displayName)
        return """
        {
          "$schema": "\(schemaURL)",
          "providers": {
            "\(providerID)": {
              "name": "Local Model Launcher",
              "package": "\(packageName)",
              "settings": {
                "baseURL": "\(baseURLString(port: port))",
                "apiKey": "\(apiKeyPlaceholder)"
              },
              "models": {
                "\(EngineCommand.modelID)": {
                  "name": \(escapedName),
                  "capabilities": {
                    "tools": true
                  },
                  "limit": {
                    "context": \(contextSize),
                    "output": \(outputLimit)
                  }
                }
              }
            }
          }
        }
        """
    }

    /// Returns `value` as a quoted JSON string literal (including the quotes).
    static func jsonStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes]),
              let array = String(data: data, encoding: .utf8) else {
            return "\"\(defaultModelName)\""
        }
        return String(array.dropFirst().dropLast())
    }
}
