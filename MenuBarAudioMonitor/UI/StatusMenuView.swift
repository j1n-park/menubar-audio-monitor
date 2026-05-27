import CoreAudio
import SwiftUI

struct StatusMenuView: View {
    @ObservedObject var appState: AppState

    private enum Metrics {
        static let labelWidth: CGFloat = 68
        static let controlWidth: CGFloat = 236
        static let columnSpacing: CGFloat = 14
        static let contentWidth: CGFloat = labelWidth + columnSpacing + controlWidth
        static let rowSpacing: CGFloat = 8
        static let horizontalPadding: CGFloat = 20
        static let verticalPadding: CGFloat = 16
        static let rowHeight: CGFloat = 24
        static let quitWidth: CGFloat = 44
        static let controlInnerSpacing: CGFloat = 8
        static let actionWidth: CGFloat = quitWidth
        static let mainControlWidth: CGFloat = controlWidth - controlInnerSpacing - actionWidth
        static let mascotSize: CGFloat = 54
        static let mascotInsetLeading: CGFloat = 0
        static let mascotInsetBottom: CGFloat = -24
    }

    private let gainValues: [Double] = [
        0.1, 0.2, 0.3, 0.4, 0.5,
        0.6, 0.7, 0.8, 0.9, 1,
        2, 3, 4, 5, 6, 7, 8, 9, 10,
        20, 30, 40, 50
    ]

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: Metrics.rowSpacing) {
                formRow("Input") {
                    devicePicker(
                        label: "Input",
                        selection: Binding(
                            get: { appState.selectedInputDeviceID },
                            set: { appState.setInputDevice($0) }
                        ),
                        devices: appState.availableInputs
                    )
                }

                formRow("Output") {
                    devicePicker(
                        label: "Output",
                        selection: Binding(
                            get: { appState.selectedOutputDeviceID },
                            set: { appState.setOutputDevice($0) }
                        ),
                        devices: appState.availableOutputs
                    )
                }

                formRow("Boost") {
                    boostSlider
                }

                formRow("") {
                    forwardingControl
                }
            }
            .frame(width: Metrics.contentWidth, alignment: .leading)

            Image("CornerMascot")
                .resizable()
                .scaledToFit()
                .frame(width: Metrics.mascotSize, height: Metrics.mascotSize)
                .padding(.leading, Metrics.mascotInsetLeading)
                .padding(.bottom, Metrics.mascotInsetBottom)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(width: Metrics.contentWidth, alignment: .leading)
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.top, Metrics.verticalPadding)
        .padding(.bottom, Metrics.verticalPadding)
        .fixedSize()
        .controlSize(.small)
    }

    private func formRow<Content: View>(
        _ label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .center, spacing: Metrics.columnSpacing) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: Metrics.labelWidth, height: Metrics.rowHeight, alignment: .leading)

            content()
                .frame(width: Metrics.controlWidth, height: Metrics.rowHeight, alignment: .leading)
        }
        .frame(width: Metrics.contentWidth, height: Metrics.rowHeight, alignment: .leading)
    }

    private var boostSlider: some View {
        HStack(spacing: Metrics.controlInnerSpacing) {
            Slider(
                value: Binding(
                    get: { Double(indexForGainValue(appState.monitorGain)) },
                    set: { newIndex in
                        let index = max(0, min(Int(round(newIndex)), gainValues.count - 1))
                        appState.setMonitorGain(Float(gainValues[index]))
                    }
                ),
                in: 0...Double(gainValues.count - 1),
                step: 1
            )

            forwardingToggle
                .frame(width: Metrics.actionWidth, alignment: .trailing)
        }
        .frame(width: Metrics.controlWidth, alignment: .leading)
    }

    private var forwardingControl: some View {
        HStack(spacing: Metrics.controlInnerSpacing) {
            Text(statusText)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: Metrics.mainControlWidth, alignment: .leading)

            QuitButton()
                .frame(width: Metrics.actionWidth, height: Metrics.rowHeight)
        }
        .frame(width: Metrics.controlWidth, alignment: .leading)
    }

    private var forwardingToggle: some View {
        Toggle("", isOn: Binding(
            get: { appState.isMonitoring },
            set: { shouldMonitor in
                if shouldMonitor {
                    appState.startMonitoring()
                } else {
                    appState.stopMonitoring()
                }
            }
        ))
        .labelsHidden()
        .toggleStyle(.switch)
    }

    private func devicePicker(
        label: String,
        selection: Binding<AudioObjectID?>,
        devices: [AudioDeviceInfo]
    ) -> some View {
        DevicePopUpButton(selection: selection, devices: devices)
            .accessibilityLabel(label)
            .frame(width: Metrics.controlWidth, height: Metrics.rowHeight)
    }

    private var statusText: String {
        if appState.isMonitoring {
            return "\(gainValueText) boosted, Latency: \(appState.latencyValueText)"
        }

        return "\(gainValueText) boosted, Off"
    }

    private var gainValueText: String {
        let value = gainValues[indexForGainValue(appState.monitorGain)]
        return value == floor(value) ? String(format: "%.0fx", value) : String(format: "%.1fx", value)
    }

    private func indexForGainValue(_ value: Float) -> Int {
        let doubleValue = Double(value)
        var bestIndex = 0
        var bestDistance = Double.greatestFiniteMagnitude

        for (index, gainValue) in gainValues.enumerated() {
            let distance = abs(gainValue - doubleValue)
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }

        return bestIndex
    }
}

