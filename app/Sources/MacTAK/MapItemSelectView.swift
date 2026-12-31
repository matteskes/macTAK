// MapItemSelectView.swift — 5.5's map select panel (G4.5c3,
// map_item_select_tool_view): the title, Clear, Done, the selected items
// with a delete on each row, and close. The prompt sits with it. The panel
// stays over the map so a click still reaches the map.

import MacTAKComms
import SwiftUI

struct MapItemSelectPanel: View {
    @ObservedObject var tool: MapItemSelectTool

    var body: some View {
        if tool.running {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(tool.title).font(.headline).lineLimit(1)
                    Spacer()
                    Button("Clear") { tool.clear() }
                    Button("Done") { tool.done() }
                        .keyboardShortcut(.defaultAction)
                }
                if let prompt = tool.prompt {
                    Text(prompt).foregroundStyle(.secondary)
                }
                List {
                    ForEach(tool.chosen, id: \.uid) { item in
                        HStack {
                            Text(item.title).lineLimit(1)
                            Spacer()
                            Button {
                                tool.remove(item.uid)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove")
                        }
                    }
                }
                .frame(minHeight: 80, maxHeight: 220)
                HStack {
                    Button("Back") { closeOrBack() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Close") { tool.close() }
                }
            }
            .padding(12)
            .frame(width: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .padding(12)
        }
    }

    /// 5.5's Back: the last item goes, and an empty selection ends the tool.
    private func closeOrBack() {
        if !tool.removeLast() { tool.close() }
    }
}
