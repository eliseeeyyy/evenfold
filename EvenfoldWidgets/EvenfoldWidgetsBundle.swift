import WidgetKit
import SwiftUI

/// The widget extension's starting point: the list of widgets Evenfold offers.
/// (An extension is a small separate program inside the app; iOS runs it to draw the widgets.)
@main
struct EvenfoldWidgetsBundle: WidgetBundle {
    var body: some Widget {
        EvenfoldWidgets()
    }
}
