import StillCore
import SwiftUI

private typealias HealthState<Value> = SwiftUI.State<Value>

struct LibraryHealthView: View {
    let tracks: [Track]
    let scanner: LibraryHealthScanner
    let textScale: CGFloat

    @HealthState private var request: ScanRequest?
    @HealthState private var checked = 0
    @HealthState private var reused = 0
    @HealthState private var total = 0
    @HealthState private var finished = false
    @HealthState private var cancelled = false
    @HealthState private var findings: [LibraryHealthScanner.Finding] = []

    private struct ScanRequest: Equatable {
        let id = UUID()
        let fullRescan: Bool
    }

    var body: some View {
        let activeRequest = request
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Library Health")
                    .font(.system(size: 22 * textScale, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Audio file check")
                        .font(.system(size: 16 * textScale, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Scan new and changed files, or check every song with Full Rescan.")
                        .foregroundStyle(Palette.muted)
                    HStack(spacing: 8) {
                        if request != nil {
                            Button("Cancel", action: cancelScan)
                                .keyboardShortcut(.cancelAction)
                        } else {
                            Button(finished ? "Scan Again" : "Scan Songs") { startScan(fullRescan: false) }
                                .buttonStyle(.borderedProminent)
                            Button("Full Rescan") { startScan(fullRescan: true) }
                        }
                    }
                    .disabled(tracks.isEmpty && request == nil)

                    if let request {
                        ProgressView(value: Double(checked), total: Double(max(total, 1))) {
                            Text(request.fullRescan ? "Checking every song" : "Checking songs")
                        } currentValueLabel: {
                            Text("\(checked) of \(total) reviewed")
                                .monospacedDigit()
                                .foregroundStyle(Palette.muted)
                        }
                        .progressViewStyle(.linear)
                    } else if finished {
                        Label(
                            findings.isEmpty
                                ? "No playback issues found"
                                : (findings.count == 1 ? "1 song needs attention" : "\(findings.count) songs need attention"),
                            systemImage: findings.isEmpty ? "checkmark.circle" : "exclamationmark.triangle"
                        )
                        .fontWeight(.medium)
                        Text(scanSummary).foregroundStyle(Palette.muted)
                    } else if cancelled || tracks.isEmpty {
                        Text(tracks.isEmpty ? "Add songs to your library to run a scan." : "Scan canceled.")
                            .foregroundStyle(Palette.muted)
                    }
                }
                .padding(16)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line)
                        .allowsHitTesting(false)
                }

                if finished && !findings.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(findings) { finding in
                            Divider()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(finding.track.title).fontWeight(.medium)
                                Text(finding.track.artist)
                                    .foregroundStyle(Palette.muted)
                                Text(finding.issue.rawValue)
                                Text(finding.track.url.path)
                                    .font(.system(size: 11 * textScale))
                                    .foregroundStyle(Palette.muted)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .font(.system(size: 13 * textScale))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .task(id: activeRequest, priority: .utility) {
            guard let activeRequest else { return }
            await scan(tracks, request: activeRequest)
        }
    }

    private var scanSummary: String {
        let decoded = checked - reused
        if reused > 0 { return "\(decoded) checked · \(reused) unchanged" }
        return decoded == 1 ? "1 song checked" : "\(decoded) songs checked"
    }

    @MainActor private func startScan(fullRescan: Bool) {
        checked = 0
        reused = 0
        total = tracks.count
        findings = []
        finished = false
        cancelled = false
        request = ScanRequest(fullRescan: fullRescan)
    }

    @MainActor private func cancelScan() {
        request = nil
        cancelled = true
    }

    @MainActor private func scan(_ tracks: [Track], request activeRequest: ScanRequest) async {
        guard !Task.isCancelled, request == activeRequest else { return }
        total = tracks.count
        do {
            let report = try await scanner.scan(tracks, fullRescan: activeRequest.fullRescan) { @MainActor progress in
                guard !Task.isCancelled, request == activeRequest else { return }
                checked = progress.checked
            }
            guard !Task.isCancelled, request == activeRequest else { return }
            checked = report.progress.checked
            reused = report.progress.reused
            findings = report.findings
            finished = true
            request = nil
        } catch {
            // Leaving the view or pressing Cancel stops the current scan.
        }
    }
}
