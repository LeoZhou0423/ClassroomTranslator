import SwiftUI

struct CourseDetailView: View {
    @Environment(HistoryStore.self) private var store
    let course: Course
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    @State private var query = ""
    @State private var terms = ""

    var body: some View {
        let matches = store.recordsForCourse(course).filter { $0.matches(query) }
        VStack {
            HStack {
                VStack(alignment: .leading) {
                    Text(course.name).font(.title2.bold())
                    Text(course.scheduleDescription).font(.caption)
                    Text(course.preferredLocale ?? course.accentName).foregroundStyle(.secondary)
                }
                Spacer()
                NavigationLink { RecordingView(course: course) } label: {
                    Label("New Recording", systemImage: "mic.fill")
                }.buttonStyle(.borderedProminent)
            }.padding(.horizontal)
            HStack {
                TextField("课程术语，用逗号分隔", text: $terms)
                Button("保存术语") { course.glossary = terms; store.save() }
            }.padding(.horizontal)
            TextField("搜索原文、译文和笔记", text: $search).textFieldStyle(.roundedBorder).padding(.horizontal)
            if let issue = store.issue { Text(issue).foregroundStyle(.red) }
            List(matches) { record in
                NavigationLink {
                    SessionDetailView(record: record, initialSearch: query)
                } label: { RecordLabel(record: record) }
            }.overlay {
                if store.recordsForCourse(course).isEmpty { Text("No recordings yet").foregroundStyle(.secondary) }
            }
        }
        .task(id: search) {
            if !search.isEmpty {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        .toolbar {
            Button(query.isEmpty ? "导出全课" : "导出搜索结果") {
                ExportManager.exportBatch(records: matches)
            }.disabled(matches.isEmpty || query != search.trimmingCharacters(in: .whitespacesAndNewlines)
                || matches.contains(where: { $0.damaged }))
            Button(role: .destructive) { confirmingDelete = true } label: { Image(systemName: "trash") }
        }
        .confirmationDialog("Delete Course", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("只删除课程，保留课堂记录") {
                store.deleteCourse(course, keepRecords: true)
                if course.trashedAt != nil && store.issue == nil { dismiss() }
            }
            Button("课程与录音一起移入回收站", role: .destructive) {
                store.deleteCourse(course)
                if course.trashedAt != nil && store.issue == nil { dismiss() }
            }
            Button("取消", role: .cancel) {}
        }
        .onAppear { terms = course.glossary ?? "" }
        .padding(.top)
    }
}