private struct QuitButton: NSViewRepresentable {
    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "Quit", target: context.coordinator, action: #selector(Coordinator.quit))
        button.bezelStyle = .rounded
        button.controlSize = .small
        style(button)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        button.target = context.coordinator
        button.action = #selector(Coordinator.quit)
        style(button)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    private func style(_ button: NSButton) {
        button.bezelColor = nil
        button.contentTintColor = .systemRed
        button.attributedTitle = NSAttributedString(
            string: "Quit",
            attributes: [
                .foregroundColor: NSColor.systemRed,
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            ]
        )
    }

    final class Coordinator: NSObject {
        @objc func quit() {
            NSApp.terminate(nil)
        }
    }
}

private struct DevicePopUpButton: NSViewRepresentable {
    @Binding var selection: AudioObjectID?
    let devices: [AudioDeviceInfo]

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let popUpButton = NSPopUpButton(frame: .zero, pullsDown: false)
        popUpButton.controlSize = .small
        popUpButton.lineBreakMode = .byTruncatingTail
        popUpButton.target = context.coordinator
        popUpButton.action = #selector(Coordinator.selectionChanged(_:))
        return popUpButton
    }

    func updateNSView(_ popUpButton: NSPopUpButton, context: Context) {
        context.coordinator.selection = $selection
        let deviceIDs = devices.map(\.id)

        if context.coordinator.installedDeviceIDs != deviceIDs {
            context.coordinator.isUpdatingProgrammatically = true
            popUpButton.removeAllItems()
            popUpButton.addItem(withTitle: "System Default")
            popUpButton.item(at: 0)?.representedObject = nil

            for device in devices {
                popUpButton.addItem(withTitle: device.name)
                popUpButton.lastItem?.representedObject = NSNumber(value: device.id)
            }

            context.coordinator.installedDeviceIDs = deviceIDs
            context.coordinator.isUpdatingProgrammatically = false
        }

        context.coordinator.isUpdatingProgrammatically = true
        defer { context.coordinator.isUpdatingProgrammatically = false }

        updateMenuItemStates(in: popUpButton, selection: selection)

        if let selection,
           let item = popUpButton.itemArray.first(where: { item in
               guard let id = item.representedObject as? NSNumber else { return false }
               return id.uint32Value == selection
           }) {
            if popUpButton.selectedItem !== item {
                popUpButton.select(item)
            }
        } else if popUpButton.indexOfSelectedItem != 0 {
            popUpButton.selectItem(at: 0)
        }
    }

    private func updateMenuItemStates(in popUpButton: NSPopUpButton, selection: AudioObjectID?) {
        for (index, item) in popUpButton.itemArray.enumerated() {
            if index == 0 {
                item.state = selection == nil ? .on : .off
                continue
            }

            guard let id = item.representedObject as? NSNumber else {
                item.state = .off
                continue
            }

            item.state = id.uint32Value == selection ? .on : .off
        }
    }

    final class Coordinator: NSObject {
        var selection: Binding<AudioObjectID?>
        var installedDeviceIDs: [AudioObjectID] = []
        var isUpdatingProgrammatically = false

        init(selection: Binding<AudioObjectID?>) {
            self.selection = selection
        }

        @objc func selectionChanged(_ sender: NSPopUpButton) {
            guard !isUpdatingProgrammatically else { return }

            guard let selectedItem = sender.selectedItem,
                  let id = selectedItem.representedObject as? NSNumber else {
                for (index, item) in sender.itemArray.enumerated() {
                    item.state = index == 0 ? .on : .off
                }
                selection.wrappedValue = nil
                return
            }

            for item in sender.itemArray {
                guard let itemID = item.representedObject as? NSNumber else {
                    item.state = .off
                    continue
                }
                item.state = itemID.uint32Value == id.uint32Value ? .on : .off
            }
            selection.wrappedValue = AudioObjectID(id.uint32Value)
        }
    }
}
