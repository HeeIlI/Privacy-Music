import SwiftUI

/// The switch of word recognition, the same in Settings and in the text's menu. Turning it on downloads the model;
/// over mobile data only after a question.
@MainActor
enum WordSwitch {
    static func binding(_ on: Binding<Bool>, asking: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { on.wrappedValue }, set: { wanted in
            if !wanted {
                on.wrappedValue = false
                WordModel.shared.stop()
            } else if WordModel.shared.state != .ready, PhoneResources.shared.expensiveNetwork {
                asking.wrappedValue = true
            } else {
                turnOn(on)
            }
        })
    }

    static func turnOn(_ on: Binding<Bool>) {
        WordAlignQueue.prepareSwitchOn()
        on.wrappedValue = true
        WordModel.shared.start()
    }
}

extension View {
    func wordModelQuestion(_ asking: Binding<Bool>, on: Binding<Bool>) -> some View {
        confirmationDialog(T("Завантажити модель через мобільний інтернет? До 80 МБ, один раз."),
                           isPresented: asking, titleVisibility: .visible) {
            Button(T("Завантажити")) { WordSwitch.turnOn(on) }
            Button(T("Скасувати"), role: .cancel) {}
        }
    }
}
