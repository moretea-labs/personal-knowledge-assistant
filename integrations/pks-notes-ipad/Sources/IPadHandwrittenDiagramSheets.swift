import LeafspanShared
import SwiftUI

struct IPadHandwrittenEditNodeSheet: View {
    @Binding var title: String
    @Binding var shape: LeafspanCanvasNodeShape
    @Binding var fillStyle: LeafspanCanvasFillStyle
    @Binding var fontFamily: LeafspanCanvasFontFamily
    @Binding var roughness: Double
    let theme: IPadActiveTheme
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        shapeChoicePill(.rectangle, symbol: "rectangle", label: String(localized: "Process"))
                        shapeChoicePill(.rounded, symbol: "capsule", label: String(localized: "Start / End"))
                        shapeChoicePill(.diamond, symbol: "diamond", label: String(localized: "Decision"))
                        shapeChoicePill(.parallelogram, symbol: "trapezoid.and.line.horizontal", label: String(localized: "Input / Output"))
                        shapeChoicePill(.database, symbol: "cylinder", label: String(localized: "Database"))
                        shapeChoicePill(.document, symbol: "doc.text", label: String(localized: "Document"))
                        shapeChoicePill(.subprocess, symbol: "rectangle.split.3x1", label: String(localized: "Subprocess"))
                        shapeChoicePill(.hexagon, symbol: "hexagon", label: String(localized: "Preparation"))
                        shapeChoicePill(.ellipse, symbol: "oval", label: String(localized: "Ellipse"))
                        shapeChoicePill(.sticky, symbol: "note.text", label: String(localized: "Sticky Note"))
                        shapeChoicePill(.text, symbol: "textformat", label: String(localized: "Text Box"))
                    }
                }

                HStack(spacing: 10) {
                    if shape != .text {
                        Picker(String(localized: "Fill Style"), selection: $fillStyle) {
                            Text(String(localized: "Hachure")).tag(LeafspanCanvasFillStyle.hachure)
                            Text(String(localized: "Cross-Hatch")).tag(LeafspanCanvasFillStyle.crossHatch)
                            Text(String(localized: "Solid")).tag(LeafspanCanvasFillStyle.solid)
                        }
                        .pickerStyle(.segmented)
                    }

                    Picker(String(localized: "Font Style"), selection: $fontFamily) {
                        Text(String(localized: "Handwritten")).tag(LeafspanCanvasFontFamily.handwritten)
                        Text(String(localized: "Sans")).tag(LeafspanCanvasFontFamily.sans)
                        Text(String(localized: "Code")).tag(LeafspanCanvasFontFamily.code)
                    }
                    .pickerStyle(.segmented)
                }

                if shape != .text {
                    Picker(String(localized: "Sloppiness"), selection: $roughness) {
                        Text(String(localized: "Architect")).tag(0.35)
                        Text(String(localized: "Artist")).tag(1.0)
                        Text(String(localized: "Cartoonist")).tag(1.65)
                    }
                    .pickerStyle(.segmented)
                }

                TextEditor(text: $title)
                    .font(LeafspanSketchFont.swiftUIFont(for: fontFamily, size: 17, bold: false))
                    .foregroundStyle(theme.ink)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(String(localized: "Supports multiple lines — node size expands automatically to fit."))
                    .font(.caption)
                    .foregroundStyle(theme.mutedInk)
            }
            .padding(16)
            .background(theme.canvas)
            .navigationTitle(String(localized: "Edit Shape"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save"), action: onSave)
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func shapeChoicePill(_ candidate: LeafspanCanvasNodeShape, symbol: String, label: String) -> some View {
        let active = shape == candidate
        return Button {
            shape = candidate
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                Text(label)
                    .font(.caption.weight(active ? .semibold : .medium))
            }
            .foregroundStyle(active ? theme.accent : theme.secondaryInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule(style: .continuous)
                    .fill(active ? theme.selectionFill : theme.surface)
            )
        }
        .buttonStyle(.plain)
    }
}

struct IPadHandwrittenEditConnectorSheet: View {
    @Binding var label: String
    @Binding var style: LeafspanCanvasConnectorStyle
    @Binding var fontFamily: LeafspanCanvasFontFamily
    let theme: IPadActiveTheme
    let onReverse: () -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Picker(String(localized: "Arrow Style"), selection: $style) {
                    Text(String(localized: "Curved Arrow")).tag(LeafspanCanvasConnectorStyle.curved)
                    Text(String(localized: "Straight Arrow")).tag(LeafspanCanvasConnectorStyle.straight)
                    Text(String(localized: "Dashed Arrow")).tag(LeafspanCanvasConnectorStyle.dashed)
                }
                .pickerStyle(.segmented)

