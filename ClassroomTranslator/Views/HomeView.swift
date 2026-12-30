import SwiftUI

struct HomeView: View {
    @Environment(HistoryStore.self) private var historyStore
    #if os(iOS)
    @State private var settings = false
    @State private var translation = TranslationManager()
    #endif
    @State private var showNewCourse = false
    @State private var quick = false
    @State private var history = false
    @State private var selectedCourse: Course?
    @State private var navigateToCourse = false
    @State private var courseToDelete: Course?
    @State private var showDeleteConfirm = false

    private var suggested: Course? {
        let now = Date()
        return historyStore.courses.filter { $0.distanceToClass(at: now) <= 5400 }
            .min { $0.distanceToClass(at: now) < $1.distanceToClass(at: now) }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Button { quick = true } label: { Label("立即录音", systemImage: "mic.fill") }
                        .buttonStyle(.borderedProminent)
                        .disabled(historyStore.activeID != nil)
                    if let course = suggested {
                        NavigationLink("当前课程 · " + course.name) { RecordingView(course: course) }
                    }
                    Spacer()
                    Button { history = true } label: { Label("历史与回收站", systemImage: "clock") }
                }.padding()
                if let issue = historyStore.issue {
                    HStack {
                        Text(issue).foregroundStyle(.red)
                        Button("重试保存") { historyStore.save(refresh: true) }
                    }.padding(.horizontal)
                }
                if let last = historyStore.records.first(where: { $0.unfinished }) ?? historyStore.records.first, historyStore.activeID == nil {
                    NavigationLink {
                        RecordingView(course: last.course, existing: last)
                    } label: {
                        Label((last.unfinished ? "恢复未结束的录音 · " : "继续上次录音 · ") + last.title, systemImage: "arrow.clockwise")
                    }.disabled(last.damaged).padding(.horizontal)
                }
                if historyStore.courses.isEmpty { emptyState }
                else { courseList }
            }
            .navigationTitle("My Courses")
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .topBarLeading) {
                    Button { settings = true } label: { Label("设置", systemImage: "gear") }
                }
                #endif
                ToolbarItem(placement: .primaryAction) {
                    Button { showNewCourse = true } label: { Image(systemName: "plus") }
                }
            }
            #if os(iOS)
            .sheet(isPresented: $settings) {
                SettingsView(translationManager: translation)
                    .modifier(TranslationSessionCompat(manager: translation))
            }
            #endif
            .sheet(isPresented: $history) { HistoryView() }
            .sheet(isPresented: $showNewCourse) {
                NewCourseView(onCreate: { course in
                    showNewCourse = false
                    selectedCourse = course
                    navigateToCourse = true
                })
            }
            .navigationDestination(isPresented: $quick) { RecordingView(course: nil, immediate: true) }
            .navigationDestination(isPresented: $navigateToCourse) {
                if let course = selectedCourse { CourseDetailView(course: course) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "book.closed")
                .font(.system(size: 60))
                .foregroundColor(.secondary)
            Text("No Courses Yet")
                .font(.title2)
                .foregroundColor(.secondary)
            Text("Tap + to create your first course")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Button(action: { showNewCourse = true }) {
                Label("New Course", systemImage: "plus.circle.fill")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var courseList: some View {
        List {
            ForEach(historyStore.courses) { course in
                Button(action: {
                    selectedCourse = course
                    navigateToCourse = true
                }) {
                    courseRow(course)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(role: .destructive, action: {
                        courseToDelete = course
                        showDeleteConfirm = true
                    }) {
                        Label("Delete Course", systemImage: "trash")
                    }
                }
            }
            .onDelete { offsets in
                if let first = offsets.first {
                    courseToDelete = historyStore.courses[first]
                    showDeleteConfirm = true
                }
            }
        }
        .listStyle(.inset)
        .confirmationDialog(
            "Delete Course",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("只删除课程，保留课堂记录") {
                if let course = courseToDelete { historyStore.deleteCourse(course, keepRecords: true) }
            }
            Button("课程与录音一起移入回收站", role: .destructive) {
                if let course = courseToDelete {
                    historyStore.deleteCourse(course)
                    courseToDelete = nil
                }
            }
            Button("Cancel", role: .cancel) { courseToDelete = nil }
        } message: {
            Text("可以在历史记录的回收站中恢复。")
        }
    }

    private func courseRow(_ course: Course) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "book.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(course.name)
                        .font(.title3).bold()
                    Text(course.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 16) {
                Label(course.scheduleDescription, systemImage: "calendar")
                Label(course.accentName, systemImage: "waveform")
                Label("\(historyStore.recordsForCourse(course).count) 次录音",
                      systemImage: "mic.fill")
            }
            .font(.subheadline)
            .foregroundColor(.secondary)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
    }

}
