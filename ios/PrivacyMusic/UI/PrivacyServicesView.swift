import SwiftUI

/// Who sees what (C1): one card per feature, nothing folded away.
struct PrivacyServicesView: View {
    var palette = PhonePalette()

    var body: some View {
        PhonePage(title: T("Що бачать інші сервіси")) {
            Text(T("Без аналітики й реклами, без акаунта й cookies."))
                .font(.subheadline).foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
            ForEach(PrivacyService.all) { service in
                PhoneCard(title: service.title) {
                    fact(T("Куди"), service.hosts.isEmpty ? service.place ?? T("Лише ваша локальна мережа") : service.hosts.joined(separator: "\n"))
                    PhoneDivider()
                    fact(T("Що йде"), service.sends)
                    PhoneDivider()
                    fact(T("Коли"), service.when)
                    PhoneDivider()
                    fact(T("Як вимкнути"), service.control)
                }
            }
            PhoneCard(title: T("Лишається тільки на iPhone")) {
                ForEach(PrivacyService.local.indices, id: \.self) { index in
                    if index > 0 { PhoneDivider() }
                    text(PrivacyService.local[index])
                }
            }
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { // optical: name and its value
            Text(name).font(.footnote).foregroundStyle(palette.secondaryText)
            Text(verbatim: value).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func text(_ value: String) -> some View {
        Text(verbatim: value).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 12)
    }
}
