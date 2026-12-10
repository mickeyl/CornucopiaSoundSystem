import PaulincheCore
import PaulincheIO
import SwiftUI

/// The bundled demo songs, grouped by the machine they play on. Every entry
/// carries its machine as a badge, so the group need not be read off the order.
struct DemoSongMenu: View {
    let open: (BundledDemoProject) -> Void

    var body: some View {
        Menu(FileMenuStrings.text("Open Demo Song")) {
            ForEach(SoundTarget.allCases, id: \.self) { target in
                Section {
                    ForEach(BundledDemoProject.projects(for: target), id: \.self) { demo in
                        Button(demo.rawValue) {
                            open(demo)
                        }
                        .badge(Text(target.platformBadge))
                        .help(demo.summary)
                    }
                }
            }
        }
    }
}
