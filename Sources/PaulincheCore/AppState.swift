import Foundation

public enum TrackerField: Int, Codable, CaseIterable, Sendable {
    case note
    case instrument
    case volume
    case effectCommand
    case effectArgument

    public var title: String {
        switch self {
            case .note: "Note"
            case .instrument: "Instrument"
            case .volume: "Volume"
            case .effectCommand: "Effect"
            case .effectArgument: "Argument"
        }
    }

    public var shortLabel: String {
        switch self {
            case .note: "NOTE"
            case .instrument: "INST"
            case .volume: "VOL"
            case .effectCommand: "FX"
            case .effectArgument: "ARG"
        }
    }
}

public struct TrackerCursor: Codable, Equatable, Sendable {
    public var order: Int
    public var row: Int
    public var channel: Int
    public var field: TrackerField

    public init(order: Int = 0, row: Int = 0, channel: Int = 0, field: TrackerField = .note) {
        self.order = max(0, order)
        self.row = max(0, row)
        self.channel = min(PaulincheConstants.channelCount - 1, max(0, channel))
        self.field = field
    }
}

public struct PatternColumnSelection: Codable, Equatable, Sendable {
    public var channel: Int
    public var field: TrackerField

    public init(channel: Int, field: TrackerField) {
        self.channel = min(PaulincheConstants.channelCount - 1, max(0, channel))
        self.field = field
    }
}

/// The contiguous channel span of a rectangular pattern-event selection.
public enum PatternEventChannelScope: Codable, Equatable, Sendable {
    case channel(Int)
    case channels(anchor: Int, head: Int)
    case allChannels

    public func contains(channel: Int, channelCount: Int) -> Bool {
        channelRange(channelCount: channelCount).contains(channel)
    }

    public func channelRange(channelCount: Int) -> ClosedRange<Int> {
        let lastChannel = max(0, channelCount - 1)
        switch self {
            case let .channel(selectedChannel):
                let channel = min(max(0, selectedChannel), lastChannel)
                return channel...channel
            case let .channels(anchor, head):
                let normalizedAnchor = min(max(0, anchor), lastChannel)
                let normalizedHead = min(max(0, head), lastChannel)
                return min(normalizedAnchor, normalizedHead)...max(normalizedAnchor, normalizedHead)
            case .allChannels:
                return 0...lastChannel
        }
    }

    public func anchorChannel(channelCount: Int) -> Int {
        let lastChannel = max(0, channelCount - 1)
        return switch self {
            case let .channel(channel):
                min(max(0, channel), lastChannel)
            case let .channels(anchor, _):
                min(max(0, anchor), lastChannel)
            case .allChannels:
                0
        }
    }

    public func headChannel(channelCount: Int) -> Int {
        let lastChannel = max(0, channelCount - 1)
        return switch self {
            case let .channel(channel):
                min(max(0, channel), lastChannel)
            case let .channels(_, head):
                min(max(0, head), lastChannel)
            case .allChannels:
                lastChannel
        }
    }

    public func normalized(channelCount: Int) -> PatternEventChannelScope {
        let lastChannel = max(0, channelCount - 1)
        switch self {
            case let .channel(channel):
                return .channel(min(max(0, channel), lastChannel))
            case let .channels(anchor, head):
                return .channels(
                    anchor: min(max(0, anchor), lastChannel),
                    head: min(max(0, head), lastChannel)
                )
            case .allChannels:
                return .allChannels
        }
    }
}

/// A rectangular selection of complete pattern cells: a half-open row range
/// crossed with one contiguous, inclusive channel range.
public struct PatternEventSelection: Codable, Equatable, Sendable {
    public var anchorRow: Int
    public var headRow: Int
    public var channelScope: PatternEventChannelScope

    public init(anchorRow: Int, headRow: Int, channelScope: PatternEventChannelScope) {
        self.anchorRow = max(0, anchorRow)
        self.headRow = max(0, headRow)
        self.channelScope = channelScope
    }

    public func rowRange(rowCount: Int) -> Range<Int>? {
        let cappedRowCount = max(1, rowCount)
        let anchor = min(max(0, anchorRow), cappedRowCount)
        let head = min(max(0, headRow), cappedRowCount)
        let lower = min(anchor, head)
        let upper = max(anchor, head)
        guard lower < upper else { return nil }
        return lower..<upper
    }

