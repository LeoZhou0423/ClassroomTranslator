import SwiftUI

struct NewCourseView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(HistoryStore.self) private var historyStore
    var onCreate: (Course) -> Void

    @State private var courseName = ""
    @State private var accentCode = UserDefaults.standard.string(forKey: "recognitionLanguage") ?? "auto"
    @State private var glossary = ""
    @State private var schedule = CourseSchedule.single
    @State private var selectedDate = Date()

    private let accents: [(name: String, code: String)] = [
        ("Auto (detect while recording)", "auto"),
        ("American", "en-US"),
        ("British", "en-GB"),
        ("Australian", "en-AU"),
        ("New Zealand", "en-NZ"),
        ("Irish", "en-IE"),
        ("South African", "en-ZA"),
        ("Canadian", "en-CA"),
        ("Indian", "en-IN"),
        ("Chinese", "zh-Hans"),
        ("Japanese", "ja-JP"),
        ("Korean", "ko-KR"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Text("New Course").font(.headline)
                Spacer()
                Button("Create") { createCourse() }
                    .disabled(courseName.trimmingCharacters(in: .whitespaces).isEmpty)
                    .buttonStyle(.borderedProminent)
            }
            .padding()

            Divider()

            Form {
                Section("Course Info") {
                    TextField("Course Name (e.g. MIT 6.034)", text: $courseName)

                    TextField("课程术语，用逗号分隔", text: $glossary)
                    Picker("Schedule Type", selection: $schedule) {
                        Text("Single").tag(CourseSchedule.single)
                        Text("Weekly").tag(CourseSchedule.weekly)
                        Text("Monthly").tag(CourseSchedule.monthly)
                    }
                    if schedule == CourseSchedule.monthly && Calendar.current.component(.day, from: selectedDate) > 28 {
                        Text("为适应短月份，每月重复日期将设为 28 日。").font(.caption)
                    }
                    DatePicker("Date & Time", selection: $selectedDate,
                               displayedComponents: [.date, .hourAndMinute])
                }

                Section("Professor's Accent") {
                    Text("Select the accent that best matches your professor")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Picker("Accent", selection: $accentCode) {
                        if !accents.contains(where: { $0.code == accentCode }) { Text(accentCode).tag(accentCode) }
                        ForEach(accents, id: \.code) { accent in
                            Text(LocalizedStringKey(accent.name)).tag(accent.code)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
            .formStyle(.grouped)
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 400)
        #endif
    }

    private func createCourse() {
        let name = courseName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let course = Course(name: name, accentCode: accentCode, createdAt: selectedDate)
        course.schedule(date: selectedDate, repeatType: schedule)
        course.glossary = glossary
        if historyStore.addCourse(course) { onCreate(course) }
    }
}
