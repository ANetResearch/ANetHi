import Foundation

/// Minimal server-sent-events reader: yields the payload of each `data:` line; `[DONE]` ends the stream.
enum SSE {
    /// nil: not a data line (comment, event name, blank). `.done`: the terminator.
    enum Line: Equatable { case data(String), done }

    static func parse(line: String) -> Line? {
        guard line.hasPrefix("data:") else { return nil }
        var p = line.dropFirst(5)
        if p.first == " " { p = p.dropFirst() }
        let s = String(p)
        return s == "[DONE]" ? .done : .data(s)
    }
}