    public func contains(row: Int, channel: Int, rowCount: Int, channelCount: Int) -> Bool {
        guard let rows = rowRange(rowCount: rowCount), rows.contains(row) else { return false }
        return channelScope.contains(channel: channel, channelCount: channelCount)
    }

    public func normalized(rowCount: Int, channelCount: Int) -> PatternEventSelection? {
        let cappedRowCount = max(1, rowCount)
        let normalized = PatternEventSelection(
            anchorRow: min(max(0, anchorRow), cappedRowCount),
            headRow: min(max(0, headRow), cappedRowCount),
            channelScope: channelScope.normalized(channelCount: channelCount)
        )
        return normalized.rowRange(rowCount: cappedRowCount) == nil ? nil : normalized
    }
}

/// A contiguous, inclusive range of arrangement positions (order indices) — the
/// 1-D analogue of `PatternEventSelection` for the arranger.
public struct OrderRangeSelection: Codable, Equatable, Sendable {
    public var anchorOrder: Int
    public var headOrder: Int

    public init(anchorOrder: Int, headOrder: Int) {
        self.anchorOrder = max(0, anchorOrder)
        self.headOrder = max(0, headOrder)
    }

    /// Inclusive range of selected order indices, clamped to the song, or nil if empty.
    public func orderRange(orderCount: Int) -> ClosedRange<Int>? {
        guard orderCount > 0 else { return nil }
        let anchor = min(anchorOrder, orderCount - 1)
        let head = min(headOrder, orderCount - 1)
        return min(anchor, head)...max(anchor, head)
    }

    public func contains(order: Int, orderCount: Int) -> Bool {
        orderRange(orderCount: orderCount)?.contains(order) ?? false
    }

    public func normalized(orderCount: Int) -> OrderRangeSelection? {
        guard orderCount > 0 else { return nil }
        return OrderRangeSelection(
            anchorOrder: min(anchorOrder, orderCount - 1),
            headOrder: min(headOrder, orderCount - 1)
        )
    }
}

public struct PatternEventBlock: Equatable, Sendable {
    public var rows: [[PatternCell]]

    public init(rows: [[PatternCell]]) {
        self.rows = rows.filter { !$0.isEmpty }
    }

    public var rowCount: Int {
        rows.count
    }

    public var channelWidth: Int {
        rows.map(\.count).max() ?? 0
    }

    public var isEmpty: Bool {
        rows.isEmpty || channelWidth == 0
    }
}

public enum LoopMode: String, Codable, CaseIterable, Sendable {
    case off
    case pattern
    case arrangement

    public var next: LoopMode {
        switch self {
            case .off: .pattern
            case .pattern: .arrangement
            case .arrangement: .off
        }
    }
}

public struct PlaybackState: Codable, Equatable, Sendable {
    public var isPlaying: Bool
    public var isPaused: Bool
    public var isRecording: Bool
    public var loopMode: LoopMode
    public var isMetronomeEnabled: Bool
    public var mutedChannels: Set<Int>
    public var soloedChannels: Set<Int>

    public var isLooping: Bool { loopMode != .off }
    public var isTransportActive: Bool { isPlaying || isPaused }

    public init(
        isPlaying: Bool = false,
        isPaused: Bool = false,
        isRecording: Bool = false,
        loopMode: LoopMode = .off,
        isMetronomeEnabled: Bool = false,
        mutedChannels: Set<Int> = [],
        soloedChannels: Set<Int> = []
    ) {
        self.isPlaying = isPlaying
        self.isPaused = isPaused
        self.isRecording = isRecording
        self.loopMode = loopMode
        self.isMetronomeEnabled = isMetronomeEnabled
        self.mutedChannels = mutedChannels
        self.soloedChannels = soloedChannels
    }

