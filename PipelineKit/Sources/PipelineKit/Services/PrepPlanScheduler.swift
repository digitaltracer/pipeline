import Foundation

public struct PrepSchedulableStep: Sendable, Equatable {
    public let id: UUID
    public let hours: Double
    public let isCompleted: Bool

    public init(id: UUID, hours: Double, isCompleted: Bool = false) {
        self.id = id
        self.hours = hours
        self.isCompleted = isCompleted
    }
}

public struct PrepSchedulableRequirement: Sendable, Equatable {
    public let id: UUID
    public let importance: PrepRequirementImportance
    public let orderIndex: Int
    /// In study order.
    public let steps: [PrepSchedulableStep]

    public init(id: UUID, importance: PrepRequirementImportance, orderIndex: Int, steps: [PrepSchedulableStep]) {
        self.id = id
        self.importance = importance
        self.orderIndex = orderIndex
        self.steps = steps
    }
}

public struct PrepScheduleResult: Sendable, Equatable {
    /// Week for every step that is still open; completed steps are left where they were.
    public let weekByStepID: [UUID: Int]
    public let remainingHours: Double
    public let capacityHours: Double
    /// Requirements with a step that ends after the last week, in study order.
    public let overflowRequirementIDs: [UUID]

    public var fits: Bool { overflowRequirementIDs.isEmpty }
}

/// Packs open study steps into weeks. Plain arithmetic, no AI.
public enum PrepPlanScheduler {
    public static let defaultWeeks = 4

    /// - Parameters:
    ///   - weeks: Total weeks of the plan, counted from its start.
    ///   - startWeek: First week that still has time in it; earlier weeks are in the past.
    public static func schedule(
        requirements: [PrepSchedulableRequirement],
        hoursPerWeek: Int,
        weeks: Int,
        startWeek: Int = 0
    ) -> PrepScheduleResult {
        let weeklyHours = Double(max(1, hoursPerWeek))
        let totalWeeks = max(1, weeks)
        let firstWeek = min(max(0, startWeek), totalWeeks - 1)

        // Must-haves first, then the order the posting stressed them.
        let ordered = requirements.sorted { lhs, rhs in
            if lhs.importance != rhs.importance {
                return lhs.importance == .required
            }
            return lhs.orderIndex < rhs.orderIndex
        }

        var weekByStepID: [UUID: Int] = [:]
        var overflow: [UUID] = []
        var week = firstWeek
        var used = 0.0
        var remainingHours = 0.0
        let epsilon = 0.0001

        for requirement in ordered {
            var overflows = false

            for step in requirement.steps where !step.isCompleted {
                let hours = max(0.25, step.hours)
                remainingHours += hours

                if used > 0, used + hours > weeklyHours + epsilon {
                    week += 1
                    used = 0
                }

                weekByStepID[step.id] = week
                used += hours

                // A step longer than a week runs into the following ones.
                let lastWeek = week + Int((used - epsilon) / weeklyHours)
                if lastWeek >= totalWeeks {
                    overflows = true
                }
                while used >= weeklyHours - epsilon {
                    week += 1
                    used = max(0, used - weeklyHours)
                }
            }

            if overflows {
                overflow.append(requirement.id)
            }
        }

        return PrepScheduleResult(
            weekByStepID: weekByStepID,
            remainingHours: remainingHours,
            capacityHours: weeklyHours * Double(totalWeeks - firstWeek),
            overflowRequirementIDs: overflow
        )
    }

    /// Share of planned hours completed, with must-haves counting double. Nil when nothing is planned.
    public static func readiness(requirements: [PrepSchedulableRequirement]) -> Int? {
        var total = 0.0
        var done = 0.0

        for requirement in requirements {
            let weight = requirement.importance == .required ? 2.0 : 1.0
            for step in requirement.steps {
                let hours = max(0.25, step.hours) * weight
                total += hours
                if step.isCompleted {
                    done += hours
                }
            }
        }

        guard total > 0 else { return nil }
        return Int((done / total * 100).rounded())
    }

    /// Whole weeks between the plan's start and its target date, at least one.
    public static func weeks(from start: Date, to targetDate: Date?) -> Int {
        guard let targetDate else { return defaultWeeks }
        let days = targetDate.timeIntervalSince(start) / 86_400
        return max(1, Int((days / 7).rounded(.up)))
    }

    /// Zero-based week the plan is in at `now`.
    public static func currentWeek(from start: Date, now: Date = Date()) -> Int {
        max(0, Int(now.timeIntervalSince(start) / (7 * 86_400)))
    }
}
