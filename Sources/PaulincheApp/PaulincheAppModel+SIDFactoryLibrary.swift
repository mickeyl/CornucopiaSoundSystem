import PaulincheCore

extension PaulincheAppModel {
    func addSIDFactoryInstrument(_ entry: SIDFactoryLibrary.Entry) {
        guard state.song.soundTarget == .commodoreSID else { return }
        focusTrackerArea(.instruments)
        execute(.importSampleInstruments, payload: .instruments([.sid(entry.instrument)]))
        statusMessage = SIDStrings.text("Added \(entry.instrument.name) from the factory library")
    }
}
