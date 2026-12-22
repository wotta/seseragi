import SeseragiKit
import SwiftUI

struct StudioView: View {
    @Environment(StudioModel.self) private var studio

    var body: some View {
        VStack(spacing: 0) {
            StudioHeader()
                .padding(16)
            RecordingsBanner()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(SoundscapeLayer.Group.allCases) { group in
                        LayerGroupView(group: group)
                    }
                }
                .padding(16)
            }
            Divider()
            StudioFooter()
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .frame(minWidth: 600, minHeight: 480)
    }
}

private struct StudioHeader: View {
    @Environment(StudioModel.self) private var studio

    var body: some View {
        @Bindable var studio = studio
        HStack(spacing: 10) {
            TextField("Name", text: $studio.title, prompt: Text(studio.soundscape.suggestedTitle))
                .textFieldStyle(.roundedBorder)
                .font(.title3)
            Menu {
                ForEach(SoundscapePreset.all) { preset in
                    Button(preset.name) { studio.apply(preset) }
                }
                Divider()
                Button("Start Empty", action: studio.clear)
            } label: {
                Label("Presets", systemImage: "square.grid.2x2")
            }
            .fixedSize()
            .help("Start from a ready-made mix")
            Button(action: studio.shuffle) {
                Image(systemName: "dice")
            }
            .help("New variation: the same mix, with every sound landing somewhere else")
        }
    }
}

/// Shown while the recordings download on first use, or when that failed.
private struct RecordingsBanner: View {
    @Environment(StudioModel.self) private var studio

    var body: some View {
        switch studio.recordings {
        case .ready:
            EmptyView()
        case .downloading(let received, let total):
            HStack(spacing: 10) {
                ProgressView(value: Double(received), total: Double(max(total, 1)))
                    .frame(width: 140)
                Text("Downloading the recordings (\(Self.bytes(received)) of \(Self.bytes(total))). Until then, every layer is synthesized.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        case .failed(let message):
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                Text("Couldn't download the recordings, so every layer is synthesized. \(message)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button("Try Again", action: studio.downloadRecordings)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

private struct LayerGroupView: View {
    let group: SoundscapeLayer.Group
    @Environment(StudioModel.self) private var studio

    var body: some View {
        @Bindable var studio = studio
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(group.rawValue)
                    .font(.headline)
                Spacer()
                if group.layers.contains(where: \.isTonal) {
                    Picker("Key", selection: $studio.soundscape.key) {
                        ForEach(Soundscape.keyNames.indices, id: \.self) { index in
                            Text(Soundscape.keyNames[index]).tag(index)
                        }
                    }
                    .fixedSize()
                    .controlSize(.small)
                    .help("Everything that plays notes is tuned to this key, here and in the other groups, so it fits together")
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 2)
            ForEach(group.layers) { layer in
                LayerRow(layer: layer, settings: $studio.soundscape[layer])
            }
        }
    }
}

private struct LayerRow: View {
    let layer: SoundscapeLayer
    @Binding var settings: LayerSettings

    var body: some View {
        HStack(spacing: 14) {
            Toggle(isOn: $settings.isOn) {
                Label {
                    Text(layer.title)
                } icon: {
                    Image(systemName: layer.symbolName)
                        .foregroundStyle(settings.isOn ? Color.accentColor : Color.secondary)
                        .frame(width: 20)
                }
            }
            .toggleStyle(.checkbox)
            .frame(width: 150, alignment: .leading)

            if settings.isOn {
                LayerSlider(title: "Volume", value: $settings.volume)
                LayerSlider(title: layer.densityLabel, value: $settings.density)
                LayerSlider(title: layer.toneLabel, value: $settings.tone)
            } else {
                Spacer()
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(settings.isOn ? Color.accentColor.opacity(0.08) : .clear, in: .rect(cornerRadius: 8))
        .animation(.easeOut(duration: 0.15), value: settings.isOn)
    }
}

private struct LayerSlider: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(title)
                Spacer(minLength: 0)
                Text(value, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .accessibilityHidden(true) // The slider reads out its own value.
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Slider(value: $value, in: 0...1) {
                Text(title)
            }
            .labelsHidden()
            .controlSize(.mini)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct StudioFooter: View {
    @Environment(StudioModel.self) private var studio

    var body: some View {
        HStack(spacing: 12) {
            Button(action: studio.togglePreview) {
                Label(studio.preview.isPlaying ? "Stop" : "Preview", systemImage: studio.preview.isPlaying ? "stop.fill" : "play.fill")
                    .frame(minWidth: 70)
            }
            .disabled(!studio.canAdd && !studio.preview.isPlaying)
            .help("Listen while you adjust")

            if studio.preview.isRendering {
                ProgressView()
                    .controlSize(.small)
            }

            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer(minLength: 0)

            Button("Add to Library", action: studio.addToLibrary)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!studio.canAdd || studio.isDownloading)
                .help("Render a 90-second loop of this mix and add it to your sounds (⌘↩)")
        }
    }

    private var status: String {
        if let added = studio.lastAdded {
            return "Added “\(added)” to your sounds."
        }
        if studio.isDownloading {
            return "Add to Library waits for the recordings."
        }
        if !studio.canAdd {
            return "Switch on a few layers, or pick a preset."
        }
        return studio.preview.isPlaying
            ? "Previewing a 30-second sketch. Saved sounds loop for 90 seconds."
            : "Real recordings, freshly arranged: no two mixes are the same."
    }
}
