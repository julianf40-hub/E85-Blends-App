//
//  ReminderScheduling.swift
//  EightyFiveBlends
//
//  Centralized, pure date math for maintenance reminders: overdue/remaining-day
//  calculations and recurrence advancement. Kept independent of SwiftUI/SwiftData (and with
//  an injectable Calendar) so it can be unit tested directly across time zones and DST
//  transitions, and so this day math no longer has to be reimplemented at each call site.
//

import Foundation

enum ReminderScheduling {
    /// True when `dueDate`'s calendar day is strictly before `asOf`'s calendar day.
    static func isOverdue(dueDate: Date, asOf: Date = .now, calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: dueDate) < calendar.startOfDay(for: asOf)
    }

    /// Whole calendar days between two dates (`to` minus `from`), compared by calendar day
    /// rather than elapsed clock time. Both dates are normalized to the start of their
    /// calendar day first, so the result depends only on which calendar dates are involved —
    /// not on what time of day either falls at, and not on what time of day this is called.
    /// Can be negative when `to`'s calendar day is earlier than `from`'s — callers that only
    /// want a non-negative count should clamp the result themselves, matching how each call
    /// site already used this before centralizing.
    static func wholeDays(from: Date, to: Date, calendar: Calendar = .current) -> Int {
        let fromDay = calendar.startOfDay(for: from)
        let toDay = calendar.startOfDay(for: to)
        return calendar.dateComponents([.day], from: fromDay, to: toDay).day ?? 0
    }

    /// The next due date after completing a recurring reminder. A non-positive interval means
    /// the reminder does not repeat by date, so this returns nil rather than looping the same
    /// due date forever or advancing in the wrong direction.
    static func nextDueDate(
        afterCompleting completionDate: Date,
        repeatIntervalDays: Int,
        calendar: Calendar = .current
    ) -> Date? {
        guard repeatIntervalDays > 0 else { return nil }
        return calendar.date(byAdding: .day, value: repeatIntervalDays, to: completionDate)
    }

    /// Parses and validates a completion-mileage text field entry. Rejects empty, non-numeric,
    /// malformed/NaN, zero, negative, and out-of-range (overflow) input. Deliberately does NOT
    /// compare against a vehicle's current odometer — a completion mileage lower than the
    /// current odometer is a valid historical service entry, not an invalid one.
    static func validatedCompletionMileage(from input: String) -> Int? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let mileage = Int(trimmed), mileage > 0 else { return nil }
        return mileage
    }

    /// The next due mileage after completing a recurring, mileage-based reminder, computed from
    /// the actual completion mileage entered — including a historical completion below the
    /// vehicle's current odometer — never from the vehicle's current odometer. A non-positive
    /// interval means the reminder does not repeat by mileage.
    static func nextDueMileage(afterCompleting completionMileage: Int, repeatMileageInterval: Int) -> Int? {
        guard repeatMileageInterval > 0 else { return nil }
        return completionMileage + repeatMileageInterval
    }

    /// The vehicle odometer to persist after recording a completion. A completion can only
    /// ever move a vehicle's odometer forward (or leave it unchanged for a historical entry
    /// below the current reading) — never backward.
    static func advancedOdometer(current: Int, completionMileage: Int) -> Int {
        max(current, completionMileage)
    }

    /// The reminder's schedule after one completion. See `completionOutcome`.
    struct CompletionOutcome: Equatable {
        var dueMileage: Int
        var dueDate: Date
        var mileageEnabled: Bool
        var dateEnabled: Bool
        /// True for a one-time reminder (nothing repeats), false when the reminder stays active for its next cycle.
        var isCompleted: Bool
    }

    /// What completing a reminder does to its schedule (85Blends 2.4.2).
    ///
    /// A target that is on and has a positive repeat interval advances from the completion. A target that is on but has no
    /// positive interval was a one-time target, and this completion served it: when the reminder keeps repeating, that
    /// target is switched off. Before 2.4.2 it kept its old due value, so a recurring reminder with both targets but only
    /// one interval was overdue again the moment it was completed, and after every later completion.
    ///
    /// A reminder repeats only through an *enabled* target with a positive interval. With none, it is a one-time reminder:
    /// it completes and nothing else changes. The stored interval and due value of a switched-off target are kept (the
    /// editor preserves them while a toggle is off); only the switch changes.
    static func completionOutcome(
        mileageEnabled: Bool,
        dueMileage: Int,
        repeatMileageInterval: Int,
        dateEnabled: Bool,
        dueDate: Date,
        repeatDateIntervalDays: Int,
        completionMileage: Int?,
        completionDate: Date,
        calendar: Calendar = .current
    ) -> CompletionOutcome {
        let repeatsByMileage = mileageEnabled && repeatMileageInterval > 0
        let repeatsByDate = dateEnabled && repeatDateIntervalDays > 0

        var outcome = CompletionOutcome(
            dueMileage: dueMileage,
            dueDate: dueDate,
            mileageEnabled: mileageEnabled,
            dateEnabled: dateEnabled,
            isCompleted: true
        )

        guard repeatsByMileage || repeatsByDate else { return outcome }
        outcome.isCompleted = false

        if repeatsByMileage, let completionMileage,
           let next = nextDueMileage(afterCompleting: completionMileage, repeatMileageInterval: repeatMileageInterval) {
            outcome.dueMileage = next
        }
        if repeatsByDate,
           let next = nextDueDate(afterCompleting: completionDate, repeatIntervalDays: repeatDateIntervalDays, calendar: calendar) {
            outcome.dueDate = next
        }
        if mileageEnabled && repeatsByMileage == false { outcome.mileageEnabled = false }
        if dateEnabled && repeatsByDate == false { outcome.dateEnabled = false }
        return outcome
    }

    /// True when `completionDate`'s calendar day is strictly after `asOf`'s calendar day.
    static func isFutureCompletionDate(_ completionDate: Date, asOf: Date = .now, calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: completionDate) > calendar.startOfDay(for: asOf)
    }
}
