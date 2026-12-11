import Foundation

/// Process arguments bypass the shell, but FFmpeg still parses two escape layers.
enum FFmpegFilterEscaping {
    static func optionValue(_ value: String) -> String {
        let option = escape(value, special: "\\': \t\r\n")
        return escape(option, special: "\\'[],; \t\r\n")
    }

    private static func escape(_ value: String, special: String) -> String {
        value.map { special.contains($0) ? "\\" + String($0) : String($0) }.joined()
    }
}
