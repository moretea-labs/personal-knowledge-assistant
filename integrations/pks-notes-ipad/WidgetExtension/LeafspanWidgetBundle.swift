import SwiftUI
import WidgetKit

@main
struct LeafspanWidgetBundle: WidgetBundle {
    var body: some Widget {
        LeafspanShortNotesWidget()
        LeafspanQuickCaptureWidget()
    }
}
