import StoreKit
import SwiftUI

private extension ProPlan {
    var title: String { rawValue.capitalized }

    func price(_ product: Product) -> String {
        switch self {
        case .annual: "\(product.displayPrice) / year"
        case .monthly: "\(product.displayPrice) / month"
        case .lifetime: "\(product.displayPrice) once"
        }
    }
}

struct ProView: View {
    @Environment(ProStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var selection = ProPlan.annual
    @State private var managing = false

    private var selected: ProPlan? {
        store.products[selection] == nil
            ? ProPlan.allCases.first { store.products[$0] != nil }
            : selection
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    HStack(spacing: 14) {
                        Image("Mark")
                            .resizable()
                            .frame(width: 48, height: 48)
                            .clipShape(.rect(cornerRadius: 12))
                            .accessibilityHidden(true)
                        if let access = store.access {
                            Label("Pro is active · \(access.plan.title)", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.tint)
                                .font(.headline)
                                .accessibilityIdentifier("pro.active")
                        } else {
                            Text("Use voice editing, clipboard history and themes in other apps with Allow Full Access.")
                                .font(.subheadline)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if !store.checkedAccess {
                        ProgressView("Checking purchases…")
                    } else if store.access == nil {
                        plans
                    }
                    if store.syncFailed {
                        Text("Couldn’t update the installed keyboard. Unlock your device and try restoring purchases.")
                    }
                    if let message = store.message {
                        Text(message).font(.callout).accessibilityIdentifier("pro.message")
                    }
                    VStack(spacing: 12) {
                        if let access = store.access, access.plan != .lifetime {
                            Button("Manage Subscription") { managing = true }
                        }
                        Button("Restore Purchases") {
                            Task { await store.restore() }
                        }
                        .accessibilityIdentifier("pro.restore")
                    }
                    .disabled(store.busy)
                    Divider()
                    VStack(alignment: .leading, spacing: 14) {
                        feature("waveform", "Clean up dictation", "Remove fillers and correct yourself as you speak.")
                        feature("text.cursor", "Write and rewrite", "Speak instructions or revise selected text with Apple Intelligence.")
                        feature("clock.arrow.circlepath", "Reuse copied text", "Opt in to keep your last 20 clips on this device.")
                        feature("paintpalette", "Color themes", "Choose Light and Dark palettes or import themes from iTerm2ColorSchemes.com.")
                    }
                    Text("Try these features free in the practice editor. In other apps, they require Pro and Allow Full Access. Prompt and Rewrite need Apple Intelligence on iOS 26 or later.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 22) {
                        Link("Privacy Policy", destination: URL(string: "https://github.com/depollsoft/MonkeyBoardiOS/blob/main/PRIVACY.md")!)
                        Link("Terms of Use", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    }
                    .font(.footnote)
                }
                .frame(maxWidth: 500)
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("MonkeyBoard Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("pro.done")
                }
            }
        }
        .task {
            await store.refresh()
        }
        .task(id: store.access) {
            if store.access == nil { await store.loadProducts() }
        }
        .manageSubscriptionsSheet(isPresented: $managing)
        .onChange(of: managing) { _, open in
            if !open { Task { await store.refresh() } }
        }
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .frame(width: 25)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var plans: some View {
        if store.loading {
            ProgressView("Loading prices…")
        } else {
            VStack(spacing: 10) {
                ForEach(ProPlan.allCases, id: \.self) { plan in
                    if let product = store.products[plan] {
                        Button { selection = plan } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected == plan ? "checkmark.circle.fill" : "circle")
                                    .contentTransition(.identity)
                                    .foregroundStyle(.tint)
                                ViewThatFits(in: .horizontal) {
                                    HStack {
                                        planTitle(plan)
                                        Spacer()
                                        Text(plan.price(product)).fixedSize()
                                    }
                                    VStack(alignment: .leading) {
                                        planTitle(plan)
                                        Text(plan.price(product))
                                    }
                                }
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(14)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                            .overlay {
                                if selected == plan {
                                    RoundedRectangle(cornerRadius: 14).stroke(.tint, lineWidth: 2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("pro." + plan.rawValue)
                        .accessibilityAddTraits(selected == plan ? .isSelected : [])
                    }
                }
                if let selected, let product = store.products[selected] {
                    let trial = selected == .annual && store.offersFreeWeek
                    let price = selected.price(product)
                    Button {
                        Task { await store.purchase(selected) }
                    } label: {
                        Text(trial ? "Try free for 7 days" : selected == .lifetime ? "Buy for \(product.displayPrice)" : "Subscribe for \(price)")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .padding(.top, 6)
                    .accessibilityIdentifier("pro.purchase")
                    if selected != .lifetime {
                        Text(trial
                             ? "After 7 days, \(price). Renews automatically unless canceled at least 24 hours before renewal."
                             : "Renews automatically at \(price) unless canceled at least 24 hours before renewal.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                if store.products.count < ProPlan.allCases.count {
                    Text("Some prices are unavailable. You can keep using the free keyboard.")
                        .font(.footnote)
                    Button("Reload Prices") { Task { await store.loadProducts() } }
                }
            }
            .disabled(store.busy)
        }
    }

    private func planTitle(_ plan: ProPlan) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(plan.title).font(.headline)
            if plan == .annual && store.offersFreeWeek {
                Text("7 days free").font(.footnote).foregroundStyle(.tint)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}
