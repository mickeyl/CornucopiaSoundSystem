import PaulincheCore
import SwiftUI

/// The factory instruments of a SID song, one submenu per role.
struct SIDFactoryInstrumentMenu<Label: View>: View {
    let add: (SIDFactoryLibrary.Entry) -> Void
    @ViewBuilder var label: () -> Label

    var body: some View {
        Menu {
            ForEach(SIDFactoryLibrary.Category.allCases) { category in
                Menu(category.title) {
                    ForEach(SIDFactoryLibrary.entries(in: category)) { entry in
                        Button(entry.instrument.name) {
                            add(entry)
                        }
                    }
                }
            }
        } label: {
            label()
        }
    }
}

extension SIDFactoryLibrary.Category {
    var title: String {
        switch self {
            case .leads: SIDStrings.text("Leads")
            case .basses: SIDStrings.text("Basses")
            case .keys: SIDStrings.text("Keys")
            case .pads: SIDStrings.text("Pads")
            case .chords: SIDStrings.text("Chords")
            case .drums: SIDStrings.text("Drums")
            case .effects: SIDStrings.text("Effects")
        }
    }
}
