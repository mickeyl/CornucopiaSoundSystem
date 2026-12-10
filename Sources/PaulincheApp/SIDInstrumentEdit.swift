import PaulincheCore

/// How the cards of the SID instrument editor change their instrument: one
/// mutation at a time, through the model's funnel. `continuous` marks slider
/// drags so a whole drag becomes one undo step.
struct SIDInstrumentEdit {
    var apply: (_ continuous: Bool, _ mutate: (inout SIDInstrument) -> Void) -> Void

    func callAsFunction(continuous: Bool = false, _ mutate: (inout SIDInstrument) -> Void) {
        apply(continuous, mutate)
    }
}
