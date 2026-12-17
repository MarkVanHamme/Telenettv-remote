import SwiftUI
import WidgetKit

/// Startpunt van de extensie: vanaf iOS 18 komen de regelaars voor het
/// Bedieningspaneel erbij.
@main
enum RemoteWidgetsMain {
    @MainActor static func main() {
        if #available(iOS 18.0, *) {
            RemoteWidgetBundle18.main()
        } else {
            RemoteWidgetBundle.main()
        }
    }
}

struct RemoteWidgetBundle: WidgetBundle {
    var body: some Widget {
        RemoteWidget()
    }
}

@available(iOS 18.0, *)
struct RemoteWidgetBundle18: WidgetBundle {
    var body: some Widget {
        RemoteWidget()
        PowerControl()
        PlayPauseControl()
        ChannelUpControl()
        ChannelDownControl()
        OpenRemoteControl()
    }
}
