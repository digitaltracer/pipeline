import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// The five fields a link read can fill.
enum NewApplicationField: Hashable {
    case company, role, location, pay, description
}

/// Company, role, location, pay and description: typed, or filled by reading a link.
struct NewApplicationFields: View {
    @Bindable var viewModel: AddEditApplicationViewModel
    let readFields: Set<NewApplicationField>
    let isReading: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var landingTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6))
    }

    var body: some View {
        VStack(spacing: 0) {
            row("Company", field: .company, order: 0, isEmpty: viewModel.companyName.isEmpty) {
                TextField("Required", text: $viewModel.companyName).accessibilityIdentifier("Company Name *")
            }
            Hairline()
            row("Role", field: .role, order: 1, isEmpty: viewModel.role.isEmpty) {
                TextField("Required", text: $viewModel.role).accessibilityIdentifier("Role / Position *")
            }
            Hairline()
            row("Location", field: .location, order: 2, isEmpty: viewModel.location.isEmpty) {
                TextField("Required", text: $viewModel.location).accessibilityIdentifier("Location *")
            }
            Hairline()
            row("Pay", field: .pay, order: 3, isEmpty: viewModel.salaryMinString.isEmpty && viewModel.salaryMaxString.isEmpty) {
                HStack(spacing: 6) {
                    TextField("Min", text: $viewModel.salaryMinString)
                    Text("to").foregroundStyle(DS.Colors.ink3)
                    TextField("Max", text: $viewModel.salaryMaxString)
                }
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            }
            Hairline()
            row("Description", field: .description, order: 4, isEmpty: viewModel.jobDescription.isEmpty, alignTop: true) {
                TextField("Paste or type the job description", text: $viewModel.jobDescription, axis: .vertical)
                    .lineLimit(3...8)
            }
        }
        .textFieldStyle(.plain)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }

    private func row<Field: View>(
        _ label: String,
        field: NewApplicationField,
        order: Int,
        isEmpty: Bool,
        alignTop: Bool = false,
        @ViewBuilder content: () -> Field
    ) -> some View {
        HStack(alignment: alignTop ? .top : .center, spacing: DS.Spacing.ms) {
            Text(label)
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
                .frame(width: DS.dense(84, mac: 90), alignment: .leading)
            Group {
                if isReading && isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ShimmerBar(width: 128)
                        if alignTop {
                            ShimmerBar()
                            ShimmerBar(width: 120)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Reading")
                    .transition(.opacity)
                } else {
                    content()
                        .typography(.body)
                        .fontWeight(.semibold)
                        .foregroundStyle(DS.Colors.ink)
                        .transition(landingTransition)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if readFields.contains(field) && !isEmpty {
                Icon(.ai, size: 18)
                    .foregroundStyle(DS.Colors.ink2)
                    .accessibilityLabel("Filled from the link")
                    .transition(landingTransition)
            }
        }
        // Read fields land one after another, 45 ms apart.
        .animation(
            (reduceMotion ? .easeInOut(duration: 0.2) : DS.Motion.ease(0.35)).delay(Double(order) * 0.045),
            value: isReading && isEmpty
        )
        .padding(.vertical, 12)
        .padding(.horizontal, DS.Spacing.md)
        .frame(minHeight: 44)
    }
}

/// Stage and priority, then everything else in the full form.
struct NewApplicationStageCard: View {
    @Bindable var viewModel: AddEditApplicationViewModel
    #if os(macOS)
    @State private var showsMore = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #endif

    @ViewBuilder
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.ms) {
            Text("Stage").typography(.caption).foregroundStyle(DS.Colors.ink3)
            SegmentedControl(
                selection: $viewModel.status,
                options: [(.saved, "Saved"), (.applied, "Applied"), (.interviewing, "Interviewing"), (.offered, "Offered")]
            )
            Text("Priority").typography(.caption).foregroundStyle(DS.Colors.ink3)
            SegmentedControl(
                selection: $viewModel.priority,
                options: [(Priority.low, "Low"), (.medium, "Medium"), (.high, "High")]
            )
            Hairline()
            #if os(macOS)
            Button { withAnimation(DS.Motion.standard(0.3, reduceMotion: reduceMotion)) { showsMore.toggle() } } label: {
                moreLabel(Icon(.expand, size: 16).rotationEffect(.degrees(showsMore ? 180 : 0)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("more-fields")
            #else
            NavigationLink {
                FormPage { ManualEntryFormView(viewModel: viewModel, showsBasics: false) }
                    .background(DS.Colors.ground.ignoresSafeArea())
                    .navigationTitle("Details")
            } label: {
                moreLabel(Icon(.forward, size: 16))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("more-fields")
            #endif
        }
        .padding(DS.Spacing.md)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
        #if os(macOS)
        if showsMore { ManualEntryFormView(viewModel: viewModel, showsBasics: false).padding(.top, 4) }
        #endif
    }

    private func moreLabel(_ icon: some View) -> some View {
        HStack {
            Text("Source, pay, dates and more")
                .typography(.body)
                .foregroundStyle(DS.Colors.ink)
            Spacer()
            icon.foregroundStyle(DS.Colors.ink3)
        }
        .frame(minHeight: DS.dense(44, mac: 30))
        .contentShape(Rectangle())
    }
}
