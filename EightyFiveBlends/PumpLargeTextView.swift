import SwiftUI

/// 85Blends 2.4.2 — the At the Pump result as one row per fuel, in the same wording and rounding
/// (one decimal) as the standard headline. Built from the same calculation the headline uses, so
/// the two views can never disagree.
struct PumpResultRows: Equatable {
    struct Row: Equatable {
        let fuel: String
        let gallons: String
    }

    let rows: [Row]

    /// nil when there is nothing valid to pump (blend warning, full tank, nothing to add).
    static func make(e85Gallons: Double, gasGallons: Double, gasLabel: String,
                     isE85Only: Bool, isNothingToPump: Bool, hasWarning: Bool) -> PumpResultRows? {
        guard isNothingToPump == false, hasWarning == false else { return nil }
        func gal(_ value: Double) -> String { String(format: "%.1f gal", value) }
        if isE85Only || (e85Gallons > 0.005 && gasGallons <= 0.005) {
            return PumpResultRows(rows: [Row(fuel: "E85", gallons: gal(e85Gallons))])
        }
        if gasGallons > 0.005 && e85Gallons <= 0.005 {
            return PumpResultRows(rows: [Row(fuel: gasLabel, gallons: gal(gasGallons))])
        }
        return PumpResultRows(rows: [Row(fuel: "E85", gallons: gal(e85Gallons)),
                                     Row(fuel: gasLabel, gallons: gal(gasGallons))])
    }
}

/// Full-screen, glanceable version of the result for reading at the pump.
struct PumpLargeTextView: View {
    let result: PumpResultRows
    let vehicleName: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let vehicleName {
                        Text(vehicleName)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(AppTheme.Colors.textSecondary)
                    }
                    ForEach(Array(result.rows.enumerated()), id: \.offset) { index, row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(result.rows.count > 1 ? "\(index + 1). Add \(row.fuel)" : "Add \(row.fuel)")
                                .font(.title.weight(.semibold))
                                .foregroundStyle(AppTheme.Colors.textPrimary)
                            Text(row.gallons)
                                .font(.system(size: 72, weight: .bold, design: .rounded))
                                .foregroundStyle(AppTheme.Colors.primaryGreen)
                                .minimumScaleFactor(0.5)
                                .lineLimit(1)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .background(AppTheme.Colors.charcoal.ignoresSafeArea())
            .navigationTitle("What to Pump")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
