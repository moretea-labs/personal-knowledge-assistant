import SwiftUI

enum NotesLinkUnderlinePolicy: String, Equatable {
    case none
    case hoverOnly
    case subtle
    case always

    var showsExternalUnderline: Bool {
        self == .subtle || self == .always
    }

    var showsInternalUnderline: Bool {
        self == .always
    }
}

extension NotesTheme {
    var bodyLetterSpacing: Double {
        if case .community(let package) = self {
            return package.typography.bodyLetterSpacing ?? 0
        }
        return 0
    }

    var inlineCodeBorder: Color? {
        if case .community(let package) = self,
           let border = package.blocks.inlineCodeBorder {
            return border.color()
        }
        return nil
    }

    var linkUnderlinePolicy: NotesLinkUnderlinePolicy {
        if case .community(let package) = self,
           let raw = package.blocks.linkUnderlinePolicy,
           let parsed = NotesLinkUnderlinePolicy(rawValue: raw) {
            return parsed
        }
        return .subtle
    }
}
