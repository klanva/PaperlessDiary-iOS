import Foundation

#if canImport(ActivityKit)
import ActivityKit

public struct LessonLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
        public var subjectName: String
        public var lessonNumber: Int
        public var isBreak: Bool
        public var nextSubjectName: String?
        public var startTime: Date
        public var endTime: Date
        public var remainingHomeworkCount: Int

        public init(
            subjectName: String,
            lessonNumber: Int,
            isBreak: Bool,
            nextSubjectName: String?,
            startTime: Date,
            endTime: Date,
            remainingHomeworkCount: Int
        ) {
            self.subjectName = subjectName
            self.lessonNumber = lessonNumber
            self.isBreak = isBreak
            self.nextSubjectName = nextSubjectName
            self.startTime = startTime
            self.endTime = endTime
            self.remainingHomeworkCount = remainingHomeworkCount
        }
    }

    public var studentName: String
    public var dayTitle: String

    public init(studentName: String, dayTitle: String) {
        self.studentName = studentName
        self.dayTitle = dayTitle
    }
}
#endif
