import PaulincheCore
import SwiftUI

/// The editor of a SID instrument, grouped the way a chip voice is built:
/// Voice → Modulation → Filter → Sequence.
struct SIDInstrumentEditorView: View {
    @Bindable var model: PaulincheAppModel
    var index: Int
    var instrument: SIDInstrument

    private var cardColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: Design.Spacing.md, alignment: .top)]
    }

    /// Cards that hold a table need the width of its rows.
    private var tableColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 400, maximum: 560), spacing: Design.Spacing.md, alignment: .top)]
    }

    private var edit: SIDInstrumentEdit {
        SIDInstrumentEdit { continuous, mutate in
            model.updateSIDInstrument(at: index, continuous: continuous, mutate)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Spacing.xxl) {
                EditorGroup(title: SIDStrings.text("Voice")) {
                    LazyVGrid(columns: cardColumns, alignment: .leading, spacing: Design.Spacing.md) {
                        SIDOscillatorCard(instrument: instrument, edit: edit)
                        SIDEnvelopeCard(adsr: instrument.adsr, edit: edit)
                    }
                }

                EditorGroup(title: SIDStrings.text("Modulation")) {
                    LazyVGrid(columns: tableColumns, alignment: .leading, spacing: Design.Spacing.md) {
                        SIDPulseTableCard(instrument: instrument, edit: edit)
                        SIDVibratoCard(vibrato: instrument.vibrato, edit: edit)
                    }
                }

                EditorGroup(title: SIDStrings.text("Filter")) {
                    LazyVGrid(columns: tableColumns, alignment: .leading, spacing: Design.Spacing.md) {
                        SIDFilterProgramCard(
                            program: instrument.filterProgram,
                            isRouted: instrument.filterRouted,
                            edit: edit
                        )
                        SIDFilterRoutingCard(isRouted: instrument.filterRouted, edit: edit)
                    }
                }

                EditorGroup(title: SIDStrings.text("Sequence")) {
                    SIDStepSequenceCard(instrument: instrument, edit: edit)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.bottom, Design.Spacing.sm)
        }
    }
}
