import SwiftUI

struct CourseDetailView: View {
    @Environment(HistoryStore.self) private var store
    let course: Course
    @State private var search = ""
    @State private var terms = ""

    var body: some View {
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
            List(store.recordsForCourse(course).filter { $0.matches(search) }) { record in
                NavigationLink {
                    SessionDetailView(record: record, initialSearch: search)
                } label: { RecordLabel(record: record) }
            }.overlay {
                if store.recordsForCourse(course).isEmpty { Text("No recordings yet").foregroundStyle(.secondary) }
            }
        }
        .onAppear { terms = course.glossary ?? "" }
        .padding(.top)
    }
}
