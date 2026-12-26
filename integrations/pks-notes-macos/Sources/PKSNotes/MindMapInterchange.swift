import Foundation
import LeafspanShared

/// OPML is supported by MindNode Classic and MindNode Next.
/// Native .mindnode packages are a distinct, versioned format; never mislabel OPML.
enum MindMapInterchange {
    enum Failure: LocalizedError {
        case empty
        case emptyOutline
        case invalid
        case tooLarge
        case tooDeep

        var errorDescription: String? {
            switch self {
            case .empty: "No headings or list nodes were found."
            case .emptyOutline: "No outline nodes were found."
            case .invalid: "This is not a valid OPML mind map."
            case .tooLarge: "This OPML file is too large (maximum 5 MB)."
            case .tooDeep: "This mind map is nested too deeply (maximum 64 levels)."
            }
        }
    }

    static func exportOPML(_ markdown: String) throws -> Data {
        let nodes = MindMapOutline.nodes(in: markdown)
        guard !nodes.isEmpty else { throw Failure.empty }
        guard nodes.allSatisfy({ $0.depth < 64 }) else { throw Failure.tooDeep }
        var output = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head><title>Leafspan Mind Map</title></head>
          <body>
        """
        output += "\n"
        var depthStack: [Int] = []
        for node in nodes {
            while let last = depthStack.last, last >= node.depth {
                depthStack.removeLast()
                output += String(repeating: "  ", count: depthStack.count + 2) + "</outline>\n"
            }
            let escapedTitle = MindMapOutline.escapeInlineText(node.title)
            let title = escapedTitle == node.title
                ? node.title
                : String(try AttributedString(markdown: escapedTitle).characters)
            output += String(repeating: "  ", count: depthStack.count + 2)
                + "<outline text=\"\(xmlAttribute(title))\">\n"
            depthStack.append(node.depth)
        }
        while !depthStack.isEmpty {
            depthStack.removeLast()
            output += String(repeating: "  ", count: depthStack.count + 2) + "</outline>\n"
        }
        output += "  </body>\n</opml>\n"
        return Data(output.utf8)
    }

    static func importOPML(from url: URL) throws -> String {
        do {
            return try LeafspanOPMLMindMapImport.markdown(from: url)
        } catch let shared as LeafspanOPMLMindMapImport.Failure {
            throw mapSharedFailure(shared)
        }
    }

    static func importOPML(_ data: Data) throws -> String {
        do {
            return try LeafspanOPMLMindMapImport.markdown(from: data)
        } catch let shared as LeafspanOPMLMindMapImport.Failure {
            throw mapSharedFailure(shared)
        }
    }

    private static func mapSharedFailure(_ failure: LeafspanOPMLMindMapImport.Failure) -> Failure {
        switch failure {
        case .empty: .emptyOutline
        case .invalid: .invalid
        case .tooLarge: .tooLarge
        case .tooDeep: .tooDeep
        }
    }

    private static func xmlAttribute(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x00...0x08, 0x0B, 0x0C, 0x0E...0x1F:
                continue
            case 0x09:
                output += "&#9;"
            case 0x0A:
                output += "&#10;"
            case 0x0D:
                output += "&#13;"
            case 0x26:
                output += "&amp;"
            case 0x3C:
                output += "&lt;"
            case 0x3E:
                output += "&gt;"
            case 0x22:
                output += "&quot;"
            case 0x27:
                output += "&apos;"
            default:
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }
}
