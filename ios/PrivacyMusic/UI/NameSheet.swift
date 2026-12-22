import SwiftUI

/// Typing a name in the app's own sheet instead of a system alert with a tiny field (DA2).
struct NameSheet: View {
    let title: String
    let confirm: String
    var placeholder: String
    var limit: Int
    let withDetails: Bool
    let save: (String, String) -> Void
    @State private var name: String
    @State private var details: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @FocusState private var focused: Bool

    /// `details`: the initial text of a second field; nil leaves it out.
    init(title: String, confirm: String, initial: String = "", details: String? = nil, placeholder: String = T("Назва"),
         limit: Int = 100, save: @escaping (String, String) -> Void) {
        self.title = title
        self.confirm = confirm
        self.placeholder = placeholder
        self.limit = limit
        withDetails = details != nil
        self.save = save
        _name = State(initialValue: initial)
        _details = State(initialValue: details ?? "")
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: PD.gap) {
                    field(placeholder, $name).focused($focused).submitLabel(.done).onSubmit(commit)
                    if withDetails { field(T("Опис"), $details) }
                }
                .padding(PD.margin)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SheetCloseButton { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(confirm, action: commit).fontWeight(.semibold).disabled(trimmed.isEmpty)
                }
            }
        }
        .onAppear { focused = true }
        .onChange(of: name) { _, value in if value.count > limit { name = String(value.prefix(limit)) } }
        .presentationDetents(withDetails || type >= .xLarge ? [.medium] : [.height(220)])
    }

    private func field(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text)
            .padding(.horizontal, PD.gap)
            .frame(minHeight: PD.trackRow)
            .background(PhoneCardFill(radius: PD.heroRadius))
    }

    private func commit() {
        guard !trimmed.isEmpty else { return }
        save(trimmed, details)
        dismiss()
    }
}