                Picker(String(localized: "Font Style"), selection: $fontFamily) {
                    Text(String(localized: "Handwritten")).tag(LeafspanCanvasFontFamily.handwritten)
                    Text(String(localized: "Sans")).tag(LeafspanCanvasFontFamily.sans)
                    Text(String(localized: "Code")).tag(LeafspanCanvasFontFamily.code)
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    TextField(String(localized: "Condition or label (e.g. Yes / No)"), text: $label)
                        .font(LeafspanSketchFont.swiftUIFont(for: fontFamily, size: 15, bold: false))
                        .textFieldStyle(.plain)
                    if !label.isEmpty {
                        Button {
                            label = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(theme.mutedInk)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Clear Label"))
                    }
                }
                .padding(12)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 8) {
                    ForEach([String(localized: "Yes"), String(localized: "No")], id: \.self) { preset in
                        Button(preset) {
                            label = preset
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(theme.surface, in: Capsule())
                        .foregroundStyle(theme.ink)
                        .buttonStyle(.plain)
                    }
                    Button(action: onReverse) {
                        Label(String(localized: "Reverse"), systemImage: "arrow.left.arrow.right")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(theme.surface, in: Capsule())
                            .foregroundStyle(theme.ink)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button(role: .destructive, action: onDelete) {
                        Label(String(localized: "Delete Arrow"), systemImage: "trash")
                            .font(.caption.weight(.medium))
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(theme.canvas)
            .navigationTitle(String(localized: "Edit Arrow"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Save"), action: onSave)
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.height(310)])
    }
}

struct IPadNewHandwrittenSheet: View {
    let initialTitle: String
    let onCreate: (String, LeafspanInkCanvasMode, LeafspanInkPaperPreset, LeafspanInkPageOrientation, LeafspanHandwrittenStarterTemplate) -> Void
    let onCancel: () -> Void

    @EnvironmentObject private var appearance: IPadAppearanceStore
    @State private var title: String
    @FocusState private var isTitleFocused: Bool
    @State private var canvasMode: LeafspanInkCanvasMode = .paged
    @State private var paperPreset: LeafspanInkPaperPreset = .a4
    @State private var orientation: LeafspanInkPageOrientation = .portrait
    @State private var starterTemplate: LeafspanHandwrittenStarterTemplate = .blank

    init(
        initialTitle: String,
        onCreate: @escaping (String, LeafspanInkCanvasMode, LeafspanInkPaperPreset, LeafspanInkPageOrientation, LeafspanHandwrittenStarterTemplate) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.initialTitle = initialTitle
        self.onCreate = onCreate
        self.onCancel = onCancel
        _title = State(initialValue: initialTitle)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(String(localized: "Handwritten Note Title"), text: $title)
                        .focused($isTitleFocused)
                        .accessibilityIdentifier("leafspan.prompt.textField")
                        .submitLabel(.done)
                        .onSubmit {
                            onCreate(title, canvasMode, paperPreset, orientation, starterTemplate)
                        }
                }

                Section(String(localized: "Canvas Mode")) {
                    Picker(String(localized: "Canvas Mode"), selection: $canvasMode) {
                        Label(String(localized: "Paged Notebook"), systemImage: "doc.on.doc")
                            .tag(LeafspanInkCanvasMode.paged)
                        Label(String(localized: "Infinite Canvas"), systemImage: "infinity")
                            .tag(LeafspanInkCanvasMode.infinite)
                    }
                    .pickerStyle(.segmented)
                }

                Section(String(localized: "Starter Template")) {
                    Picker(String(localized: "Starter Template"), selection: $starterTemplate) {
                        ForEach(LeafspanHandwrittenStarterTemplate.allCases) { tpl in
                            Text(tpl.localizedTitle).tag(tpl)
                        }
                    }
                    .pickerStyle(.menu)
                }

                if canvasMode == .paged {
                    Section(String(localized: "Paper Size")) {
                        Picker(String(localized: "Paper Size"), selection: $paperPreset) {
                            Text("A4").tag(LeafspanInkPaperPreset.a4)
                            Text("A3").tag(LeafspanInkPaperPreset.a3)
                            Text("B5").tag(LeafspanInkPaperPreset.b5)
                            Text("16:9").tag(LeafspanInkPaperPreset.widescreen16x9)
                        }
                        .pickerStyle(.segmented)

                        Picker(String(localized: "Orientation"), selection: $orientation) {
                            Text(String(localized: "Portrait")).tag(LeafspanInkPageOrientation.portrait)
                            Text(String(localized: "Landscape")).tag(LeafspanInkPageOrientation.landscape)
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
            .navigationTitle(String(localized: "New Handwritten Note"))
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                isTitleFocused = true
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Create")) {
                        onCreate(title, canvasMode, paperPreset, orientation, starterTemplate)
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("leafspan.prompt.confirm")
                }
            }
        }
    }
}
