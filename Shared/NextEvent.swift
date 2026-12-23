import ActivityKit
import Foundation

/// Nächster Termin auf dem Sperrbildschirm. Von App und Erweiterung benutzt.
struct NextEvent: ActivityAttributes {
    struct ContentState: Codable, Hashable { var title: String; var place: String; var start: Date; var end: Date }
}
