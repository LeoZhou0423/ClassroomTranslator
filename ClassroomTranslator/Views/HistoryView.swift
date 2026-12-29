import SwiftUI

extension TranscriptRecord {
    func matches(_ query: String) -> Bool {
        query.isEmpty || title.localizedCaseInsensitiveContains(query) ||
        (course?.name.localizedCaseInsensitiveContains(query) == true) ||
        segments.contains { $0.matches(query) }
    }
}

extension TranscriptSegment {
    func matches(_ query: String) -> Bool {
        query.isEmpty || original.localizedCaseInsensitiveContains(query)
            || translated.localizedCaseInsensitiveContains(query)
            || note?.localizedCaseInsensitiveContains(query) == true
    }
}

struct RecordLabel: View {
    let record: TranscriptRecord
    var body: some View {
        VStack(alignment: .leading) {
            Text(record.title).font(.headline)
            HStack {
                Text(record.date.formatted())
                Text(Duration.seconds(record.duration).formatted(.time(pattern: .hourMinuteSecond)))
                if record.unfinished { Text("未结束").foregroundStyle(.orange) }
                if record.damaged { Text("内容损坏 · 已保留原件").foregroundStyle(.red) }
            }.font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 4)
    }
}

struct HistoryView: View {
    @Environment(HistoryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var trash = false
    @State private var selected: TranscriptRecord?
    @State private var confirm = false
    @State private var limit = 50

    private var matches: [TranscriptRecord] {
        store.allRecords.filter { ($0.trashedAt != nil) == trash && $0.matches(search) }
    }

    var body: some View {
        NavigationStack {
            VStack {
                HStack {
                    Picker("范围", selection: $trash) {
                        Text("课堂记录").tag(false)
                        Text("最近删除").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
                    TextField("搜索课程、全文和笔记", text: $search)
                    Button("Done") { dismiss() }
                }.padding()
                if let issue = store.issue { Text(issue).foregroundStyle(.red) }
                List {
                    if trash {
                        ForEach(store.allCourses.filter { $0.trashedAt != nil }) { course in
                            HStack {
                                Text(course.name)
                                Spacer()
                                Button("恢复课程") { store.restore(course) }
                            }
                        }
                    }
                    ForEach(matches.prefix(limit)) { record in
                        HStack {
                            if trash {
                                RecordLabel(record: record)
                                Spacer()
                                Button("恢复") { store.restore(record) }
                            } else {
                                NavigationLink { SessionDetailView(record: record, initialSearch: search) } label: {
                                    RecordLabel(record: record)
                                }
                                Button("导出") { ExportManager.exportSingle(record: record) }.disabled(record.damaged)
                            }
                            Button(role: .destructive) { selected = record; confirm = true } label: {
                                Image(systemName: "trash")
                            }.disabled(store.activeID == record.id)
                        }
                    }
                    if matches.count > limit { Button("加载更多") { limit += 50 } }
                }
            }
            .confirmationDialog(trash ? "永久删除记录及本机音频？" : "将此课堂移入最近删除？", isPresented: $confirm, titleVisibility: .visible) {
                Button(trash ? "永久删除" : "移入最近删除", role: .destructive) {
                    guard let selected else { return }
                    if trash { store.purge(selected) } else { store.deleteRecord(selected) }
                }
                Button("取消", role: .cancel) {}
            }
        }.frame(minWidth: 580, minHeight: 420)
    }
}
