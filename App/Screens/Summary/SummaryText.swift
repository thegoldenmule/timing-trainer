import Foundation
import TimingCore

/// Pure text and number helpers for the summary card and history list.
/// No SwiftUI, so they can be typechecked off-device.
enum SummaryText {
    /// "DEC 21 · 120 BPM · DROPOUT"
    static func header(_ s: SessionSummary) -> String {
        "\(date(s.date)) · \(bpm(s.bpm)) BPM · \(mode(s.mode))"
    }

    static func bpm(_ value: Double) -> String { String(Int(value.rounded())) }

    static func mode(_ mode: SessionMode) -> String {
        switch mode {
        case .standard: return "STANDARD"
        case .dropout: return "DROPOUT"
        }
    }

    static func isDropout(_ mode: SessionMode) -> Bool {
        if case .dropout = mode { return true }
        return false
    }

    static func date(_ date: Date) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMM d")
        return f.string(from: date).uppercased()
    }

    /// "2 h ago", "yesterday", for history cards.
    static func relative(_ date: Date, now: Date = Date()) -> String {
        #if canImport(Darwin)
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: now)
        #else
        // Linux typecheck fallback only; the app always takes the branch above.
        let hours = Int(now.timeIntervalSince(date) / 3600)
        return hours < 1 ? "just now" : "\(hours) hr. ago"
        #endif
    }

    /// Headline number: mean offset, or a dash with nothing matched.
    static func headline(_ s: SessionSummary) -> String {
        guard let mean = s.overall?.meanMs else { return "—" }
        return OffsetFormatter.string(ms: mean)
    }

    /// "± 7 ms" spread.
    static func spread(_ s: SessionSummary) -> String {
        guard let sd = s.overall?.sdMs, sd.isFinite else { return "—" }
        return "±\(Int(sd.rounded())) ms"
    }

    /// Duration as "0:48".
    static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Short stage label under each Dropout bar: 1/4, 1/2, 1, 2, —.
    static func stageShort(_ kind: StageKind) -> String {
        switch kind {
        case .quarters: return "1/4"
        case .halves: return "1/2"
        case .wholes: return "1"
        case .everyTwoBars: return "2"
        case .silence: return "—"
        case .continuous: return "♩"
        }
    }

    /// Spoken summary for VoiceOver on cards.
    static func accessibility(_ s: SessionSummary) -> String {
        var parts = ["\(bpm(s.bpm)) beats per minute", mode(s.mode).lowercased()]
        if let mean = s.overall?.meanMs {
            let r = Int(mean.rounded())
            parts.append(r == 0 ? "on the beat on average"
                         : "\(abs(r)) milliseconds \(r < 0 ? "early" : "late") on average")
        }
        parts.append(s.verdict.title.lowercased())
        return parts.joined(separator: ", ")
    }
}

/// Geometry for the session strip and stage bars, kept pure for testing.
enum SummaryGeometry {
    /// Symmetric y-range (ms) for the session scatter: covers the data, at least ±30 ms, at most ±250.
    static func stripRange(_ hits: [HitRecord]) -> Double {
        let maxAbs = hits.compactMap { $0.offsetMs.map { abs(Double($0)) } }.max() ?? 0
        let padded = maxAbs * 1.15
        return min(250, max(30, padded))
    }

    /// Time span (s) of the session chart.
    static func timeSpan(_ s: SessionSummary) -> (start: Double, end: Double) {
        let ts = s.hits.map { Double($0.t) }
        let start = min(0, ts.min() ?? 0)
        let end = max(s.durationSeconds, ts.max() ?? 0, start + 1)
        return (start, end)
    }

    /// Stage time ranges (s since beat 0) for shading the Dropout strip.
    static func stageSpans(_ s: SessionSummary) -> [(index: Int, start: Double, end: Double)] {
        let secondsPerBar = 60 / s.bpm * Double(s.timeSignature.beatsPerBar)
        return s.stages.filter(\.reached).map {
            (index: $0.index,
             start: Double($0.bars.lowerBound) * secondsPerBar,
             end: Double($0.bars.upperBound + 1) * secondsPerBar)
        }
    }

    /// Largest |stage mean| for scaling the stage bars, at least 20 ms.
    static func stageScale(_ s: SessionSummary) -> Double {
        let m = s.stages.compactMap { $0.stats.map { abs($0.meanMs) } }.max() ?? 0
        return max(20, m * 1.1)
    }
}
