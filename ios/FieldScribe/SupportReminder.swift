import SwiftUI

struct SupportReminder: ViewModifier {
    let idle: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var reminder: SupportSchedule.Reminder?
    private let schedule = SupportSchedule.shared

    func body(content: Content) -> some View {
        content
            .sheet(item: $reminder) { offer in
                ScrollView {
                    VStack(spacing: 12) {
                        HackPGH()
                        Button { reminder = nil } label: {
                            Text("Not Now").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        if offer.isFinal {
                            Button {
                                schedule.stop()
                                reminder = nil
                            } label: {
                                Text("Don’t Ask Again").frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }
                    }
                    .padding(24)
                }
                .presentationDragIndicator(.visible)
                .presentationDetents(typeSize > .large ? [.large] : [.fraction(offer.isFinal ? 0.66 : 0.59), .large])
                .onAppear {
                    guard phase == .active, idle, reminder?.id == offer.id else {
                        schedule.interrupted(offer)
                        return
                    }
                    schedule.displayed(offer)
                }
            }
            .onChange(of: phase, initial: true) {
                guard phase == .active else { interrupt(); return }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-DuoDemo") { return }
                #endif
                if reminder == nil { reminder = schedule.reserve(idle: idle) }
            }
            .onChange(of: idle) { if !idle { interrupt() } }
            .onDisappear(perform: interrupt)
    }

    private func interrupt() {
        if let reminder { schedule.interrupted(reminder) }
        reminder = nil
    }
}
