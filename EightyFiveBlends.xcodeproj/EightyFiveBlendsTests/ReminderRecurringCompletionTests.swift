//
//  ReminderRecurringCompletionTests.swift
//  EightyFiveBlendsTests
//
//  85Blends 2.4.2 — a recurring reminder must never be overdue again the moment it is completed. Android found it
//  (carry-back "recurring reminder is overdue again the moment it is completed"); iOS 2.4.1 had the same behaviour.
//

import Foundation
import Testing
@testable import EightyFiveBlends

@MainActor
struct ReminderRecurringCompletionTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private func outcome(mileageOn: Bool, dueMileage: Int = 157_590, repeatMiles: Int,
                         dateOn: Bool, dueDate: Date, repeatDays: Int,
                         completionMileage: Int? = 154_600, completionDate: Date) -> ReminderScheduling.CompletionOutcome {
        ReminderScheduling.completionOutcome(
            mileageEnabled: mileageOn, dueMileage: dueMileage, repeatMileageInterval: repeatMiles,
            dateEnabled: dateOn, dueDate: dueDate, repeatDateIntervalDays: repeatDays,
            completionMileage: completionMileage, completionDate: completionDate, calendar: calendar)
    }

    private func isOverdue(_ o: ReminderScheduling.CompletionOutcome, mileage: Int, today: Date) -> Bool {
        guard o.isCompleted == false else { return false }
        return (o.mileageEnabled && mileage >= o.dueMileage) || (o.dateEnabled && ReminderScheduling.isOverdue(dueDate: o.dueDate, asOf: today, calendar: calendar))
    }

    private let today = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test("Both targets on, mileage repeat only: the date target is switched off and the reminder is upcoming")
    func mileageRepeatOnly() {
        let weekAgo = calendar.date(byAdding: .day, value: -7, to: today)!
        let o = outcome(mileageOn: true, repeatMiles: 3_000, dateOn: true, dueDate: weekAgo, repeatDays: 0, completionDate: today)
        #expect(o.dueMileage == 157_600)
        #expect(o.dateEnabled == false)
        #expect(o.mileageEnabled)
        #expect(o.isCompleted == false)
        #expect(isOverdue(o, mileage: 154_600, today: today) == false)
        #expect(isOverdue(o, mileage: 154_600, today: calendar.date(byAdding: .day, value: 1, to: today)!) == false)
    }

    @Test("Both targets on, date repeat only: the mileage target is switched off and the reminder is upcoming")
    func dateRepeatOnly() {
        let o = outcome(mileageOn: true, dueMileage: 150_000, repeatMiles: 0, dateOn: true, dueDate: day(2026, 1, 1), repeatDays: 180, completionDate: today)
        #expect(o.dueDate == calendar.date(byAdding: .day, value: 180, to: today))
        #expect(o.mileageEnabled == false)
        #expect(o.dateEnabled)
        #expect(o.dueMileage == 150_000, "the stored value is kept")
        #expect(isOverdue(o, mileage: 154_600, today: today) == false)
    }

    @Test("Both on, both repeat: both advance and both stay on (unchanged)")
    func bothRepeat() {
        let o = outcome(mileageOn: true, repeatMiles: 3_000, dateOn: true, dueDate: day(2026, 1, 1), repeatDays: 90, completionDate: today)
        #expect(o.dueMileage == 157_600)
        #expect(o.dueDate == calendar.date(byAdding: .day, value: 90, to: today))
        #expect(o.mileageEnabled && o.dateEnabled)
        #expect(o.isCompleted == false)
    }

    @Test("Neither repeats: the reminder completes and nothing moves (unchanged)")
    func neitherRepeats() {
        let due = day(2026, 1, 1)
        let o = outcome(mileageOn: true, repeatMiles: 0, dateOn: true, dueDate: due, repeatDays: 0, completionDate: today)
        #expect(o.isCompleted)
        #expect(o.dueMileage == 157_590 && o.dueDate == due)
        #expect(o.mileageEnabled && o.dateEnabled)
    }

    @Test("A single-target recurring reminder behaves as before")
    func singleTarget() {
        let mileageOnly = outcome(mileageOn: true, repeatMiles: 5_000, dateOn: false, dueDate: day(2026, 1, 1), repeatDays: 0, completionDate: today)
        #expect(mileageOnly.dueMileage == 159_600 && mileageOnly.isCompleted == false && mileageOnly.dateEnabled == false)
        let dateOnly = outcome(mileageOn: false, repeatMiles: 0, dateOn: true, dueDate: day(2026, 1, 1), repeatDays: 365, completionMileage: nil, completionDate: today)
        #expect(dateOnly.dueDate == calendar.date(byAdding: .day, value: 365, to: today) && dateOnly.isCompleted == false)
        #expect(dateOnly.mileageEnabled == false)
    }

    @Test("A date due today with only a mileage repeat is not overdue today or tomorrow")
    func dueTodayMileageRepeat() {
        let o = outcome(mileageOn: true, repeatMiles: 3_000, dateOn: true, dueDate: today, repeatDays: 0, completionDate: today)
        #expect(isOverdue(o, mileage: 154_600, today: today) == false)
        #expect(isOverdue(o, mileage: 154_600, today: calendar.date(byAdding: .day, value: 1, to: today)!) == false)
    }

    @Test("A leftover interval on a switched-off target does not make a reminder repeat")
    func disabledTargetInterval() {
        let o = outcome(mileageOn: false, repeatMiles: 3_000, dateOn: true, dueDate: day(2026, 1, 1), repeatDays: 0, completionDate: today)
        #expect(o.isCompleted)
        #expect(o.dateEnabled, "nothing repeats, so nothing is switched off")
    }

    @Test("Date and mileage recurrence still advance from the completion, not the old due value")
    func advancesFromCompletion() {
        let o = outcome(mileageOn: true, repeatMiles: 3_000, dateOn: true, dueDate: day(2020, 1, 1), repeatDays: 30, completionMileage: 100_000, completionDate: day(2026, 3, 1))
        #expect(o.dueMileage == 103_000)
        #expect(o.dueDate == day(2026, 3, 31))
    }

    // MARK: - Undo

    private func reminder(mileageOn: Bool, repeatMiles: Int, dateOn: Bool, repeatDays: Int) -> MaintenanceReminder {
        MaintenanceReminder(vehicleName: "Mustang", title: "Oil", mileageEnabled: mileageOn, dueMileage: 157_590,
                            repeatMileageInterval: repeatMiles, dateEnabled: dateOn, dueDate: day(2026, 1, 1),
                            repeatDateIntervalDays: repeatDays, reminderIdentifier: "R1")
    }

    private func complete(_ r: MaintenanceReminder, mileage: Int?, on date: Date) -> ReminderCompletionRecord {
        let record = ReminderCompletionRecord(
            reminderTitle: r.title, vehicleName: r.vehicleName, completedAt: date, completedMileage: mileage,
            reminderIdentifier: r.reminderIdentifier, priorDueMileage: r.dueMileage, priorDueDate: r.dueDate,
            priorIsCompleted: r.isCompleted, priorCompletedAt: r.completedAt, priorCompletedMileage: r.completedMileage,
            priorMileageEnabled: r.mileageEnabled, priorDateEnabled: r.dateEnabled)
        let o = ReminderScheduling.completionOutcome(
            mileageEnabled: r.mileageEnabled, dueMileage: r.dueMileage, repeatMileageInterval: r.repeatMileageInterval,
            dateEnabled: r.dateEnabled, dueDate: r.dueDate, repeatDateIntervalDays: r.repeatDateIntervalDays,
            completionMileage: mileage, completionDate: date, calendar: calendar)
        r.dueMileage = o.dueMileage; r.dueDate = o.dueDate; r.mileageEnabled = o.mileageEnabled
        r.dateEnabled = o.dateEnabled; r.isCompleted = o.isCompleted; r.completedAt = date; r.completedMileage = mileage
        record.resultingDueMileage = r.dueMileage; record.resultingDueDate = r.dueDate; record.resultingIsCompleted = r.isCompleted
        return record
    }

    @Test("Undo restores the switches, due values and completion fields exactly, for each case")
    func undoRestoresExactly() {
        let cases: [(Bool, Int, Bool, Int)] = [(true, 3_000, true, 0), (true, 0, true, 180), (true, 3_000, true, 90), (true, 0, true, 0), (true, 4_000, false, 0)]
        for (mOn, miles, dOn, days) in cases {
            let r = reminder(mileageOn: mOn, repeatMiles: miles, dateOn: dOn, repeatDays: days)
            let before = (r.mileageEnabled, r.dateEnabled, r.dueMileage, r.dueDate, r.isCompleted, r.completedAt, r.completedMileage)
            let record = complete(r, mileage: 154_600, on: today)
            r.restoreBeforeCompletion(from: record)
            #expect(r.mileageEnabled == before.0 && r.dateEnabled == before.1, "switches for \(miles)/\(days)")
            #expect(r.dueMileage == before.2 && r.dueDate == before.3)
            #expect(r.isCompleted == before.4 && r.completedAt == before.5 && r.completedMileage == before.6)
        }
    }

    @Test("A completion record written before 2.4.2 still undoes and leaves the switches as they are")
    func legacyRecordUndo() {
        let r = reminder(mileageOn: true, repeatMiles: 3_000, dateOn: false, repeatDays: 0)
        let legacy = ReminderCompletionRecord(
            reminderTitle: "Oil", vehicleName: "Mustang", completedAt: today, completedMileage: 154_600, reminderIdentifier: "R1",
            priorDueMileage: 151_600, priorDueDate: day(2026, 1, 1), priorIsCompleted: false,
            resultingDueMileage: 157_590, resultingDueDate: day(2026, 1, 1), resultingIsCompleted: false)
        #expect(legacy.priorMileageEnabled == nil && legacy.priorDateEnabled == nil)
        r.restoreBeforeCompletion(from: legacy)
        #expect(r.dueMileage == 151_600)
        #expect(r.mileageEnabled && r.dateEnabled == false)
    }

    @Test("Complete, undo, complete again gives the same result (undo chain)")
    func undoChain() {
        let r = reminder(mileageOn: true, repeatMiles: 3_000, dateOn: true, repeatDays: 0)
        let first = complete(r, mileage: 154_600, on: today)
        let afterFirst = (r.dueMileage, r.dateEnabled)
        r.restoreBeforeCompletion(from: first)
        let second = complete(r, mileage: 154_600, on: today)
        #expect((r.dueMileage, r.dateEnabled) == afterFirst)
        // A second recurring completion keeps the date target off and advances mileage again.
        let third = complete(r, mileage: 157_700, on: calendar.date(byAdding: .day, value: 90, to: today)!)
        #expect(r.dueMileage == 160_700 && r.dateEnabled == false)
        r.restoreBeforeCompletion(from: third)
        #expect(r.dueMileage == 157_600 && r.dateEnabled == false, "undoing the later completion does not resurrect the date")
        _ = second
    }

    @Test("After the fix, the undo safety check still accepts the reminder it just produced")
    func undoSafetyCheckStillMatches() {
        let r = reminder(mileageOn: true, repeatMiles: 3_000, dateOn: true, repeatDays: 0)
        let record = complete(r, mileage: 154_600, on: today)
        #expect(ReminderCompletionUndo.reminderMatchesRecordedResult(
            isCompleted: r.isCompleted, resultingIsCompleted: record.resultingIsCompleted,
            mileageEnabled: r.mileageEnabled, dueMileage: r.dueMileage, resultingDueMileage: record.resultingDueMileage,
            dateEnabled: r.dateEnabled, dueDate: r.dueDate, resultingDueDate: record.resultingDueDate))
    }
}
