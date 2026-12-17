import AppIntents
import SwiftUI
import WidgetKit

// Regelaars voor het Bedieningspaneel, het toegangsscherm en de Actieknop (iOS 18+).

@available(iOS 18.0, *)
struct PowerControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "be.telenetremote.app.control.power") {
            ControlWidgetButton(action: PowerIntent()) {
                Label("TV-box aan/uit", systemImage: "power")
            }
        }
        .displayName("TV-box aan/uit")
        .description("Zet je TV-box aan of in stand-by.")
    }
}

@available(iOS 18.0, *)
struct PlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "be.telenetremote.app.control.playpause") {
            ControlWidgetButton(action: PlayPauseIntent()) {
                Label("Afspelen/pauze", systemImage: "playpause.fill")
            }
        }
        .displayName("Afspelen/pauze")
    }
}

@available(iOS 18.0, *)
struct ChannelUpControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "be.telenetremote.app.control.channelup") {
            ControlWidgetButton(action: ChannelUpIntent()) {
                Label("Zender +", systemImage: "chevron.up")
            }
        }
        .displayName("Volgende zender")
    }
}

@available(iOS 18.0, *)
struct ChannelDownControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "be.telenetremote.app.control.channeldown") {
            ControlWidgetButton(action: ChannelDownIntent()) {
                Label("Zender −", systemImage: "chevron.down")
            }
        }
        .displayName("Vorige zender")
    }
}

@available(iOS 18.0, *)
struct OpenRemoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "be.telenetremote.app.control.open") {
            ControlWidgetButton(action: OpenRemoteIntent()) {
                Label("Afstandsbediening", systemImage: "appletvremote.gen4.fill")
            }
        }
        .displayName("Open de afstandsbediening")
    }
}
