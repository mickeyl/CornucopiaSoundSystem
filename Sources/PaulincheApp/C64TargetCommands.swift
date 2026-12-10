import SwiftUI

/// The Target menu's entries for a C64 song.
struct C64TargetCommands: View {
    let model: PaulincheAppModel

    var body: some View {
        Button(SIDStrings.text("Play in C64 Emulator")) {
            model.playSongInC64Emulator()
        }
        .keyboardShortcut("r", modifiers: [.command, .option])

        Button(SIDStrings.text("Export C64 Test Project…")) {
            model.exportC64TestProjectWithPanel()
        }

        Button(SIDStrings.text("Export and Play in C64 Emulator…")) {
            model.exportC64TestProjectWithPanel(opensEmulator: true)
        }

        Button(SIDStrings.text("Export SID File…")) {
            model.exportSIDFileWithPanel()
        }
    }
}
