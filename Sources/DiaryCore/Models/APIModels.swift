import Foundation

/// Decodes values that Phalcon/PHP backends occasionally emit as either `Int`, `Double`, or `String`.
public struct FlexibleInt: Codable, Hashable, Sendable {
    public let value: Int

    public init(_ value: Int) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let i = try? c.decode(Int.self) {
            value = i
        } else if let s = try? c.decode(String.self), let i = Int(s.trimmingCharacters(in: .whitespaces)) {
            value = i
        } else if let d = try? c.decode(Double.self) {
            value = Int(d)
        } else {
            throw DecodingError.typeMismatch(Int.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected Int or numeric String"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

/// Decodes values that backend APIs may return as `String`, `Int`, or `Double`.
public struct FlexibleString: Codable, Hashable, Sendable {
    public let value: String

    public init(_ value: String) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            value = s
        } else if let i = try? c.decode(Int.self) {
            value = String(i)
        } else if let d = try? c.decode(Double.self) {
            value = String(d)
        } else {
            throw DecodingError.typeMismatch(String.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected String or numeric scalar"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

/// Decodes values that backend APIs may return as `Bool`, `Int` (`0`/`1`), or `String` (`"true"`/`"1"`).
public struct FlexibleBool: Codable, Hashable, Sendable {
    public let value: Bool

    public init(_ value: Bool) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) {
            value = b
        } else if let i = try? c.decode(Int.self) {
            value = i != 0
        } else if let s = try? c.decode(String.self) {
            let low = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["1", "true", "t", "yes", "y"].contains(low) {
                value = true
            } else if ["0", "false", "f", "no", "n", ""].contains(low) {
                value = false
            } else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid boolean string: \(s)")
            }
        } else {
            throw DecodingError.typeMismatch(Bool.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected Bool, Int, or Bool String"))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

public struct MainResponse<T: Decodable & Sendable>: Decodable, Sendable {
    public let data: MainResponseData<T>
    public let validations: [JSONValidationMessage]?
    public let messages: [JSONValidationMessage]?
}

public struct JSONValidationMessage: Codable, Hashable, Sendable {
    public let message: String?
    public let field: String?
    public let type: String?

    public init(message: String? = nil, field: String? = nil, type: String? = nil) {
        self.message = message
        self.field = field
        self.type = type
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
            self.message = text
            self.field = nil
            self.type = nil
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.message = try c.decodeIfPresent(String.self, forKey: .message)
        self.field = try c.decodeIfPresent(String.self, forKey: .field)
        self.type = try c.decodeIfPresent(String.self, forKey: .type)
    }
}

public struct MainResponseData<T: Decodable & Sendable>: Decodable, Sendable {
    public let items: [T]
    public let before: Int?
    public let current: Int?
    public let last: Int?
    public let next: Int?
    public let totalPages: Int?
    public let totalItems: Int?

    enum CodingKeys: String, CodingKey {
        case items, before, current, last, next
        case totalPages = "total_pages"
        case totalItems = "total_items"
    }
}

public struct IdentityDTO: Codable, Hashable, Sendable {
    public let id: Int
    public let uid: String?
    public let guid: String?
    public let cid: String?

    public init(id: Int, uid: String? = nil, guid: String? = nil, cid: String? = nil) {
        self.id = id
        self.uid = uid
        self.guid = guid
        self.cid = cid
    }
}

// MARK: - Auth

public struct LoginRequestPayload: Encodable, Sendable {
    public let type: String
    public let login: String
    public let activationCode: String?
    public let password: String
    public let isEmpty: Bool

    enum CodingKeys: String, CodingKey {
        case type, login, password
        case activationCode = "activation_code"
        case isEmpty = "_isEmpty"
    }

    public init(login: String, password: String) {
        self.type = "email"
        self.login = login
        self.activationCode = nil
        self.password = password
        self.isEmpty = false
    }
}

public struct ESIAResponse: Decodable, Sendable {
    public let data: ESIAData?
}

public struct ESIAData: Decodable, Sendable {
    public let url: String?
}

// MARK: - Students & Educations

public struct ChildItemDTO: Codable, Hashable, Sendable {
    public let educations: [EducationDTO]
    public let firstname: String
    public let surname: String
    public let middlename: String?
    public let hashUid: String?

    enum CodingKeys: String, CodingKey {
        case educations, firstname, surname, middlename
        case hashUid = "hash_uid"
    }
}

public struct EducationDTO: Codable, Hashable, Sendable {
    public let educationId: Int
    public let groupId: Int?
    public let groupName: String?
    public let institutionId: Int?
    public let institutionName: String?
    public let jurisdictionId: Int?
    public let jurisdictionName: String?
    public let isActive: Bool?
    public let distanceEducation: Bool?

    enum CodingKeys: String, CodingKey {
        case educationId = "education_id"
        case groupId = "group_id"
        case groupName = "group_name"
        case institutionId = "institution_id"
        case institutionName = "institution_name"
        case jurisdictionId = "jurisdiction_id"
        case jurisdictionName = "jurisdiction_name"
        case isActive = "is_active"
        case distanceEducation = "distance_education"
    }
}

public struct StudentProfile: Codable, Hashable, Identifiable, Sendable {
    public let educationId: Int
    public let groupId: Int
    public let groupName: String
    public let institutionName: String
    public let firstName: String
    public let surname: String
    public let middleName: String
    public let regId: String

    public var id: Int { educationId }

    public var fullName: String {
        [surname, firstName, middleName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public var shortName: String {
        let f = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = surname.trimmingCharacters(in: .whitespacesAndNewlines)
        return f.isEmpty ? s : (s.isEmpty ? f : "\(f) \(s)")
    }

    public init(
        educationId: Int,
        groupId: Int,
        groupName: String,
        institutionName: String = "",
        firstName: String,
        surname: String,
        middleName: String = "",
        regId: String = ""
    ) {
        self.educationId = educationId
        self.groupId = groupId
        self.groupName = groupName
        self.institutionName = institutionName
        self.firstName = firstName
        self.surname = surname
        self.middleName = middleName
        self.regId = regId
    }
}

// MARK: - Periods & Subjects

public struct PeriodItemDTO: Codable, Hashable, Identifiable, Sendable {
    public let identity: IdentityDTO
    public let name: String
    public let dateFrom: String
    public let dateTo: String
    public let parent: Int?

    public var id: Int { identity.id }

    enum CodingKeys: String, CodingKey {
        case identity, name, parent
        case dateFrom = "date_from"
        case dateTo = "date_to"
    }

    public init(identity: IdentityDTO, name: String, dateFrom: String, dateTo: String, parent: Int? = nil) {
        self.identity = identity
        self.name = name
        self.dateFrom = dateFrom
        self.dateTo = dateTo
        self.parent = parent
    }

    public var isVacation: Bool {
        name.lowercased().contains("каникул")
    }

    public var startDay: CalendarDay? { CalendarDay.parse(dateFrom) }
    public var endDay: CalendarDay? { CalendarDay.parse(dateTo) }
}

public struct StudiedSubject: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let name: String

    public init(id: Int, name: String) {
        self.id = id
        self.name = name
    }
}

// MARK: - Schedule, Lessons & Homework

public struct TimetableItem: Codable, Hashable, Sendable {
    public let number: Int
    public let datetimeFrom: String?
    public let datetimeTo: String?
    public let subjectId: Int
    public let subjectName: String
    public let priority: Int
    public let overrideByPriority: Bool?
    public let description: String?
    public let isCancelled: Bool

    enum CodingKeys: String, CodingKey {
        case number, priority, description, cancelled
        case datetimeFrom = "datetime_from"
        case datetimeTo = "datetime_to"
        case subjectId = "subject_id"
        case subjectName = "subject_name"
        case overrideByPriority = "override_by_priority"
        case isCancelled = "is_cancelled"
        case isCanceled = "is_canceled"
    }

    public init(
        number: Int,
        datetimeFrom: String?,
        datetimeTo: String?,
        subjectId: Int,
        subjectName: String,
        priority: Int = 0,
        overrideByPriority: Bool? = nil,
        description: String? = nil,
        isCancelled: Bool = false
    ) {
        self.number = number
        self.datetimeFrom = datetimeFrom
        self.datetimeTo = datetimeTo
        self.subjectId = subjectId
        self.subjectName = subjectName
        self.priority = priority
        self.overrideByPriority = overrideByPriority
        self.description = description
        self.isCancelled = isCancelled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.number = (try? c.decodeIfPresent(FlexibleInt.self, forKey: .number)?.value) ?? 0
        self.datetimeFrom = try c.decodeIfPresent(String.self, forKey: .datetimeFrom)
        self.datetimeTo = try c.decodeIfPresent(String.self, forKey: .datetimeTo)
        self.subjectId = (try? c.decodeIfPresent(FlexibleInt.self, forKey: .subjectId)?.value) ?? 0
        self.subjectName = (try? c.decodeIfPresent(String.self, forKey: .subjectName)) ?? ""
        self.priority = (try? c.decodeIfPresent(FlexibleInt.self, forKey: .priority)?.value) ?? 0
        self.overrideByPriority = try c.decodeIfPresent(Bool.self, forKey: .overrideByPriority)
        self.description = try c.decodeIfPresent(String.self, forKey: .description)
        let c1 = try? c.decodeIfPresent(FlexibleBool.self, forKey: .isCancelled)?.value
        let c2 = try? c.decodeIfPresent(FlexibleBool.self, forKey: .isCanceled)?.value
        let c3 = try? c.decodeIfPresent(FlexibleBool.self, forKey: .cancelled)?.value
        self.isCancelled = c1 ?? c2 ?? c3 ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(number, forKey: .number)
        try c.encodeIfPresent(datetimeFrom, forKey: .datetimeFrom)
        try c.encodeIfPresent(datetimeTo, forKey: .datetimeTo)
        try c.encode(subjectId, forKey: .subjectId)
        try c.encode(subjectName, forKey: .subjectName)
        try c.encode(priority, forKey: .priority)
        try c.encodeIfPresent(overrideByPriority, forKey: .overrideByPriority)
        try c.encodeIfPresent(description, forKey: .description)
        if isCancelled {
            try c.encode(true, forKey: .isCancelled)
        }
    }
}

public struct LessonEstimateDTO: Codable, Hashable, Sendable {
    public let estimateComment: String?
    public let estimateTypeCode: String?
    public let estimateTypeName: String?
    public let estimateValueCode: String?
    public let estimateValueName: String?

    enum CodingKeys: String, CodingKey {
        case estimateComment = "estimate_comment"
        case estimateTypeCode = "estimate_type_code"
        case estimateTypeName = "estimate_type_name"
        case estimateValueCode = "estimate_value_code"
        case estimateValueName = "estimate_value_name"
    }

    public init(
        estimateComment: String? = nil,
        estimateTypeCode: String? = nil,
        estimateTypeName: String? = nil,
        estimateValueCode: String? = nil,
        estimateValueName: String? = nil
    ) {
        self.estimateComment = estimateComment
        self.estimateTypeCode = estimateTypeCode
        self.estimateTypeName = estimateTypeName
        self.estimateValueCode = estimateValueCode
        self.estimateValueName = estimateValueName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.estimateComment = try c.decodeIfPresent(String.self, forKey: .estimateComment)
        self.estimateTypeCode = try c.decodeIfPresent(FlexibleString.self, forKey: .estimateTypeCode)?.value
        self.estimateTypeName = try c.decodeIfPresent(String.self, forKey: .estimateTypeName)
        self.estimateValueCode = try c.decodeIfPresent(FlexibleString.self, forKey: .estimateValueCode)?.value
        self.estimateValueName = try c.decodeIfPresent(FlexibleString.self, forKey: .estimateValueName)?.value
    }

    /// Clean label preferring human value (`"5"`) over raw composite codes (`"5/5"`).
    public var displayText: String {
        let name = estimateValueName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        let code = estimateValueCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let slash = code.firstIndex(of: "/") {
            return String(code[..<slash]).trimmingCharacters(in: .whitespaces)
        }
        return code
    }
}

public struct AttachmentFileDTO: Codable, Hashable, Identifiable, Sendable {
    public let fileName: String?
    public let fileType: String?
    public let uuid: String?

    public var id: String { uuid ?? [displayName, fileType ?? ""].joined(separator: "|") }

    public var displayName: String {
        let trimmed = fileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Вложение" : trimmed
    }

    enum CodingKeys: String, CodingKey {
        case fileName = "file_name"
        case fileType = "file_type"
        case uuid
    }

    public init(fileName: String?, fileType: String? = nil, uuid: String?) {
        self.fileName = fileName
        self.fileType = fileType
        self.uuid = uuid
    }
}

public struct HomeworkTaskDTO: Codable, Hashable, Sendable {
    public let files: [AttachmentFileDTO]?
    public let taskCode: Int?
    public let taskKindCode: String?
    public let taskKindName: String?
    public let taskName: String?

    enum CodingKeys: String, CodingKey {
        case files
        case taskCode = "task_code"
        case taskKindCode = "task_kind_code"
        case taskKindName = "task_kind_name"
        case taskName = "task_name"
    }

    public init(
        files: [AttachmentFileDTO]? = nil,
        taskCode: Int? = nil,
        taskKindCode: String? = nil,
        taskKindName: String? = nil,
        taskName: String? = nil
    ) {
        self.files = files
        self.taskCode = taskCode
        self.taskKindCode = taskKindCode
        self.taskKindName = taskKindName
        self.taskName = taskName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.files = try c.decodeIfPresent([AttachmentFileDTO].self, forKey: .files)
        self.taskCode = try? c.decodeIfPresent(FlexibleInt.self, forKey: .taskCode)?.value
        self.taskKindCode = try c.decodeIfPresent(FlexibleString.self, forKey: .taskKindCode)?.value
        self.taskKindName = try c.decodeIfPresent(String.self, forKey: .taskKindName)
        self.taskName = try c.decodeIfPresent(String.self, forKey: .taskName)
    }
}

public struct HomeworkLessonDTO: Codable, Hashable, Sendable {
    public let identity: IdentityDTO?
    public let number: Int?
    public let datetimeFrom: String?
    public let datetimeTo: String?
    public let subjectId: Int?
    public let subjectName: String?
    public let contentName: String?
    public let contentDescription: String?
    public let contentAdditionalMaterial: String?
    public let estimates: [LessonEstimateDTO]?
    public let tasks: [HomeworkTaskDTO]?
    public let isCancelled: Bool

    enum CodingKeys: String, CodingKey {
        case identity, number, estimates, tasks, cancelled
        case datetimeFrom = "datetime_from"
        case datetimeTo = "datetime_to"
        case subjectId = "subject_id"
        case subjectName = "subject_name"
        case contentName = "content_name"
        case contentDescription = "content_description"
        case contentAdditionalMaterial = "content_additional_material"
        case isCancelled = "is_cancelled"
        case isCanceled = "is_canceled"
    }

    public init(
        identity: IdentityDTO? = nil,
        number: Int? = nil,
        datetimeFrom: String? = nil,
        datetimeTo: String? = nil,
        subjectId: Int? = nil,
        subjectName: String? = nil,
        contentName: String? = nil,
        contentDescription: String? = nil,
        contentAdditionalMaterial: String? = nil,
        estimates: [LessonEstimateDTO]? = nil,
        tasks: [HomeworkTaskDTO]? = nil,
        isCancelled: Bool = false
    ) {
        self.identity = identity
        self.number = number
        self.datetimeFrom = datetimeFrom
        self.datetimeTo = datetimeTo
        self.subjectId = subjectId
        self.subjectName = subjectName
        self.contentName = contentName
        self.contentDescription = contentDescription
        self.contentAdditionalMaterial = contentAdditionalMaterial
        self.estimates = estimates
        self.tasks = tasks
        self.isCancelled = isCancelled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.identity = try? c.decodeIfPresent(IdentityDTO.self, forKey: .identity)
        self.number = try? c.decodeIfPresent(FlexibleInt.self, forKey: .number)?.value
        self.datetimeFrom = try c.decodeIfPresent(String.self, forKey: .datetimeFrom)
        self.datetimeTo = try c.decodeIfPresent(String.self, forKey: .datetimeTo)
        self.subjectId = try? c.decodeIfPresent(FlexibleInt.self, forKey: .subjectId)?.value
        self.subjectName = try c.decodeIfPresent(String.self, forKey: .subjectName)
        self.contentName = try c.decodeIfPresent(String.self, forKey: .contentName)
        self.contentDescription = try c.decodeIfPresent(String.self, forKey: .contentDescription)
        self.contentAdditionalMaterial = try c.decodeIfPresent(String.self, forKey: .contentAdditionalMaterial)
        self.estimates = try c.decodeIfPresent([LessonEstimateDTO].self, forKey: .estimates)
        self.tasks = try c.decodeIfPresent([HomeworkTaskDTO].self, forKey: .tasks)
        let c1 = try? c.decodeIfPresent(FlexibleBool.self, forKey: .isCancelled)?.value
        let c2 = try? c.decodeIfPresent(FlexibleBool.self, forKey: .isCanceled)?.value
        let c3 = try? c.decodeIfPresent(FlexibleBool.self, forKey: .cancelled)?.value
        self.isCancelled = c1 ?? c2 ?? c3 ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(identity, forKey: .identity)
        try c.encodeIfPresent(number, forKey: .number)
        try c.encodeIfPresent(datetimeFrom, forKey: .datetimeFrom)
        try c.encodeIfPresent(datetimeTo, forKey: .datetimeTo)
        try c.encodeIfPresent(subjectId, forKey: .subjectId)
        try c.encodeIfPresent(subjectName, forKey: .subjectName)
        try c.encodeIfPresent(contentName, forKey: .contentName)
        try c.encodeIfPresent(contentDescription, forKey: .contentDescription)
        try c.encodeIfPresent(contentAdditionalMaterial, forKey: .contentAdditionalMaterial)
        try c.encodeIfPresent(estimates, forKey: .estimates)
        try c.encodeIfPresent(tasks, forKey: .tasks)
        if isCancelled {
            try c.encode(true, forKey: .isCancelled)
        }
    }
}

// MARK: - Marks & Final Grades

public struct MarkItemDTO: Codable, Hashable, Identifiable, Sendable {
    public let id: Int
    public let educationId: Int?
    public let lessonId: Int?
    public let subjectId: Int?
    public let subjectName: String
    public let date: String
    public let estimateValueCode: String?
    public let estimateValueName: String?
    public let estimateTypeCode: String?
    public let estimateTypeName: String?
    public let estimateComment: String?

    enum CodingKeys: String, CodingKey {
        case id, date
        case educationId = "education_id"
        case lessonId = "lesson_id"
        case subjectId = "subject_id"
        case subjectName = "subject_name"
        case estimateValueCode = "estimate_value_code"
        case estimateValueName = "estimate_value_name"
        case estimateTypeCode = "estimate_type_code"
        case estimateTypeName = "estimate_type_name"
        case estimateComment = "estimate_comment"
    }

    public init(
        id: Int,
        educationId: Int? = nil,
        lessonId: Int? = nil,
        subjectId: Int? = nil,
        subjectName: String,
        date: String,
        estimateValueCode: String? = nil,
        estimateValueName: String? = nil,
        estimateTypeCode: String? = nil,
        estimateTypeName: String? = nil,
        estimateComment: String? = nil
    ) {
        self.id = id
        self.educationId = educationId
        self.lessonId = lessonId
        self.subjectId = subjectId
        self.subjectName = subjectName
        self.date = date
        self.estimateValueCode = estimateValueCode
        self.estimateValueName = estimateValueName
        self.estimateTypeCode = estimateTypeCode
        self.estimateTypeName = estimateTypeName
        self.estimateComment = estimateComment
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(FlexibleInt.self, forKey: .id).value) ?? 0
        self.educationId = try? c.decodeIfPresent(FlexibleInt.self, forKey: .educationId)?.value
        self.lessonId = try? c.decodeIfPresent(FlexibleInt.self, forKey: .lessonId)?.value
        self.subjectId = try? c.decodeIfPresent(FlexibleInt.self, forKey: .subjectId)?.value
        self.subjectName = (try? c.decodeIfPresent(String.self, forKey: .subjectName)) ?? ""
        self.date = (try? c.decodeIfPresent(String.self, forKey: .date)) ?? ""
        self.estimateValueCode = try c.decodeIfPresent(FlexibleString.self, forKey: .estimateValueCode)?.value
        self.estimateValueName = try c.decodeIfPresent(FlexibleString.self, forKey: .estimateValueName)?.value
        self.estimateTypeCode = try c.decodeIfPresent(FlexibleString.self, forKey: .estimateTypeCode)?.value
        self.estimateTypeName = try c.decodeIfPresent(String.self, forKey: .estimateTypeName)
        self.estimateComment = try c.decodeIfPresent(String.self, forKey: .estimateComment)
    }

    public var numericValue: Int? {
        for candidate in [estimateValueCode, estimateValueName] {
            guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                continue
            }
            if let parsed = Int(raw), (1...5).contains(parsed) {
                return parsed
            }
            if let slashIdx = raw.firstIndex(of: "/"),
               let parsed = Int(raw[..<slashIdx].trimmingCharacters(in: .whitespaces)),
               (1...5).contains(parsed) {
                return parsed
            }
            if raw.count == 2,
               let first = raw.first,
               let second = raw.last,
               second == "+" || second == "-",
               let parsed = Int(String(first)),
               (1...5).contains(parsed) {
                return parsed
            }
        }
        return nil
    }

    public var day: CalendarDay? { DiaryDates.schoolDay(date) }

    /// Detects quarter, semester, annual, exam, or final summary marks so they do not skew running period averages.
    /// Regular weighted assignments such as "Итоговая контрольная работа" or "Четвертной диктант" are preserved.
    public var isPeriodSummaryGrade: Bool {
        let parsedCode = estimateTypeCode
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap(Int.init)
        if let num = parsedCode, (3002...3013).contains(num) {
            return true
        }
        let low = (estimateTypeName ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")

        let workMarkers = [
            "контрольн", "работ", "диктант", "сочинен", "изложен",
            "практическ", "лабораторн", "проверочн", "самостоятельн", "срезов",
            "аудирован", "тетрад", "чтение", "урок", "домашн"
        ]
        let words = low.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let hasWordBoundedWork = words.contains { word in
            word.hasPrefix("тест") || word.hasPrefix("зачет")
        }
        if !low.isEmpty && (hasWordBoundedWork || workMarkers.contains(where: { low.contains($0) })) {
            return false
        }

        if let num = parsedCode, (23...35).contains(num) {
            return true
        }
        guard !low.isEmpty else { return false }

        if low == "год" || low == "итог" || low == "за год" || low.hasPrefix("итог ") || low.contains("за год") {
            return true
        }
        let summaryMarkers = ["четв", "полуг", "годов", "итогов", "триместр", "экзамен", "аттестац"]
        return summaryMarkers.contains { low.contains($0) }
    }
}

// MARK: - Turnstile / Gateway

public struct GatewayItemDTO: Codable, Hashable, Identifiable, Sendable {
    public let datetime: String
    public let direction: String

    public var id: String { "\(datetime)|\(direction)" }

    public init(datetime: String, direction: String) {
        self.datetime = datetime
        self.direction = direction
    }
}

// MARK: - Food / Netrika FPS

public struct FoodAccountDTO: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let accountTypeId: String
    public let accountTypeName: String
    public let customerName: String
    public let balanceText: String

    public var numericBalance: Decimal? {
        let normalized = balanceText
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard normalized.range(of: #"^-?[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }

    public var displayTitle: String {
        let trimmed = accountTypeName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Кошелёк \(id)" : trimmed
    }

    enum CodingKeys: String, CodingKey {
        case id
        case accountIdSnake = "account_id"
        case accountIdCamel = "accountId"
        case accountTypeId = "accounttypeid"
        case accountTypeName = "accounttypename"
        case customerName = "customer_name"
        case sum
        case balance
    }

    public init(id: String, accountTypeId: String, accountTypeName: String, customerName: String, balanceText: String) {
        self.id = id
        self.accountTypeId = accountTypeId
        self.accountTypeName = accountTypeName
        self.customerName = customerName
        self.balanceText = balanceText
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primaryId = try? c.decodeIfPresent(FlexibleString.self, forKey: .id)?.value
        let snakeId = try? c.decodeIfPresent(FlexibleString.self, forKey: .accountIdSnake)?.value
        let camelId = try? c.decodeIfPresent(FlexibleString.self, forKey: .accountIdCamel)?.value
        self.id = [primaryId, snakeId, camelId].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? ""
        self.accountTypeId = (try? c.decodeIfPresent(FlexibleString.self, forKey: .accountTypeId)?.value) ?? ""
        self.accountTypeName = (try? c.decodeIfPresent(String.self, forKey: .accountTypeName)) ?? ""
        self.customerName = (try? c.decodeIfPresent(String.self, forKey: .customerName)) ?? ""
        let rawSum = try? c.decodeIfPresent(FlexibleString.self, forKey: .sum)?.value
        let rawBal = try? c.decodeIfPresent(FlexibleString.self, forKey: .balance)?.value
        self.balanceText = (rawSum?.isEmpty == false ? rawSum : rawBal) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(accountTypeId, forKey: .accountTypeId)
        try c.encode(accountTypeName, forKey: .accountTypeName)
        try c.encode(customerName, forKey: .customerName)
        try c.encode(balanceText, forKey: .sum)
    }
}

public struct FoodSaleDTO: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let accountName: String
    public let accountType: String
    public let dateCreation: String
    public let productName: String
    public let quantity: String
    public let sum: String
    public let discount: String
    public let removed: String

    enum CodingKeys: String, CodingKey {
        case id, quantity, sum, discount, removed
        case accountName = "account_name"
        case accountType = "account_type"
        case dateCreation = "date_creation"
        case productName = "productname"
    }

    public init(
        id: String,
        accountName: String,
        accountType: String,
        dateCreation: String,
        productName: String,
        quantity: String,
        sum: String,
        discount: String = "0",
        removed: String = "0"
    ) {
        self.id = id
        self.accountName = accountName
        self.accountType = accountType
        self.dateCreation = dateCreation
        self.productName = productName
        self.quantity = quantity
        self.sum = sum
        self.discount = discount
        self.removed = removed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawId = (try? c.decodeIfPresent(FlexibleString.self, forKey: .id)?.value) ?? UUID().uuidString
        self.id = rawId
        self.accountName = (try? c.decodeIfPresent(String.self, forKey: .accountName)) ?? ""
        self.accountType = (try? c.decodeIfPresent(FlexibleString.self, forKey: .accountType)?.value) ?? ""
        self.dateCreation = (try? c.decodeIfPresent(String.self, forKey: .dateCreation)) ?? ""
        self.productName = (try? c.decodeIfPresent(String.self, forKey: .productName)) ?? "Покупка"
        self.quantity = (try? c.decodeIfPresent(FlexibleString.self, forKey: .quantity)?.value) ?? "1"
        self.sum = (try? c.decodeIfPresent(FlexibleString.self, forKey: .sum)?.value) ?? "0"
        self.discount = (try? c.decodeIfPresent(FlexibleString.self, forKey: .discount)?.value) ?? "0"
        self.removed = (try? c.decodeIfPresent(FlexibleString.self, forKey: .removed)?.value) ?? "0"
    }
}

public struct FoodAccountsEnvelope: Decodable, Sendable {
    public let accounts: [FoodAccountDTO]?
    public let errorCode: FlexibleString?
    public let errorMessage: String?
    public let data: NestedFoodData?

    public struct NestedFoodData: Decodable, Sendable {
        public let accounts: [FoodAccountDTO]?
        public let errorCode: FlexibleString?
        public let errorMessage: String?
    }

    public var resolvedAccounts: [FoodAccountDTO] {
        accounts ?? data?.accounts ?? []
    }
}

public struct FoodSalesEnvelope: Decodable, Sendable {
    public let sales: [FoodSaleDTO]?
    public let errorCode: FlexibleString?
    public let errorMessage: String?
    public let data: NestedSalesData?

    public struct NestedSalesData: Decodable, Sendable {
        public let sales: [FoodSaleDTO]?
        public let errorCode: FlexibleString?
        public let errorMessage: String?
    }

    public var resolvedSales: [FoodSaleDTO] {
        sales ?? data?.sales ?? []
    }
}