    private enum CodingKeys: String, CodingKey {
        case isPlaying
        case isPaused
        case isRecording
        case loopMode
        case isLooping
        case isMetronomeEnabled
        case mutedChannels
        case soloedChannels
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Migrate the pre-triple-toggle Bool flag: on == whole-arrangement loop.
        let decodedLoopMode: LoopMode
        if let mode = try container.decodeIfPresent(LoopMode.self, forKey: .loopMode) {
            decodedLoopMode = mode
        } else if (try container.decodeIfPresent(Bool.self, forKey: .isLooping)) == true {
            decodedLoopMode = .arrangement
        } else {
            decodedLoopMode = .off
        }
        self.init(
            isPlaying: try container.decodeIfPresent(Bool.self, forKey: .isPlaying) ?? false,
            isPaused: try container.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false,
            isRecording: try container.decodeIfPresent(Bool.self, forKey: .isRecording) ?? false,
            loopMode: decodedLoopMode,
            isMetronomeEnabled: try container.decodeIfPresent(Bool.self, forKey: .isMetronomeEnabled) ?? false,
            mutedChannels: try container.decodeIfPresent(Set<Int>.self, forKey: .mutedChannels) ?? [],
            soloedChannels: try container.decodeIfPresent(Set<Int>.self, forKey: .soloedChannels) ?? []
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isPlaying, forKey: .isPlaying)
        try container.encode(isPaused, forKey: .isPaused)
        try container.encode(isRecording, forKey: .isRecording)
        try container.encode(loopMode, forKey: .loopMode)
        try container.encode(isMetronomeEnabled, forKey: .isMetronomeEnabled)
        try container.encode(mutedChannels, forKey: .mutedChannels)
        try container.encode(soloedChannels, forKey: .soloedChannels)
    }
}

public struct PaulincheAppState: Codable, Equatable, Sendable {
    public var song: PaulincheSong
    public var cursor: TrackerCursor
    public var playback: PlaybackState
    public var selectedInstrument: Int?
    public var selectedPatternColumn: PatternColumnSelection?
    public var selectedPatternEvents: PatternEventSelection?
    public var selectedOrders: OrderRangeSelection?
    public var stepSize: Int

    public init(
        song: PaulincheSong = PaulincheSong(),
        cursor: TrackerCursor = TrackerCursor(),
        playback: PlaybackState = PlaybackState(),
        selectedInstrument: Int? = nil,
        selectedPatternColumn: PatternColumnSelection? = nil,
        selectedPatternEvents: PatternEventSelection? = nil,
        selectedOrders: OrderRangeSelection? = nil,
        stepSize: Int = 1
    ) {
        self.song = song
        self.cursor = cursor
        self.playback = playback
        self.selectedInstrument = selectedInstrument
        self.selectedPatternColumn = selectedPatternColumn
        self.selectedPatternEvents = selectedPatternEvents
        self.selectedOrders = selectedOrders
        self.stepSize = max(0, stepSize)
    }

    public var currentPatternIndex: Int? {
        guard song.orders.indices.contains(cursor.order) else { return nil }
        let patternID = song.orders[cursor.order].patternID
        return song.patterns.firstIndex { $0.id == patternID }
    }

    /// Whether a cell on `channel` may name the instrument. Only a SID song
    /// has a rule: chip instruments on the three chip voices, samples on the
    /// sample voice. A reference to nothing passes; the compiler reports it.
    public func acceptsInstrument(_ index: Int?, onChannel channel: Int) -> Bool {
        guard song.soundTarget == .commodoreSID, let index, song.instruments.indices.contains(index) else { return true }
        return SIDVoiceLayout.accepts(song.instruments[index], onChannel: channel)
    }

    public mutating func setCell(_ cell: PatternCell, at cursor: TrackerCursor? = nil) {
        let target = cursor ?? self.cursor
        guard let patternIndex = currentPatternIndex else { return }
        guard song.patterns[patternIndex].rows.indices.contains(target.row) else { return }
        guard song.patterns[patternIndex].rows[target.row].cells.indices.contains(target.channel) else { return }
        song.patterns[patternIndex].rows[target.row].cells[target.channel] = cell
    }

    public func cell(at cursor: TrackerCursor? = nil) -> PatternCell? {
        let target = cursor ?? self.cursor
        guard let patternIndex = currentPatternIndex else { return nil }
        guard song.patterns[patternIndex].rows.indices.contains(target.row) else { return nil }
        guard song.patterns[patternIndex].rows[target.row].cells.indices.contains(target.channel) else { return nil }
        return song.patterns[patternIndex].rows[target.row].cells[target.channel]
    }
}
